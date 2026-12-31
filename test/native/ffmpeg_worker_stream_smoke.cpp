// Build with MSVC, linking windows/runner/ffmpeg_worker_{host,main}.cpp and onecore.lib.
// Run with the absolute gm_shim.dll path and an empty writable directory.
#include <windows.h>
#include <psapi.h>
#include <tlhelp32.h>

#include <chrono>
#include <cmath>
#include <cstdlib>
#include <cstdint>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <iterator>
#include <memory>
#include <stdexcept>
#include <string>
#include <thread>
#include <vector>

#include "../../windows/runner/ffmpeg_worker_main.h"
#include "../../windows/ffmpeg_shim/gm_video_normalizer.h"

extern "C" void* gm_worker_start(const uint8_t*, uint32_t, uint32_t*);
extern "C" int32_t gm_worker_poll(void*, uint32_t*, const uint8_t**,
                                  uint32_t*, uint32_t*);
extern "C" uint32_t gm_worker_terminate(void*);
extern "C" void gm_worker_close(void*);
extern "C" uint32_t gm_worker_write_frame(void*, const uint8_t*, uint32_t);
extern "C" int32_t gm_worker_poll_frame(void*, uint32_t*);
extern "C" uint32_t gm_worker_finish_input(void*);
extern "C" void* gm_worker_start_pull(const uint8_t*, uint32_t,
    const wchar_t*, uint32_t, uint8_t**, uint32_t*);
extern "C" uint32_t gm_worker_submit_pull(void*, uint32_t, int64_t, int64_t);
extern "C" int32_t gm_worker_poll_pull(void*, const uint8_t**, uint32_t*,
    uint32_t*, uint32_t*);
extern "C" uint32_t gm_worker_cancel(void*);

namespace {
using namespace std::chrono_literals;

void Check(bool success, const char* message) {
  if (!success) throw std::runtime_error(message);
}

void Append32(std::vector<uint8_t>& request, uint32_t value) {
  for (int byte = 0; byte < 4; ++byte) {
    request.push_back(static_cast<uint8_t>(value >> (byte * 8)));
  }
}

std::string Utf8(const std::filesystem::path& path) {
  return path.u8string();
}

class Worker {
 public:
  Worker(uint32_t operation, const std::vector<std::string>& args) {
    std::vector<uint8_t> request;
    Append32(request, operation);
    Append32(request, 1);
    Append32(request, 0);
    Append32(request, static_cast<uint32_t>(args.size()));
    for (const auto& arg : args) {
      Append32(request, static_cast<uint32_t>(arg.size()));
      request.insert(request.end(), arg.begin(), arg.end());
    }
    uint32_t error = 0;
    handle_ = gm_worker_start(request.data(),
                              static_cast<uint32_t>(request.size()), &error);
    if (handle_ == nullptr) {
      throw std::runtime_error("Worker launch failed: " + std::to_string(error));
    }
  }

  ~Worker() { gm_worker_close(handle_); }

  void Write(const std::vector<uint8_t>& frame) {
    Check(gm_worker_write_frame(handle_, frame.data(),
                                static_cast<uint32_t>(frame.size())) == 0,
          "Raw frame submission failed");
  }

  int FrameResult() const {
    uint32_t error = 0;
    return gm_worker_poll_frame(handle_, &error);
  }

  int WaitFrame(bool fast_poll = false) const {
    const auto deadline = std::chrono::steady_clock::now() + 5s;
    while (std::chrono::steady_clock::now() < deadline) {
      const int status = FrameResult();
      if (status != 0) return status;
      if (fast_poll) {
        std::this_thread::yield();
      } else {
        std::this_thread::sleep_for(2ms);
      }
    }
    throw std::runtime_error("Frame write did not drain");
  }

  void Finish() {
    Check(gm_worker_finish_input(handle_) == 0, "Failed to close frame input");
  }

