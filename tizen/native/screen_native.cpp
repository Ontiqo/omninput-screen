// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
// If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

// The Samsung TV's own part of Omninput Screen: its sockets (Tizen Sockets Extension) and its video player (Tizen
// WASM Player), built with Samsung's Emscripten. Everything about the protocol is in the receiver (core/, Rust,
// a WebAssembly module of its own); this only moves bytes and pictures, and tells the page what happened.
//
// Sockets: the TV's socket calls may not run on the page's main thread, so a network thread polls the listener, each
// computer's control connection and media socket, and the mDNS socket, and hands what arrives to the page in batches
// (on the main thread); a sending thread writes what the page gives it. Each computer gets a connection number
// (`conn`); its media socket is opened when it connects.
//
// Pictures: the WASM Player in its lowest latency mode, on the page's <video id="picture">. Frames go to it from
// a thread of their own, as Samsung asks.
//
// The page's side is app/native.js.

#include <emscripten.h>
#include <emscripten/threading.h>

#include <arpa/inet.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <poll.h>
#include <pthread.h>
#include <sys/socket.h>
#include <unistd.h>

#include <algorithm>
#include <atomic>
#include <cerrno>
#include <chrono>
#include <condition_variable>
#include <cstdint>
#include <cstring>
#include <deque>
#include <map>
#include <memory>
#include <mutex>
#include <string>
#include <vector>

#include "samsung/html/html_media_element.h"
#include "samsung/html/html_media_element_listener.h"
#include "samsung/wasm/elementary_media_packet.h"
#include "samsung/wasm/elementary_media_stream_source.h"
#include "samsung/wasm/elementary_media_stream_source_listener.h"
#include "samsung/wasm/elementary_media_track.h"
#include "samsung/wasm/elementary_media_track_listener.h"
#include "samsung/wasm/elementary_video_track_config.h"
#include "samsung/wasm/emss_version_info.h"

