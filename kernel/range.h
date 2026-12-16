/*
 * Overflow-safe address range check, shared by the system calls
 * (kernel/syscall.c) and the image reader (kernel/image.c).
 */
#ifndef KERNEL_RANGE_H
#define KERNEL_RANGE_H

#include <stdint.h>

/* Is [p, p + len) fully inside [start, end)?
 * Written as `len <= end - p` so that p + len can never wrap around. */
static inline int in_range( uint32_t p, uint32_t len, uint32_t start, uint32_t end )
{
    return p >= start && p <= end && len <= end - p;
}

#endif
