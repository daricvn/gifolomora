// Standalone Windows x64 probe for the pinned NuGet libraries. Include
// ort/build/native/include and dml/include. Link onnxruntime.lib,
// DirectML.lib, d3d12.lib and dxgi.lib. Place their DLLs by the executable.
// Arguments: model_path [width height [retained_frames [--remove-device]]].
#define NOMINMAX
#include <onnxruntime_cxx_api.h>
#include <dml_provider_factory.h>
#include <dxgi1_4.h>
#include <wrl/client.h>
#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <stdexcept>
#include <string>
#include <vector>

namespace {
using Microsoft::WRL::ComPtr;
constexpr int kWindowSize = 9;

void require(HRESULT result, const char* operation) {
  if (FAILED(result)) throw std::runtime_error(operation);
}

std::vector<float> run(const wchar_t* model, IDXGIAdapter1* adapter,
                       int width, int height, const std::vector<float>& input,
                       bool simulate_loss = false) {
  auto started = std::chrono::steady_clock::now();
  Ort::Env env(ORT_LOGGING_LEVEL_WARNING, "dmlprobe");
  Ort::SessionOptions options;
  options.SetExecutionMode(ORT_SEQUENTIAL);
  options.SetGraphOptimizationLevel(ORT_ENABLE_ALL);
  ComPtr<ID3D12Device> device;
  if (adapter) {
    options.DisableMemPattern();
    require(D3D12CreateDevice(adapter, D3D_FEATURE_LEVEL_11_0, IID_PPV_ARGS(&device)),
            "D3D12 device creation failed");
    ComPtr<ID3D12CommandQueue> queue;
    D3D12_COMMAND_QUEUE_DESC desc{};
    desc.Type = D3D12_COMMAND_LIST_TYPE_DIRECT;
    require(device->CreateCommandQueue(&desc, IID_PPV_ARGS(&queue)),
            "Direct queue creation failed");
    ComPtr<IDMLDevice> dml_device;
    require(DMLCreateDevice(device.Get(), DML_CREATE_DEVICE_FLAG_NONE, IID_PPV_ARGS(&dml_device)),
            "DirectML device creation failed");
    const OrtDmlApi* dml = nullptr;
    Ort::ThrowOnError(Ort::GetApi().GetExecutionProviderApi(
        "DML", ORT_API_VERSION, reinterpret_cast<const void**>(&dml)));
    Ort::ThrowOnError(dml->SessionOptionsAppendExecutionProvider_DML1(
        options, dml_device.Get(), queue.Get()));
  }
  Ort::Session session(env, model, options);
  Ort::AllocatorWithDefaultOptions allocator;
  const auto input_name = session.GetInputNameAllocated(0, allocator);
  const auto output_name = session.GetOutputNameAllocated(0, allocator);
  const char* inputs[] = {input_name.get()};
  const char* outputs[] = {output_name.get()};
  const int64_t shape[] = {1, kWindowSize, 3, height, width};
  const auto memory = Ort::MemoryInfo::CreateCpu(OrtArenaAllocator, OrtMemTypeDefault);
  auto tensor = Ort::Value::CreateTensor<float>(
      memory, const_cast<float*>(input.data()), input.size(), shape, 5);
  auto result = session.Run(Ort::RunOptions{nullptr}, inputs, &tensor, 1, outputs, 1);
  const auto info = result[0].GetTensorTypeAndShapeInfo();
  if (info.GetShape() != std::vector<int64_t>{1, kWindowSize, 3, height * 4, width * 4})
    throw std::runtime_error("Unexpected output shape");
  const auto elapsed = std::chrono::duration<double>(std::chrono::steady_clock::now() - started);
  std::printf("seconds %.3f", elapsed.count());
  if (adapter) {
    require(device->GetDeviceRemovedReason(), "D3D12 device removed");
    ComPtr<IDXGIAdapter3> stats;
    DXGI_QUERY_VIDEO_MEMORY_INFO memory_info{};
    if (SUCCEEDED(adapter->QueryInterface(IID_PPV_ARGS(&stats))) &&
        SUCCEEDED(stats->QueryVideoMemoryInfo(0, DXGI_MEMORY_SEGMENT_GROUP_LOCAL, &memory_info))) {
      std::printf(" local GPU bytes %llu", memory_info.CurrentUsage);
    }
    if (simulate_loss) {
      ComPtr<ID3D12Device5> removable;
      require(device.As(&removable), "Device removal probe unavailable");
      removable->RemoveDevice();
      if (SUCCEEDED(device->GetDeviceRemovedReason()))
        throw std::runtime_error("Simulated device removal was not detected");
      std::printf(" device removal detected");
    }
  }
  const float* data = result[0].GetTensorData<float>();
  return {data, data + info.GetElementCount()};
}
}