namespace {

// ---------------------------------------------------------------------------------------------------------------
// Batches for the page: records of kind (u8), conn (u32), a (u32), b (u32), length (u32), bytes; little-endian.

enum Kind : uint8_t {
  kListening = 1,  // a: the port; b: this TV's address as seen by its sockets (or 0)
  kAccepted = 2,   // conn; a: its media socket's port; bytes: the computer's address
  kControl = 3,    // conn; bytes from its control connection
  kMedia = 4,      // conn; one datagram from its media socket
  kClosed = 5,     // conn
  kMdns = 6,       // a: sender's address (network order as a number); b: its port; the packet
  kProblem = 7,    // bytes: what went wrong
  kMdnsReady = 8,  // a: 1 if the mDNS socket joined the group
};

void put32(std::vector<uint8_t>& v, uint32_t x) {
  for (int i = 0; i < 4; i++) v.push_back(uint8_t(x >> (8 * i)));
}

void record(std::vector<uint8_t>& batch, Kind kind, uint32_t conn, uint32_t a, uint32_t b, const void* data,
            size_t len) {
  batch.push_back(kind);
  put32(batch, conn);
  put32(batch, a);
  put32(batch, b);
  put32(batch, uint32_t(len));
  const uint8_t* p = static_cast<const uint8_t*>(data);
  batch.insert(batch.end(), p, p + len);
}

// Batches waiting for the main thread, which hands them to the page (it copies each out).
std::mutex g_batches_lock;
std::deque<std::vector<uint8_t>> g_batches;

void deliver(int) {
  std::deque<std::vector<uint8_t>> ready;
  {
    std::lock_guard<std::mutex> g(g_batches_lock);
    ready.swap(g_batches);
  }
  for (auto& b : ready) EM_ASM({ Module.onNet($0, $1); }, b.data(), b.size());
}

void post(std::vector<uint8_t>& batch) {
  if (batch.empty()) return;
  bool first;
  {
    std::lock_guard<std::mutex> g(g_batches_lock);
    first = g_batches.empty();
    g_batches.push_back(std::move(batch));
  }
  batch.clear();
  // One call to the main thread takes everything queued by then.
  if (first) emscripten_async_run_in_main_runtime_thread(EM_FUNC_SIG_VI, deliver, 0);
}

void problem(const std::string& text) {
  std::vector<uint8_t> b;
  record(b, kProblem, 0, 0, 0, text.data(), text.size());
  post(b);
}

// ---------------------------------------------------------------------------------------------------------------
// Connections.

struct Conn {
  uint32_t id;
  int tcp = -1;
  int udp = -1;
  // Where the computer's media comes from (its clock pings and datagrams go back there); port 0 until heard.
  sockaddr_in media_from{};
  // The page closed it: no more sending; the network thread closes its sockets (only that thread closes them, so a
  // socket number is never reused under a poll still waiting on it).
  bool closing = false;
  std::mutex lock;  // held while sending, and to close
};

std::mutex g_conns_lock;
std::map<uint32_t, std::shared_ptr<Conn>> g_conns;
uint32_t g_next_conn = 1;
int g_listener = -1;
int g_mdns = -1;

// What the page asked to send or close, for the sending thread.
struct Out {
  enum { kControl, kMedia, kMdnsOut, kClose } what;
  uint32_t conn;
  sockaddr_in to;
  std::vector<uint8_t> bytes;
};
std::mutex g_out_lock;
std::condition_variable g_out_ready;
std::deque<Out> g_out;
// Connections the page closed, for the network thread to close and forget.
std::vector<uint32_t> g_closing;

std::shared_ptr<Conn> find(uint32_t id) {
  std::lock_guard<std::mutex> g(g_conns_lock);
  auto it = g_conns.find(id);
  return it == g_conns.end() ? nullptr : it->second;
}

void close_conn(const std::shared_ptr<Conn>& c) {
  std::lock_guard<std::mutex> g(c->lock);
  if (c->tcp >= 0) {
    shutdown(c->tcp, SHUT_RDWR);
    close(c->tcp);
    c->tcp = -1;
  }
  if (c->udp >= 0) {
    close(c->udp);
    c->udp = -1;
  }
}

bool send_all(int fd, const uint8_t* p, size_t n) {
  while (n > 0) {
    ssize_t w = send(fd, p, n, 0);
    if (w <= 0) {
      if (w < 0 && errno == EINTR) continue;
      return false;
    }
    p += w;
    n -= size_t(w);
  }
  return true;
}

void* sending(void*) {
  for (;;) {
    Out o;
    {
      std::unique_lock<std::mutex> g(g_out_lock);
      g_out_ready.wait(g, [] { return !g_out.empty(); });
      o = std::move(g_out.front());
      g_out.pop_front();
    }
    if (o.what == Out::kMdnsOut) {
      if (g_mdns >= 0) sendto(g_mdns, o.bytes.data(), o.bytes.size(), 0, reinterpret_cast<sockaddr*>(&o.to), sizeof o.to);
      continue;
    }
    auto c = find(o.conn);
    if (!c) continue;
    if (o.what == Out::kClose) {
      {
        std::lock_guard<std::mutex> g(c->lock);
        c->closing = true;
        // The computer sees the connection end now; the socket itself goes on the network thread.
        if (c->tcp >= 0) shutdown(c->tcp, SHUT_RDWR);
      }
      std::lock_guard<std::mutex> g(g_out_lock);
      g_closing.push_back(o.conn);
      continue;
    }
    std::lock_guard<std::mutex> g(c->lock);
    if (c->closing) continue;
    if (o.what == Out::kControl && c->tcp >= 0) {
      send_all(c->tcp, o.bytes.data(), o.bytes.size());
    } else if (o.what == Out::kMedia && c->udp >= 0 && c->media_from.sin_port != 0) {
      sendto(c->udp, o.bytes.data(), o.bytes.size(), 0, reinterpret_cast<sockaddr*>(&c->media_from), sizeof c->media_from);
    }
  }
  return nullptr;
}

int listen_on(uint16_t port) {
  int fd = socket(AF_INET, SOCK_STREAM, 0);
  if (fd < 0) return -1;
  int one = 1;
  setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &one, sizeof one);
  sockaddr_in a{};
  a.sin_family = AF_INET;
  a.sin_addr.s_addr = htonl(INADDR_ANY);
  a.sin_port = htons(port);
  if (bind(fd, reinterpret_cast<sockaddr*>(&a), sizeof a) != 0 || listen(fd, 8) != 0) {
    close(fd);
    return -1;
  }
  return fd;
}

uint16_t port_of(int fd) {
  sockaddr_in a{};
  socklen_t n = sizeof a;
  if (getsockname(fd, reinterpret_cast<sockaddr*>(&a), &n) != 0) return 0;
  return ntohs(a.sin_port);
}