  void Terminate() {
    Check(gm_worker_terminate(handle_) == 0, "Failed to terminate worker");
  }

  int Wait(std::string* logs = nullptr) const {
    const auto deadline = std::chrono::steady_clock::now() + 5s;
    while (std::chrono::steady_clock::now() < deadline) {
      uint32_t error = 0, length = 0, ready = 0;
      const uint8_t* response = nullptr;
      const int status = gm_worker_poll(handle_, &error, &response, &length, &ready);
      Check(status >= 0, "Worker response poll failed");
      if (status == 1) {
        if (error != 0) return static_cast<int>(error);
        Check(response != nullptr && length >= 4, "Missing worker response");
        int32_t result = 0;
        std::memcpy(&result, response, sizeof(result));
        if (logs != nullptr) {
          logs->assign(reinterpret_cast<const char*>(response + 4), length - 4);
        }
        return result;
      }
      std::this_thread::sleep_for(2ms);
    }
    throw std::runtime_error("Worker did not exit");
  }

 private:
  void* handle_;
};

class PullWorker {
 public:
  PullWorker(uint32_t operation, const std::string& dll,
             const std::filesystem::path& input, const void* options,
             uint32_t length, uint32_t capacity, bool short_header = false) {
    std::vector<uint8_t> request;
    Append32(request, operation);
    Append32(request, ffmpeg_worker::kPullVersion);
    Append32(request, static_cast<uint32_t>(dll.size()));
    Append32(request, length);
    request.insert(request.end(), dll.begin(), dll.end());
    auto* bytes = static_cast<const uint8_t*>(options);
    request.insert(request.end(), bytes, bytes + length);
    uint32_t error = 0;
    const uint32_t request_size =
        short_header ? 4 : static_cast<uint32_t>(request.size());
    handle_ = gm_worker_start_pull(request.data(), request_size, input.c_str(), capacity,
        &data, &error);
    if (!handle_) throw std::runtime_error("Pull launch failed: " + std::to_string(error));
  }

  ~PullWorker() { gm_worker_close(handle_); }

  uint32_t Credit(uint32_t command, int64_t first = 0, int64_t second = 0) {
    return gm_worker_submit_pull(handle_, command, first, second);
  }

  int Read(uint32_t* data_length, std::vector<uint8_t>* payload = nullptr) {
    const auto deadline = std::chrono::steady_clock::now() + 30s;
    while (std::chrono::steady_clock::now() < deadline) {
      uint32_t error = 0, length = 0;
      const uint8_t* response = nullptr;
      const int status = gm_worker_poll_pull(handle_, &response, &length,
                                             data_length, &error);
      if (status == 1) {
        int32_t rc = 0;
        std::memcpy(&rc, response, sizeof(rc));
        if (payload) payload->assign(response + 4, response + length);
        return rc;
      }
      if (status < 0) throw std::runtime_error("Pull poll failed: " + std::to_string(error));
      std::this_thread::sleep_for(1ms);
    }
    throw std::runtime_error("Pull credit did not complete");
  }

  int Poll() const {
    uint32_t error = 0, length = 0, data_length = 0;
    const uint8_t* response = nullptr;
    return gm_worker_poll_pull(handle_, &response, &length, &data_length, &error);
  }

  void Exit(bool terminate) {
    const uint32_t rc = terminate
        ? gm_worker_terminate(handle_) : gm_worker_cancel(handle_);
    Check(rc == 0, "Could not signal pull worker");
    const auto deadline = std::chrono::steady_clock::now() + 5s;
    while (std::chrono::steady_clock::now() < deadline) {
      uint32_t code = 0, length = 0, ready = 0;
      const uint8_t* response = nullptr;
      const int status = gm_worker_poll(handle_, &code, &response, &length, &ready);
      if (status == 1) {
        Check(code == (terminate ? 255u : 0u), "Unexpected pull worker exit code");
        return;
      }
      Check(status == 0, "Could not confirm pull worker exit");
      std::this_thread::sleep_for(1ms);
    }
    throw std::runtime_error("Pull worker did not exit");
  }

