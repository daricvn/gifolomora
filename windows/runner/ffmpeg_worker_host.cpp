#define WIN32_LEAN_AND_MEAN
#include <windows.h>

#include "ffmpeg_worker_main.h"

#include <algorithm>
#include <condition_variable>
#include <cstdint>
#include <cstring>
#include <mutex>
#include <new>
#include <string>
#include <thread>
#include <vector>

namespace {

using ffmpeg_worker::kHeaderSize;
using ffmpeg_worker::kEnhanceVideo;
using ffmpeg_worker::kNormalizeVideo;
using ffmpeg_worker::kPullControlOffset;
using ffmpeg_worker::kPullDataLimit;
using ffmpeg_worker::kResponseLimit;
using ffmpeg_worker::kStreamFrames;
using ffmpeg_worker::PullControl;
constexpr wchar_t kWorkerSwitch[] = L"--gifolomora-ffmpeg-worker";

void CloseHandleQuietly(HANDLE handle) {
  if (handle != nullptr && handle != INVALID_HANDLE_VALUE) CloseHandle(handle);
}

// A single frame may be in flight. Blocking pipe writes run on this thread
// so Dart can keep polling the worker and cancel it when the reader stalls.
struct FramePipe {
  enum class State { idle, writing, complete };

  HANDLE read_end = nullptr;
  HANDLE write_end = nullptr;
  HANDLE ignored_output = nullptr;
  std::thread writer;
  std::mutex mutex;
  std::condition_variable changed;
  State state = State::idle;
  bool stop = false;
  const uint8_t* frame = nullptr;
  uint32_t frame_size = 0;
  DWORD error = ERROR_SUCCESS;

  ~FramePipe() {
    CloseHandleQuietly(read_end);
    {
      std::lock_guard<std::mutex> lock(mutex);
      stop = true;
    }
    changed.notify_one();
    if (writer.joinable()) writer.join();
    CloseHandleQuietly(write_end);
    CloseHandleQuietly(ignored_output);
  }

  bool Create(SECURITY_ATTRIBUTES* inheritable) {
    if (!CreatePipe(&read_end, &write_end, inheritable, 0) ||
        !SetHandleInformation(write_end, HANDLE_FLAG_INHERIT, 0)) {
      return false;
    }
    ignored_output = CreateFileW(L"NUL", GENERIC_WRITE,
                                 FILE_SHARE_WRITE | FILE_SHARE_READ,
                                 inheritable, OPEN_EXISTING,
                                 FILE_ATTRIBUTE_NORMAL, nullptr);
    return ignored_output != INVALID_HANDLE_VALUE;
  }

  void Run() {
    std::unique_lock<std::mutex> lock(mutex);
    while (true) {
      changed.wait(lock, [this] { return stop || state == State::writing; });
      if (stop) return;
      lock.unlock();
      DWORD result = ERROR_SUCCESS;
      for (uint32_t offset = 0; offset < frame_size;) {
        DWORD written = 0;
        if (!WriteFile(write_end, frame + offset, frame_size - offset,
                       &written, nullptr)) {
          result = GetLastError();
          break;
        }
        if (written == 0) {
          result = ERROR_WRITE_FAULT;
          break;
        }
        offset += written;
      }
      lock.lock();
      error = result;
      state = State::complete;
    }
  }
};

struct Worker {
  HANDLE job = nullptr;
  HANDLE process = nullptr;
  HANDLE mapping = nullptr;
  HANDLE cancel_event = nullptr;
  HANDLE pull_file = nullptr;
  HANDLE pull_request = nullptr;
  HANDLE pull_response = nullptr;
  HANDLE pull_mapping = nullptr;
  uint8_t* view = nullptr;
  uint8_t* pull_view = nullptr;
  size_t view_size = 0;
  uint32_t pull_capacity = 0;
  bool pull_pending = false;
  FramePipe frames;

  ~Worker() {
    // The parent owns the only job handle, so closing it kills any child.
    CloseHandleQuietly(job);
    if (pull_mapping != nullptr && process != nullptr) {
      // Successful pull closes already confirmed exit. A launch can also fail
      // after CreateProcess, so retain the mapping and source until exit here.
      WaitForSingleObject(process, INFINITE);
    }
    if (view != nullptr) UnmapViewOfFile(view);
    if (pull_view != nullptr) UnmapViewOfFile(pull_view);
    CloseHandleQuietly(process);
    CloseHandleQuietly(mapping);
    CloseHandleQuietly(cancel_event);
    CloseHandleQuietly(pull_file);
    CloseHandleQuietly(pull_request);
    CloseHandleQuietly(pull_response);
    CloseHandleQuietly(pull_mapping);
  }

