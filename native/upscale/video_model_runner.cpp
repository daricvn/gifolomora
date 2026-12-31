#include <onnxruntime_cxx_api.h>
#include <array>
#include <cstdint>
#include <filesystem>
#include <limits>
#include <memory>
#include <new>
#include <vector>

#ifdef GM_VIDEO_DIRECTML
#include <dml_provider_factory.h>
#include <dxgi1_4.h>
#include <wrl/client.h>
#endif

#if defined(_WIN32)
#define VIDEO_EXPORT extern "C" __declspec(dllexport)
#else
#define VIDEO_EXPORT extern "C" __attribute__((visibility("default")))
#endif

namespace {
#ifdef GM_VIDEO_DIRECTML
using Microsoft::WRL::ComPtr;

struct QualifiedAdapter {
  UINT vendor, device, subsystem, revision;
  LONGLONG driver;
};

// Add entries only after full 720p qualification on the matched driver.
constexpr std::array<QualifiedAdapter, 1> qualified_adapters{{
    // RTX 4080 Laptop GPU, qualified with T=9 and the pinned DirectML build.
    {0x10de, 0x27e0, 0x3b6417aa, 0xa1, 0x20000000100440LL},
}};

ComPtr<IDXGIAdapter1> find_qualified_adapter() {
  ComPtr<IDXGIFactory1> factory;
  if (qualified_adapters.empty() ||
      FAILED(CreateDXGIFactory1(IID_PPV_ARGS(&factory)))) return {};
  for (UINT i = 0; ; i++) {
    ComPtr<IDXGIAdapter1> adapter;
    if (FAILED(factory->EnumAdapters1(i, &adapter))) return {};
    DXGI_ADAPTER_DESC1 desc{};
    LARGE_INTEGER driver{};
    if (FAILED(adapter->GetDesc1(&desc)) || (desc.Flags & DXGI_ADAPTER_FLAG_SOFTWARE) ||
        FAILED(adapter->CheckInterfaceSupport(__uuidof(IDXGIDevice), &driver))) continue;
    for (const auto& entry : qualified_adapters) {
      if (desc.VendorId == entry.vendor && desc.DeviceId == entry.device &&
          desc.SubSysId == entry.subsystem && desc.Revision == entry.revision &&
          driver.QuadPart == entry.driver) return adapter;
    }
  }
}
#endif

struct VideoSession {
  int64_t window_size = 0;
  Ort::Env env{ORT_LOGGING_LEVEL_WARNING, "gifolomora-video"};
  Ort::SessionOptions options;
  std::unique_ptr<Ort::Session> session;
  Ort::AllocatedStringPtr input_name{nullptr, Ort::detail::AllocatedFree(nullptr)};
  Ort::AllocatedStringPtr output_name{nullptr, Ort::detail::AllocatedFree(nullptr)};
#ifdef GM_VIDEO_DIRECTML
  ComPtr<ID3D12Device> device;
  ComPtr<IDXGIAdapter3> adapter;
#endif
};

void* create_session(const char* model_path, const void* model_bytes,
                     size_t model_size, bool gpu, int* gpu_unavailable, int threads = 0) {
  if ((!model_path && (!model_bytes || model_size == 0)) ||
      !OrtGetApiBase()->GetApi(ORT_API_VERSION)) return nullptr;
  try {
    auto video = std::make_unique<VideoSession>();
    if (threads > 0) video->options.SetIntraOpNumThreads(threads);
    video->options.SetExecutionMode(ExecutionMode::ORT_SEQUENTIAL);
    video->options.SetGraphOptimizationLevel(GraphOptimizationLevel::ORT_ENABLE_ALL);
    if (gpu) {
#ifdef GM_VIDEO_DIRECTML
      auto adapter = find_qualified_adapter();
      if (adapter) adapter.As(&video->adapter);
      ComPtr<ID3D12CommandQueue> queue;
      ComPtr<IDMLDevice> dml_device;
      D3D12_COMMAND_QUEUE_DESC queue_desc{};
      queue_desc.Type = D3D12_COMMAND_LIST_TYPE_DIRECT;
      if (!adapter ||
          FAILED(D3D12CreateDevice(adapter.Get(), D3D_FEATURE_LEVEL_11_0,
                                   IID_PPV_ARGS(&video->device))) ||
          FAILED(video->device->CreateCommandQueue(&queue_desc, IID_PPV_ARGS(&queue))) ||
          FAILED(DMLCreateDevice(video->device.Get(), DML_CREATE_DEVICE_FLAG_NONE,
                                 IID_PPV_ARGS(&dml_device)))) {
        *gpu_unavailable = 1;
        return nullptr;
      }
      const OrtDmlApi* dml = nullptr;
      video->options.DisableMemPattern();
      try {
        Ort::ThrowOnError(Ort::GetApi().GetExecutionProviderApi(
            "DML", ORT_API_VERSION, reinterpret_cast<const void**>(&dml)));
        Ort::ThrowOnError(dml->SessionOptionsAppendExecutionProvider_DML1(
            video->options, dml_device.Get(), queue.Get()));
      } catch (const Ort::Exception&) {
        *gpu_unavailable = 1;
        return nullptr;
      }
#else
      *gpu_unavailable = 1;
      return nullptr;
#endif
    }
    try {
      if (model_bytes) {
        video->session = std::make_unique<Ort::Session>(
            video->env, model_bytes, model_size, video->options);
      } else {
        const auto path = std::filesystem::u8path(model_path);
        video->session = std::make_unique<Ort::Session>(
            video->env, path.c_str(), video->options);
      }
    } catch (const Ort::Exception&) {
#ifdef GM_VIDEO_DIRECTML
      if (video->device && FAILED(video->device->GetDeviceRemovedReason()))
        *gpu_unavailable = 1;
#endif
      return nullptr;
    }
    if (video->session->GetInputCount() != 1 || video->session->GetOutputCount() != 1)
      return nullptr;
    const auto input_type = video->session->GetInputTypeInfo(0);
    const auto input_shape = input_type.GetTensorTypeAndShapeInfo().GetShape();
    if (input_shape.size() != 5 || (input_shape[1] != 9 && input_shape[1] != 15) ||
        input_shape[2] != 3)
      return nullptr;
    video->window_size = input_shape[1];
    Ort::AllocatorWithDefaultOptions allocator;
    video->input_name = video->session->GetInputNameAllocated(0, allocator);
    video->output_name = video->session->GetOutputNameAllocated(0, allocator);
    return video.release();
  } catch (const std::bad_alloc&) {
    if (gpu_unavailable) *gpu_unavailable = 4;
    return nullptr;
  } catch (...) { return nullptr; }
}
}