  uint8_t* data = nullptr;

 private:
  void* handle_ = nullptr;
};

void ProbeInheritedHandle() {
  wchar_t handle[32]{}, name[96]{};
  if (!GetEnvironmentVariableW(L"GM_PULL_SMOKE_HANDLE", handle, 32) ||
      !GetEnvironmentVariableW(L"GM_PULL_SMOKE_EVENT", name, 96)) return;
  HANDLE inherited = reinterpret_cast<HANDLE>(std::wcstoull(handle, nullptr, 10));
  // Opening the named event can reuse an excluded handle's numeric value.
  // Strict handle checking can raise when probing the excluded handle.
  constexpr DWORD kInvalidHandle = 0xc0000008;
  HANDLE named = nullptr;
  __try {
    DWORD flags = 0;
    if (GetHandleInformation(inherited, &flags)) {
      named = OpenEventW(EVENT_MODIFY_STATE, FALSE, name);
      if (named && CompareObjectHandles(inherited, named)) SetEvent(named);
    }
  } __except (GetExceptionCode() == kInvalidHandle ? EXCEPTION_EXECUTE_HANDLER
                                                  : EXCEPTION_CONTINUE_SEARCH) {
  }
  if (named) CloseHandle(named);
}

void ModelFailurePaths(const std::string& dll,
                       const std::filesystem::path& path) {
  const uint32_t cpu = 0;
  {
    PullWorker invalid(ffmpeg_worker::kEnhanceVideo, dll, path, &cpu,
                       sizeof(cpu), 1, true);
    uint32_t bytes = 0;
    Check(invalid.Read(&bytes) < 0 && bytes == 0, "Short pull header accepted");
    invalid.Exit(false);
  }
  constexpr int kSide = 192;
  constexpr uint32_t kBytes = kSide * kSide * 3 * 9 * 17 * sizeof(float);
  SECURITY_ATTRIBUTES security{sizeof(security), nullptr, TRUE};
  const std::wstring name = L"Local\\GifolomoraPullSmoke" +
      std::to_wstring(GetCurrentProcessId());
  std::unique_ptr<void, decltype(&CloseHandle)> sentinel(
      CreateEventW(&security, TRUE, FALSE, name.c_str()), CloseHandle);
  Check(sentinel != nullptr, "Could not allocate smoke handle");
  const std::wstring handle =
      std::to_wstring(reinterpret_cast<uintptr_t>(sentinel.get()));
  Check(SetEnvironmentVariableW(L"GM_PULL_SMOKE_HANDLE", handle.c_str()) &&
        SetEnvironmentVariableW(L"GM_PULL_SMOKE_EVENT", name.c_str()),
        "Could not expose smoke marker to child");
  PullWorker blocked(ffmpeg_worker::kEnhanceVideo, dll, path, &cpu,
                     sizeof(cpu), kBytes);
  Check(SetEnvironmentVariableW(L"GM_PULL_SMOKE_HANDLE", nullptr) &&
        SetEnvironmentVariableW(L"GM_PULL_SMOKE_EVENT", nullptr),
        "Could not clear smoke marker");
  uint32_t bytes = 0;
  Check(blocked.Read(&bytes) == 0, "Cancellation model failed to open");
  Check(WaitForSingleObject(sentinel.get(), 0) == WAIT_TIMEOUT,
        "Worker inherited unrelated parent handle");
  Check(blocked.Credit(1, kSide, kSide) == 0, "Could not submit cancellation tile");
  Check(blocked.Poll() == 0, "Cancellation tile did not stay in flight");
  blocked.Exit(true);
  Check(blocked.Poll() == -2, "Pending pull did not observe child exit");
}

std::vector<float> Model(const std::string& dll, const std::filesystem::path& path,
                         uint32_t device) {
  constexpr int kWindow = 9;
  constexpr int kWidth = 8, kHeight = 8;
  constexpr int kInputs = kWidth * kHeight * 3 * kWindow;
  constexpr int kOutputs = kInputs * 16;
  constexpr uint32_t kBytes = (kInputs + kOutputs) * sizeof(float);
  PullWorker worker(ffmpeg_worker::kEnhanceVideo, dll, path, &device,
                    sizeof(device), kBytes);
  Check(worker.Credit(1) == ERROR_BUSY, "Accepted credit during startup");
  uint32_t bytes = 0;
  std::vector<uint8_t> metadata;
  const int startup = worker.Read(&bytes, &metadata);
  if (startup == 3 && device == 1) {
    worker.Exit(false);
    std::cout << "Pull model GPU unavailable\n";
    return {};
  }
  if (startup != 0) throw std::runtime_error(
      "Pull model startup failed: " + std::string(metadata.begin(), metadata.end()));
  Check(bytes == 0 && metadata.size() == 4 && metadata[0] == kWindow,
        "Incorrect model metadata");
  auto* pixels = reinterpret_cast<float*>(worker.data);
  for (int i = 0; i < kInputs; ++i) pixels[i] = static_cast<float>(i % 17) / 17;
  Check(worker.Credit(1, kWidth, kHeight) == 0, "Could not submit model window");
  Check(worker.Credit(1, kWidth, kHeight) == ERROR_BUSY, "Accepted second model credit");
  Check(worker.Read(&bytes) == 0 && bytes == kBytes, "Incorrect model output size");
  for (int i = kInputs; i < kInputs + kOutputs; ++i) {
    Check(std::isfinite(pixels[i]), "Nonfinite model output");
  }
  std::vector<float> output(pixels + kInputs, pixels + kInputs + kOutputs);
  Check(worker.Credit(1, 1280, 720) == 0, "Could not submit oversized model window");
  Check(worker.Read(&bytes) < 0 && bytes == 0, "Oversized model window accepted");
  worker.Exit(false);
  std::cout << "Pull model smoke passed on device " << device << '\n';
  return output;
}

HANDLE OpenWorkerForMetrics();

void SuspendDecoder() {
  std::unique_ptr<void, decltype(&CloseHandle)> process(
      OpenWorkerForMetrics(), CloseHandle);
  const DWORD child = GetProcessId(process.get());
  const HANDLE snapshot = CreateToolhelp32Snapshot(TH32CS_SNAPTHREAD, 0);
  Check(child != 0 && snapshot != INVALID_HANDLE_VALUE,
        "Could not enumerate decoder threads");
  std::unique_ptr<void, decltype(&CloseHandle)> threads(snapshot, CloseHandle);
  THREADENTRY32 item{};
  item.dwSize = sizeof(item);
  bool suspended = false;
  for (BOOL more = Thread32First(threads.get(), &item); more;
       more = Thread32Next(threads.get(), &item)) {
    if (item.th32OwnerProcessID != child) continue;
    std::unique_ptr<void, decltype(&CloseHandle)> thread(
        OpenThread(THREAD_SUSPEND_RESUME, FALSE, item.th32ThreadID), CloseHandle);
    Check(thread && SuspendThread(thread.get()) != static_cast<DWORD>(-1),
          "Could not suspend decoder thread");
    suspended = true;
  }
  Check(suspended, "Decoder had no threads to suspend");
}

void Normalize(const std::string& dll, const std::filesystem::path& directory) {
  constexpr uint32_t kFrameSize = 32 * 30 * 3;
  GmVideoNormalizeOptions options{};
  options.version = 1;
  options.video_index = -1;
  options.audio_index = -1;
  options.output_width = 32;
  options.output_height = 30;
  const auto input = directory / "worker.mov";
  PullWorker worker(ffmpeg_worker::kNormalizeVideo, dll, input, &options,
                    sizeof(options), kFrameSize);
  uint32_t bytes = 0;
  std::vector<uint8_t> payload;
  const int startup = worker.Read(&bytes, &payload);
  if (startup != 0) throw std::runtime_error(
      "Pull decoder startup failed: " + std::string(payload.begin(), payload.end()));
  Check(bytes == 0 && payload.size() == sizeof(GmVideoNormalizeInfo),
        "Incorrect decoder metadata");
  for (int index = 0; index < 5; ++index) {
    Check(worker.Credit(1) == 0, "Could not submit RGB credit");
    Check(worker.Read(&bytes, &payload) == 1 && bytes == kFrameSize &&
          payload.size() == 32 && payload[16] == 2,
          "Incorrect RGB record");
    for (uint32_t i = 0; i < kFrameSize; ++i) {
      Check(worker.data[i] == static_cast<uint8_t>(i + index * 37),
            "Decoder RGB bytes changed");
    }
  }
  Check(worker.Credit(2) == 0 && worker.Read(&bytes) == 0 && bytes == 0,
        "Decoder EOF missing");
  worker.Exit(false);

  options.output_width = 0;
  options.output_height = 0;
  PullWorker scan(ffmpeg_worker::kNormalizeVideo, dll, input, &options,
                  sizeof(options), 1);
  Check(scan.Read(&bytes) == 0 && bytes == 0, "Timing probe failed");
  Check(scan.Credit(4, 128) == 0 && scan.Read(&bytes, &payload) == 1 &&
        bytes == 0 && payload.size() == 5 * 32, "Unexpected timing batch");
  Check(scan.Credit(4, 128) == 0 && scan.Read(&bytes) == 0 && bytes == 0,
        "Timing batch failed to reach EOF");
  scan.Exit(false);

  options.output_width = 32;
  options.output_height = 30;
  Check(SetEnvironmentVariableW(L"GM_STREAM_SMOKE_HOLD", L"1"),
        "Could not set pull worker hold");
  {
    PullWorker blocked(ffmpeg_worker::kNormalizeVideo, dll, input, &options,
                       sizeof(options), kFrameSize);
    Check(SetEnvironmentVariableW(L"GM_STREAM_SMOKE_HOLD", nullptr),
          "Could not clear pull worker hold");
    blocked.Exit(true);
  }
  {
    PullWorker blocked(ffmpeg_worker::kNormalizeVideo, dll, input, &options,
                       sizeof(options), kFrameSize);
    Check(blocked.Read(&bytes) == 0, "Blocked-read decoder failed to open");
    SuspendDecoder();
    Check(blocked.Credit(1) == 0 && blocked.Poll() == 0,
          "Decoder pull did not stay pending");
    blocked.Exit(true);
    Check(blocked.Poll() == -2, "Pending decoder pull missed worker exit");
  }
  std::cout << "Pull decoder smoke passed\n";
}

HANDLE OpenWorkerForMetrics() {
  const HANDLE snapshot = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
  Check(snapshot != INVALID_HANDLE_VALUE, "Could not enumerate worker process");
  HANDLE child = nullptr;
  PROCESSENTRY32W item{};
  item.dwSize = sizeof(item);
  for (BOOL more = Process32FirstW(snapshot, &item); more;
       more = Process32NextW(snapshot, &item)) {
    if (item.th32ParentProcessID == GetCurrentProcessId()) {
      child = OpenProcess(PROCESS_QUERY_INFORMATION | PROCESS_VM_READ, FALSE,
                          item.th32ProcessID);
      if (child) break;
    }
  }
  CloseHandle(snapshot);
  Check(child != nullptr, "Could not open worker process for measurements");
  return child;
}

void MeasureDecode(const std::string& dll, const std::filesystem::path& source,
                   bool pixels) {
  GmVideoNormalizeOptions options{};
  options.version = 1;
  options.video_index = -1;
  options.audio_index = -2;
  options.output_width = pixels ? 854 : 0;
  options.output_height = pixels ? 480 : 0;
  const auto begin = std::chrono::steady_clock::now();
  PullWorker worker(ffmpeg_worker::kNormalizeVideo, dll, source, &options,
                    sizeof(options), pixels ? 854 * 480 * 3 : 1);
  uint32_t bytes = 0;
  std::vector<uint8_t> payload;
  const int startup = worker.Read(&bytes, &payload);
  if (startup != 0) throw std::runtime_error(
      "Decoder probe failed: " + std::string(payload.begin(), payload.end()));
  Check(payload.size() == sizeof(GmVideoNormalizeInfo), "Missing decoder metadata");
  GmVideoNormalizeInfo info{};
  std::memcpy(&info, payload.data(), sizeof(info));
  const auto ready = std::chrono::steady_clock::now();
  std::unique_ptr<void, decltype(&CloseHandle)> child(
      OpenWorkerForMetrics(), &CloseHandle);
  int frames = 0;
  while (true) {
    const uint32_t command = pixels ? 1 : 4;
    Check(worker.Credit(command, pixels ? 0 : 128) == 0,
          "Could not submit decoder credit");
    const int status = worker.Read(&bytes, &payload);
    if (status == 0) break;
    if (status != 1) throw std::runtime_error(
        "Decoder failed: " + std::string(payload.begin(), payload.end()));
    frames += pixels ? 1 : static_cast<int>(payload.size() / 32);
  }
  const auto done = std::chrono::steady_clock::now();
  PROCESS_MEMORY_COUNTERS_EX memory{};
  Check(K32GetProcessMemoryInfo(child.get(),
      reinterpret_cast<PROCESS_MEMORY_COUNTERS*>(&memory), sizeof(memory)) != 0,
      "Could not measure decoder worker memory");
  GmVideoDecodeMetrics metrics{};
  Check(worker.Credit(5) == 0 && worker.Read(&bytes, &payload) == 0 &&
        bytes == 0 && payload.size() == sizeof(metrics),
        "Decoder measurements require the -MeasureDecoder build");
  std::memcpy(&metrics, payload.data(), sizeof(metrics));
  worker.Exit(false);
  std::cout << Utf8(source.filename()) << (pixels ? " RGB" : " timing")
            << ' ' << info.width << 'x' << info.height << ' ' << info.bit_depth
            << " bit, lowres=" << info.reduced_decode << ", frames=" << frames
            << ", startup_ms="
            << std::chrono::duration_cast<std::chrono::milliseconds>(ready - begin).count()
            << ", decode_ms="
            << std::chrono::duration_cast<std::chrono::milliseconds>(done - ready).count()
            << ", peak_commit_bytes=" << memory.PeakPagefileUsage
            << ", peak_working_set_bytes=" << memory.PeakWorkingSetSize
            << ", decode_threads=" << metrics.threads
            << ", peak_decoded_surfaces=" << metrics.peak_surfaces
            << ", decoded_surface_allocations=" << metrics.allocations
            << ", peak_filter_queue=" << metrics.peak_filter_queue << '\n';
}

void Smoke(const std::string& shim, const std::filesystem::path& directory) {
  const auto mov = Utf8(directory / "worker.mov");
  const auto raw = directory / "worker.rgb";
  std::vector<uint8_t> expected;
  {
    std::vector<uint8_t> frame(32 * 30 * 3);
    Worker worker(ffmpeg_worker::kStreamFrames,
                  {shim, "ffmpeg", "-y", "-f", "rawvideo", "-pixel_format",
                   "rgb24", "-video_size", "32x30", "-framerate", "30000/1001",
                   "-i", "pipe:0", "-c:v", "png", "-video_track_timescale",
                   "30000", mov});
    for (int index = 0; index < 5; ++index) {
      for (size_t i = 0; i < frame.size(); ++i) {
        frame[i] = static_cast<uint8_t>(i + index * 37);
      }
      worker.Write(frame);
      if (worker.WaitFrame() != 1) {
        std::string logs;
        const int status = worker.Wait(&logs);
        throw std::runtime_error("Raw frame write stopped, worker exit " +
                                 std::to_string(status) + ": " + logs);
      }
      expected.insert(expected.end(), frame.begin(), frame.end());
    }
    worker.Finish();
    std::string logs;
    const int result = worker.Wait(&logs);
    if (result != 0) throw std::runtime_error("Streaming encode failed: " + logs);
  }
  {
    Worker worker(1, {shim, "ffmpeg", "-y", "-i", mov, "-vf", "showinfo",
                      "-f", "rawvideo", "-pix_fmt", "rgb24", Utf8(raw)});
    std::string logs;
    const int result = worker.Wait(&logs);
    if (result != 0) throw std::runtime_error("Replay decode failed: " + logs);
    Check(logs.find("time_base: 1/30000") != std::string::npos &&
              logs.find("4004") != std::string::npos,
          "Replay lost its fractional CFR");
    std::ifstream rgb(raw, std::ios::binary);
    const std::vector<uint8_t> decoded((std::istreambuf_iterator<char>(rgb)), {});
    Check(decoded == expected, "Replay frame bytes changed");
  }
  {
    // Deliberately fail FFmpeg startup before it opens pipe:0.
    std::vector<uint8_t> frame(1024 * 1024);
    Worker worker(ffmpeg_worker::kStreamFrames,
                  {shim, "ffmpeg", "-invalid_smoke_option"});
    worker.Write(frame);
    Check(worker.WaitFrame() == -1, "Early exit failed to unblock write");
    Check(worker.Wait() != 0, "Early exit incorrectly reported success");
  }
  {
    // The smoke executable can suspend itself before reading the pipe,
    // making blocked-write cancellation deterministic.
    Check(SetEnvironmentVariableW(L"GM_STREAM_SMOKE_HOLD", L"1"),
          "Could not set smoke worker hold");
    std::vector<uint8_t> frame(1024 * 1024);
    Worker worker(ffmpeg_worker::kStreamFrames, {shim, "ffmpeg", "-version"});
    Check(SetEnvironmentVariableW(L"GM_STREAM_SMOKE_HOLD", nullptr),
          "Could not clear smoke worker hold");
    worker.Write(frame);
    std::this_thread::sleep_for(50ms);
    Check(worker.FrameResult() == 0, "Expected a blocked pipe write");
    worker.Terminate();
    Check(worker.WaitFrame() == -1, "Cancellation failed to unblock write");
    Check(worker.Wait() != 0, "Cancellation incorrectly reported success");
  }
  {
    // Keep an output handle exclusively open to reproduce an output I/O error
    // without allocating disk space or changing permissions.
    const auto output = directory / "locked-output.mov";
    const HANDLE file = CreateFileW(output.c_str(), GENERIC_WRITE, 0, nullptr,
        CREATE_ALWAYS, FILE_ATTRIBUTE_TEMPORARY | FILE_FLAG_DELETE_ON_CLOSE,
        nullptr);
    Check(file != INVALID_HANDLE_VALUE, "Could not lock smoke output");
    std::unique_ptr<void, decltype(&CloseHandle)> lock(file, CloseHandle);
    Worker worker(ffmpeg_worker::kStreamFrames,
                  {shim, "ffmpeg", "-y", "-f", "rawvideo", "-pixel_format",
                   "rgb24", "-video_size", "32x30", "-framerate", "30",
                   "-i", "pipe:0", "-c:v", "png", Utf8(output)});
    const std::vector<uint8_t> frame(32 * 30 * 3);
    worker.Write(frame);
    if (worker.WaitFrame() == 1) worker.Finish();
    std::string logs;
    Check(worker.Wait(&logs) != 0 &&
              logs.find("locked-output.mov") != std::string::npos,
          "Output I/O error did not preserve FFmpeg diagnostic");
  }
}

void Soak(const std::string& shim, const std::filesystem::path& directory) {
  const auto progress = directory / "soak-progress.txt";
  Worker worker(ffmpeg_worker::kStreamFrames,
                {shim, "ffmpeg", "-nostdin", "-f", "rawvideo", "-pixel_format",
                 "rgb24", "-video_size", "16x16", "-framerate", "30",
                 "-i", "pipe:0", "-progress", Utf8(progress), "-f", "null", "-"});
  std::vector<uint8_t> frame(16 * 16 * 3);
  for (int index = 0; index < 18000; ++index) {
    frame[0] = static_cast<uint8_t>(index);
    worker.Write(frame);
    Check(worker.WaitFrame(true) == 1, "Soak frame write failed");
  }
  worker.Finish();
  Check(worker.Wait() == 0, "Soak encode failed");
  std::ifstream input(progress);
  const std::string report((std::istreambuf_iterator<char>(input)), {});
  // The null muxer reports the final frame start, one period before EOF.
  Check(report.find("frame=18000") != std::string::npos &&
            report.find("out_time_us=599966667") != std::string::npos &&
            report.find("progress=end") != std::string::npos,
        "Soak lost frames or timing");
  std::cout << "Windows frame transport delivered 18000 frames in 600 seconds of media\n";
}
}  // namespace

