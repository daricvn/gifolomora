#include <onnxruntime_cxx_api.h>
#include <algorithm>
#include <filesystem>
#include <queue>
#include <mutex>
#include <unordered_map>
#include <cstdint>
#include <cstdio>
#include <fstream>
#include <functional>
#include <memory>
#include <stdexcept>
#include <string>
#include <vector>
#if defined(GM_UPSCALE_TESTING)
#include <atomic>
namespace {
std::atomic<int> g_test_mode{0}, g_test_gpu_attempts{0}, g_test_gpu_runs{0}, g_test_cpu_runs{0}, g_test_dml_nodes{0};
std::atomic<int> g_test_adapter{-1};
}
#endif
#if defined(_WIN32) && defined(GM_UPSCALE_DIRECTML)
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <d3d12.h>
#include <dxgi1_4.h>
#include <wrl/client.h>
#include <dml_provider_factory.h>
#endif

#if defined(_WIN32)
#define UPSCALE_EXPORT extern "C" __declspec(dllexport)
#else
#define UPSCALE_EXPORT extern "C" __attribute__((visibility("default")))
#endif

namespace {
std::mutex g_sessions_mutex;
std::unordered_map<std::string, std::shared_ptr<Ort::Session>> g_sessions;
Ort::Env& runtime_env() {
  static Ort::Env env(ORT_LOGGING_LEVEL_WARNING, "gifolomora-upscale");
  return env;
}

#if defined(_WIN32) && defined(GM_UPSCALE_DIRECTML)
struct GpuSession {
  std::mutex mutex;
  std::unique_ptr<Ort::Session> session;
  int width = 0, height = 0;
  bool failed = false;
};
std::unordered_map<std::string, std::shared_ptr<GpuSession>> g_gpu_sessions;

// Return the DXGI enumeration index, never assuming the discrete GPU is index 0.
int qualified_adapter() {
  Microsoft::WRL::ComPtr<IDXGIFactory1> factory;
  if (FAILED(CreateDXGIFactory1(IID_PPV_ARGS(&factory)))) return -1;
  int best = -1;
  SIZE_T best_memory = 0;
  for (UINT i = 0;; ++i) {
    Microsoft::WRL::ComPtr<IDXGIAdapter1> adapter;
    if (FAILED(factory->EnumAdapters1(i, &adapter))) break;
    DXGI_ADAPTER_DESC1 desc{};
    if (FAILED(adapter->GetDesc1(&desc)) || (desc.Flags & DXGI_ADAPTER_FLAG_SOFTWARE))
      continue;
    // With a null output pointer this queries support without creating a device.
    if (FAILED(D3D12CreateDevice(adapter.Get(), D3D_FEATURE_LEVEL_11_0,
                                 __uuidof(ID3D12Device), nullptr)))
      continue;
    Microsoft::WRL::ComPtr<IDXGIAdapter3> adapter3;
    DXGI_QUERY_VIDEO_MEMORY_INFO info{};
    if (FAILED(adapter.As(&adapter3)) ||
        FAILED(adapter3->QueryVideoMemoryInfo(0, DXGI_MEMORY_SEGMENT_GROUP_LOCAL, &info)) ||
        info.Budget < info.CurrentUsage ||
        info.Budget - info.CurrentUsage < 1536ULL * 1024 * 1024)
      continue;
    if (best < 0 || desc.DedicatedVideoMemory > best_memory) {
      best = static_cast<int>(i);
      best_memory = desc.DedicatedVideoMemory;
    }
  }
  return best;
}

struct TileSpan {
  int start, begin, end;
};

std::vector<TileSpan> tile_spans(int length, int tile) {
  constexpr int context = 32;
  const int last = length - tile;
  if (last == 0) return {{0, 0, length}};
  std::vector<TileSpan> spans;
  for (int start = 0, begin = 0;;) {
    const int next = std::min(last, start + tile - 2 * context);
    const int end = start == last ? length : (start + tile + next) / 2;
    spans.push_back({start, begin, end});
    if (start == last) return spans;
    start = next;
    begin = end;
  }
}

// -1 means retry on CPU; positive values are terminal ABI errors.
int run_gpu(std::ifstream& input, std::ofstream& output, const std::filesystem::path& model,
            int width, int height, const std::function<bool()>& cancelled) {
#if defined(GM_UPSCALE_TESTING)
  if (g_test_mode == 1) return -1;
#endif
  if (cancelled()) return 2;
  const int adapter = qualified_adapter();
  if (adapter < 0) return -1;
#if defined(GM_UPSCALE_TESTING)
  g_test_adapter = adapter;
#endif
  const int tw = std::min(512, width), th = std::min(512, height);
  std::vector<uint8_t> rgba(static_cast<size_t>(width) * 4);
  input.seekg(0);
  for (int y = 0; y < height; ++y) {
    if (cancelled()) return 2;
    input.read(reinterpret_cast<char*>(rgba.data()), rgba.size());
    if (!input) return 5;
    for (size_t i = 3; i < rgba.size(); i += 4) if (rgba[i] != 255) return -1;
  }
  const std::string key = model.u8string() + "\n" + std::to_string(adapter);
  std::shared_ptr<GpuSession> entry;
  {
    std::lock_guard<std::mutex> lock(g_sessions_mutex);
    auto& slot = g_gpu_sessions[key];
    if (!slot) slot = std::make_shared<GpuSession>();
    entry = slot;
  }
  std::lock_guard<std::mutex> run_lock(entry->mutex);
  if (entry->failed) return -1;
  try {
#if defined(GM_UPSCALE_TESTING)
    ++g_test_gpu_attempts;
    if (g_test_mode == 2) throw std::runtime_error("injected setup failure");
#endif
    if (cancelled()) return 2;
    if (!entry->session || entry->width != tw || entry->height != th) {
      entry->session.reset();
      Ort::SessionOptions options;
#if defined(GM_UPSCALE_TESTING)
      const auto profile_prefix = model.stem().wstring() + L"-placement";
      if (g_test_mode == 4) options.EnableProfiling(profile_prefix.c_str());
#endif
      options.SetExecutionMode(ExecutionMode::ORT_SEQUENTIAL);
      options.DisableMemPattern();
      options.SetGraphOptimizationLevel(GraphOptimizationLevel::ORT_ENABLE_ALL);
      Ort::ThrowOnError(Ort::GetApi().AddFreeDimensionOverrideByName(options, "height", th));
      Ort::ThrowOnError(Ort::GetApi().AddFreeDimensionOverrideByName(options, "width", tw));
      const OrtDmlApi* dml = nullptr;
      Ort::ThrowOnError(Ort::GetApi().GetExecutionProviderApi("DML", ORT_API_VERSION,
                                                               reinterpret_cast<const void**>(&dml)));
      Ort::ThrowOnError(dml->SessionOptionsAppendExecutionProvider_DML(options, adapter));
      entry->session = std::make_unique<Ort::Session>(runtime_env(), model.c_str(), options);
      entry->width = tw;
      entry->height = th;
    }
    const size_t plane = static_cast<size_t>(tw) * th;
    std::vector<float> tensor(3 * plane);
    Ort::AllocatorWithDefaultOptions allocator;
    auto in_name = entry->session->GetInputNameAllocated(0, allocator);
    auto out_name = entry->session->GetOutputNameAllocated(0, allocator);
    const char* inputs[] = {in_name.get()};
    const char* outputs[] = {out_name.get()};
    int64_t shape[] = {1, 3, th, tw};
    auto memory = Ort::MemoryInfo::CreateCpu(OrtArenaAllocator, OrtMemTypeDefault);
    auto value = Ort::Value::CreateTensor<float>(memory, tensor.data(), tensor.size(), shape, 4);
    const int ow = tw * 4, oh = th * 4;
    const size_t output_plane = static_cast<size_t>(ow) * oh;
    const std::vector<int64_t> expected_shape{1, 3, oh, ow};
    std::vector<uint8_t> row(static_cast<size_t>(ow) * 4);
    const auto columns = tile_spans(width, tw);
    for (const auto& vertical : tile_spans(height, th)) {
      for (const auto& horizontal : columns) {
        if (cancelled()) return 2;
        for (int y = 0; y < th; ++y) {
          const auto offset = (static_cast<int64_t>(vertical.start + y) * width + horizontal.start) * 4;
          input.seekg(offset);
          input.read(reinterpret_cast<char*>(rgba.data()), tw * 4);
          if (!input) return 5;
          for (int x = 0; x < tw; ++x) {
            const size_t pos = static_cast<size_t>(y) * tw + x;
            for (size_t c = 0; c < 3; ++c) tensor[c * plane + pos] = rgba[x * 4 + c] / 255.0f;
          }
        }
        if (cancelled()) return 2;
#if defined(GM_UPSCALE_TESTING)
        if (g_test_mode == 3 || (g_test_mode == 5 && g_test_gpu_runs > 0))
          throw std::runtime_error("injected execution failure");
        ++g_test_gpu_runs;
#endif
        auto result = entry->session->Run(Ort::RunOptions{nullptr}, inputs, &value, 1, outputs, 1);
        if (cancelled()) return 2;
        if (result.size() != 1 || !result[0].IsTensor() ||
            result[0].GetTensorTypeAndShapeInfo().GetShape() != expected_shape)
          throw std::runtime_error("Unexpected DirectML output shape");
        const float* pixels = result[0].GetTensorData<float>();
        const int row_pixels = (horizontal.end - horizontal.begin) * 4;
        for (int y = vertical.begin * 4; y < vertical.end * 4; ++y) {
          if (cancelled()) return 2;
          const size_t first = static_cast<size_t>(y - vertical.start * 4) * ow +
                               (horizontal.begin - horizontal.start) * 4;
          for (int x = 0; x < row_pixels; ++x) {
            for (size_t c = 0; c < 3; ++c) {
              const float pixel = pixels[c * output_plane + first + x];
              row[x * 4 + c] = static_cast<uint8_t>(std::clamp(pixel, 0.0f, 1.0f) * 255.0f + 0.5f);
            }
            row[x * 4 + 3] = 255;
          }
          output.seekp((static_cast<int64_t>(y) * width + horizontal.begin) * 16);
          output.write(reinterpret_cast<const char*>(row.data()), row_pixels * 4);
          if (!output) return 3;
        }
      }
    }
#if defined(GM_UPSCALE_TESTING)
    if (g_test_mode == 4) {
      auto profile = entry->session->EndProfilingAllocated(allocator);
      std::ifstream trace(std::filesystem::u8path(profile.get()), std::ios::binary);
      std::string contents((std::istreambuf_iterator<char>(trace)), {});
      g_test_dml_nodes = contents.find("DmlExecutionProvider") != std::string::npos ? 1 : 0;
      trace.close();
      std::filesystem::remove(std::filesystem::u8path(profile.get()));
    }
#endif
    output.flush();
    return output ? 0 : 3;
  } catch (...) {
    entry->session.reset();
    entry->failed = true;
    return -1;
  }
}
#endif
}

