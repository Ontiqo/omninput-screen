// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
// If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

// Stand-ins for Samsung's WASM Player headers (only what native/screen_native.cpp uses), for the Linux socket test.
// The player itself is checked on a TV.
#pragma once
#include <chrono>
#include <cstdint>
#include <functional>
#include <string>
#include <vector>
namespace samsung { namespace wasm {
using Seconds = std::chrono::duration<double>;
using SessionId = int32_t;
enum class OperationResult { kSuccess = 0, kFailed };
template <class T> struct Result { OperationResult operation_result; T value; explicit operator bool() const { return operation_result == OperationResult::kSuccess; } T& operator*() { return value; } };
template <> struct Result<void> { OperationResult operation_result; explicit operator bool() const { return operation_result == OperationResult::kSuccess; } };
enum class DecodingMode { kHardware };
struct ElementaryVideoTrackConfig { std::string mimeType; std::vector<uint8_t> extradata; uint32_t width; uint32_t height; uint32_t framerateNum; uint32_t framerateDen; DecodingMode decodingMode = DecodingMode::kHardware; };
struct ElementaryMediaPacket { Seconds pts; Seconds dts; Seconds duration; bool is_key_frame; size_t data_size; const void* data; uint32_t width; uint32_t height; uint32_t framerate_num; uint32_t framerate_den; SessionId session_id; };
class ElementaryMediaTrackListener;
class ElementaryMediaTrack { public: enum class CloseReason { kUnknown }; Result<void> AppendPacket(const ElementaryMediaPacket&); Result<void> SetListener(ElementaryMediaTrackListener*); };
class ElementaryMediaTrackListener { public: virtual ~ElementaryMediaTrackListener() = default; virtual void OnTrackOpen() {} virtual void OnTrackClosed(ElementaryMediaTrack::CloseReason) {} virtual void OnSessionIdChanged(SessionId) {} };
class ElementaryMediaStreamSourceListener { public: virtual ~ElementaryMediaStreamSourceListener() = default; virtual void OnSourceClosed() {} virtual void OnSourceOpenPending() {} virtual void OnSourceOpen() {} };
class ElementaryMediaStreamSource { public: enum class LatencyMode { kNormal, kLow, kUltraLow }; enum class RenderingMode { kMediaElement, kVideoTexture };
  ElementaryMediaStreamSource(LatencyMode, RenderingMode); bool IsValid() const; Result<ElementaryMediaTrack> AddTrack(const ElementaryVideoTrackConfig&); Result<void> Open(std::function<void(OperationResult)>); Result<void> SetListener(ElementaryMediaStreamSourceListener*); };
struct EmssVersionInfo { bool has_emss, has_legacy_emss, has_video_texture, has_decoding_mode, has_low_latency_video_texture, has_ultra_low_latency; static EmssVersionInfo Create(); };
}}
namespace samsung { namespace html { class HTMLMediaElement { public: explicit HTMLMediaElement(const char*); samsung::wasm::Result<void> SetSrc(samsung::wasm::ElementaryMediaStreamSource*); samsung::wasm::Result<void> Play(std::function<void(samsung::wasm::OperationResult)>); }; }}
