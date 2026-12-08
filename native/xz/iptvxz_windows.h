/* SPDX-License-Identifier: 0BSD
 * Windows userspace adaptation of upstream userspace/xz_config.h.
 * Heap-only Win7 API; no UCRT/VC runtime installation is required.
 */
#ifndef IPTV_XZ_WINDOWS_H
#define IPTV_XZ_WINDOWS_H
#define XZ_CONFIG_H
#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>
typedef void *HANDLE;
typedef void *HINSTANCE;
typedef void *LPVOID;
typedef uint32_t DWORD;
typedef int BOOL;
#define WINAPI __stdcall
#define TRUE 1
#define DLL_PROCESS_ATTACH 1
#define HEAP_ZERO_MEMORY 8
__declspec(dllimport) HANDLE WINAPI GetProcessHeap(void);
__declspec(dllimport) LPVOID WINAPI HeapAlloc(HANDLE heap,DWORD flags,size_t size);
__declspec(dllimport) BOOL WINAPI HeapFree(HANDLE heap,DWORD flags,LPVOID memory);
#include "xz.h"
void *memcpy(void *to, const void *from, size_t length);
void *memmove(void *to, const void *from, size_t length);
void *memset(void *to, int value, size_t length);
int memcmp(const void *a, const void *b, size_t length);
#define kmalloc_obj(type) HeapAlloc(GetProcessHeap(), 0, sizeof(type))
#define kfree(ptr) HeapFree(GetProcessHeap(), 0, (ptr))
#define vmalloc(size) HeapAlloc(GetProcessHeap(), 0, (size))
#define vfree(ptr) HeapFree(GetProcessHeap(), 0, (ptr))
#define memeq(a,b,size) (memcmp((a),(b),(size)) == 0)
#define memzero(buf,size) memset((buf),0,(size))
#define min(a,b) ((a)<(b)?(a):(b))
#define fallthrough __attribute__((__fallthrough__))
#define __always_inline inline __attribute__((__always_inline__))
static inline uint32_t get_unaligned_le32(const uint8_t *b)
{ return (uint32_t)b[0] | ((uint32_t)b[1]<<8) | ((uint32_t)b[2]<<16) | ((uint32_t)b[3]<<24); }
static inline uint32_t get_unaligned_be32(const uint8_t *b)
{ return ((uint32_t)b[0]<<24) | ((uint32_t)b[1]<<16) | ((uint32_t)b[2]<<8) | (uint32_t)b[3]; }
static inline void put_unaligned_le32(uint32_t value,uint8_t *b)
{ b[0]=(uint8_t)value;b[1]=(uint8_t)(value>>8);b[2]=(uint8_t)(value>>16);b[3]=(uint8_t)(value>>24); }
static inline void put_unaligned_be32(uint32_t value,uint8_t *b)
{ b[0]=(uint8_t)(value>>24);b[1]=(uint8_t)(value>>16);b[2]=(uint8_t)(value>>8);b[3]=(uint8_t)value; }
#define get_le32 get_unaligned_le32
#define get_be32 get_unaligned_be32
#endif
