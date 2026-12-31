#include "ffmpeg_worker_main.h"

#include <windows.h>

#include <algorithm>
#include <cstdint>
#include <cmath>
#include <cstring>
#include <fcntl.h>
#include <io.h>
#include <limits>
#include <memory>
#include <string>
#include <thread>
#include <vector>

#include "../ffmpeg_shim/gm_shim.h"
#include "../ffmpeg_shim/gm_video_normalizer.h"

namespace {
constexpr char kSwitch[] = "--gifolomora-ffmpeg-worker";
constexpr int32_t kProtocolError = -1001;
using ffmpeg_worker::kHeaderSize;
using ffmpeg_worker::kResponseLimit;
using ffmpeg_worker::kStreamFrames;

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
  if (MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, input.data(),
                          input_size, output->data(), required) != required) {
    return false;
  }
  std::replace(output->begin(), output->end(), L'/', L'\\');
  return true;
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

struct PullWorker {
  uint8_t* control_view;
  size_t control_size;
  uint8_t* data;
  uint32_t data_capacity;
  HANDLE file, cancel, request, response;

  ffmpeg_worker::PullControl& Control() const {
    return *reinterpret_cast<ffmpeg_worker::PullControl*>(
        control_view + ffmpeg_worker::kPullControlOffset);
  }

  bool Reply(int32_t code, const void* payload = nullptr,
             size_t length = 0, uint32_t data_length = 0) const {
    Control().data_length = data_length;
    Publish(control_view, control_size, code,
            static_cast<const uint8_t*>(payload), length);
    return SetEvent(response) != FALSE;
  }

  bool Error(const std::string& message, int32_t code = kProtocolError) const {
    return Reply(code, message.data(), message.size());
  }

  bool WaitForRequest() const {
    HANDLE events[] = {cancel, request};
    return WaitForMultipleObjects(2, events, FALSE, INFINITE) ==
           WAIT_OBJECT_0 + 1;
  }
};

constexpr size_t kTimingRecordSize = 32;

void WriteTimingRecord(uint8_t* record, int64_t pts, int64_t duration,
                       int32_t stream, uint32_t generation, uint32_t bytes) {
  WriteU64(record, static_cast<uint64_t>(pts));
  WriteU64(record + 8, static_cast<uint64_t>(duration));
  WriteU32(record + 16, 2);
  WriteI32(record + 20, stream);
  WriteU32(record + 24, generation);
  WriteU32(record + 28, bytes);
}

