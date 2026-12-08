#pragma once
#include <stdint.h>
// Little-endian IPC over inherited anonymous pipes, not a listening socket.
// Every record is bounded and versioned; no URLs or credentials in argv/logs.
namespace dh {
constexpr uint32_t magic=0x564c4348,maximum_payload=65536;
enum Op:uint16_t {open=1,pause=2,seek=3,volume=4,mute=5,rate=6,stop=7,
  audio_track=8,subtitle_track=9,subtitle_file=10,close=11,
  ready=100,state=101,error=102,tracks=103};
#pragma pack(push,1)
struct Header {uint32_t magic;uint16_t version,operation;uint32_t bytes,sequence;};
struct State {
  int32_t state;int64_t time_ms,length_ms;float rate;int32_t volume;
  uint32_t muted,seekable;int32_t audio_track,subtitle_track;
  uint32_t audio_count,subtitle_count;int32_t last_error;
};
struct Ready {uint32_t version,pointer_bytes,capabilities;};
#pragma pack(pop)
static_assert(sizeof(Header)==16,"IPC header");
static_assert(sizeof(State)==56,"IPC snapshot");
// open payload: Int64 start_ms followed by five UTF8 strings, each uint32 byte
// length + bytes: source,user_agent,referrer,audio_slave,output_device.
// Unsupported slave / passthrough / arbitrary header requests are rejected by
// the controller BEFORE creating an open payload.
}