VIDEO_EXPORT int upscale_video_gpu_verified() {
#ifdef GM_VIDEO_DIRECTML
  return find_qualified_adapter() ? 1 : 0;
#else
  return 0;
#endif
}

VIDEO_EXPORT uint64_t upscale_video_gpu_driver_identity() {
#ifdef GM_VIDEO_DIRECTML
  auto adapter = find_qualified_adapter();
  LARGE_INTEGER driver{};
  if (adapter && SUCCEEDED(adapter->CheckInterfaceSupport(__uuidof(IDXGIDevice), &driver)))
    return static_cast<uint64_t>(driver.QuadPart);
#endif
  return 0;
}

VIDEO_EXPORT void* upscale_video_session_create(const char* model_path) {
  return create_session(model_path, nullptr, 0, false, nullptr);
}

VIDEO_EXPORT void* upscale_video_session_create_gpu(const char* model_path, int* unavailable) {
  if (!unavailable) return nullptr;
  *unavailable = 0;
  return create_session(model_path, nullptr, 0, true, unavailable);
}

VIDEO_EXPORT void* upscale_video_session_create_from_bytes(
    const void* model_bytes, size_t model_size, int gpu, int* unavailable) {
  if (!unavailable || (gpu != 0 && gpu != 1)) return nullptr;
  *unavailable = 0;
  return create_session(nullptr, model_bytes, model_size, gpu != 0, unavailable);
}

