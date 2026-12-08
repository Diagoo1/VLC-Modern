/* SPDX-License-Identifier: 0BSD
 * Freestanding byte routines. Volatile stores prevent compiler loop idioms
 * from recursively introducing the CRT functions being implemented here.
 */
#include <stddef.h>
#include <stdint.h>
void *memcpy(void *to,const void *from,size_t length)
{
    volatile unsigned char *d=(volatile unsigned char *)to;
    const unsigned char *s=(const unsigned char *)from;
    for (size_t i=0;i<length;++i) d[i]=s[i];
    return to;
}
void *memmove(void *to,const void *from,size_t length)
{
    volatile unsigned char *d=(volatile unsigned char *)to;
    const unsigned char *s=(const unsigned char *)from;
    if ((uintptr_t)d < (uintptr_t)s) for (size_t i=0;i<length;++i) d[i]=s[i];
    else while (length != 0) { --length;d[length]=s[length]; }
    return to;
}
void *memset(void *to,int value,size_t length)
{
    volatile unsigned char *d=(volatile unsigned char *)to;
    for (size_t i=0;i<length;++i) d[i]=(unsigned char)value;
    return to;
}
int memcmp(const void *a,const void *b,size_t length)
{
    const unsigned char *x=(const unsigned char *)a,*y=(const unsigned char *)b;
    for (size_t i=0;i<length;++i) if (x[i]!=y[i]) return (int)x[i]-(int)y[i];
    return 0;
}
