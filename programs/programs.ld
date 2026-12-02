ENTRY(_start)

MEMORY
{
    /* Programs are linked at address 0 and must fit within the 3072 bytes reserved for code, data, and BSS */
    PROG_RAM (rwx) : ORIGIN = 0x00000000, LENGTH = 3072
}

SECTIONS
{
    .text :
    {
        *(.text*)
        *(.rodata*)
    } > PROG_RAM

    /* W^X (B2): the kernel makes the code (.text and .rodata, above) read-only
     * and executable and everything after it read-write and never executable.
     * The MPU can only split the slot in steps of 32 to 512 bytes
     * (kernel/mpu.c, mpu_code_size), so the data starts on a 512-byte boundary,
     * which is a multiple of every such step. The alignment is written on
     * the section itself: a separate `. = ALIGN(512);` line is ignored for a
     * section placed with `> PROG_RAM`. */
    .data ALIGN(512) :
    {
        *(.data*)
    } > PROG_RAM

    .bss :
    {
        *(.bss*)
        *(COMMON)
    } > PROG_RAM

    /DISCARD/ :
    {
        *(.ARM.exidx*)
        *(.ARM.extab*)
        *(.eh_frame*)
        *(.comment)
        *(.note*)
    }
}