// This TV's address on the network: the one its sockets would send to the mDNS group from (no packet is sent).
uint32_t own_address() {
  int fd = socket(AF_INET, SOCK_DGRAM, 0);
  if (fd < 0) return 0;
  sockaddr_in a{};
  a.sin_family = AF_INET;
  a.sin_port = htons(5353);
  inet_pton(AF_INET, "224.0.0.251", &a.sin_addr);
  uint32_t ip = 0;
  if (connect(fd, reinterpret_cast<sockaddr*>(&a), sizeof a) == 0) {
    sockaddr_in me{};
    socklen_t n = sizeof me;
    if (getsockname(fd, reinterpret_cast<sockaddr*>(&me), &n) == 0) ip = ntohl(me.sin_addr.s_addr);
  }
  close(fd);
  return ip;
}

int open_mdns() {
  int fd = socket(AF_INET, SOCK_DGRAM, 0);
  if (fd < 0) return -1;
  int one = 1;
  setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &one, sizeof one);
  sockaddr_in a{};
  a.sin_family = AF_INET;
  a.sin_addr.s_addr = htonl(INADDR_ANY);
  a.sin_port = htons(5353);
  if (bind(fd, reinterpret_cast<sockaddr*>(&a), sizeof a) != 0) {
    close(fd);
    return -1;
  }
  ip_mreq m{};
  inet_pton(AF_INET, "224.0.0.251", &m.imr_multiaddr);
  m.imr_interface.s_addr = htonl(INADDR_ANY);
  if (setsockopt(fd, IPPROTO_IP, IP_ADD_MEMBERSHIP, &m, sizeof m) != 0) {
    close(fd);
    return -1;
  }
  unsigned char ttl = 255;
  setsockopt(fd, IPPROTO_IP, IP_MULTICAST_TTL, &ttl, sizeof ttl);
  return fd;
}

