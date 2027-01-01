// Compare the native adapter with one independent full-frame FP32 ORT pass.
// Odd sides exercise the final partial tile in both directions.
#define NOMINMAX
#include <windows.h>
#include <psapi.h>
#include <dxgi1_4.h>
#include <wrl/client.h>
#include <onnxruntime_cxx_api.h>
#include <algorithm>
#include <atomic>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <memory>
#include <string>
#include <thread>
#include <vector>

extern "C" int upscale_model_enhance(const char*, const char*, int, int,
                                     const char*, const char*);
extern "C" int upscale_model_enhance_cpu(const char*, const char*, int, int,
                                         const char*, const char*);
extern "C" void upscale_model_close(const char*);
extern "C" void upscale_test_reset(int);
extern "C" int upscale_test_counter(int);

static Microsoft::WRL::ComPtr<IDXGIAdapter3> placement_adapter(int index) {
  Microsoft::WRL::ComPtr<IDXGIFactory1> factory;
  if (FAILED(CreateDXGIFactory1(IID_PPV_ARGS(&factory)))) return {};
  Microsoft::WRL::ComPtr<IDXGIAdapter1> adapter;
  if (FAILED(factory->EnumAdapters1(index, &adapter))) return {};
  Microsoft::WRL::ComPtr<IDXGIAdapter3> result;
  adapter.As(&result);
  return result;
}