void NormalizeVideo(const PullWorker& worker, HMODULE dll,
                    const uint8_t* options, size_t length) {
  static_assert(sizeof(GmVideoNormalizeOptions) == 48);
  static_assert(sizeof(GmVideoNormalizeInfo) == 136);
  auto open = reinterpret_cast<decltype(&gm_video_normalizer_open)>(
      GetProcAddress(dll, "gm_video_normalizer_open"));
  auto next = reinterpret_cast<decltype(&gm_video_normalizer_next)>(
      GetProcAddress(dll, "gm_video_normalizer_next"));
  auto frame_format = reinterpret_cast<decltype(&gm_video_normalizer_frame_format)>(
      GetProcAddress(dll, "gm_video_normalizer_frame_format"));
  auto measure = reinterpret_cast<decltype(&gm_video_normalizer_measure)>(
      GetProcAddress(dll, "gm_video_normalizer_measure"));
  auto seek = reinterpret_cast<decltype(&gm_video_normalizer_seek)>(
      GetProcAddress(dll, "gm_video_normalizer_seek"));
  auto close = reinterpret_cast<decltype(&gm_video_normalizer_close)>(
      GetProcAddress(dll, "gm_video_normalizer_close"));
  if (!open || !next || !frame_format || !seek || !close) {
    worker.Error("Video normalizer DLL is missing required exports");
    return;
  }
  if (length != sizeof(GmVideoNormalizeOptions)) {
    worker.Error("Invalid video normalization options");
    return;
  }
  GmVideoNormalizeOptions settings{};
  std::memcpy(&settings, options, sizeof(settings));
  GmVideoNormalizeInfo info{};
  GmVideoNormalizer* handle = nullptr;
  constexpr int kErrorSize = 8192;
  char error[kErrorSize]{};
  int rc = open(worker.file, worker.cancel, &settings, &handle, &info,
                error, kErrorSize);
  error[kErrorSize - 1] = 0;
  std::unique_ptr<GmVideoNormalizer, decltype(close)> session(handle, close);
  if (rc != 0 || !session) {
    worker.Error(error[0] ? error : "Video normalizer failed to open",
                 rc != 0 ? rc : kProtocolError);
    return;
  }
  const uint64_t rgb_size =
      static_cast<uint64_t>(info.output_width) * info.output_height * 3;
  if (info.output_width < 0 || info.output_height < 0 ||
      rgb_size > worker.data_capacity) {
    worker.Error("Video normalizer dimensions exceed the shared buffer");
    return;
  }
  if (!worker.Reply(0, &info, sizeof(info))) return;
  while (worker.WaitForRequest()) {
    const auto& control = worker.Control();
    error[0] = 0;
    if (control.command == 3) {
      rc = seek(session.get(), control.first, error, kErrorSize);
      error[kErrorSize - 1] = 0;
      if (!worker.Reply(rc, error, std::strlen(error))) return;
      continue;
    }
    if (control.command == 5 && measure) {
      GmVideoDecodeMetrics metrics{};
      rc = measure(session.get(), &metrics);
      if (!worker.Reply(rc, &metrics, sizeof(metrics))) return;
      continue;
    }
    const bool pixels = control.command == 1;
    const bool batch = control.command == 4;
    constexpr int kMaxBatch = 128;
    if ((!pixels && control.command != 2 && !batch) ||
        (pixels && rgb_size == 0) ||
        (batch && (control.first <= 0 || control.first > kMaxBatch))) {
      worker.Error("Invalid normalization read request");
      return;
    }
    const int count = batch ? static_cast<int>(control.first) : 1;
    uint8_t records[kMaxBatch * kTimingRecordSize];
    size_t record_bytes = 0;
    for (int index = 0; index < count; ++index) {
      int64_t pts = 0, duration = 0;
      rc = next(session.get(), pixels ? worker.data : nullptr,
                pixels ? static_cast<int>(rgb_size) : 0, &pts, &duration,
                error, kErrorSize);
      error[kErrorSize - 1] = 0;
      if (rc < 0) {
        worker.Error(error[0] ? error : "Video normalization failed", rc);
        return;
      }
      if (rc == 0) break;
      WriteTimingRecord(records + record_bytes, pts, duration, info.video_index,
                        frame_format(session.get()),
                        pixels ? static_cast<uint32_t>(rgb_size) : 0);
      record_bytes += kTimingRecordSize;
    }
    if (!worker.Reply(record_bytes == 0 ? 0 : 1, records, record_bytes,
        pixels && record_bytes != 0 ? static_cast<uint32_t>(rgb_size) : 0)) {
      return;
    }
  }
}

