#include "ffmpeg_worker_main.h"

#include <windows.h>

#include <algorithm>
#include <cstdint>
#include <cstring>
#include <limits>
#include <string>
#include <thread>
#include <vector>

#include "../ffmpeg_shim/gm_shim.h"

namespace {
constexpr char kSwitch[] = "--gifolomora-ffmpeg-worker";
constexpr int32_t kProtocolError = -1001;
using ffmpeg_worker::kHeaderSize;
using ffmpeg_worker::kResponseLimit;

uint32_t ReadU32(const uint8_t* bytes) {
  return static_cast<uint32_t>(bytes[0]) |
         (static_cast<uint32_t>(bytes[1]) << 8) |
         (static_cast<uint32_t>(bytes[2]) << 16) |
         (static_cast<uint32_t>(bytes[3]) << 24);
}

uint64_t ReadU64(const uint8_t* bytes) {
  return static_cast<uint64_t>(ReadU32(bytes)) |
         (static_cast<uint64_t>(ReadU32(bytes + 4)) << 32);
}

void WriteU32(uint8_t* bytes, uint32_t value) {
  for (int i = 0; i < 4; ++i) {
    bytes[i] = static_cast<uint8_t>(value >> (i * 8));
  }
}

void WriteU64(uint8_t* bytes, uint64_t value) {
  WriteU32(bytes, static_cast<uint32_t>(value));
  WriteU32(bytes + 4, static_cast<uint32_t>(value >> 32));
}

void MarkReady(uint8_t* view) {
  InterlockedExchange(reinterpret_cast<volatile LONG*>(view + 8), 1);
}

void WriteI32(uint8_t* bytes, int32_t value) {
  WriteU32(bytes, static_cast<uint32_t>(value));
}

void Publish(uint8_t* view, size_t capacity, int32_t rc,
             const uint8_t* payload, size_t payload_size) {
  const size_t response_capacity = std::min(capacity - kHeaderSize,
                                            kResponseLimit);
  const size_t count = std::min(payload_size, response_capacity - 4);
  uint8_t* response = view + kHeaderSize;
  WriteI32(response, rc);
  if (payload != nullptr && count != 0) {
    std::memcpy(response + 4, payload, count);
  }
  MemoryBarrier();
  WriteU32(view + 4, static_cast<uint32_t>(4 + count));
}

int Fail(uint8_t* view, size_t capacity, const std::string& message) {
  Publish(view, capacity, kProtocolError,
          reinterpret_cast<const uint8_t*>(message.data()), message.size());
  return 0;
}

std::string WinError(const char* action, DWORD error) {
  return std::string(action) + " failed (Win32 error " +
         std::to_string(error) + ")";
}

bool ParseHandle(const std::string& text, HANDLE* handle) {
  if (text.empty()) return false;
  uintptr_t value = 0;
  for (char c : text) {
    if (c < '0' || c > '9') return false;
    const uintptr_t digit = static_cast<uintptr_t>(c - '0');
    if (value > (std::numeric_limits<uintptr_t>::max() - digit) / 10) {
      return false;
    }
    value = value * 10 + digit;
  }
  if (value == 0) return false;
  *handle = reinterpret_cast<HANDLE>(value);
  return true;
}

bool Utf8ToWide(const std::string& input, std::wstring* output) {
  if (input.empty() || input.size() > static_cast<size_t>(INT_MAX)) return false;
  const int input_size = static_cast<int>(input.size());
  const int required = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS,
                                            input.data(), input_size, nullptr, 0);
  if (required <= 0) return false;
  output->resize(static_cast<size_t>(required));
  return MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, input.data(),
                             input_size, output->data(), required) == required;
}

bool IsAbsoluteWindowsPath(const std::wstring& path) {
  const bool drive_path =
      path.size() >= 3 &&
      ((path[0] >= L'A' && path[0] <= L'Z') ||
       (path[0] >= L'a' && path[0] <= L'z')) &&
      path[1] == L':' && (path[2] == L'\\' || path[2] == L'/');
  const bool unc_path = path.size() >= 3 && path[0] == L'\\' &&
                        path[1] == L'\\' && path[2] != L'?';
  return drive_path || unc_path;
}

}  // namespace