int main(int argc, char** argv) {
  if (argc != 4 && argc != 5) return 1;
  const int w = std::atoi(argv[2]), h = std::atoi(argv[3]);
  if (w <= 0 || h <= 0 || w > 2048 || h > 2048 ||
      (argc == 5 && std::string(argv[4]) != "--keep-output" &&
       std::string(argv[4]) != "--transparent" &&
       std::string(argv[4]) != "--cancel" &&
       std::string(argv[4]) != "--fallback" &&
       std::string(argv[4]) != "--placement" &&
       std::string(argv[4]) != "--cpu" &&
       std::string(argv[4]) != "--cancel-gpu")) return 1;
  const bool transparent = argc == 5 && std::string(argv[4]) == "--transparent";
  const bool cancelled = argc == 5 && std::string(argv[4]) == "--cancel";
  const bool fallback = argc == 5 && std::string(argv[4]) == "--fallback";
  const bool placement = argc == 5 && std::string(argv[4]) == "--placement";
  const bool cancel_gpu = argc == 5 && std::string(argv[4]) == "--cancel-gpu";
  const bool force_cpu = argc == 5 && std::string(argv[4]) == "--cpu";
  const int expected_cpu_runs = ((w + 191) / 192) * ((h + 191) / 192);
  const int expected_gpu_runs = (1 + (std::max(0, w - 512) + 447) / 448) *
                                (1 + (std::max(0, h - 512) + 447) / 448);
  const int n = w * h;
  const auto model = std::filesystem::u8path(argv[1]);
  const auto name = model.stem().string() + "-" + argv[2] + "x" + argv[3] +
      (transparent ? "-transparent" : cancelled ? "-cancel" :
       fallback ? "-fallback" : placement ? "-placement" :
        cancel_gpu ? "-cancel-gpu" : force_cpu ? "-cpu" : "");
  const auto input = name + "-in.rgba";
  const auto output = name + "-out.rgba";
  const auto cancel = name + "-stop";
  std::vector<float> rgb(n * 3);
  std::vector<unsigned char> fixture;
  if (placement) {
    wchar_t* path = nullptr;
    if (_wdupenv_s(&path, nullptr, L"UPSCALE_TEST_OPAQUE_RGBA") != 0) return 14;
    const std::unique_ptr<wchar_t, decltype(&std::free)> fixture_path(path, std::free);
    if (fixture_path) {
      std::ifstream source(std::filesystem::path(fixture_path.get()), std::ios::binary);
      fixture.resize(static_cast<size_t>(n) * 4);
      if (!source.read(reinterpret_cast<char*>(fixture.data()), fixture.size()) ||
          source.peek() != std::char_traits<char>::eof()) return 14;
      for (size_t pos = 3; pos < fixture.size(); pos += 4)
        if (fixture[pos] != 255) return 14;
    }
  }
  std::ofstream file(input, std::ios::binary);
  for (int i = 0; i < n; ++i) {
    const int x = i % w, y = i / w;
    const int sample_y = transparent && x == w/2 && y == h/2 ? y-1 : y;
    int values[] = {(3*x + sample_y) % 256, (x ^ sample_y) % 256, (2*sample_y + x/8) % 256};
    if (!fixture.empty()) {
      for (int c = 0; c < 3; ++c) values[c] = fixture[4*i+c];
    }
    for (int c = 0; c < 3; ++c) {
      file.put(static_cast<char>(values[c]));
      rgb[c*n + i] = values[c] / 255.0f;
    }
    file.put(static_cast<char>(transparent && x == w/2 && y == h/2 ? 0 : 255));
  }
  file.close();
  if (cancel_gpu) {
    std::filesystem::remove(cancel);
    upscale_test_reset(0);
    std::atomic<bool> finished{false};
    bool signalled = false;
    auto signal_time = std::chrono::steady_clock::time_point{};
    std::thread signal([&] {
      while (!finished) {
        if (upscale_test_counter(1) == 1) {
          signal_time = std::chrono::steady_clock::now();
          std::ofstream marker(cancel);
          marker.close();
          signalled = !marker.fail();
          return;
        }
        std::this_thread::sleep_for(std::chrono::milliseconds(1));
      }
    });
    const int status = upscale_model_enhance(input.c_str(), output.c_str(), w, h,
                                              argv[1], cancel.c_str());
    const auto returned = std::chrono::steady_clock::now();
    finished = true;
    signal.join();
    upscale_model_close(argv[1]);
    std::filesystem::remove(input);
    std::filesystem::remove(output);
    std::filesystem::remove(cancel);
    if (!upscale_test_counter(0)) return 77;
    if (!signalled || status != 2 || upscale_test_counter(2) != 0) return 13;
    std::cout << "Cancellation delay "
              << std::chrono::duration_cast<std::chrono::milliseconds>(returned - signal_time).count()
              << " ms" << std::endl;
    return 0;
  }
  if (fallback) {
    auto run = [&](int mode, std::vector<char>& bytes) {
      upscale_test_reset(mode);
      if (upscale_model_enhance(input.c_str(), output.c_str(), w, h, argv[1], cancel.c_str()) != 0)
        return false;
      std::ifstream result(output, std::ios::binary);
      bytes.assign(std::istreambuf_iterator<char>(result), {});
      return bytes.size() == static_cast<size_t>(n) * 64;
    };
    std::vector<char> reference, actual;
    if (!run(1, reference) || upscale_test_counter(2) != expected_cpu_runs) return 7;
    const auto modes = expected_gpu_runs > 1 ? std::vector<int>{5} : std::vector<int>{2, 3};
    for (int mode : modes) {
      upscale_model_close(argv[1]);
      if (!run(mode, actual)) return 8;
      if (upscale_test_counter(0) == 0) {
        std::filesystem::remove(input);
        std::filesystem::remove(output);
        return 77;
      }
      if (actual != reference || upscale_test_counter(0) != 1 ||
          upscale_test_counter(1) != (mode == 5 ? 1 : 0) ||
          upscale_test_counter(2) != expected_cpu_runs) return 9;
      if (upscale_model_enhance(input.c_str(), output.c_str(), w, h, argv[1], cancel.c_str()) != 0 ||
          upscale_test_counter(0) != 1 || upscale_test_counter(2) != 2 * expected_cpu_runs) return 10;
    }
    upscale_model_close(argv[1]);
    std::filesystem::remove(input);
    std::filesystem::remove(output);
    return 0;
  }
  if (cancelled) {
    std::filesystem::remove(output);
    std::ofstream(cancel).close();
    const int status = upscale_model_enhance(input.c_str(), output.c_str(), w, h,
                                              argv[1], cancel.c_str());
    upscale_model_close(argv[1]);
    std::filesystem::remove(input);
    std::filesystem::remove(cancel);
    const bool output_exists = std::filesystem::exists(output);
    if (output_exists) std::filesystem::remove(output);
    return status == 2 && !output_exists ? 0 : 6;
  }
  std::atomic<bool> stop_sampling{false};
  UINT64 peak_local_usage = 0;
  std::thread sampler;
  upscale_test_reset(placement ? 4 : 0);
  if (placement) {
    sampler = std::thread([&] {
      int index = -1;
      while (!stop_sampling && (index = upscale_test_counter(4)) < 0)
        std::this_thread::sleep_for(std::chrono::milliseconds(2));
      if (index < 0) return;
      const auto adapter = placement_adapter(index);
      if (!adapter) return;
      do {
        DXGI_QUERY_VIDEO_MEMORY_INFO info{};
        if (SUCCEEDED(adapter->QueryVideoMemoryInfo(0, DXGI_MEMORY_SEGMENT_GROUP_LOCAL, &info)))
          peak_local_usage = std::max(peak_local_usage, info.CurrentUsage);
        std::this_thread::sleep_for(std::chrono::milliseconds(2));
      } while (!stop_sampling);
    });
  }
  const auto start = std::chrono::steady_clock::now();
  const auto run = force_cpu ? upscale_model_enhance_cpu : upscale_model_enhance;
  const int status = run(input.c_str(), output.c_str(), w, h, argv[1], cancel.c_str());
  const auto elapsed = std::chrono::duration_cast<std::chrono::milliseconds>(
      std::chrono::steady_clock::now() - start);
  stop_sampling = true;
  if (sampler.joinable()) {
    sampler.join();
    std::cout << "Sampled peak local GPU usage "
              << peak_local_usage / (1024 * 1024) << " MiB" << std::endl;
  }
  PROCESS_MEMORY_COUNTERS counters{};
  GetProcessMemoryInfo(GetCurrentProcess(), &counters, sizeof(counters));
  std::cout << "Peak working set before reference pass "
            << counters.PeakWorkingSetSize / (1024 * 1024) << " MiB" << std::endl;
  upscale_model_close(argv[1]);
  if (status != 0) return 2;
  const int attempts = upscale_test_counter(0), gpu_runs = upscale_test_counter(1);
  const int cpu_runs = upscale_test_counter(2);
  if (force_cpu && (attempts != 0 || gpu_runs != 0 || cpu_runs != expected_cpu_runs)) return 15;
  std::cout << "GPU attempts " << attempts << ", GPU Runs " << gpu_runs
            << ", CPU Runs " << cpu_runs << std::endl;
  if (placement && (gpu_runs != expected_gpu_runs || cpu_runs != 0 || upscale_test_counter(3) != 1)) {
    std::filesystem::remove(input);
    std::filesystem::remove(output);
    return attempts == 0 ? 77 : 12;
  }
  if (transparent && (attempts != 0 || gpu_runs != 0 || cpu_runs != expected_cpu_runs)) return 11;
  if (w > 1024 || h > 1024) {
    const auto cpu_output = name + "-cpu-reference.rgba";
    const auto start_cpu = std::chrono::steady_clock::now();
    const int cpu_status = upscale_model_enhance_cpu(
        input.c_str(), cpu_output.c_str(), w, h, argv[1], cancel.c_str());
    const auto cpu_ms = std::chrono::duration_cast<std::chrono::milliseconds>(
        std::chrono::steady_clock::now() - start_cpu).count();
    upscale_model_close(argv[1]);
    int worst = 0;
    double sum = 0;
    {
      std::ifstream actual(output, std::ios::binary), reference(cpu_output, std::ios::binary);
      std::vector<unsigned char> a(w * 16), b(w * 16);
      if (cpu_status != 0) return 16;
      for (int y = 0; y < h * 4; ++y) {
        if (!actual.read(reinterpret_cast<char*>(a.data()), a.size()) ||
            !reference.read(reinterpret_cast<char*>(b.data()), b.size())) return 16;
        for (size_t i = 0; i < a.size(); ++i) {
          const int error = std::abs(int(a[i]) - int(b[i]));
          if (i % 4 == 3 && error != 0) return 4;
          worst = std::max(worst, error);
          sum += error;
        }
      }
    }
    std::filesystem::remove(input);
    std::filesystem::remove(output);
    std::filesystem::remove(cpu_output);
    const double mean = sum / (n * 16 * 3);
    std::cout << "Adapter " << elapsed.count() << " ms, CPU " << cpu_ms
              << " ms, max error " << worst << ", mean error " << mean << std::endl;
    return worst <= 2 && mean <= 0.01 ? 0 : 5;
  }
  std::ifstream result(output, std::ios::binary);
  std::vector<unsigned char> pixels(n * 16 * 4);
  if (!result.read(reinterpret_cast<char*>(pixels.data()), pixels.size())) return 3;
  if (result.peek() != std::char_traits<char>::eof()) return 3;
  result.close();
  std::filesystem::remove(input);
  if (argc != 5 || transparent || placement || force_cpu) std::filesystem::remove(output);
  uint64_t hash = 14695981039346656037ULL;
  for (const auto byte : pixels) hash = (hash ^ byte) * 1099511628211ULL;
  std::cout << "Output " << pixels.size() << " bytes, FNV-1a64 " << std::hex
            << hash << std::dec << std::endl;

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
    const int x = i % (w * 4), y = i / (w * 4);
    const float sx = std::clamp((x + 0.5f) / 4.0f - 0.5f, 0.0f, float(w - 1));
    const float sy = std::clamp((y + 0.5f) / 4.0f - 0.5f, 0.0f, float(h - 1));
    const float influence = transparent ? std::max(0.0f, 1.0f - std::abs(sx - w/2)) *
        std::max(0.0f, 1.0f - std::abs(sy - h/2)) : 0.0f;
    if (pixels[4*i+3] != static_cast<unsigned char>(255 * (1 - influence) + 0.5f)) return 4;
    for (int c = 0; c < 3; ++c) {
      const auto value = std::clamp(reference[c*n*16+i], 0.0f, 1.0f);
      const int error = std::abs(static_cast<int>(value*255 + 0.5f) - pixels[4*i+c]);
      worst = std::max(worst, error);
      sum += error;
    }
  }
  const double mean = sum / (n * 16 * 3);
  std::cout << "Adapter " << elapsed.count() << " ms, max error " << worst
            << ", mean error " << mean << std::endl;
  return worst <= 2 && mean <= 0.01 ? 0 : 5;
}
