/*
 * Embedded Operating Systems and Architecture course
 * Licensed under the MIT License. See LICENSE in the repository root.
 *
 * Contact: Stefano Di Carlo <stefano.dicarlo@polito.it>
 *
 * MPU set-up: see kernel/mpu.h.
 *
 * Region 0 lets tasks read and run FLASH (code and constants).
 * Region 1 lets a task read and write its own partition, nothing else.
 * Region 2 (loaded programs only, W^X): the code at the start of the
 * partition, read-only and executable, on top of region 1.
 * Any other access by a task raises a MemManage fault.
 */

#include <stdint.h>
#include "cmsdk.h"
#include "kernel/mpu.h"

void mpu_init( void )
{
    /* Region 0 = FLASH, from address 0, 4 MB = 2^22 bytes.
     * Read-only for everyone, and code may run from it (no XN). */
    MPU->RBAR = 0x00000000 | MPU_RBAR_VALID | 0;       /* = 0x00000010 */
    MPU->RASR = MPU_RASR_AP( MPU_AP_RO ) | MPU_RASR_C
              | MPU_RASR_SIZE( 22 ) | MPU_RASR_ENABLE; /* = 0x0602002B */

    /* Switch the MPU on. PRIVDEFENA: the kernel (privileged) keeps the
     * normal memory map, so only tasks are restricted. */
    MPU->CTRL = MPU_CTRL_ENABLE | MPU_CTRL_PRIVDEFENA;  /* = 5 */
    __asm volatile ( "dsb" ::: "memory" );  /* finish the writes ... */
    __asm volatile ( "isb" ::: "memory" );  /* ... before the next instruction */
}

/* The smallest power of two that is at least 256 bytes (the smallest
 * region that can be split in sub-regions) and at least n. */
static uint32_t code_region_size( uint32_t n )
{
    uint32_t r = 256;
    while ( r < n )
        r <<= 1;
    return r;
}

uint32_t mpu_code_size( uint32_t code_end )
{
    if ( code_end == 0 || code_end > 4096 )
        return 0;
    /* One region covers the code, split in 8 equal sub-regions that can be
     * switched off one by one. The code covers the first few of them. */
    uint32_t sub = code_region_size( code_end ) / 8;
    return ( code_end + sub - 1 ) / sub * sub;
}

void mpu_set_task_region( uint32_t base, uint32_t size, int executable,
                          uint32_t code_size )
{
    /* The SIZE field holds log2(size) - 1. __builtin_ctz counts the
     * trailing zero bits, which is log2 of a power of two.
     * Example: 4096 = 2^12, so SIZE = 11. */
    uint32_t log2_size = __builtin_ctz( size );

    /* Region 1 = the task's partition: read-write for everyone, but
     * never executable (XN). base must be a multiple of size. */
    MPU->RBAR = base | MPU_RBAR_VALID | 1;              /* 4 KB at 0x20000000: 0x20000011 */
    MPU->RASR = ( executable ? 0u : MPU_RASR_XN )
              | MPU_RASR_AP( MPU_AP_FULL_RW )
              | MPU_RASR_S | MPU_RASR_C
              | MPU_RASR_SIZE( log2_size ) | MPU_RASR_ENABLE; /* 4 KB: 0x13060017 */

    MPU->RBAR = base | MPU_RBAR_VALID | 2;
    if ( code_size == 0 )
    {
        /* No separate code area (the shell and the idle task): region 2
         * must be off, or the previous program's code would stay visible. */
        MPU->RASR = 0;
    }
    else
    {
        /* Region 2 = the code, at the start of the partition: read-only
         * for the task (the kernel may still write it), and executable
         * (no XN). It is a power-of-two region (code_region_size), and
         * the sub-regions beyond the code are switched off, so there region
         * 1 applies again: read-write, not executable. Example: code_size
         * 1280 -> a 2 KB region of eight 256-byte sub-regions, the first
         * five on, SRD = 0xE0. */
        uint32_t region = code_region_size( code_size );
        uint32_t used = ( code_size + region / 8 - 1 ) / ( region / 8 );
        uint32_t off = ( 0xFFu << used ) & 0xFFu;
        MPU->RASR = MPU_RASR_AP( MPU_AP_PRIV_RW_USER_RO )
                  | MPU_RASR_S | MPU_RASR_C
                  | MPU_RASR_SRD( off )
                  | MPU_RASR_SIZE( __builtin_ctz( region ) ) | MPU_RASR_ENABLE;
    }
    __asm volatile ( "dsb" ::: "memory" );
    __asm volatile ( "isb" ::: "memory" );
}