int wmain(int argc, wchar_t** argv) {
  try {
    std::vector<std::string> args;
    for (int index = 1; index < argc; ++index) args.push_back(Utf8(argv[index]));
    if (!args.empty() && args[0] == "--gifolomora-ffmpeg-worker") {
      ProbeInheritedHandle();
      if (GetEnvironmentVariableW(L"GM_STREAM_SMOKE_HOLD", nullptr, 0) != 0) {
        Sleep(INFINITE);
      }
      const int result = RunFfmpegWorker(args).value_or(2);
      TerminateProcess(GetCurrentProcess(), static_cast<UINT>(result));
      return result;
    }
    if (argc == 4 && args[0] == "--measure-decoder") {
      MeasureDecode(args[1], argv[3], false);
      MeasureDecode(args[1], argv[3], true);
      return 0;
    }
    Check(argc == 3 || (argc == 4 && args[2] == "--soak") ||
          (argc == 5 && args[2] == "--normalize") ||
          (argc == 6 && (args[2] == "--model" || args[2] == "--gpu-unavailable")),
          "Usage: ffmpeg_worker_stream_smoke GM_SHIM_DLL OUTPUT_DIR "
          "[--soak | --normalize DECODER_DLL | "
          "--model MODEL_DLL MODEL_PATH | --gpu-unavailable CPU_MODEL_DLL MODEL_PATH]");
    Smoke(args[0], argv[2]);
    if (argc == 4) Soak(args[0], argv[2]);
    if (argc == 5) Normalize(args[3], argv[2]);
    if (argc == 6 && args[2] == "--gpu-unavailable") {
      Check(Model(args[3], argv[5], 1).empty(),
            "CPU-only adapter incorrectly accepted GPU inference");
    } else if (argc == 6) {
      const auto cpu = Model(args[3], argv[5], 0);
      const auto gpu = Model(args[3], argv[5], 1);
      if (!gpu.empty()) {
        Check(cpu.size() == gpu.size(), "GPU output size differs from CPU");
        for (size_t i = 0; i < cpu.size(); ++i) {
          Check(std::abs(cpu[i] - gpu[i]) < 0.0001f, "GPU differs from CPU");
        }
      }
      ModelFailurePaths(args[3], argv[5]);
    }
    std::cout << "Windows frame transport smoke passed\n";
    return 0;
  } catch (const std::exception& error) {
    std::cerr << error.what() << '\n';
    return 1;
  }
}