void* networking(void*) {
  std::vector<uint8_t> batch;
  // The usual ports first (easy to type), then any free one.
  for (uint16_t p : {54330, 54331, 54332, 0}) {
    g_listener = listen_on(p);
    if (g_listener >= 0) break;
  }
  if (g_listener < 0) {
    problem(std::string("can't listen for computers (") + strerror(errno) + ")");
    return nullptr;
  }
  record(batch, kListening, 0, port_of(g_listener), own_address(), nullptr, 0);
  g_mdns = open_mdns();
  record(batch, kMdnsReady, 0, g_mdns >= 0 ? 1 : 0, 0, nullptr, 0);
  post(batch);

  std::vector<uint8_t> buf(65536);
  for (;;) {
    // Connections the page closed are closed and forgotten here.
    std::vector<uint32_t> closing;
    {
      std::lock_guard<std::mutex> g(g_out_lock);
      closing.swap(g_closing);
    }
    for (uint32_t id : closing) {
      if (auto c = find(id)) close_conn(c);
      std::lock_guard<std::mutex> h(g_conns_lock);
      g_conns.erase(id);
    }
    std::vector<pollfd> fds;
    std::vector<std::pair<std::shared_ptr<Conn>, bool>> who;  // per pollfd from index 2: the conn, and udp or not
    fds.push_back({g_listener, POLLIN, 0});
    fds.push_back({g_mdns, short(g_mdns >= 0 ? POLLIN : 0), 0});
    {
      std::lock_guard<std::mutex> g(g_conns_lock);
      for (auto& [id, c] : g_conns) {
        if (c->tcp >= 0) {
          fds.push_back({c->tcp, POLLIN, 0});
          who.push_back({c, false});
        }
        if (c->udp >= 0) {
          fds.push_back({c->udp, POLLIN, 0});
          who.push_back({c, true});
        }
      }
    }
    // Sockets only, never files, in one poll (Samsung's rule); a short wait so new and closed links are seen.
    int n = poll(fds.data(), fds.size(), 50);
    if (n <= 0) continue;
    if (fds[0].revents & POLLIN) {
      sockaddr_in from{};
      socklen_t len = sizeof from;
      int fd = accept(g_listener, reinterpret_cast<sockaddr*>(&from), &len);
      if (fd >= 0) {
        int one = 1;
        setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &one, sizeof one);
        auto c = std::make_shared<Conn>();
        c->tcp = fd;
        c->udp = socket(AF_INET, SOCK_DGRAM, 0);
        sockaddr_in any{};
        any.sin_family = AF_INET;
        any.sin_addr.s_addr = htonl(INADDR_ANY);
        if (c->udp >= 0 && bind(c->udp, reinterpret_cast<sockaddr*>(&any), sizeof any) != 0) {
          close(c->udp);
          c->udp = -1;
        }
        char addr[INET_ADDRSTRLEN] = {0};
        inet_ntop(AF_INET, &from.sin_addr, addr, sizeof addr);
        {
          std::lock_guard<std::mutex> g(g_conns_lock);
          c->id = g_next_conn++;
          g_conns[c->id] = c;
        }
        record(batch, kAccepted, c->id, c->udp >= 0 ? port_of(c->udp) : 0, 0, addr, strlen(addr));
      }
    }
    if (g_mdns >= 0 && (fds[1].revents & POLLIN)) {
      sockaddr_in from{};
      socklen_t len = sizeof from;
      ssize_t r = recvfrom(g_mdns, buf.data(), buf.size(), 0, reinterpret_cast<sockaddr*>(&from), &len);
      if (r > 0) record(batch, kMdns, 0, ntohl(from.sin_addr.s_addr), ntohs(from.sin_port), buf.data(), size_t(r));
    }
    for (size_t i = 2; i < fds.size(); i++) {
      if (!fds[i].revents) continue;
      auto& [c, udp] = who[i - 2];
      if (udp) {
        sockaddr_in from{};
        socklen_t len = sizeof from;
        ssize_t r = recvfrom(fds[i].fd, buf.data(), buf.size(), 0, reinterpret_cast<sockaddr*>(&from), &len);
        if (r > 0) {
          {
            std::lock_guard<std::mutex> g(c->lock);
            c->media_from = from;
          }
          record(batch, kMedia, c->id, 0, 0, buf.data(), size_t(r));
        }
      } else {
        ssize_t r = recv(fds[i].fd, buf.data(), buf.size(), 0);
        if (r > 0) {
          record(batch, kControl, c->id, 0, 0, buf.data(), size_t(r));
        } else if (r == 0 || (errno != EINTR && errno != EAGAIN)) {
          bool page_closed;
          {
            std::lock_guard<std::mutex> g(c->lock);
            page_closed = c->closing;
          }
          if (page_closed) continue;  // closed on the next turn, without telling the page what it did itself
          close_conn(c);
          {
            std::lock_guard<std::mutex> g(g_conns_lock);
            g_conns.erase(c->id);
          }
          record(batch, kClosed, c->id, 0, 0, nullptr, 0);
        }
      }
    }
    post(batch);
  }
  return nullptr;
}

void enqueue(Out o) {
  {
    std::lock_guard<std::mutex> g(g_out_lock);
    g_out.push_back(std::move(o));
  }
  g_out_ready.notify_one();
}

// ---------------------------------------------------------------------------------------------------------------
// Pictures: the WASM Player.

using samsung::wasm::ElementaryMediaStreamSource;
using samsung::wasm::ElementaryMediaTrack;
using samsung::wasm::OperationResult;
using samsung::wasm::Seconds;

enum PlayerEvent { kReady = 1, kTrackClosed = 2, kNeedKey = 3, kPlayerError = 4 };

// To the page: what happened to tile `index`'s player.
void tell(int what, int index, int value) {
  EM_ASM({ Module.onPlayer($0, $1, $2); }, what, index, value);
}

// One player per tile (several computers side by side), each on its own <video>.
constexpr int kTiles = 4;
struct Player;
Player* g_players[kTiles] = {};

struct Player : samsung::wasm::ElementaryMediaStreamSourceListener, samsung::wasm::ElementaryMediaTrackListener {
  int index = 0;
  std::string codec;
  uint32_t w, h, fps;
  std::unique_ptr<samsung::html::HTMLMediaElement> element;
  std::unique_ptr<ElementaryMediaStreamSource> source;
  ElementaryMediaTrack track;
  bool wanted_open = false;
  // Held while a frame goes in and while the player is taken down.
  std::mutex lock;
  std::atomic<bool> open{false};
  std::atomic<bool> need_key{true};
  std::atomic<int32_t> session{0};
  std::chrono::steady_clock::time_point first;
  bool started = false;
  double last_pts = -1;

