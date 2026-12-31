#ifndef RUNNER_FFMPEG_WORKER_MAIN_H_
#define RUNNER_FFMPEG_WORKER_MAIN_H_

#include <cstddef>
#include <cstdint>
#include <optional>
#include <string>
#include <vector>

namespace ffmpeg_worker {
// Mapping starts with request size, response size, then a readiness marker.
// The shared payload begins immediately after those three uint32_t values.
constexpr std::size_t kHeaderSize = 12;
constexpr std::size_t kResponseLimit = 65536;
constexpr std::uint32_t kStreamFrames = 4;
constexpr std::uint32_t kNormalizeVideo = 5;
constexpr std::uint32_t kEnhanceVideo = 6;
constexpr std::uint32_t kPullVersion = 1;
constexpr std::size_t kPullControlOffset = 65552;
constexpr std::uint32_t kPullDataLimit = 256 * 1024 * 1024;

struct PullControl {
  std::uint32_t command;
  std::uint32_t data_capacity;
  std::int64_t first;
  std::int64_t second;
  std::uint32_t data_length;
};
}  // namespace ffmpeg_worker

// Handles the private headless FFmpeg worker mode. Returns nullopt when the
// argument list does not begin with the worker switch.
std::optional<int> RunFfmpegWorker(
    const std::vector<std::string>& arguments);

#endif  // RUNNER_FFMPEG_WORKER_MAIN_H_