// ABI: source is oriented straight RGBA8; result is 4x RGBA8 on disk.
// Tiling leaves a 32 input-pixel context around each written core region.
static int enhance(const char* input_path, const char* output_path,
                   int width, int height, const char* model_path,
                   const char* cancel_path, [[maybe_unused]] bool force_cpu) try {
  if (!input_path || !output_path || !model_path || width <= 0 || height <= 0)
    return 1;
  if (OrtGetApiBase()->GetApi(ORT_API_VERSION) == nullptr) return 7;
  auto is_cancelled = [&]() {
    return cancel_path && std::filesystem::exists(std::filesystem::u8path(cancel_path));
  };
  if (is_cancelled()) return 2;
  std::ifstream input(std::filesystem::u8path(input_path), std::ios::binary);
  std::ofstream output(std::filesystem::u8path(output_path), std::ios::binary | std::ios::trunc);
  if (!input || !output) return 3;
  const auto out_width = static_cast<int64_t>(width) * 4;
  const auto out_height = static_cast<int64_t>(height) * 4;
  const auto output_size = out_width * out_height * 4;
  if (output_size <= 0 || output_size > 0x7fffffff) return 4;
  output.seekp(output_size - 1);
  output.put('\0');
  output.flush();
  if (!output) return 3;

#if defined(_WIN32) && defined(GM_UPSCALE_DIRECTML)
  if (!force_cpu) {
    const auto model = std::filesystem::u8path(model_path);
    const auto model_name = model.filename().u8string();
    if (model_name == "4xLocalSRPhoto_PULSE-96x12.onnx" ||
        model_name == "4xLocalSRIllustration_PULSE-64x8.onnx") {
      output.seekp(0);
      if (!output) return 3;
      int result = -1;
      try {
        result = run_gpu(input, output, model, width, height, is_cancelled);
      } catch (const std::bad_alloc&) {
        input.clear();
        input.seekg(0);
        if (!input) return 5;
      }
      if (result >= 0) return result;
      output.seekp(0);
      if (!output) return 3;
    }
  }
#endif

  {
    std::filesystem::path model_file = std::filesystem::u8path(model_path);
    std::shared_ptr<Ort::Session> session_ptr;
    {
      std::lock_guard<std::mutex> lock(g_sessions_mutex);
      const std::string key = model_file.u8string();
      auto found = g_sessions.find(key);
      if (found == g_sessions.end()) {
        Ort::SessionOptions options;
        options.SetIntraOpNumThreads(0);
        options.SetGraphOptimizationLevel(GraphOptimizationLevel::ORT_ENABLE_ALL);
        found = g_sessions.emplace(key, std::make_shared<Ort::Session>(runtime_env(), model_file.c_str(), options)).first;
      }
      session_ptr = found->second;
    }
    Ort::Session& session = *session_ptr;
    Ort::AllocatorWithDefaultOptions allocator;
    auto input_name = session.GetInputNameAllocated(0, allocator);
    auto output_name = session.GetOutputNameAllocated(0, allocator);
    const char* input_names[] = {input_name.get()};
    const char* output_names[] = {output_name.get()};
    auto memory = Ort::MemoryInfo::CreateCpu(OrtArenaAllocator, OrtMemTypeDefault);
    constexpr int core = 192;
    constexpr int overlap = 32;
    for (int cy = 0; cy < height; cy += core) {
      const int ch = std::min(core, height - cy);
      const int top = std::max(0, cy - overlap);
      const int bottom = std::min(height, cy + ch + overlap);
      for (int cx = 0; cx < width; cx += core) {
        if (is_cancelled()) return 2;
        const int cw = std::min(core, width - cx);
        const int left = std::max(0, cx - overlap);
        const int right = std::min(width, cx + cw + overlap);
        const int tw = right - left, th = bottom - top;
        std::vector<float> tensor(static_cast<size_t>(3) * tw * th);
        std::vector<uint8_t> alpha(static_cast<size_t>(tw) * th);
        std::vector<int32_t> nearest(static_cast<size_t>(tw) * th, -1);
        std::queue<int32_t> frontier;
        for (int y = 0; y < th; ++y) {
          input.seekg((static_cast<int64_t>(top + y) * width + left) * 4);
          for (int x = 0; x < tw; ++x) {
            uint8_t rgba[4]; input.read(reinterpret_cast<char*>(rgba), 4);
            if (!input) return 5;
            const auto pos = static_cast<int32_t>(y * tw + x);
            alpha[pos] = rgba[3];
            if (rgba[3] != 0) {
              nearest[pos] = pos;
              frontier.push(pos);
            }
            for (int c = 0; c < 3; ++c)
              tensor[static_cast<size_t>(c) * tw * th + pos] = rgba[c] / 255.0f;
          }
        }
        // Replace hidden transparent RGB with nearest visible edge RGB before
        // inference, avoiding black/hidden-colour halos at transparent borders.
        while (!frontier.empty()) {
          const auto pos = frontier.front(); frontier.pop();
          const int x = pos % tw, y = pos / tw;
          const int neighbors[] = {x ? pos - 1 : -1, x + 1 < tw ? pos + 1 : -1,
                                   y ? pos - tw : -1, y + 1 < th ? pos + tw : -1};
          for (const int next : neighbors) {
            if (next < 0 || nearest[next] >= 0) continue;
            nearest[next] = nearest[pos];
            frontier.push(next);
          }
        }
        for (size_t pos = 0; pos < alpha.size(); ++pos) {
          if (alpha[pos] != 0) continue;
          if (nearest[pos] < 0) {
            for (int c = 0; c < 3; ++c)
              tensor[static_cast<size_t>(c) * tw * th + pos] = 0;
            continue;
          }
          for (int c = 0; c < 3; ++c)
            tensor[static_cast<size_t>(c) * tw * th + pos] =
              tensor[static_cast<size_t>(c) * tw * th + nearest[pos]];
        }
        int64_t shape[] = {1, 3, th, tw};
        auto value = Ort::Value::CreateTensor<float>(memory, tensor.data(), tensor.size(), shape, 4);
#if defined(GM_UPSCALE_TESTING)
        ++g_test_cpu_runs;
#endif
        auto values = session.Run(Ort::RunOptions{nullptr}, input_names, &value, 1,
                                  output_names, 1);
        const auto output_shape = values[0].GetTensorTypeAndShapeInfo().GetShape();
        if (output_shape.size() != 4 || output_shape[0] != 1 || output_shape[1] != 3 ||
            output_shape[2] != static_cast<int64_t>(th) * 4 ||
            output_shape[3] != static_cast<int64_t>(tw) * 4) return 6;
        const float* pixels = values[0].GetTensorData<float>();
        const int ow = tw * 4, oh = th * 4;
        const int crop_x = (cx - left) * 4, crop_y = (cy - top) * 4;
        for (int y = 0; y < ch * 4; ++y) {
          const auto dst = (static_cast<int64_t>(cy * 4 + y) * out_width + cx * 4) * 4;
          output.seekp(dst);
          for (int x = 0; x < cw * 4; ++x) {
            const auto src = static_cast<size_t>(crop_y + y) * ow + crop_x + x;
            const auto plane = static_cast<size_t>(ow) * oh;
            for (int c = 0; c < 3; ++c) {
              const float v = std::clamp(pixels[static_cast<size_t>(c) * plane + src], 0.0f, 1.0f);
              const uint8_t q = static_cast<uint8_t>(v * 255.0f + 0.5f);
              output.put(static_cast<char>(q));
            }
            const float sx = std::clamp((crop_x + x + 0.5f) / 4.0f - 0.5f, 0.0f,
                                        static_cast<float>(tw - 1));
            const float sy = std::clamp((crop_y + y + 0.5f) / 4.0f - 0.5f, 0.0f,
                                        static_cast<float>(th - 1));
            const int x0 = static_cast<int>(sx), y0 = static_cast<int>(sy);
            const int x1 = std::min(tw - 1, x0 + 1), y1 = std::min(th - 1, y0 + 1);
            const float fx = sx - x0, fy = sy - y0;
            const auto a00 = alpha[static_cast<size_t>(y0) * tw + x0];
            const auto a10 = alpha[static_cast<size_t>(y0) * tw + x1];
            const auto a01 = alpha[static_cast<size_t>(y1) * tw + x0];
            const auto a11 = alpha[static_cast<size_t>(y1) * tw + x1];
            const float a = (a00 * (1 - fx) + a10 * fx) * (1 - fy) +
                            (a01 * (1 - fx) + a11 * fx) * fy;
            output.put(static_cast<char>(std::clamp(static_cast<int>(a + 0.5f), 0, 255)));
          }
        }
      }
    }
    output.flush();
    return output ? 0 : 3;
  }
} catch (...) {
  return 6;
}