  // The source is attached: it reports closed, and the track can be added.
  void OnSourceClosed() override {
    if (wanted_open) return;
    wanted_open = true;
    samsung::wasm::ElementaryVideoTrackConfig cfg{
        codec == "hevc" ? "video/mp4; codecs=\"hev1.1.6.L153.B0\"" : "video/mp4; codecs=\"avc1.640033\"",
        {},
        w,
        h,
        fps ? fps : 60,
        1,
    };
    auto added = source->AddTrack(cfg);
    if (!added) {
      tell(kPlayerError, index, -1);
      return;
    }
    track = std::move(*added);
    track.SetListener(this);
    int i = index;
    source->Open([i](OperationResult r) {
      if (r != OperationResult::kSuccess) tell(kPlayerError, i, int(r));
    });
  }

  // Low-latency modes play first; the track opens once playing.
  void OnSourceOpenPending() override {
    int i = index;
    element->Play([i](OperationResult r) {
      if (r != OperationResult::kSuccess) tell(kPlayerError, i, int(r));
    });
  }

  void OnTrackOpen() override {
    need_key = true;
    open = true;
    tell(kReady, index, 0);
  }

  void OnTrackClosed(ElementaryMediaTrack::CloseReason reason) override {
    open = false;
    tell(kTrackClosed, index, int(reason));
  }

  void OnSessionIdChanged(samsung::wasm::SessionId id) override { session = id; }
};

// Frames waiting for the player's thread.
struct Frame {
  int index;
  std::vector<uint8_t> data;
  bool key;
};
std::mutex g_frames_lock;
std::condition_variable g_frames_ready;
std::deque<Frame> g_frames;

void* playing(void*) {
  for (;;) {
    Frame f;
    {
      std::unique_lock<std::mutex> g(g_frames_lock);
      g_frames_ready.wait(g, [] { return !g_frames.empty(); });
      f = std::move(g_frames.front());
      g_frames.pop_front();
    }
    if (f.index < 0 || f.index >= kTiles) continue;
    Player* p = g_players[f.index];
    if (!p) continue;
    std::lock_guard<std::mutex> g(p->lock);
    if (!p->open) continue;
    if (p->need_key && !f.key) {
      emscripten_async_run_in_main_runtime_thread(EM_FUNC_SIG_VIII, tell, int(kNeedKey), f.index, 0);
      continue;
    }
    // The app keeps the clock in the low-latency modes: each frame is stamped with when it arrived.
    auto now = std::chrono::steady_clock::now();
    if (!p->started) {
      p->first = now;
      p->started = true;
    }
    double pts = std::chrono::duration<double>(now - p->first).count();
    if (pts <= p->last_pts) pts = p->last_pts + 0.0001;
    p->last_pts = pts;
    samsung::wasm::ElementaryMediaPacket pkt{
        Seconds(pts), Seconds(pts), Seconds(1.0 / (p->fps ? p->fps : 60)), f.key, f.data.size(), f.data.data(),
        p->w, p->h, p->fps ? p->fps : 60, 1, p->session.load(),
    };
    if (p->track.AppendPacket(pkt)) {
      p->need_key = false;
    } else {
      p->need_key = true;
      emscripten_async_run_in_main_runtime_thread(EM_FUNC_SIG_VIII, tell, int(kNeedKey), f.index, 1);
    }
  }
  return nullptr;
}

}  // namespace

