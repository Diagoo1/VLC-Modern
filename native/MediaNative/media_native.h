#pragma once
#include <stdint.h>
#ifdef _WIN32
#include <windows.h>
#define MN_API extern "C" __declspec(dllexport)
#define MN_CALL __cdecl
#else
#define MN_API extern "C"
#define MN_CALL
#endif
#pragma pack(push,8)
struct MN_AudioInfo { uint32_t size, rate, channels, capacity_frames, fade_frames, format_bits, channel_mask; };
struct MN_AudioSnapshot {
  uint32_t size, active_slot, generation[2], queued, transitions;
  uint64_t position_frames, rendered_frames, underrun_frames;
  uint32_t buffered[2], ended[2], finished, error;
};
struct MN_DecoderProbe {
  uint32_t size, codec, bits, width, height, supported, configuration_count;
  int32_t result;
  uint32_t feature_level, vendor_id, device_id;
  wchar_t adapter[128];
};
struct MN_SmtcUpdate {
  uint32_t size, state, can_seek, can_next, can_previous;
  int64_t position_ms, duration_ms;
  const wchar_t* title;
  const wchar_t* artist;
  const wchar_t* album;
  const wchar_t* artwork;
};
struct MN_SmtcCommand {uint32_t size, command;int64_t value;};
#pragma pack(pop)
static_assert(sizeof(MN_AudioInfo)==28,"audio info ABI");
static_assert(sizeof(MN_AudioSnapshot)==72,"audio snapshot ABI");
static_assert(sizeof(MN_DecoderProbe)==300,"decoder probe ABI");
static_assert(sizeof(MN_SmtcCommand)==16,"SMTC command ABI");
static_assert(sizeof(MN_SmtcUpdate)==(sizeof(void*)==8?72:56),"SMTC update ABI");
// Exact ABI version and architecture are checked by the Delphi loader.
MN_API uint32_t MN_CALL mn_abi();
MN_API uint32_t MN_CALL mn_sizeof(uint32_t structure);
// Open/pump/close on ONE owned worker. Push/end/prepare/snapshot are thread-safe.
MN_API void* MN_CALL mn_audio_open(const wchar_t* endpoint,uint32_t fade_ms,MN_AudioInfo* info,int32_t* error);
MN_API int32_t MN_CALL mn_audio_pump(void* audio,uint32_t timeout_ms);
MN_API void MN_CALL mn_audio_close(void* audio);
MN_API uint32_t MN_CALL mn_audio_prepare(void* audio,uint32_t slot,uint32_t generation);
MN_API uint32_t MN_CALL mn_audio_push(void* audio,uint32_t slot,uint32_t generation,const float* data,uint32_t frames);
MN_API void MN_CALL mn_audio_end(void* audio,uint32_t slot,uint32_t generation);
MN_API void MN_CALL mn_audio_pause(void* audio,uint32_t paused);
MN_API void MN_CALL mn_audio_volume(void* audio,float gain);
MN_API uint32_t MN_CALL mn_audio_snapshot(void* audio,MN_AudioSnapshot* snapshot);
// Creates an actual decoder at requested dimensions/format on the default
// hardware adapter. No software/WARP fallback and no claim about LibVLC's choice.
MN_API int32_t MN_CALL mn_decoder_probe(MN_DecoderProbe* probe);
// SMTC routines other than poll must run on the same owned worker. No WinRT
// imports are linked: absent Windows 10 APIs return unavailable on Windows 7.
MN_API void* MN_CALL mn_smtc_open(uintptr_t hwnd,int32_t* error);
MN_API int32_t MN_CALL mn_smtc_update(void* smtc,const MN_SmtcUpdate* update);
MN_API uint32_t MN_CALL mn_smtc_poll(void* smtc,MN_SmtcCommand* command);
MN_API void MN_CALL mn_smtc_close(void* smtc);