void EnhanceVideo(const PullWorker& worker, HMODULE dll,
                  const uint8_t* options, size_t length) {
  using Create = void* (*)(const void*, size_t, int, int*);
  using CreateV1 = void* (*)(const void*, size_t, int, int, int*);
  using GpuMemory = int (*)(void*, uint64_t*, uint64_t*);
  using Window = int (*)(void*);
  using Run = int (*)(void*, const float*, size_t, float*, size_t, int, int);
  using Close = void (*)(void*);
  auto create = reinterpret_cast<Create>(
      GetProcAddress(dll, "upscale_video_session_create_from_bytes"));
  auto create_v1 = reinterpret_cast<CreateV1>(
      GetProcAddress(dll, "upscale_video_session_create_from_bytes_v1"));
  auto gpu_memory = reinterpret_cast<GpuMemory>(
      GetProcAddress(dll, "upscale_video_session_gpu_memory"));
  auto get_window = reinterpret_cast<Window>(
      GetProcAddress(dll, "upscale_video_session_window_size"));
  auto run = reinterpret_cast<Run>(
      GetProcAddress(dll, "upscale_video_session_run"));
  auto close = reinterpret_cast<Close>(
      GetProcAddress(dll, "upscale_video_session_close"));
  if (!create || !get_window || !run || !close) {
    worker.Error("Video model DLL is missing required exports");
    return;
  }
  const bool versioned = length == 20 && ReadU32(options) == 1;
  if ((!versioned && (length != 4 || ReadU32(options) > 1)) ||
      (versioned && (!create_v1 || !gpu_memory || ReadU32(options + 4) > 1 ||
                     ReadU32(options + 8) > 1024 ||
                     (ReadU32(options + 4) && ReadU32(options + 8))))) {
    worker.Error("Invalid enhancement options");
    return;
  }
  LARGE_INTEGER model_size{};
  if (!GetFileSizeEx(worker.file, &model_size) || model_size.QuadPart <= 0 ||
      model_size.QuadPart > 64 * 1024 * 1024) {
    worker.Error("Invalid video model snapshot size");
    return;
  }
  HANDLE mapping = CreateFileMappingW(worker.file, nullptr, PAGE_READONLY,
                                      0, 0, nullptr);
  if (!mapping) {
    const DWORD error = GetLastError();
    const bool memory = error == ERROR_NOT_ENOUGH_MEMORY || error == ERROR_OUTOFMEMORY ||
                        error == ERROR_COMMITMENT_LIMIT || error == ERROR_PAGEFILE_QUOTA;
    worker.Error(WinError("Map video model snapshot", error), memory ? 4 : kProtocolError);
    return;
  }
  std::unique_ptr<const void, decltype(&UnmapViewOfFile)> model(
      MapViewOfFile(mapping, FILE_MAP_READ, 0, 0, 0), UnmapViewOfFile);
  const DWORD map_error = GetLastError();
  CloseHandle(mapping);
  if (!model) {
    const bool memory = map_error == ERROR_NOT_ENOUGH_MEMORY || map_error == ERROR_OUTOFMEMORY ||
                        map_error == ERROR_COMMITMENT_LIMIT || map_error == ERROR_PAGEFILE_QUOTA;
    worker.Error(WinError("Read video model snapshot", map_error), memory ? 4 : kProtocolError);
    return;
  }
  int unavailable = 0;
  std::unique_ptr<void, Close> session(
      versioned ? create_v1(model.get(), static_cast<size_t>(model_size.QuadPart),
                            static_cast<int>(ReadU32(options + 4)),
                            static_cast<int>(ReadU32(options + 8)), &unavailable)
                : create(model.get(), static_cast<size_t>(model_size.QuadPart),
                         static_cast<int>(ReadU32(options)), &unavailable), close);
  if (!session) {
    worker.Error("Video model session creation failed",
                 unavailable == 4 ? 4 : (unavailable ? 3 : kProtocolError));
    return;
  }
  const int window = get_window(session.get());
  if (window != 9 && window != 15) {
    worker.Error("Video model reported an invalid window size");
    return;
  }
  auto memory_metadata = [&](uint8_t* data) {
    uint64_t usage = 0, budget = 0;
    if (gpu_memory) gpu_memory(session.get(), &usage, &budget);
    WriteU64(data, usage);
    WriteU64(data + 8, budget);
  };
  uint8_t metadata[20]{};
  WriteI32(metadata, window);
  if (versioned) memory_metadata(metadata + 4);
  if (!worker.Reply(0, metadata, versioned ? sizeof(metadata) : 4)) return;
  auto release_scratch = [](float* buffer) { VirtualFree(buffer, 0, MEM_RELEASE); };
  std::unique_ptr<float, decltype(release_scratch)> scratch(nullptr, release_scratch);
  size_t scratch_bytes = 0;
  while (worker.WaitForRequest()) {
    const auto& control = worker.Control();
    if ((control.command != 1 && control.command != 2) || control.first <= 0 || control.first > 1280 ||
        control.second <= 0 || control.second > 1280) {
      worker.Error("Invalid enhancement dimensions");
      return;
    }
    const int width = static_cast<int>(control.first);
    const int height = static_cast<int>(control.second);
    const size_t input_count = static_cast<size_t>(width) * height * 3 * window;
    const size_t output_count = input_count * 16;
    if (control.command == 2) {
      if (worker.data_capacity < 20) {
        worker.Error("Invalid packed enhancement header");
        return;
      }
      const uint32_t x = ReadU32(worker.data), y = ReadU32(worker.data + 4);
      const uint32_t cw = ReadU32(worker.data + 8), ch = ReadU32(worker.data + 12);
      const uint32_t real = ReadU32(worker.data + 16);
      if (!cw || !ch || x >= static_cast<uint32_t>(width) ||
          y >= static_cast<uint32_t>(height) || cw > width - x || ch > height - y ||
          !real || real > static_cast<uint32_t>(window)) {
        worker.Error("Invalid packed enhancement core");
        return;
      }
      const size_t plane = static_cast<size_t>(width) * height;
      // Small cropped replies still allocate the complete model output.
      if (plane > 57600) {
        worker.Error("Packed enhancement raster exceeds the model limit");
        return;
      }
      const size_t source_bytes = plane * 3 * real;
      const size_t result_bytes = static_cast<size_t>(cw) * ch * 16 * 3 * real;
      if (source_bytes > worker.data_capacity - 20 || result_bytes > worker.data_capacity ||
          control.data_length != source_bytes + 20) {
        worker.Error("Packed enhancement window exceeds the shared buffer");
        return;
      }
      const size_t tensor_bytes = (input_count + output_count) * sizeof(float);
      if (tensor_bytes > scratch_bytes) {
        scratch.reset();
        auto* buffer = static_cast<float*>(VirtualAlloc(
            nullptr, tensor_bytes, MEM_RESERVE | MEM_COMMIT, PAGE_READWRITE));
        if (!buffer) {
          const DWORD error = GetLastError();
          if (error == ERROR_NOT_ENOUGH_MEMORY || error == ERROR_OUTOFMEMORY ||
              error == ERROR_COMMITMENT_LIMIT || error == ERROR_NOT_ENOUGH_QUOTA) {
            worker.Reply(4);
          } else {
            worker.Error(WinError("Allocate packed enhancement tensors", error));
          }
          return;
        }
        scratch.reset(buffer);
        scratch_bytes = tensor_bytes;
      }
      float* packed_input = scratch.get();
      float* packed_output = packed_input + input_count;
      const uint8_t* source = worker.data + 20;
      for (size_t t = 0; t < real; ++t) {
        for (size_t i = 0; i < plane; ++i)
          for (size_t c = 0; c < 3; ++c)
            packed_input[(t * 3 + c) * plane + i] =
                static_cast<float>(static_cast<double>(source[(t * plane + i) * 3 + c]) / 255.0);
      }
      const size_t frame_values = plane * 3;
      for (size_t t = real; t < static_cast<size_t>(window); ++t)
        std::copy_n(packed_input + (real - 1) * frame_values, frame_values,
                    packed_input + t * frame_values);
      const int status = run(session.get(), packed_input, input_count,
                             packed_output, output_count, width, height);
      if (status != 0) {
        if (!worker.Reply(status, nullptr, 0, 0)) return;
        continue;
      }
      const size_t out_width = static_cast<size_t>(width) * 4;
      const size_t out_plane = plane * 16;
      size_t target = 0;
      for (size_t t = 0; t < real; ++t)
        for (size_t row = 0; row < static_cast<size_t>(ch) * 4; ++row)
          for (size_t col = 0; col < static_cast<size_t>(cw) * 4; ++col)
            for (size_t c = 0; c < 3; ++c) {
              const double value = packed_output[(t * 3 + c) * out_plane +
                  (static_cast<size_t>(y) * 4 + row) * out_width + x * 4 + col];
              if (!std::isfinite(value)) {
                worker.Error("Nonfinite enhancement core output");
                return;
              }
              worker.data[target++] = static_cast<uint8_t>(
                  std::round(std::clamp(value, 0.0, 1.0) * 255.0));
            }
      uint8_t memory[16]{};
      if (versioned) memory_metadata(memory);
      if (!worker.Reply(0, versioned ? memory : nullptr, versioned ? sizeof(memory) : 0,
                        static_cast<uint32_t>(result_bytes))) return;
      continue;
    }
    const size_t bytes = (input_count + output_count) * sizeof(float);
    if (bytes > worker.data_capacity) {
      worker.Error("Enhancement window exceeds the shared buffer");
      return;
    }
    auto* pixels = reinterpret_cast<float*>(worker.data);
    const int status = run(session.get(), pixels, input_count,
                           pixels + input_count, output_count, width, height);
    if (!worker.Reply(status, nullptr, 0,
                      status == 0 ? static_cast<uint32_t>(bytes) : 0)) return;
  }
}

