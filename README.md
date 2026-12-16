# Scratch-OS: loading and running programs (Big version)

This project extends the course's scratch-OS (ARM Cortex-M3, QEMU board
`mps2-an385`). Programs are built separately from the kernel, packed into one
read-only image, and loaded into RAM only when the user runs them from a small
shell. The task is defined in [assignment.md](assignment.md).

```text
scratch> run print_plain
loader: print_plain slot=0 base=0x20002000 id=4
print_plain: hello from a loaded program
program print_plain exited
scratch>
```

## 1. Prerequisites

| Tool | Version used |
|---|---|
| `arm-none-eabi-gcc` (Arm GNU Toolchain) | 15.3.Rel1 |
| `qemu-system-arm` | 8.2.2 |
| `python3` (standard library only) | 3.12 |
| GNU `make` | 4.3 |

`arm-none-eabi-gcc` and `qemu-system-arm` must be on the `PATH`. The project was
developed on Ubuntu under WSL2 and tested in QEMU only, not on real hardware.

## 2. Build and run

Run all commands from the repository root.

| Command | Result |
|---|---|
| `make` | the kernel `build/scratch-os.axf` (and `build/output.map`), the programs, and the image `build/fs.img` |
| `make programs` | one ELF per program, `build/programs/<name>.elf` |
| `make image` | the same as `make` |
| `make run` | builds what is missing or out of date, then boots the kernel in QEMU with `build/fs.img` |
| `make debug` | like `make run`, but paused, with a GDB server on port 1234 |
| `make test` | runs the official test suite (section 3) |
| `make clean` | removes `build/` |

`make` rebuilds what changed, including objects whose headers changed. After
removing a program or changing build options (such as `QUANTUM`), run
`make clean` first, so no old file stays in `build/` or in the image.

To build and start the system:

```bash
make run
```

Stop QEMU with `Ctrl-C`.

The programs are linked with `--no-warn-rwx-segments`. Code and data are in one
ELF segment, so the linker would warn that it is read/write/execute. The
protection is set by the MPU when the program is loaded (section 5), not by the
ELF segment.

### Shell commands

| Command | Meaning |
|---|---|
| `help` | list the commands |
| `ls` | list the programs in the image |
| `run <name>` | load a program, run it and wait until it ends |

## 3. Test

The official test kit is in [test-kit/](test-kit/). To run it:

```bash
make test
```

Expected last line: `SUMMARY suite=big passed=14 failed=0 total=14`.

Run it on Linux or WSL: `run_tests.py` reads QEMU's output with POSIX pipe
polling, which does not work with Python on native Windows. The kit is the
official one, updated after the 2026-11-11 announcement: `wx_write_code` accepts
any even fault address inside slot 0, because that address depends on where the
build places `main`.

The tests need their own image, which also contains broken files. `make test`
builds the kernel and the programs, makes that image with
`test-kit/big/generate_fixtures.py` in `build/test-kit/big/fs.img`, and runs
`test-kit/run_tests.py --suite big` on it. `print_plain` is passed first,
because the generator makes the broken files (`bad_magic`, `bad_header`,
`too_large`, `bad_reloc`, `bad_rel_type`, `truncated_elf`) from it.

## 4. Design

```text
on the PC:    programs/*.c --(Makefile, programs.ld)--> *.elf
              *.elf --(tools/mkimage.py)--> build/fs.img

on the board: QEMU places fs.img in FLASH at 0x00200000
              shell --svc 11..14--> kernel --> image lookup --> loader --> new task
```

### Files

| File | Role |
|---|---|
| `src/shell.c` | the shell task |
| `kernel/syscall.c` | system calls 11 to 13 and the ELF loader (`load_elf`) |
| `kernel/image.c`, `image.h` | checks and searches the image |
| `kernel/mpu.c`, `mpu.h` | memory protection |
| `programs/start.c`, `programs.ld` | program startup code and linker script |
| `programs/*.c` (other than `start.c`) | the programs (sources from the test kit) |
| `tools/mkimage.py` | host tool that builds the image |

### Memory map

| Address range | Size | Use |
|---|---:|---|
| `0x00000000` | in 4 MiB FLASH | kernel and shell code |
| `0x00200000` | up to 2 MiB | the image, `fs.img` |
| `0x20000000`-`0x20000fff` | 4 KiB | shell stack and data |
| `0x20001000`-`0x20001fff` | 4 KiB | idle task |
| `0x20002000`-`0x20005fff` | 4 x 4 KiB | program slots 0 to 3 |

In a slot, code, data and BSS use the lower 3072 bytes. The stack uses the upper
1024 bytes and grows down.

### Building a program

Each `programs/<name>.c` becomes its own freestanding ELF:

- it has its own copy of `start.c`, `lib/printf.c`, `lib/format.c` and
  `lib/syscalls.s`, so it shares no code with the kernel;
- it is linked at address 0 with `--emit-relocs`, so the ELF keeps the
  relocation records the loader needs;
- `_start` calls `main()` and then `sys_exit()`, so returning from `main` ends
  the program like `sys_exit()`;
- `.data` starts on a 512-byte boundary, so code and data can be protected
  separately.

To add a program, create `programs/<name>.c` with a `main()` and run
`make image`. The name has 1 to 15 characters from `A-Z a-z 0-9 _ -`.

### Image format (IMG1) and host tool

The format is the one in `assignment.md` 6.1: a 20-byte header (magic `IMG1`,
version 1, image size, count, directory offset), one 24-byte directory entry per
program (16-byte name, offset, size), then the files. All numbers are 32-bit
little-endian. In the Big version the files are the ELFs, unchanged.

```text
python3 tools/mkimage.py image OUTPUT NAME=PROGRAM.elf [NAME=PROGRAM.elf ...]
```

The tool puts the directory at byte 20 and keeps the files in command-line order,
each starting at a multiple of 4. It refuses bad or duplicate names, unreadable
files, files under 40 bytes, more than 32 files, an image over 2 MiB and an
output it cannot write. It then prints `mkimage.py: error: ...` and exits with
status 2. A name may start with `-` (for example `-demo=demo.elf`): every
argument after `OUTPUT` is read as `NAME=FILE`.

The kernel reads the image where it is and never copies it. The image is in
FLASH and never changes, so the kernel checks the header and the whole directory
once, the first time a system call needs it, and keeps the result.

### Loading a program (system call 13)

1. Check the name pointer: inside the caller's partition or FLASH, with a NUL
   within 16 bytes.
2. Check the image and find the name.
3. Take the first free slot, in the order 0, 1, 2, 3.
4. Check the whole ELF before writing anything to the slot:
   - 32-bit little-endian ARM executable, all tables inside the file and on a
     4-byte boundary;
   - loadable segments inside the file and inside 3072 bytes, starting at
     address 0, not overlapping;
   - no dynamic linking (`PT_DYNAMIC`, `PT_INTERP` or `SHT_DYNAMIC`);
   - no `RELA`; in loaded sections only `R_ARM_ABS32`, `R_ARM_THM_CALL` and
     `R_ARM_THM_JUMP24` (any other type prints
     `loader: unsupported relocation type <type>`), each with a symbol defined
     in a loaded section of a real symbol table and a site inside its own
     section; branches only in code; no `R_ARM_ABS32` site twice;
   - every loaded section lies inside a loadable segment, at the same file
     position as the segment's copy of it, and BSS lies after the segment's
     file content;
   - code and data can be protected separately, and the entry point is a Thumb
     address inside the code and inside a loadable segment.
5. Zero the 3072-byte program area, copy the segments, and add the slot address
   to every `R_ARM_ABS32` word.
6. Create the task with `task_program_create()` and record the size of its code
   for the MPU.

The call returns the task id, or -1 (bad name pointer or image), -2 (not found),
-3 (no free slot) or -4 (bad program file).

The checks do a bounded amount of work, whatever the counts in the file: a
3072-entry table records which segment covers each byte of the program area
(and finds overlapping segments while it is filled), and a 768-bit table marks
the words already patched by an `R_ARM_ABS32`. No check searches all program
headers for every record or compares records pairwise. The image is not copied
and nothing is allocated at run time.

## 5. Memory protection (MPU)

| Region | Covers | Unprivileged access |
|---|---|---|
| 0 | FLASH, 4 MiB (from the base) | read, execute |
| 1 | the partition of the running task | read, write, no execute |
| 2 | loaded programs only: the code at the start of the slot | read, execute, no write |

Where regions overlap, the higher number wins, so a program's code is read-only
and everything else in its slot is never executable (W^X). Region 2 is off for
the shell and the idle task. Only the kernel keeps the default memory map
(`PRIVDEFENA`), so a program cannot reach other slots, kernel RAM or
peripherals.

An MPU region has a power-of-two size. Region 2 is the smallest such region (at
least 256 bytes) that holds the code, and its unused eighths are switched off
(sub-region disable). The code size is therefore rounded up to 32 to 512 bytes,
which is why `.data` is aligned to 512 bytes (`mpu_code_size` in
`kernel/mpu.c`). The regions are rewritten at every task switch.

The kernel also checks the pointers given to system calls. It reads only from
the caller's partition or FLASH. It writes (system calls 8 and 12) only into the
writable part of the caller's partition, never into its code, so a program
cannot change its own code through the kernel. For a loaded program these two
calls therefore return `-1` for a destination inside its code area, although that
area is in its partition: the assignment's W^X rule says "a program cannot
overwrite its own code" (section "Memory protection and W^X"), and a kernel write
on the program's behalf would bypass the MPU.

