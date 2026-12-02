// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
// If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

// Native check of the network thread in screen_native.cpp, on Linux with POSIX sockets standing in for the TV's.
#include <arpa/inet.h>
#include <netinet/in.h>
#include <sys/socket.h>
#include <unistd.h>
#include <chrono>
#include <condition_variable>
#include <cstdio>
#include <cstring>
#include <deque>
#include <mutex>
#include <string>
#include <thread>
#include <vector>
#include "samsung/wasm/common.h"
extern "C" { void np_start(); void np_send(uint32_t, const uint8_t*, int); void np_send_media(uint32_t, const uint8_t*, int); void np_close(uint32_t); }
namespace samsung { namespace wasm {
Result<void> ElementaryMediaTrack::AppendPacket(const ElementaryMediaPacket&) { return {OperationResult::kSuccess}; }
Result<void> ElementaryMediaTrack::SetListener(ElementaryMediaTrackListener*) { return {OperationResult::kSuccess}; }
ElementaryMediaStreamSource::ElementaryMediaStreamSource(LatencyMode, RenderingMode) {}
bool ElementaryMediaStreamSource::IsValid() const { return true; }
Result<ElementaryMediaTrack> ElementaryMediaStreamSource::AddTrack(const ElementaryVideoTrackConfig&) { return {OperationResult::kSuccess, {}}; }
Result<void> ElementaryMediaStreamSource::Open(std::function<void(OperationResult)>) { return {OperationResult::kSuccess}; }
Result<void> ElementaryMediaStreamSource::SetListener(ElementaryMediaStreamSourceListener*) { return {OperationResult::kSuccess}; }
EmssVersionInfo EmssVersionInfo::Create() { return {}; }
}}
namespace samsung { namespace html {
HTMLMediaElement::HTMLMediaElement(const char*) {}
samsung::wasm::Result<void> HTMLMediaElement::SetSrc(samsung::wasm::ElementaryMediaStreamSource*) { return {samsung::wasm::OperationResult::kSuccess}; }
samsung::wasm::Result<void> HTMLMediaElement::Play(std::function<void(samsung::wasm::OperationResult)>) { return {samsung::wasm::OperationResult::kSuccess}; }
}}
struct Rec { int kind; uint32_t conn, a, b; std::string data; };
std::mutex m; std::condition_variable cv; std::deque<Rec> recs;
void test_hook() {}
void test_hook(int, int) {}
void test_hook(const unsigned char* p, size_t n) {
  std::lock_guard<std::mutex> g(m);
  for (size_t i = 0; i + 17 <= n;) {
    auto u = [&](size_t k) { uint32_t x; memcpy(&x, p + i + k, 4); return x; };
    Rec r{p[i], u(1), u(5), u(9), std::string((const char*)p + i + 17, u(13))};
    i += 17 + u(13);
    recs.push_back(r);
  }
  cv.notify_all();
}
void test_run(int, void* f, int a, int b) { if (b == 0) ((void (*)(int))f)(a); else ((void (*)(int, int))f)(a, b); }
Rec want(int kind) {
  std::unique_lock<std::mutex> g(m);
  auto until = std::chrono::steady_clock::now() + std::chrono::seconds(3);
  for (;;) {
    for (auto it = recs.begin(); it != recs.end(); ++it) if (it->kind == kind) { Rec r = *it; recs.erase(it); return r; }
    if (cv.wait_until(g, until) == std::cv_status::timeout) { printf("FAIL: no record of kind %d\n", kind); exit(1); }
  }
}
int main() {
  np_start();
  Rec l = want(1);
  printf("ok listening on %u, own address %08x\n", l.a, l.b);
  Rec md = want(8);
  printf("ok mDNS socket %s\n", md.a ? "joined 224.0.0.251:5353" : "not joined (5353 taken here)");
  int t = socket(AF_INET, SOCK_STREAM, 0);
  sockaddr_in a{}; a.sin_family = AF_INET; a.sin_port = htons(l.a); inet_pton(AF_INET, "127.0.0.1", &a.sin_addr);
  if (connect(t, (sockaddr*)&a, sizeof a)) { puts("FAIL connect"); return 1; }
  Rec acc = want(2);
  printf("ok accepted conn %u from %s, media port %u\n", acc.conn, acc.data.c_str(), acc.a);
  send(t, "hello", 5, 0);
  Rec c = want(3);
  if (c.data != "hello" || c.conn != acc.conn) { puts("FAIL control"); return 1; }
  puts("ok control bytes arrive");
  int u = socket(AF_INET, SOCK_DGRAM, 0);
  sockaddr_in ua{}; ua.sin_family = AF_INET; ua.sin_port = htons(acc.a); inet_pton(AF_INET, "127.0.0.1", &ua.sin_addr);
  sendto(u, "frame", 5, 0, (sockaddr*)&ua, sizeof ua);
  Rec me = want(4);
  if (me.data != "frame") { puts("FAIL media"); return 1; }
  puts("ok a media datagram arrives");
  np_send_media(acc.conn, (const uint8_t*)"ping", 4);
  char buf[64]; timeval tv{2, 0}; setsockopt(u, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof tv); setsockopt(t, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof tv);
  ssize_t n = recv(u, buf, sizeof buf, 0);
  if (n != 4 || memcmp(buf, "ping", 4)) { puts("FAIL media back"); return 1; }
  puts("ok a datagram goes back to where the media came from");
  std::string big(200000, 'x');
  np_send(acc.conn, (const uint8_t*)big.data(), big.size());
  size_t got = 0; while (got < big.size()) { n = recv(t, buf, sizeof buf, 0); if (n <= 0) break; got += n; }
  if (got != big.size()) { printf("FAIL control back %zu\n", got); return 1; }
  puts("ok 200 kB of control bytes go back whole");
  close(t);
  Rec cl = want(5);
  printf("ok the computer closing is heard (conn %u)\n", cl.conn);
  int t2 = socket(AF_INET, SOCK_STREAM, 0);
  connect(t2, (sockaddr*)&a, sizeof a);
  Rec acc2 = want(2);
  np_close(acc2.conn);
  setsockopt(t2, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof tv);
  n = recv(t2, buf, sizeof buf, 0);
  if (n != 0) { puts("FAIL close from the screen"); return 1; }
  std::this_thread::sleep_for(std::chrono::milliseconds(200));
  {
    std::lock_guard<std::mutex> g(m);
    for (auto& r : recs) if (r.kind == 5 && r.conn == acc2.conn) { puts("FAIL: a connection the page closed was reported closed"); fflush(stdout); _exit(1); }
  }
  puts("ok the screen closes a connection");
  puts("all passed");
  fflush(stdout);
  _exit(0);
}
