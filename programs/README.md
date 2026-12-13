# Programs

Each `.c` file here, except `start.c` (the startup code), is one program.
`make programs` builds it into `build/programs/<name>.elf`, and `make image`
packs all of them into `build/fs.img` under the name `<name>` (1 to 15
characters: `A-Z a-z 0-9 _ -`). `programs.ld` is their linker script.

The sources come from the official [test kit](../test-kit/). Three of them have
a shorter name here, because the tests use these names: `global_state.c`
(`globals_bss_const.c`), `thumb_ptr.c` (`thumb_function_pointer.c`) and
`nonzero_slot.c` (`nonzero_slot_relocation.c`).