int wmain(int argc, wchar_t** argv) {
  if (argc != 2 && argc != 4 && argc != 5 && argc != 6) return 1;
  try {
    const auto width = argc >= 4 ? std::stoi(argv[2]) : 8;
    const auto height = argc >= 4 ? std::stoi(argv[3]) : 8;
    const auto retained = argc >= 5 ? std::stoi(argv[4]) : kWindowSize;
    const auto simulate_loss = argc == 6 && std::wstring(argv[5]) == L"--remove-device";
    if (argc == 6 && !simulate_loss) return 1;
    if (width < 1 || width > 320 || height < 1 || height > 320 ||
        retained < 1 || retained > kWindowSize)
      throw std::invalid_argument("Invalid tile size or retained frame count");
    const size_t frame_size = static_cast<size_t>(width) * height * 3;
    std::vector<float> input(kWindowSize * frame_size);
    uint32_t random = 7;
    for (size_t i = 0; i < frame_size * retained; i++) {
      random = 1664525 * random + 1013904223;
      input[i] = (random >> 8) / 16777215.0f;
    }
    for (int i = retained; i < kWindowSize; i++) {
      std::copy_n(input.data() + (retained - 1) * frame_size, frame_size,
                  input.data() + i * frame_size);
    }
    std::printf("CPU ");
    const auto cpu = run(argv[1], nullptr, width, height, input);
    std::puts("");
    ComPtr<IDXGIFactory1> factory;
    require(CreateDXGIFactory1(IID_PPV_ARGS(&factory)), "DXGI factory creation failed");
    for (UINT i = 0; ; i++) {
      ComPtr<IDXGIAdapter1> adapter;
      const auto next = factory->EnumAdapters1(i, &adapter);
      if (next == DXGI_ERROR_NOT_FOUND) break;
      require(next, "DXGI adapter enumeration failed");
      DXGI_ADAPTER_DESC1 desc{};
      require(adapter->GetDesc1(&desc), "DXGI adapter description failed");
      if (desc.Flags & DXGI_ADAPTER_FLAG_SOFTWARE) continue;
      LARGE_INTEGER driver{};
      adapter->CheckInterfaceSupport(__uuidof(IDXGIDevice), &driver);
      std::printf("adapter %u [%04x:%04x subsys=%08x rev=%x driver=%llx] ", i,
                  desc.VendorId, desc.DeviceId, desc.SubSysId, desc.Revision,
                  static_cast<unsigned long long>(driver.QuadPart));
      const auto gpu = run(argv[1], adapter.Get(), width, height, input, simulate_loss);
      float max_error = 0;
      for (size_t j = 0; j < gpu.size(); j++) {
        if (!std::isfinite(gpu[j]) || !std::isfinite(cpu[j])) return 2;
        max_error = std::max(max_error, std::abs(cpu[j] - gpu[j]));
      }
      std::printf(" max_abs_error %.9g\n", max_error);
    }
    return 0;
  } catch (const std::exception& error) {
    std::fprintf(stderr, "%s\n", error.what());
    return 3;
  }
}
