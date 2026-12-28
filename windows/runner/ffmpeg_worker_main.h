#ifndef RUNNER_FFMPEG_WORKER_MAIN_H_
#define RUNNER_FFMPEG_WORKER_MAIN_H_

#include <cstddef>
#include <optional>
#include <string>
#include <vector>

namespace ffmpeg_worker {
// Mapping starts with request size, response size, then a readiness marker.
// The shared payload begins immediately after those three uint32_t values.
constexpr std::size_t kHeaderSize = 12;
constexpr std::size_t kResponseLimit = 65536;
}  // namespace ffmpeg_worker

// Handles the private headless FFmpeg worker mode. Returns nullopt when the
// argument list does not begin with the worker switch.
std::optional<int> RunFfmpegWorker(
    const std::vector<std::string>& arguments);

#endif  // RUNNER_FFMPEG_WORKER_MAIN_H_