  PullControl& Pull() const {
    return *reinterpret_cast<PullControl*>(view + kPullControlOffset);
  }
};

void DestroyWorker(Worker* worker) {
  if (worker == nullptr) return;
  delete worker;
}

std::wstring DecimalHandle(HANDLE handle) {
  return std::to_wstring(reinterpret_cast<uintptr_t>(handle));
}

bool GetExecutablePath(std::wstring* path) {
  std::vector<wchar_t> buffer(512);
  for (;;) {
    DWORD length = GetModuleFileNameW(nullptr, buffer.data(),
                                      static_cast<DWORD>(buffer.size()));
    if (length == 0) return false;
    if (length < buffer.size() - 1) {
      path->assign(buffer.data(), length);
      return true;
    }
    if (buffer.size() >= 32768) {
      SetLastError(ERROR_INSUFFICIENT_BUFFER);
      return false;
    }
    buffer.resize(std::min<size_t>(buffer.size() * 2, 32768));
  }
}

std::wstring MakeCommandLine(const std::wstring& executable,
                             const Worker& worker) {
  std::wstring command = L"\"" + executable + L"\" ";
  command += kWorkerSwitch;
  command += L" ";
  command += DecimalHandle(worker.mapping);
  command += L" ";
  command += DecimalHandle(worker.cancel_event);
  if (worker.pull_mapping != nullptr) {
    for (HANDLE handle : {worker.pull_file, worker.pull_request,
                          worker.pull_response, worker.pull_mapping}) {
      command += L" " + DecimalHandle(handle);
    }
  }
  return command;
}

bool SpawnWorker(Worker* worker) {
  try {
    SIZE_T attribute_size = 0;
    InitializeProcThreadAttributeList(nullptr, 2, 0, &attribute_size);
    if (GetLastError() != ERROR_INSUFFICIENT_BUFFER) return false;

    std::vector<uint8_t> attributes_storage(attribute_size);
    auto* attributes = reinterpret_cast<PPROC_THREAD_ATTRIBUTE_LIST>(
        attributes_storage.data());
    if (!InitializeProcThreadAttributeList(attributes, 2, 0, &attribute_size)) {
      return false;
    }
    struct AttributeGuard {
      PPROC_THREAD_ATTRIBUTE_LIST value;
      ~AttributeGuard() {
        DWORD error = GetLastError();
        DeleteProcThreadAttributeList(value);
        SetLastError(error);
      }
    } attribute_guard{attributes};

    const bool streaming = worker->frames.read_end != nullptr;
    const bool pulling = worker->pull_mapping != nullptr;
    HANDLE inherited_handles[] = {
        worker->mapping, worker->cancel_event,
        pulling ? worker->pull_file : worker->frames.read_end,
        pulling ? worker->pull_request : worker->frames.ignored_output,
        worker->pull_response, worker->pull_mapping};
    const size_t handle_count = pulling ? 6 : (streaming ? 4 : 2);
    if (!UpdateProcThreadAttribute(
            attributes, 0, PROC_THREAD_ATTRIBUTE_HANDLE_LIST, inherited_handles,
            handle_count * sizeof(HANDLE), nullptr, nullptr)) {
      return false;
    }

    HANDLE jobs[] = {worker->job};
    if (!UpdateProcThreadAttribute(attributes, 0, PROC_THREAD_ATTRIBUTE_JOB_LIST,
                                   jobs, sizeof(jobs), nullptr, nullptr)) {
      return false;
    }

    std::wstring executable;
    if (!GetExecutablePath(&executable)) return false;
    std::wstring command = MakeCommandLine(executable, *worker);
    STARTUPINFOEXW startup{};
    startup.StartupInfo.cb = sizeof(startup);
    if (streaming) {
      startup.StartupInfo.dwFlags = STARTF_USESTDHANDLES;
      startup.StartupInfo.hStdInput = worker->frames.read_end;
      startup.StartupInfo.hStdOutput = worker->frames.ignored_output;
      startup.StartupInfo.hStdError = worker->frames.ignored_output;
    }
    startup.lpAttributeList = attributes;
    PROCESS_INFORMATION process_info{};
    if (!CreateProcessW(executable.c_str(), command.data(), nullptr, nullptr,
                        TRUE, EXTENDED_STARTUPINFO_PRESENT | CREATE_NO_WINDOW,
                        nullptr, nullptr, &startup.StartupInfo, &process_info)) {
      return false;
    }
    CloseHandleQuietly(process_info.hThread);
    worker->process = process_info.hProcess;
    return true;
  } catch (...) {
    SetLastError(ERROR_NOT_ENOUGH_MEMORY);
    return false;
  }
}

void* StartWorker(const uint8_t* request, uint32_t length,
                  const wchar_t* input_path, uint32_t data_capacity,
                  uint32_t* win_error) {
  if (win_error != nullptr) *win_error = ERROR_SUCCESS;
  if (length < sizeof(uint32_t) || request == nullptr ||
      static_cast<uint64_t>(length) + kHeaderSize > UINT32_MAX) {
    if (win_error != nullptr) *win_error = ERROR_INVALID_PARAMETER;
    SetLastError(ERROR_INVALID_PARAMETER);
    return nullptr;
  }

  uint32_t operation = 0;
  memcpy(&operation, request, sizeof(operation));
  const bool pulling = input_path != nullptr;
  if (pulling ? ((operation != kNormalizeVideo && operation != kEnhanceVideo) ||
                 data_capacity == 0 || data_capacity > kPullDataLimit ||
                 length > kResponseLimit)
              : operation > kStreamFrames) {
    if (win_error != nullptr) *win_error = ERROR_INVALID_PARAMETER;
    SetLastError(ERROR_INVALID_PARAMETER);
    return nullptr;
  }
  Worker* worker = new (std::nothrow) Worker();
  if (worker == nullptr) {
    DWORD error = ERROR_NOT_ENOUGH_MEMORY;
    if (win_error != nullptr) *win_error = error;
    SetLastError(error);
    return nullptr;
  }

  const size_t payload_capacity = std::max<size_t>(length, kResponseLimit);
  worker->view_size = pulling ? kPullControlOffset + sizeof(PullControl)
                              : kHeaderSize + payload_capacity;
  SECURITY_ATTRIBUTES inheritable{};
  inheritable.nLength = sizeof(inheritable);
  inheritable.bInheritHandle = TRUE;
  JOBOBJECT_EXTENDED_LIMIT_INFORMATION limits{};
  limits.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
  const bool streaming = operation == kStreamFrames;
  if (pulling) {
    limits.BasicLimitInformation.LimitFlags |= JOB_OBJECT_LIMIT_ACTIVE_PROCESS;
    limits.BasicLimitInformation.ActiveProcessLimit = 1;
    if (operation == kEnhanceVideo && length >= 36) {
      uint32_t path_length = 0, options_length = 0;
      memcpy(&path_length, request + 8, 4);
      memcpy(&options_length, request + 12, 4);
      if (path_length <= length - 16 && options_length == 20 &&
          options_length == length - 16 - path_length) {
        const uint8_t* options = request + 16 + path_length;
        uint32_t version = 0;
        uint64_t cap = 0;
        memcpy(&version, options, 4);
        memcpy(&cap, options + 12, 8);
        if (version == 1 && cap != 0) {
          if (cap > SIZE_MAX) {
            delete worker;
            if (win_error) *win_error = ERROR_INVALID_PARAMETER;
            SetLastError(ERROR_INVALID_PARAMETER);
            return nullptr;
          }
          limits.BasicLimitInformation.LimitFlags |= JOB_OBJECT_LIMIT_PROCESS_MEMORY;
          limits.ProcessMemoryLimit = static_cast<SIZE_T>(cap);
        }
      }
    }
    if (operation == kNormalizeVideo) {
      limits.BasicLimitInformation.LimitFlags |= JOB_OBJECT_LIMIT_PROCESS_MEMORY;
      // Independent ceiling for probe, codec surfaces and filter state.
      limits.ProcessMemoryLimit = size_t{768} * 1024 * 1024;
    }
  }

  worker->mapping = CreateFileMappingW(
      INVALID_HANDLE_VALUE, &inheritable, PAGE_READWRITE,
      static_cast<DWORD>(static_cast<uint64_t>(worker->view_size) >> 32),
      static_cast<DWORD>(worker->view_size & 0xffffffff), nullptr);
  if (worker->mapping == nullptr) goto fail;

  worker->view = static_cast<uint8_t*>(
      MapViewOfFile(worker->mapping, FILE_MAP_READ | FILE_MAP_WRITE, 0, 0,
                    worker->view_size));
  if (worker->view == nullptr) goto fail;

  *reinterpret_cast<uint32_t*>(worker->view) = length;
  *reinterpret_cast<uint32_t*>(worker->view + sizeof(uint32_t)) = 0;
  *reinterpret_cast<uint32_t*>(worker->view + 2 * sizeof(uint32_t)) = 0;
  if (length != 0) memcpy(worker->view + kHeaderSize, request, length);

  worker->cancel_event = CreateEventW(&inheritable, TRUE, FALSE, nullptr);
  if (worker->cancel_event == nullptr) goto fail;

  if (pulling) {
    worker->pull_file = CreateFileW(input_path, GENERIC_READ, FILE_SHARE_READ,
                                    &inheritable, OPEN_EXISTING,
                                    FILE_ATTRIBUTE_NORMAL, nullptr);
    if (worker->pull_file == INVALID_HANDLE_VALUE) goto fail;
    if (GetFileType(worker->pull_file) != FILE_TYPE_DISK) {
      SetLastError(ERROR_INVALID_HANDLE);
      goto fail;
    }
    worker->pull_request = CreateEventW(&inheritable, FALSE, FALSE, nullptr);
    if (worker->pull_request == nullptr) goto fail;
    worker->pull_response = CreateEventW(&inheritable, FALSE, FALSE, nullptr);
    if (worker->pull_response == nullptr) goto fail;
    worker->pull_mapping = CreateFileMappingW(INVALID_HANDLE_VALUE, &inheritable,
        PAGE_READWRITE, 0, data_capacity, nullptr);
    if (worker->pull_mapping == nullptr) goto fail;
    worker->pull_view = static_cast<uint8_t*>(MapViewOfFile(worker->pull_mapping,
        FILE_MAP_READ | FILE_MAP_WRITE, 0, 0, data_capacity));
    if (worker->pull_view == nullptr) goto fail;
    worker->pull_capacity = data_capacity;
    worker->Pull().data_capacity = data_capacity;
    worker->pull_pending = true;
  }

  worker->job = CreateJobObjectW(nullptr, nullptr);
  if (worker->job == nullptr) goto fail;
  if (!SetInformationJobObject(worker->job, JobObjectExtendedLimitInformation,
                               &limits, sizeof(limits))) {
    goto fail;
  }

  if (streaming && !worker->frames.Create(&inheritable)) goto fail;
  if (!SpawnWorker(worker)) goto fail;
  CloseHandleQuietly(worker->frames.read_end);
  worker->frames.read_end = nullptr;
  CloseHandleQuietly(worker->frames.ignored_output);
  worker->frames.ignored_output = nullptr;
  CloseHandleQuietly(worker->pull_file);
  worker->pull_file = nullptr;
  // Child owns its inherited copies; parent need not expose inheritable handles
  // to any later child it may create.
  if (!SetHandleInformation(worker->mapping, HANDLE_FLAG_INHERIT, 0) ||
      !SetHandleInformation(worker->cancel_event, HANDLE_FLAG_INHERIT, 0)) {
    goto fail;
  }
  if (pulling &&
      (!SetHandleInformation(worker->pull_request, HANDLE_FLAG_INHERIT, 0) ||
       !SetHandleInformation(worker->pull_response, HANDLE_FLAG_INHERIT, 0) ||
       !SetHandleInformation(worker->pull_mapping, HANDLE_FLAG_INHERIT, 0))) {
    goto fail;
  }
  if (streaming) {
    try {
      worker->frames.writer = std::thread([worker] { worker->frames.Run(); });
    } catch (...) {
      SetLastError(ERROR_NOT_ENOUGH_MEMORY);
      goto fail;
    }
  }
  return worker;

fail: {
  DWORD error = GetLastError();
  DestroyWorker(worker);
  if (win_error != nullptr) *win_error = error;
  SetLastError(error);
  return nullptr;
}
}

}  // namespace