int RunPullWorker(uint8_t* view, size_t capacity, HANDLE cancel,
                  const std::vector<std::string>& arguments) {
  if (capacity < ffmpeg_worker::kPullControlOffset +
                     sizeof(ffmpeg_worker::PullControl)) return 2;
  const auto& control = *reinterpret_cast<const ffmpeg_worker::PullControl*>(
      view + ffmpeg_worker::kPullControlOffset);
  PullWorker worker{view, capacity, nullptr, control.data_capacity,
                    nullptr, cancel, nullptr, nullptr};
  HANDLE mapping = nullptr;
  if (!ParseHandle(arguments[3], &worker.file) ||
      !ParseHandle(arguments[4], &worker.request) ||
      !ParseHandle(arguments[5], &worker.response) ||
      !ParseHandle(arguments[6], &mapping)) return 2;
  const uint32_t request_size = ReadU32(view);
  if (request_size < 16 || request_size > kResponseLimit ||
      worker.data_capacity == 0 ||
      worker.data_capacity > ffmpeg_worker::kPullDataLimit ||
      GetFileType(worker.file) != FILE_TYPE_DISK) {
    worker.Error("Invalid pull worker request envelope");
    return 0;
  }
  const uint8_t* request = view + kHeaderSize;
  const uint32_t operation = ReadU32(request);
  const uint32_t version = ReadU32(request + 4);
  const uint32_t path_length = ReadU32(request + 8);
  const uint32_t options_length = ReadU32(request + 12);
  if (version != ffmpeg_worker::kPullVersion ||
      (operation != ffmpeg_worker::kNormalizeVideo &&
       operation != ffmpeg_worker::kEnhanceVideo) ||
      path_length > request_size - 16 ||
      options_length != request_size - 16 - path_length ||
      std::memchr(request + 16, 0, path_length) != nullptr) {
    worker.Error("Invalid pull worker request");
    return 0;
  }
  std::wstring dll_path;
  if (!Utf8ToWide(std::string(reinterpret_cast<const char*>(request + 16),
                              path_length), &dll_path) ||
      !IsAbsoluteWindowsPath(dll_path)) {
    worker.Error("Pull worker DLL path must be valid UTF-8 and absolute");
    return 0;
  }
  auto dll = LoadLibraryExW(dll_path.c_str(), nullptr,
      LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR | LOAD_LIBRARY_SEARCH_SYSTEM32);
  if (dll == nullptr) {
    worker.Error(WinError("Load pull worker DLL", GetLastError()));
    return 0;
  }
  worker.data = static_cast<uint8_t*>(MapViewOfFile(
      mapping, FILE_MAP_ALL_ACCESS, 0, 0, worker.data_capacity));
  if (worker.data == nullptr) {
    worker.Error(WinError("Map pull worker buffer", GetLastError()));
    return 0;
  }
  MarkReady(view);
  const uint8_t* options = request + 16 + path_length;
  if (operation == ffmpeg_worker::kNormalizeVideo) {
    NormalizeVideo(worker, dll, options, options_length);
  } else {
    EnhanceVideo(worker, dll, options, options_length);
  }
  UnmapViewOfFile(worker.data);
  return 0;
}

}  // namespace