extern "C" {

// Starts the sockets: the page hears kListening (or kProblem) first.
EMSCRIPTEN_KEEPALIVE void np_start() {
  static bool once = false;
  if (once) return;
  once = true;
  pthread_t net, send, play;
  pthread_create(&net, nullptr, networking, nullptr);
  pthread_create(&send, nullptr, sending, nullptr);
  pthread_create(&play, nullptr, playing, nullptr);
}

EMSCRIPTEN_KEEPALIVE void* np_alloc(int n) { return malloc(n > 0 ? n : 1); }
EMSCRIPTEN_KEEPALIVE void np_free(void* p) { free(p); }

EMSCRIPTEN_KEEPALIVE void np_send(uint32_t conn, const uint8_t* p, int n) {
  enqueue({Out::kControl, conn, {}, std::vector<uint8_t>(p, p + n)});
}

EMSCRIPTEN_KEEPALIVE void np_send_media(uint32_t conn, const uint8_t* p, int n) {
  enqueue({Out::kMedia, conn, {}, std::vector<uint8_t>(p, p + n)});
}

EMSCRIPTEN_KEEPALIVE void np_close(uint32_t conn) { enqueue({Out::kClose, conn, {}, {}}); }

// An mDNS packet to `ip` (host order; 0 for the group 224.0.0.251) and `port`.
EMSCRIPTEN_KEEPALIVE void np_send_mdns(uint32_t ip, int port, const uint8_t* p, int n) {
  sockaddr_in to{};
  to.sin_family = AF_INET;
  to.sin_port = htons(uint16_t(port));
  if (ip == 0) {
    inet_pton(AF_INET, "224.0.0.251", &to.sin_addr);
  } else {
    to.sin_addr.s_addr = htonl(ip);
  }
  enqueue({Out::kMdnsOut, 0, to, std::vector<uint8_t>(p, p + n)});
}

// What the TV's player offers: 0 none (the page uses Media Source instead), 1 normal latency only, 2 low, 3 ultra-low.
EMSCRIPTEN_KEEPALIVE int np_player_level() {
  auto v = samsung::wasm::EmssVersionInfo::Create();
  if (!v.has_emss) return 0;
  if (v.has_ultra_low_latency) return 3;
  return 2;
}

// Takes tile `index`'s player down (its decoder is free again).
void close_player(int index) {
  Player* old = g_players[index];
  if (!old) return;
  {
    std::lock_guard<std::mutex> g(old->lock);
    g_players[index] = nullptr;
    old->open = false;
  }
  delete old;
}

// A computer starts showing in tile `index` (0..3): the player for its codec ("h264" or "hevc") and picture, on
// <video id="picture"> (tile 0) or "picture1" … "picture3". The same player stays for the next computer in that tile
// with the same codec (each frame carries its size); another codec makes it again. -1: the TV gave no player (a
// second picture where it plays only one).
EMSCRIPTEN_KEEPALIVE int np_player_start(int index, const char* codec, int w, int h, int fps) {
  if (index < 0 || index >= kTiles) return -1;
  Player* cur = g_players[index];
  if (cur && cur->codec == codec) {
    std::lock_guard<std::mutex> g(cur->lock);
    cur->w = uint32_t(w);
    cur->h = uint32_t(h);
    cur->fps = uint32_t(fps);
    cur->need_key = true;
    return 0;
  }
  close_player(index);
  auto* p = new Player();
  p->index = index;
  p->codec = codec;
  p->w = uint32_t(w);
  p->h = uint32_t(h);
  p->fps = uint32_t(fps);
  auto v = samsung::wasm::EmssVersionInfo::Create();
  auto latency = v.has_ultra_low_latency ? ElementaryMediaStreamSource::LatencyMode::kUltraLow
                                         : ElementaryMediaStreamSource::LatencyMode::kLow;
  std::string id = index == 0 ? "picture" : "picture" + std::to_string(index);
  p->element = std::make_unique<samsung::html::HTMLMediaElement>(id.c_str());
  p->source = std::make_unique<ElementaryMediaStreamSource>(
      latency, ElementaryMediaStreamSource::RenderingMode::kMediaElement);
  if (!p->source->IsValid()) {
    delete p;
    return -1;
  }
  p->source->SetListener(p);
  g_players[index] = p;
  p->element->SetSrc(p->source.get());
  return 0;
}

// A frame for tile `index`'s player (Annex B access unit).
EMSCRIPTEN_KEEPALIVE void np_player_frame(int index, const uint8_t* data, int n, int key) {
  {
    std::lock_guard<std::mutex> g(g_frames_lock);
    // Pictures that wait are late: keep the queue short (a key frame starts each tile again).
    if (g_frames.size() > 8 * kTiles) g_frames.clear();
    g_frames.push_back({index, std::vector<uint8_t>(data, data + n), key != 0});
  }
  g_frames_ready.notify_one();
}

// Tile `index`'s computer stopped showing: its frames stop and its player goes.
EMSCRIPTEN_KEEPALIVE void np_player_close(int index) {
  if (index < 0 || index >= kTiles) return;
  {
    std::lock_guard<std::mutex> g(g_frames_lock);
    g_frames.erase(std::remove_if(g_frames.begin(), g_frames.end(), [index](const Frame& f) { return f.index == index; }),
                   g_frames.end());
  }
  close_player(index);
}

}  // extern "C"

int main() {
  EM_ASM(Module['noExitRuntime'] = true; if (Module.onNativeReady) Module.onNativeReady(););
  return 0;
}