extern "C" __declspec(dllexport) void* gm_worker_start(
    const uint8_t* request, uint32_t length, uint32_t* win_error) {
  return StartWorker(request, length, nullptr, 0, win_error);
}

extern "C" __declspec(dllexport) void* gm_worker_start_pull(
    const uint8_t* request, uint32_t length, const wchar_t* input_path,
    uint32_t data_capacity, uint8_t** data, uint32_t* win_error) {
  if (input_path == nullptr || data == nullptr) {
    if (win_error != nullptr) *win_error = ERROR_INVALID_PARAMETER;
    return nullptr;
  }
  auto* worker = static_cast<Worker*>(StartWorker(
      request, length, input_path, data_capacity, win_error));
  *data = worker == nullptr ? nullptr : worker->pull_view;
  return worker;
}

extern "C" __declspec(dllexport) uint32_t gm_worker_submit_pull_with_length(
    void* opaque_worker, uint32_t command, int64_t first, int64_t second,
    uint32_t data_length) {
  auto* worker = static_cast<Worker*>(opaque_worker);
  if (worker == nullptr || worker->pull_request == nullptr || command == 0 ||
      data_length > worker->pull_capacity) {
    return ERROR_INVALID_PARAMETER;
  }
  if (worker->pull_pending) return ERROR_BUSY;
  auto& control = worker->Pull();
  control.command = command;
  control.first = first;
  control.second = second;
  control.data_length = data_length;
  if (!SetEvent(worker->pull_request)) return GetLastError();
  worker->pull_pending = true;
  return ERROR_SUCCESS;
}

