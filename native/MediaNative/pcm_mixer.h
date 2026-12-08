#pragma once
// Platform-independent, bounded PCM transition engine. Audio rendering and
// source decoding have separate clocks; only consumed PCM frames change state.
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <mutex>
#include <stdexcept>
#include <vector>

namespace vlcm {
struct PcmSnapshot {
  uint32_t active_slot = 0, generation[2] = {}, queued = 0;
  uint64_t position_frames = 0, rendered_frames = 0, underrun_frames = 0;
  uint32_t buffered[2] = {}, ended[2] = {}, finished = 0, transitions = 0;
};
class PcmMixer {
  struct Ring {
    std::vector<float> data;
    uint32_t read = 0, count = 0, generation = 0;
    bool end = false;
  } ring_[2];
  std::mutex mutex_;
  const uint32_t channels_, capacity_, fade_;
  uint32_t active_ = 0, transitions_ = 0, mix_length_ = 0, mix_position_ = 0;
  bool queued_ = false, paused_ = true;
  float gain_ = 1.0f;
  uint64_t position_ = 0, rendered_ = 0, underruns_ = 0;
  void consume(Ring& r, uint32_t count) {
    r.read = (r.read + count) % capacity_; r.count -= count;
  }
  float sample(const Ring& r, uint32_t frame, uint32_t channel) const {
    return r.data[((r.read + frame) % capacity_) * channels_ + channel];
  }
  void advance() {
    active_ ^= 1; queued_ = false; position_ = mix_position_;
    mix_position_ = mix_length_ = 0; ++transitions_;
  }
public:
  PcmMixer(uint32_t channels, uint32_t capacity_frames, uint32_t fade_frames)
    : channels_(channels), capacity_(capacity_frames), fade_(fade_frames) {
    if (!channels || channels > 8 || capacity_frames < 256 ||
        uint64_t(capacity_frames) * channels * sizeof(float) * 2 > 16*1024*1024 ||
        fade_frames > capacity_frames / 2)
      throw std::invalid_argument("PCM bounds");
    for (auto& r : ring_) r.data.resize(size_t(capacity_) * channels_);
  }
  bool prepare(uint32_t slot, uint32_t generation) {
    std::lock_guard<std::mutex> lock(mutex_);
    if (slot > 1 || generation == 0 ||
        (slot == active_ && (ring_[slot].count || ring_[slot].generation)) ||
        (slot != active_ && queued_)) return false;
    auto& r = ring_[slot];
    r.read = r.count = 0; r.end = false; r.generation = generation;
    if (slot != active_) queued_ = true;
    return true;
  }
  uint32_t push(uint32_t slot, uint32_t generation, const float* src, uint32_t frames) {
    std::lock_guard<std::mutex> lock(mutex_);
    if (slot > 1 || !src || ring_[slot].generation != generation || ring_[slot].end)
      return 0;
    auto& r = ring_[slot]; frames = std::min(frames, capacity_ - r.count);
    for (uint32_t f = 0; f < frames; ++f)
      for (uint32_t c = 0; c < channels_; ++c) {
        float v = src[size_t(f) * channels_ + c];
        r.data[((r.read + r.count + f) % capacity_) * channels_ + c] =
          std::isfinite(v) ? v : 0.0f;
      }
    r.count += frames; return frames;
  }
  void end(uint32_t slot, uint32_t generation) {
    std::lock_guard<std::mutex> lock(mutex_);
    if (slot < 2 && ring_[slot].generation == generation) ring_[slot].end = true;
  }
  void pause(bool paused) { std::lock_guard<std::mutex> l(mutex_); paused_ = paused; }
  void volume(float gain) {
    std::lock_guard<std::mutex> l(mutex_);
    gain_ = std::isfinite(gain) ? std::max(0.0f, std::min(1.0f, gain)) : 0.0f;
  }
  // Returns source frames rendered. The caller fills its remaining native
  // buffer with silence and records an underrun, never a fake track advance.
  uint32_t render(float* dst, uint32_t frames) {
    if (!dst || frames > capacity_) return 0;
    std::lock_guard<std::mutex> lock(mutex_);
    std::fill(dst, dst + size_t(frames) * channels_, 0.0f);
    if (paused_) return 0;
    uint32_t done = 0;
    while (done < frames) {
      auto& current = ring_[active_]; auto& next = ring_[active_ ^ 1];
      if (current.end && current.count == 0) {
        if (queued_ && next.end && next.count==0)queued_=false;
        if (!queued_ || next.count == 0) break;
        advance(); continue;
      }
      if (current.count == 0) break;
      // Reserve the outgoing tail only while a successor is explicitly queued.
      uint32_t available = current.count;
      if (queued_ && fade_) {
        if (!current.end) {
          available = available > fade_ ? available - fade_ : 0;
        } else if (!mix_length_ && current.count <= fade_) {
          uint32_t desired = std::min(fade_, current.count);
          // An unfinished next decoder must provide the complete overlap. A
          // genuinely shorter track may overlap its available complete tail.
          if (next.count < desired && !next.end) break;
          if (next.end && next.count < desired) {
            // A shorter successor overlaps the LAST outgoing samples, never
            // discards either stream's remaining tail.
            available = current.count-next.count;
            if (!next.count) queued_=false;
            else if (!available) {mix_length_=next.count;mix_position_=0;}
          } else {mix_length_=desired;mix_position_=0;}
        } else if (!mix_length_) available -= fade_;
      }
      if (mix_length_) {
        uint32_t count = std::min({frames-done, mix_length_-mix_position_, current.count, next.count});
        if (!count) break;
        for (uint32_t f=0; f<count; ++f) {
          // Linear complementary gains: identical correlated input never clips.
          // Endpoints include the full outgoing and incoming samples.
          float b = mix_length_ > 1 ? float(mix_position_+f)/float(mix_length_-1) : 1.0f;
          for (uint32_t c=0;c<channels_;++c)
            dst[size_t(done+f)*channels_+c] = gain_ *
              ((1.0f-b)*sample(current,f,c) + b*sample(next,f,c));
        }
        consume(current,count);consume(next,count);mix_position_+=count;
        position_+=count;done+=count;
        if (mix_position_==mix_length_) {
          advance();
        }
      } else {
        uint32_t count=std::min(available,frames-done);
        if (!count) break;
        for (uint32_t f=0;f<count;++f) for(uint32_t c=0;c<channels_;++c)
          dst[size_t(done+f)*channels_+c]=gain_*sample(current,f,c);
        consume(current,count);position_+=count;done+=count;
      }
    }
    rendered_+=done;
    bool finished=ring_[active_].end && ring_[active_].count==0 && !queued_;
    if (!finished) underruns_+=frames-done;
    return done;
  }
  PcmSnapshot snapshot() {
    std::lock_guard<std::mutex> l(mutex_);PcmSnapshot s;
    s.active_slot=active_;s.queued=queued_;s.position_frames=position_;
    s.rendered_frames=rendered_;s.underrun_frames=underruns_;s.transitions=transitions_;
    for(uint32_t i=0;i<2;++i) {s.generation[i]=ring_[i].generation;s.buffered[i]=ring_[i].count;s.ended[i]=ring_[i].end;}
    s.finished=ring_[active_].end && ring_[active_].count==0 && !queued_;
    return s;
  }
};
}
