#include "../windows/include/flutter_whisper/flutter_whisper_bridge.h"

#include <algorithm>

// dr_mp3 0.7.4, upstream commit aec2dd20667f54acfdb66031217df6d240f56c52.
#define DR_MP3_IMPLEMENTATION
#define DR_MP3_NO_STDIO
#include "third_party/dr_mp3.h"

extern "C" FW_EXPORT float* fw_decode_mp3(const uint8_t* bytes, size_t size,
                                          uint64_t* frames, uint32_t* rate) {
  drmp3_config config{};
  drmp3_uint64 count = 0;
  float* pcm = drmp3_open_memory_and_read_pcm_frames_f32(
      bytes, size, &config, &count, nullptr);
  if (!pcm || !count || !config.sampleRate || !config.channels) {
    drmp3_free(pcm, nullptr);
    return nullptr;
  }

  // Compact interleaved samples into mono in the same allocation.
  for (drmp3_uint64 frame = 0; frame < count; ++frame) {
    float sum = 0;
    for (drmp3_uint32 channel = 0; channel < config.channels; ++channel) {
      sum += pcm[frame * config.channels + channel];
    }
    pcm[frame] = std::clamp(sum / static_cast<float>(config.channels), -1.0f, 1.0f);
  }
  *frames = count;
  *rate = config.sampleRate;
  return pcm;
}

extern "C" FW_EXPORT void fw_free_mp3(float* samples) {
  drmp3_free(samples, nullptr);
}