extern "C" __declspec(dllexport) uint32_t gm_worker_submit_pull(
    void* opaque_worker, uint32_t command, int64_t first, int64_t second) {
  return gm_worker_submit_pull_with_length(opaque_worker, command, first, second, 0);
}

// A completion is consumed once. A dead worker is reported independently
// so a crash can never strand a consumer waiting on a completion event.
extern "C" __declspec(dllexport) int32_t gm_worker_poll_pull(
    void* opaque_worker, const uint8_t** response, uint32_t* length,
    uint32_t* data_length, uint32_t* error) {
  if (opaque_worker == nullptr || response == nullptr || length == nullptr ||
      data_length == nullptr || error == nullptr) return -1;
  auto* worker = static_cast<Worker*>(opaque_worker);
  if (worker->pull_response == nullptr || !worker->pull_pending) {
    *error = ERROR_INVALID_PARAMETER;
    return -1;
  }
  HANDLE handles[] = {worker->pull_response, worker->process};
  const DWORD wait = WaitForMultipleObjects(2, handles, FALSE, 0);
  if (wait == WAIT_TIMEOUT) return 0;
  if (wait == WAIT_OBJECT_0 + 1) {
    DWORD code = 0;
    *error = GetExitCodeProcess(worker->process, &code) ? code : GetLastError();
    return -2;
  }
  if (wait != WAIT_OBJECT_0) {
    *error = GetLastError();
    return -1;
  }
  worker->pull_pending = false;
  *length = *reinterpret_cast<const uint32_t*>(worker->view + sizeof(uint32_t));
  *data_length = worker->Pull().data_length;
  if (*length < 4 || *length > kResponseLimit ||
      *data_length > worker->pull_capacity) {
    *error = ERROR_INVALID_DATA;
    return -1;
  }
  *response = worker->view + kHeaderSize;
  return 1;
}