UPSCALE_EXPORT int upscale_model_enhance(const char* input_path, const char* output_path,
                                         int width, int height, const char* model_path,
                                         const char* cancel_path) {
  return enhance(input_path, output_path, width, height, model_path, cancel_path, false);
}

UPSCALE_EXPORT int upscale_model_enhance_cpu(const char* input_path, const char* output_path,
                                             int width, int height, const char* model_path,
                                             const char* cancel_path) {
  return enhance(input_path, output_path, width, height, model_path, cancel_path, true);
}

#if defined(GM_UPSCALE_TESTING)
UPSCALE_EXPORT void upscale_test_reset(int mode) {
  g_test_mode = mode;
  g_test_gpu_attempts = 0;
  g_test_gpu_runs = 0;
  g_test_cpu_runs = 0;
  g_test_dml_nodes = 0;
  g_test_adapter = -1;
}
UPSCALE_EXPORT int upscale_test_counter(int which) {
  if (which == 0) return g_test_gpu_attempts;
  if (which == 1) return g_test_gpu_runs;
  if (which == 2) return g_test_cpu_runs;
  if (which == 3) return g_test_dml_nodes;
  if (which == 4) return g_test_adapter;
  return -1;
}
#endif

UPSCALE_EXPORT void upscale_model_close(const char* model_path) {
  if (!model_path) return;
  std::lock_guard<std::mutex> lock(g_sessions_mutex);
  g_sessions.erase(model_path);
#if defined(_WIN32) && defined(GM_UPSCALE_DIRECTML)
  const std::string prefix = std::filesystem::u8path(model_path).u8string() + "\n";
  for (auto it = g_gpu_sessions.begin(); it != g_gpu_sessions.end();) {
    if (it->first.compare(0, prefix.size(), prefix) == 0) it = g_gpu_sessions.erase(it);
    else ++it;
  }
#endif
}
