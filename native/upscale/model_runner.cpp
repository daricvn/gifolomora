#include <onnxruntime_cxx_api.h>
#include <algorithm>
#include <filesystem>
#include <queue>
#include <mutex>
#include <unordered_map>
#include <cstdint>
#include <cstdio>
#include <fstream>
#include <memory>
#include <string>
#include <vector>

#if defined(_WIN32)
#define UPSCALE_EXPORT extern "C" __declspec(dllexport)
#else
#define UPSCALE_EXPORT extern "C" __attribute__((visibility("default")))
#endif

namespace {
std::mutex g_sessions_mutex;
std::unordered_map<std::string, std::unique_ptr<Ort::Session>> g_sessions;
Ort::Env& runtime_env() {
  static Ort::Env env(ORT_LOGGING_LEVEL_WARNING, "gifolomora-upscale");
  return env;
}
}

// ABI: source is oriented straight RGBA8; result is 4x RGBA8 on disk.
// Tiling leaves a 32 input-pixel context around each written core region.
UPSCALE_EXPORT int upscale_model_enhance(const char* input_path,
                                         const char* output_path,
                                         int width, int height,
                                         const char* model_path,
                                         const char* cancel_path) try {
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

  {
    std::filesystem::path model_file = std::filesystem::u8path(model_path);
    Ort::Session* session_ptr;
    {
      std::lock_guard<std::mutex> lock(g_sessions_mutex);
      const std::string key = model_file.u8string();
      auto found = g_sessions.find(key);
      if (found == g_sessions.end()) {
        Ort::SessionOptions options;
        options.SetIntraOpNumThreads(0);
        options.SetGraphOptimizationLevel(GraphOptimizationLevel::ORT_ENABLE_ALL);
        found = g_sessions.emplace(key, std::make_unique<Ort::Session>(runtime_env(), model_file.c_str(), options)).first;
      }
      session_ptr = found->second.get();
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

UPSCALE_EXPORT void upscale_model_close(const char* model_path) {
  if (!model_path) return;
  std::lock_guard<std::mutex> lock(g_sessions_mutex);
  g_sessions.erase(model_path);
}