## 6. Use of the given life-cycle code

- The shell is configured by `task_project_configure()` in `src/shell.c`, which
  calls `task_configure_shell()` with the linker symbols of the shell partition.
- The loader calls `task_program_create()` only after a program has been loaded
  completely. A failed load changes no slot.
- The shell waits with system call 14. Return, `sys_exit()` and recoverable
  faults are handled by the given code, which frees the slot and wakes the
  waiting tasks.

Changes to the given code, as allowed for the Big version:

| File | Change |
|---|---|
| `kernel/task.h` | new field `code_size` in the task record |
| `kernel/task.c` | the two MPU calls pass `code_size` |
| `kernel/mpu.c`, `mpu.h`, `include/cmsdk.h` | region 2 for the code |
| `kernel/syscall.c` | system calls 11 to 13 added; system call 8 now refuses an address inside program code |

The fault handling, the exception entry code, the linker script of the kernel,
the drivers and `lib/` are unchanged.

## 7. Known limits

- A program's code, data and BSS must fit in 3072 bytes. This includes up to
  511 bytes of padding between code and data.
- The loader refuses a program whose writable sections (`.data`, `.bss`) start
  inside the MPU code area, that is below the end of the code rounded up as in
  section 5. Programs built with this `Makefile` meet this rule, because
  `programs/programs.ld` starts `.data` on a 512-byte boundary. An ELF linked
  without that alignment, with data right after the code, is refused with
  `error: program cannot be loaded`: its code and data could not be protected
  separately (B2).
- **Stack overflow can stop the system.** The stack has 1024 bytes and no guard
  below it: a deeper stack first overwrites the program's own data and BSS,
  without any fault. A store that reaches the read-only code is a normal
  recoverable MemManage fault. But if the processor cannot save the exception
  frame there (a stacking fault), the given fault code prints
  `<kind>: unrecoverable CFSR=... HFSR=...` and halts, as the assignment
  requires for stacking faults. Which of the two happens depends on where and
  when the stack crosses into the code. Other slots stay protected by the MPU.
- Only the three relocation types listed above are supported, and a program ELF
  must have section headers (the code is found from the section flags).
- At most 32 programs and 2 MiB. The programs are built with debug information,
  about 40 KB each in the image.
- The shell polls the UART, so the processor does not sleep at the prompt.
- There is no line editing (not required). A line stores at most 31 characters.

## 8. Demo procedure

The test image from section 3 contains both good and broken programs, so it
shows everything. First run `make test` (section 3), which makes that image,
then start QEMU with it:

```bash
make test
```

```bash
make run IMAGE=build/test-kit/big/fs.img
```

| Step | Type at the prompt | What it shows |
|---|---|---|
| 1 | `help`, then `ls` | the shell and the 15 files in the image |
| 2 | `run print_plain` | normal loading, in slot 0 |
| 3 | `run nonzero_slot` | relocation in another slot: it starts `thumb_ptr` in slot 1 |
| 4 | `run global_state` | data, BSS and constants are correct after relocation |
| 5 | `run bad_magic`, `run truncated_elf`, `run bad_rel_type` | bad input is refused and the shell keeps working |
| 6 | `run kernel_store` | fault recovery: the program is stopped, the slot freed |
| 7 | `run wx_write_code`, `run wx_exec_data` | W^X: code cannot be written, data cannot be run |
| 8 | `run print_plain` | the system still works |

Expected output of the important steps (task ids depend on what was run before;
these are for the order above):

```text
scratch> run nonzero_slot
loader: nonzero_slot slot=0 base=0x20002000 id=8
nonzero_slot: starting thumb_ptr
loader: thumb_ptr slot=1 base=0x20003000 id=5
thumb_function_pointer: thumb=1 result=42
program thumb_ptr exited
nonzero_slot: child status=0
program nonzero_slot exited
scratch> run bad_rel_type
loader: unsupported relocation type 3
error: program cannot be loaded
scratch> run kernel_store
loader: kernel_store slot=0 base=0x20002000 id=16
kernel_store: writing 0x20000000
MemManage in loaded program: CFSR=0x82 address=0x20000000
program kernel_store faulted
scratch> run wx_write_code
loader: wx_write_code slot=0 base=0x20002000 id=20
wx_write_code: storing into code
MemManage in loaded program: CFSR=0x82 address=0x20002280
program wx_write_code faulted
scratch> run wx_exec_data
loader: wx_exec_data slot=0 base=0x20002000 id=24
wx_exec_data: jumping into data
MemManage in loaded program: CFSR=0x1
program wx_exec_data faulted
```