std::optional<int> RunFfmpegWorker(
    const std::vector<std::string>& arguments) {
  if (arguments.empty() || arguments[0] != kSwitch) return std::nullopt;

  SetErrorMode(SEM_FAILCRITICALERRORS | SEM_NOGPFAULTERRORBOX |
               SEM_NOOPENFILEERRORBOX);
  if (arguments.size() != 3 && arguments.size() != 7) return 2;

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
  if (arguments.size() == 7) {
    const int result = RunPullWorker(view, capacity, cancel, arguments);
    UnmapViewOfFile(raw_view);
    return result;
  }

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

  const bool streaming = operation == kStreamFrames;
  if (((operation == 1 || streaming) && strings.size() < 2) ||
      ((operation == 2 || operation == 3) && strings.size() != 2) ||
      operation < 1 || operation > kStreamFrames) {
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

  if (streaming && (GetFileType(GetStdHandle(STD_INPUT_HANDLE)) != FILE_TYPE_PIPE ||
                    _setmode(0, _O_BINARY) == -1)) {
    const int result = Fail(view, capacity, "raw frame input pipe is unavailable");
    UnmapViewOfFile(raw_view);
    return result;
  }

  if (operation == 1 || streaming) {
    std::vector<std::vector<char>> storage;
    std::vector<char*> argv;
    storage.reserve(strings.size() - 1);
    argv.reserve(strings.size() + 1);
    for (size_t i = 1; i < strings.size(); ++i) {
      storage.emplace_back(strings[i].begin(), strings[i].end());
      storage.back().push_back('\0');
    }
    for (auto& arg : storage) argv.push_back(arg.data());
    char no_stdin[] = "-nostdin";
    if (streaming) argv.insert(argv.begin() + 1, no_stdin);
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