extern "C" __declspec(dllexport) uint32_t gm_worker_write_frame(
    void* opaque_worker, const uint8_t* bytes, uint32_t length) {
  if (opaque_worker == nullptr || bytes == nullptr || length == 0) {
    return ERROR_INVALID_PARAMETER;
  }
  auto& frames = static_cast<Worker*>(opaque_worker)->frames;
  std::lock_guard<std::mutex> lock(frames.mutex);
  if (frames.write_end == nullptr) return ERROR_INVALID_HANDLE;
  if (frames.state != FramePipe::State::idle) return ERROR_BUSY;
  frames.frame = bytes;
  frames.frame_size = length;
  frames.state = FramePipe::State::writing;
  frames.changed.notify_one();
  return ERROR_SUCCESS;
}

// The caller keeps its frame buffer alive until this reports completion.
extern "C" __declspec(dllexport) int32_t gm_worker_poll_frame(
    void* opaque_worker, uint32_t* win_error) {
  if (opaque_worker == nullptr || win_error == nullptr) return -1;
  auto& frames = static_cast<Worker*>(opaque_worker)->frames;
  std::lock_guard<std::mutex> lock(frames.mutex);
  if (frames.state == FramePipe::State::writing) return 0;
  if (frames.state != FramePipe::State::complete) {
    *win_error = ERROR_INVALID_DATA;
    return -1;
  }
  frames.state = FramePipe::State::idle;
  *win_error = frames.error;
  return frames.error == ERROR_SUCCESS ? 1 : -1;
}

