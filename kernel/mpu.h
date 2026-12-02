/*
 * Embedded Operating Systems and Architecture course
 * Licensed under the MIT License. See LICENSE in the repository root.
 *
 * Contact: Stefano Di Carlo <stefano.dicarlo@polito.it>
 *
 * The MPU (Memory Protection Unit): the hardware that decides which
 * addresses unprivileged code may touch. The kernel uses three regions:
 *   region 0: all of FLASH, read-only for tasks (code and constants);
 *   region 1: the partition of the task that runs now, read-write (and
 *             never executable, unless the task asks for `executable`);
 *   region 2: only for a loaded program (big version, B2: W^X): the code
 *             at the start of its partition, read-only and executable. It
 *             sits on top of region 1 (the higher number wins), so code
 *             can be run but not written, and data and stack can be
 *             written but not run.
 * Everything else is off limits to tasks. The kernel (privileged) keeps
 * the normal full memory map.
 */
#ifndef MPU_H
#define MPU_H

#include <stdint.h>

/* Set up region 0 (FLASH) and switch the MPU on. Called once by main(). */
void mpu_init( void );

/* How many bytes at the start of a partition the MPU can protect as code
 * for a program whose code ends at code_end: code_end rounded up to a
 * multiple of one eighth of the smallest power-of-two region (at least
 * 256 bytes) that holds it, i.e. 32 to 512 bytes. The data of the program
 * must start at or after this address. Returns 0 if code_end is 0 or does
 * not fit in 4 KiB. */
uint32_t mpu_code_size( uint32_t code_end );

/* Point region 1 at the partition [base, base + size).
 * size must be a power of two (at least 32), and base a multiple of
 * size. If code_size is not 0 (a value from mpu_code_size), the first
 * code_size bytes of the partition are made read-only and executable
 * (region 2) and the rest of the partition is never executable; if it is
 * 0, region 2 is switched off and `executable` decides about the whole
 * partition. Called by the kernel at every task switch. */
void mpu_set_task_region( uint32_t base, uint32_t size, int executable,
                          uint32_t code_size );

#endif /* MPU_H */