std::optional<int> RunFfmpegWorker(
    const std::vector<std::string>& arguments) {
  if (arguments.empty() || arguments[0] != kSwitch) return std::nullopt;

  SetErrorMode(SEM_FAILCRITICALERRORS | SEM_NOGPFAULTERRORBOX |
               SEM_NOOPENFILEERRORBOX);
  if (arguments.size() != 3) return 2;

  HANDLE mapping = nullptr;
  HANDLE cancel = nullptr;
  if (!ParseHandle(arguments[1], &mapping) ||
      !ParseHandle(arguments[2], &cancel)) {
    return 2;
  }

  void* raw_view = MapViewOfFile(mapping, FILE_MAP_ALL_ACCESS, 0, 0, 0);
  if (raw_view == nullptr) return 2;

  auto* view = static_cast<uint8_t*>(raw_view);
  MEMORY_BASIC_INFORMATION memory_info{};
  if (VirtualQuery(raw_view, &memory_info, sizeof(memory_info)) == 0 ||
      memory_info.RegionSize < kHeaderSize + 4) {
    UnmapViewOfFile(raw_view);
    return 2;
  }
  const size_t capacity = memory_info.RegionSize;

  DWORD handle_flags = 0;
  if (!GetHandleInformation(cancel, &handle_flags)) {
    const auto message = WinError("invalid cancel event handle", GetLastError());
    const int result = Fail(view, capacity, message);
    UnmapViewOfFile(raw_view);
    return result;
  }

  const uint32_t request_size = ReadU32(view);
  if (request_size > capacity - kHeaderSize) {
    const int result = Fail(view, capacity,
                            "request length exceeds shared mapping");
    UnmapViewOfFile(raw_view);
    return result;
  }

  const uint8_t* cursor = view + kHeaderSize;
  const uint8_t* end = cursor + request_size;
  if (static_cast<size_t>(end - cursor) < 16) {
    const int result = Fail(view, capacity, "truncated worker request header");
    UnmapViewOfFile(raw_view);
    return result;
  }

  const uint32_t operation = ReadU32(cursor);
  cursor += 4;
  const int64_t session = static_cast<int64_t>(ReadU64(cursor));
  cursor += 8;
  const uint32_t string_count = ReadU32(cursor);
  cursor += 4;
  const size_t remaining = static_cast<size_t>(end - cursor);
  if (string_count > remaining / 4) {
    const int result = Fail(view, capacity, "malformed worker string count");
    UnmapViewOfFile(raw_view);
    return result;
  }

  std::vector<std::string> strings;
  strings.reserve(string_count);
  bool malformed = false;
  for (uint32_t i = 0; i < string_count; ++i) {
    if (static_cast<size_t>(end - cursor) < 4) {
      malformed = true;
      break;
    }
    const uint32_t length = ReadU32(cursor);
    cursor += 4;
    if (length > static_cast<size_t>(end - cursor)) {
      malformed = true;
      break;
    }
    if (std::memchr(cursor, '\0', length) != nullptr) {
      malformed = true;
      break;
    }
    strings.emplace_back(reinterpret_cast<const char*>(cursor), length);
    cursor += length;
  }
  if (malformed || strings.size() != string_count || cursor != end ||
      strings.empty()) {
    const int result = Fail(view, capacity, "malformed worker string payload");
    UnmapViewOfFile(raw_view);
    return result;
  }

  std::wstring dll_path;
  if (!Utf8ToWide(strings[0], &dll_path) ||
      !IsAbsoluteWindowsPath(dll_path)) {
    const int result = Fail(
        view, capacity, "gm_shim.dll path must be valid UTF-8 and absolute");
    UnmapViewOfFile(raw_view);
    return result;
  }

  HMODULE dll = LoadLibraryExW(
      dll_path.c_str(), nullptr,
      LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR | LOAD_LIBRARY_SEARCH_SYSTEM32);
  if (dll == nullptr) {
    const auto message = WinError("LoadLibraryExW", GetLastError());
    const int result = Fail(view, capacity, message);
    UnmapViewOfFile(raw_view);
    return result;
  }

  auto execute = reinterpret_cast<decltype(&gm_execute)>(
      GetProcAddress(dll, "gm_execute"));
  auto cancel_fn = reinterpret_cast<decltype(&gm_cancel)>(
      GetProcAddress(dll, "gm_cancel"));
  auto probe = reinterpret_cast<decltype(&gm_probe)>(
      GetProcAddress(dll, "gm_probe"));
  auto probe_v2 = reinterpret_cast<decltype(&gm_probe_v2)>(
      GetProcAddress(dll, "gm_probe_v2"));
  auto supports = reinterpret_cast<decltype(&gm_supports_encoder)>(
      GetProcAddress(dll, "gm_supports_encoder"));
  auto logs = reinterpret_cast<decltype(&gm_get_logs)>(
      GetProcAddress(dll, "gm_get_logs"));
  if (execute == nullptr || cancel_fn == nullptr || probe == nullptr ||
      supports == nullptr || logs == nullptr) {
    const int result = Fail(view, capacity,
                            "gm_shim.dll missing required export");
    UnmapViewOfFile(raw_view);
    return result;
  }

  if ((operation == 1 && strings.size() < 2) ||
      ((operation == 2 || operation == 3) && strings.size() != 2) ||
      operation < 1 || operation > 3) {
    const int result = Fail(view, capacity,
                            "invalid operation or string count");
    UnmapViewOfFile(raw_view);
    return result;
  }

  if (WaitForSingleObject(cancel, 0) == WAIT_OBJECT_0) {
    Publish(view, capacity, 255, nullptr, 0);
    UnmapViewOfFile(raw_view);
    return 0;
  }

  if (operation == 1) {
    std::vector<std::vector<char>> storage;
    std::vector<char*> argv;
    storage.reserve(strings.size() - 1);
    argv.reserve(strings.size());
    for (size_t i = 1; i < strings.size(); ++i) {
      storage.emplace_back(strings[i].begin(), strings[i].end());
      storage.back().push_back('\0');
    }
    for (auto& arg : storage) argv.push_back(arg.data());
    argv.push_back(nullptr);

    const size_t log_capacity = std::min(capacity - kHeaderSize,
                                         kResponseLimit) - 4;
    std::vector<char> log_buffer(log_capacity + 1);
    HANDLE done = CreateEventW(nullptr, TRUE, FALSE, nullptr);
    if (done == nullptr) {
      const auto message = WinError("CreateEventW", GetLastError());
      const int result = Fail(view, capacity, message);
      UnmapViewOfFile(raw_view);
      return result;
    }

    std::thread watcher([done, cancel, cancel_fn, session]() {
      while (WaitForSingleObject(done, 50) == WAIT_TIMEOUT) {
        if (WaitForSingleObject(cancel, 0) == WAIT_OBJECT_0) {
          cancel_fn(session);
        }
      }
    });

    MarkReady(view);
    const int rc = execute(session, static_cast<int>(argv.size() - 1),
                           argv.data());
    if (rc == GM_ERR_CRASH) {
      Publish(view, capacity, rc, nullptr, 0);
      TerminateProcess(GetCurrentProcess(), 0);
      return 0;
    }

    SetEvent(done);
    watcher.join();
    CloseHandle(done);
    const int log_size = logs(session, log_buffer.data(),
                              static_cast<int32_t>(log_buffer.size()));
    const size_t safe_log_size = log_size > 0
                                     ? std::min(static_cast<size_t>(log_size),
                                                log_capacity)
                                     : 0;
    Publish(view, capacity, rc,
            reinterpret_cast<const uint8_t*>(log_buffer.data()),
            safe_log_size);
  } else if (operation == 2) {
    GmMediaInfoV2 info{};
    MarkReady(view);
    const int rc = probe_v2 != nullptr
        ? probe_v2(strings[1].c_str(), &info)
        : probe(strings[1].c_str(), &info.media_info);
    uint8_t payload[32]{};
    size_t payload_size = 0;
    if (rc == 0) {
      WriteU64(payload, static_cast<uint64_t>(info.media_info.duration_ms));
      WriteI32(payload + 8, info.media_info.width);
      WriteI32(payload + 12, info.media_info.height);
      uint64_t fps_bits = 0;
      std::memcpy(&fps_bits, &info.media_info.fps, sizeof(fps_bits));
      WriteU64(payload + 16, fps_bits);
      WriteI32(payload + 24, info.media_info.has_audio);
      WriteI32(payload + 28, info.rotation_quarter_turns);
      payload_size = sizeof(payload);
    }
    Publish(view, capacity, rc, payload, payload_size);
  } else {
    MarkReady(view);
    const int32_t supported = supports(strings[1].c_str()) ? 1 : 0;
    uint8_t payload[4];
    WriteI32(payload, supported);
    Publish(view, capacity, 0, payload, sizeof(payload));
  }

  UnmapViewOfFile(raw_view);
  return 0;
}
