#define WIN32_LEAN_AND_MEAN
#include <windows.h>

#include "ffmpeg_worker_main.h"

#include <cstdint>
#include <cstring>
#include <new>
#include <string>
#include <vector>
#include <algorithm>

namespace {

using ffmpeg_worker::kHeaderSize;
using ffmpeg_worker::kResponseLimit;
constexpr wchar_t kWorkerSwitch[] = L"--gifolomora-ffmpeg-worker";

struct Worker {
  HANDLE job = nullptr;
  HANDLE process = nullptr;
  HANDLE mapping = nullptr;
  HANDLE cancel_event = nullptr;
  uint8_t* view = nullptr;
  size_t view_size = 0;

  ~Worker() {
    // The parent owns the only job handle, so closing it kills any child.
    CloseHandleQuietly(job);
    if (view != nullptr) UnmapViewOfFile(view);
    CloseHandleQuietly(process);
    CloseHandleQuietly(mapping);
    CloseHandleQuietly(cancel_event);
  }

 private:
  static void CloseHandleQuietly(HANDLE handle) {
    if (handle != nullptr && handle != INVALID_HANDLE_VALUE) CloseHandle(handle);
  }
};

void CloseHandleQuietly(HANDLE handle) {
  if (handle != nullptr && handle != INVALID_HANDLE_VALUE) {
    CloseHandle(handle);
  }
}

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
                             HANDLE mapping, HANDLE cancel_event) {
  std::wstring command = L"\"" + executable + L"\" ";
  command += kWorkerSwitch;
  command += L" ";
  command += DecimalHandle(mapping);
  command += L" ";
  command += DecimalHandle(cancel_event);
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

    HANDLE inherited_handles[] = {worker->mapping, worker->cancel_event};
    if (!UpdateProcThreadAttribute(
            attributes, 0, PROC_THREAD_ATTRIBUTE_HANDLE_LIST, inherited_handles,
            sizeof(inherited_handles), nullptr, nullptr)) {
      return false;
    }

    HANDLE jobs[] = {worker->job};
    if (!UpdateProcThreadAttribute(attributes, 0, PROC_THREAD_ATTRIBUTE_JOB_LIST,
                                   jobs, sizeof(jobs), nullptr, nullptr)) {
      return false;
    }

    std::wstring executable;
    if (!GetExecutablePath(&executable)) return false;
    std::wstring command = MakeCommandLine(executable, worker->mapping,
                                           worker->cancel_event);
    STARTUPINFOEXW startup{};
    startup.StartupInfo.cb = sizeof(startup);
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

}  // namespace

extern "C" __declspec(dllexport) void* gm_worker_start(
    const uint8_t* request, uint32_t length, uint32_t* win_error) {
  if (win_error != nullptr) *win_error = ERROR_SUCCESS;
  if (length == 0 || request == nullptr ||
      static_cast<uint64_t>(length) + kHeaderSize > UINT32_MAX) {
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
  worker->view_size = kHeaderSize + payload_capacity;
  SECURITY_ATTRIBUTES inheritable{};
  inheritable.nLength = sizeof(inheritable);
  inheritable.bInheritHandle = TRUE;
  JOBOBJECT_EXTENDED_LIMIT_INFORMATION limits{};
  limits.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;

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

  worker->job = CreateJobObjectW(nullptr, nullptr);
  if (worker->job == nullptr) goto fail;
  if (!SetInformationJobObject(worker->job, JobObjectExtendedLimitInformation,
                               &limits, sizeof(limits))) {
    goto fail;
  }

  if (!SpawnWorker(worker)) goto fail;
  // Child owns its inherited copies; parent need not expose inheritable handles
  // to any later child it may create.
  if (!SetHandleInformation(worker->mapping, HANDLE_FLAG_INHERIT, 0) ||
      !SetHandleInformation(worker->cancel_event, HANDLE_FLAG_INHERIT, 0)) {
    goto fail;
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