VIDEO_EXPORT void* upscale_video_session_create_from_bytes_v1(
    const void* bytes, size_t size, int gpu, int threads, int* unavailable) {
  if (!unavailable || (gpu != 0 && gpu != 1) || threads < 0 || threads > 1024 ||
      (gpu && threads)) return nullptr;
  *unavailable = 0;
  return create_session(nullptr, bytes, size, gpu != 0, unavailable, threads);
}

VIDEO_EXPORT int upscale_video_session_gpu_memory(void* handle, uint64_t* usage,
                                                   uint64_t* budget) {
  if (!handle || !usage || !budget) return 0;
  *usage = *budget = 0;
#ifdef GM_VIDEO_DIRECTML
  auto& video = *static_cast<VideoSession*>(handle);
  DXGI_QUERY_VIDEO_MEMORY_INFO info{};
  if (video.adapter && SUCCEEDED(video.adapter->QueryVideoMemoryInfo(
      0, DXGI_MEMORY_SEGMENT_GROUP_LOCAL, &info))) {
    *usage = info.CurrentUsage;
    *budget = info.Budget;
    return 1;
  }
#endif
  return 0;
}

VIDEO_EXPORT int upscale_video_session_window_size(void* handle) {
  return handle ? static_cast<int>(static_cast<VideoSession*>(handle)->window_size) : 0;
}

// Input/output are normalized RGB float32 in [1,T,3,H,W] layout. Output
// capacity is expressed in floats and must fit [1,T,3,4H,4W]. Caller handles
// tail padding, clamping, cancellation between calls and timestamp transport.
VIDEO_EXPORT int upscale_video_session_run(void* handle, const float* input,
                                           size_t input_count, float* output,
                                           size_t output_capacity, int width, int height) {
  if (!handle || !input || !output || width <= 0 || height <= 0) return 1;
  const size_t w = static_cast<size_t>(width), h = static_cast<size_t>(height);
  auto& video = *static_cast<VideoSession*>(handle);
  const size_t channels_frames = static_cast<size_t>(video.window_size) * 3;
  if (w > std::numeric_limits<size_t>::max() / h ||
      w * h > std::numeric_limits<size_t>::max() / (channels_frames * 16)) return 1;
  const size_t expected_in = w * h * channels_frames;
  const size_t expected_out = expected_in * 16;
  if (input_count != expected_in || output_capacity < expected_out) return 1;
  try {
#ifdef GM_VIDEO_DIRECTML
    if (video.device && FAILED(video.device->GetDeviceRemovedReason())) return 3;
#endif
    const int64_t shape[] = {1, video.window_size, 3, height, width};
    const int64_t output_shape[] = {1, video.window_size, 3,
        static_cast<int64_t>(height) * 4, static_cast<int64_t>(width) * 4};
    auto memory = Ort::MemoryInfo::CreateCpu(OrtArenaAllocator, OrtMemTypeDefault);
    auto value = Ort::Value::CreateTensor<float>(memory, const_cast<float*>(input), input_count, shape, 5);
    auto result = Ort::Value::CreateTensor<float>(
        memory, output, expected_out, output_shape, 5);
    const char* inputs[] = {video.input_name.get()};
    const char* outputs[] = {video.output_name.get()};
    video.session->Run(Ort::RunOptions{nullptr}, inputs, &value, 1, outputs,
                       &result, 1);
#ifdef GM_VIDEO_DIRECTML
    if (video.device && FAILED(video.device->GetDeviceRemovedReason())) return 3;
#endif
    if (result.GetTensorData<float>() != output) return 2;
    return 0;
  } catch (const std::bad_alloc&) {
    return 4;
  } catch (...) {
#ifdef GM_VIDEO_DIRECTML
    if (video.device && FAILED(video.device->GetDeviceRemovedReason())) return 3;
#endif
    return 2;
  }
}

VIDEO_EXPORT void upscale_video_session_close(void* handle) {
  delete static_cast<VideoSession*>(handle);
}

