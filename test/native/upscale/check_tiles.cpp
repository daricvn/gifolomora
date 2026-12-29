// Compare the native adapter with one independent full-frame FP32 ORT pass.
// Odd sides exercise the final partial tile in both directions.
#define NOMINMAX
#include <windows.h>
#include <psapi.h>
#include <onnxruntime_cxx_api.h>
#include <algorithm>
#include <chrono>
#include <cmath>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <vector>

extern "C" int upscale_model_enhance(const char*, const char*, int, int,
                                     const char*, const char*);
extern "C" void upscale_model_close(const char*);

int main(int argc, char** argv) {
  if (argc != 2) return 1;
  constexpr int w = 321, h = 197, n = w * h;
  const auto model = std::filesystem::u8path(argv[1]);
  const auto input = model.stem().string() + "-in.rgba";
  const auto output = model.stem().string() + "-out.rgba";
  const auto cancel = model.stem().string() + "-stop";
  std::vector<float> rgb(n * 3);
  std::ofstream file(input, std::ios::binary);
  for (int i = 0; i < n; ++i) {
    const int x = i % w, y = i / w;
    const int values[] = {(3*x + y) % 256, (x ^ y) % 256, (2*y + x/8) % 256};
    for (int c = 0; c < 3; ++c) {
      file.put(static_cast<char>(values[c]));
      rgb[c*n + i] = values[c] / 255.0f;
    }
    file.put(static_cast<char>(255));
  }
  file.close();
  const auto start = std::chrono::steady_clock::now();
  const int status = upscale_model_enhance(input.c_str(), output.c_str(), w, h,
                                            argv[1], cancel.c_str());
  const auto elapsed = std::chrono::duration_cast<std::chrono::milliseconds>(
      std::chrono::steady_clock::now() - start);
  PROCESS_MEMORY_COUNTERS counters{};
  GetProcessMemoryInfo(GetCurrentProcess(), &counters, sizeof(counters));
  std::cout << "Peak working set before reference pass "
            << counters.PeakWorkingSetSize / (1024 * 1024) << " MiB" << std::endl;
  upscale_model_close(argv[1]);
  if (status != 0) return 2;
  std::ifstream result(output, std::ios::binary);
  std::vector<unsigned char> pixels(n * 16 * 4);
  if (!result.read(reinterpret_cast<char*>(pixels.data()), pixels.size())) return 3;
  result.close();
  std::filesystem::remove(input);
  std::filesystem::remove(output);

  Ort::Env env(ORT_LOGGING_LEVEL_WARNING, "full-frame-reference");
  Ort::Session session(env, model.c_str(), Ort::SessionOptions{});
  Ort::AllocatorWithDefaultOptions allocator;
  auto in = session.GetInputNameAllocated(0, allocator);
  auto out = session.GetOutputNameAllocated(0, allocator);
  const char* ins[] = {in.get()};
  const char* outs[] = {out.get()};
  const int64_t shape[] = {1, 3, h, w};
  auto memory = Ort::MemoryInfo::CreateCpu(OrtArenaAllocator, OrtMemTypeDefault);
  auto tensor = Ort::Value::CreateTensor<float>(memory, rgb.data(), rgb.size(), shape, 4);
  auto values = session.Run(Ort::RunOptions{nullptr}, ins, &tensor, 1, outs, 1);
  const auto* reference = values[0].GetTensorData<float>();
  int worst = 0;
  double sum = 0;
  for (int i = 0; i < n * 16; ++i) {
    if (pixels[4*i+3] != 255) return 4;
    for (int c = 0; c < 3; ++c) {
      const auto value = std::clamp(reference[c*n*16+i], 0.0f, 1.0f);
      const int error = std::abs(static_cast<int>(value*255 + 0.5f) - pixels[4*i+c]);
      worst = std::max(worst, error);
      sum += error;
    }
  }
  const double mean = sum / (n * 16 * 3);
  std::cout << "Tiled " << elapsed.count() << " ms, max error " << worst
            << ", mean error " << mean << std::endl;
  return worst <= 2 && mean <= 0.01 ? 0 : 5;
}