extern "C" __declspec(dllexport) uint32_t gm_worker_finish_input(
    void* opaque_worker) {
  if (opaque_worker == nullptr) return ERROR_INVALID_PARAMETER;
  auto& frames = static_cast<Worker*>(opaque_worker)->frames;
  std::lock_guard<std::mutex> lock(frames.mutex);
  if (frames.state != FramePipe::State::idle) return ERROR_BUSY;
  if (frames.write_end == nullptr) return ERROR_INVALID_HANDLE;
  if (!CloseHandle(frames.write_end)) return GetLastError();
  frames.write_end = nullptr;
  return ERROR_SUCCESS;
}

extern "C" __declspec(dllexport) int32_t gm_worker_poll(
    void* opaque_worker, uint32_t* exit_code, const uint8_t** response,
    uint32_t* response_length, uint32_t* ready) {
  if (exit_code != nullptr) *exit_code = ERROR_INVALID_PARAMETER;
  if (response != nullptr) *response = nullptr;
  if (response_length != nullptr) *response_length = 0;
  if (ready != nullptr) *ready = 0;
  if (opaque_worker == nullptr || exit_code == nullptr || response == nullptr ||
      response_length == nullptr || ready == nullptr) {
    SetLastError(ERROR_INVALID_PARAMETER);
    return -1;
  }
  auto* worker = static_cast<Worker*>(opaque_worker);
  DWORD wait_result = WaitForSingleObject(worker->process, 0);
  if (wait_result == WAIT_TIMEOUT) return 0;
  if (wait_result == WAIT_FAILED) {
    *exit_code = GetLastError();
    return -1;
  }
  if (wait_result != WAIT_OBJECT_0) {
    *exit_code = ERROR_GEN_FAILURE;
    SetLastError(ERROR_GEN_FAILURE);
    return -1;
  }
  DWORD code = 0;
  if (!GetExitCodeProcess(worker->process, &code)) {
    *exit_code = GetLastError();
    return -1;
  }
  *exit_code = code;
  *ready = static_cast<uint32_t>(InterlockedCompareExchange(
      reinterpret_cast<volatile LONG*>(worker->view + 2 * sizeof(uint32_t)),
      0, 0));
  uint32_t length = *reinterpret_cast<uint32_t*>(worker->view + sizeof(uint32_t));
  if (length > kResponseLimit || kHeaderSize + length > worker->view_size) {
    *exit_code = ERROR_INVALID_DATA;
    SetLastError(ERROR_INVALID_DATA);
    return -1;
  }
  *response = worker->view + kHeaderSize;
  *response_length = length;
  return 1;
}

extern "C" __declspec(dllexport) uint32_t gm_worker_cancel(void* opaque_worker) {
  if (opaque_worker == nullptr) return ERROR_INVALID_PARAMETER;
  auto* worker = static_cast<Worker*>(opaque_worker);
  if (SetEvent(worker->cancel_event)) return ERROR_SUCCESS;
  return GetLastError();
}

extern "C" __declspec(dllexport) uint32_t gm_worker_terminate(
    void* opaque_worker) {
  if (opaque_worker == nullptr) return ERROR_INVALID_PARAMETER;
  auto* worker = static_cast<Worker*>(opaque_worker);
  if (worker->job == nullptr) return ERROR_INVALID_HANDLE;
  if (TerminateJobObject(worker->job, 255)) return ERROR_SUCCESS;
  DWORD terminate_error = GetLastError();
  if (CloseHandle(worker->job)) {
    worker->job = nullptr;
    return ERROR_SUCCESS;
  }
  DWORD close_error = GetLastError();
  SetLastError(close_error != ERROR_SUCCESS ? close_error : terminate_error);
  return close_error != ERROR_SUCCESS ? close_error : terminate_error;
}

extern "C" __declspec(dllexport) void gm_worker_close(void* opaque_worker) {
  if (opaque_worker == nullptr) return;
  DestroyWorker(static_cast<Worker*>(opaque_worker));
}

extern "C" __declspec(dllexport) uint32_t gm_worker_peak_process_memory(
    void* opaque_worker, uint64_t* bytes) {
  auto* worker = static_cast<Worker*>(opaque_worker);
  if (!worker || !worker->job || !bytes) return ERROR_INVALID_PARAMETER;
  JOBOBJECT_EXTENDED_LIMIT_INFORMATION info{};
  if (!QueryInformationJobObject(worker->job, JobObjectExtendedLimitInformation,
                                 &info, sizeof(info), nullptr)) return GetLastError();
  *bytes = static_cast<uint64_t>(info.PeakProcessMemoryUsed);
  return ERROR_SUCCESS;
}
