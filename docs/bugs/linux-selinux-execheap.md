# Linux: no heap growth under SELinux, no start under Docker's default seccomp

**Status:** FIXED. x86-64 on 2026-12-08 (#86, new seed), verified on an
SELinux-enforcing host the same day. arm64, riscv64, i386 and 32-bit ARM
on 2026-12-09, with new arm64 and riscv64 seeds; that change also fixes a
start-up failure the x86-64 fix had introduced for builds that link
libX11 1.8 ·
**Severity:** high · **Issue:** #85, blocks #77 ·
**Area:** `pop/extern/lib/c_core.c` (`_pop_brk`, `pop_break_preinit`,
`linux_setper`, `get_ext_mem_block`), `pop/src/syscomp/*/sysdefs.p` ·
**Platform:** Linux, every architecture

## What it looked like

On an SELinux-enforcing host (AlmaLinux 9.5, `selinuxuser_execheap` off,
the default for the RHEL and Fedora family) the x86-64 seed corepop ran
small expressions but faulted the first time its heap grew, on the host and
in any container:

```
$ echo 'vars x = initv(20000); length(x) =>' | ./corepop
<<<<<<< Access Violation: PC = 000000000053AAA4, Addr = 00000000007AD000,
	Code = 2 >>>>>>>
```

`make all` died the same way in `stamp_popc`, so Poplog could not be built
or run there at all.

Separately, under Docker's default seccomp profile (any `docker run`
without options, and every `RUN` step of `docker build`, which takes no
seccomp option), it could not start:

```
WARNING: Couldn't re-execute Poplog with the proper personality flags (maybe /proc isn't mounted?). Trying to continue anyway.
<<<<<<< Access Violation: PC = 000000001C451160, Addr = 000000001C451160,
	Code = 2 >>>>>>>
```

i386 did the same under Docker (the warning, then `Segmentation fault`).
arm64 printed the warning too.

## Cause

The Pop heap was the program break. On x86-64, i386, arm64 and 32-bit ARM,
`linux_setper` set two personality flags at start-up: `ADDR_NO_RANDOMIZE`,
re-executing itself so the break started at the same address every run
(saved images hold absolute heap addresses), and `READ_IMPLIES_EXEC`, so
that pages the break gained were executable (Poplog generates code into its
heap). riscv64 never called it: its kernel makes the break executable
anyway, and every riscv64 command was run under `setarch -R` instead.

**SELinux.** One page above the user stack is locked `PROT_NONE`, so that
popping an empty stack faults. Each time the break moves, the old page is
unlocked with `mprotect(..., READ|WRITE|EXEC)` and a new one locked
(`FREE_LIM_PAGE` / `LOCK_LIM_PAGE`, `getstore.p`). SELinux checks
`execheap` when an `mprotect` adds exec to a page of the brk heap that does
not already have it. Ordinary heap pages never need the check, because the
break hands them out already executable. The guard page lost exec when it
was locked, so unlocking it is the one call that asks for it back, and the
one SELinux refuses. `Set_mem_prot` discards the result, so the page stayed
locked and the next write to the grown heap hit it. Traced with the same
seed on an x86-64 host without SELinux:

```
brk(0x7ae000)                           = 0x7ae000
mprotect(0x7ad000, 4096, PROT_NONE)     = 0
mprotect(0x7ad000, 4096, PROT_READ|PROT_WRITE|PROT_EXEC) = 0   <- refused under SELinux
```

`0x7AD000` is the address that faulted on the SELinux host, and `Code = 2`
(`SEGV_ACCERR`) is a protection fault on a mapped page, not an unmapped one.
The guard page works the same way on every architecture.

**Docker.** The default seccomp profile allows `personality(2)` only for
0x0, 0x8, 0x20000, 0x20008 and 0xffffffff. `linux_setper` asks for 0x40000
and then 0x440000, so both are refused; without `READ_IMPLIES_EXEC` the
break is not executable and the first generated code faults with PC equal
to the fault address. The warning's guess about `/proc` is wrong in this
case. `setarch -R` is refused for the same reason, so riscv64 could not
run its saved images in a container either.

## Fix

Every Linux target now takes its heap the way the Cygwin port does: a fixed
anonymous reserve, mapped `PROT_NONE` with `MAP_FIXED_NOREPLACE` and opened
with `mprotect` as the emulated break rises. Lowering it maps fresh
inaccessible pages over the top, so memory is returned and reads zero if
the break rises again, as with `brk(2)`. `GET_REAL_BREAK`/`SET_REAL_BREAK`
in each `sysdefs.p` call `_pop_sbrk`/`_pop_brk`.

| targets | reserve |
| --- | --- |
| 64-bit (x86-64, arm64, riscv64) | `0x10000000`–`0x70000000`, 1.5 GB |
| 32-bit (i386, ARM) | `0x10000000`–`0x30000000`, 512 MB |

- The range is below 2 GB because every backend had its heap there when the
  heap was the break of a non-PIE executable, and the x86-64 backend
  depends on it. The 32-bit range is clear of the randomised break (within
  32 MB of the executable), of the legacy mmap base at 1 GB, and of
  qemu-user's 32-bit ARM layout, which puts the stack just under 1 GB: a
  768 MB reserve ending at 1 GB could not be mapped there.
- The grain is the kernel's page size (4 KB, 16 KB on the Raspberry Pi 5,
  64 KB on some arm64 servers), which `mprotect` needs.
- Making anonymous memory executable is SELinux `execmem`, which ordinary
  user and container domains have; `execheap` is never needed, guard page
  included.
- The address is fixed by the reserve, not by the personality, so
  `linux_setper` does nothing and no personality call is made. riscv64
  needs no `setarch -R`.

Two consequences had to be handled.

**The real break starts inside the reserve.** With randomisation on, the
kernel starts the program break anywhere in the first 1 GB after a 64-bit
executable (`arch_randomize_brk`), which about half the time is inside the
reserve. Poplog's own `malloc`, used by C libraries, took its blocks only
from `sbrk`, which then cannot grow: PCRE2 failed with "failed to allocate
heap memory" in half of all runs. `get_ext_mem_block` now falls back to
`mmap` when `sbrk` fails, as glibc's `malloc` does.

**Something can get there first.** Shared-library initialisers run before
`main`, and some allocate. libX11 1.8 and later calls `XInitThreads` from
its constructor, which calls `malloc`; Poplog's `malloc` took a page from
`sbrk`, at the randomised break, usually inside the reserve, and the
reservation then failed:

```
Poplog: cannot reserve the heap region at 0x10000000
```

On riscv64 with X linked that happened in four starts of five. It affected
the x86-64 change as merged in #86 too: in a Debian trixie container
(libX11 1.8.12), `./configure && make all` with X failed at
`startup.psv`. The x86-64 checks had used `--with_no_x` or Ubuntu 22.04,
whose libX11 1.7.5 has no such constructor, and the seed links only libc,
so neither caught it. The reserve is now claimed from the executable's
`.preinit_array` (`pop_break_preinit`), which runs before every library
initialiser. After that, an `sbrk` that would grow into the reserve fails
and the `mmap` fallback takes over. `libpop.a` is only ever linked into
executables, which matters because a shared library may not have a
`.preinit_array`.

## Verified

**x86-64**, Ubuntu 22.04 (kernel 6.8, no SELinux), 2026-12-08:

- Built from the old seed, `tools/test-libs.sh` passed all 20 suites in
  three runs, interleaved with three runs of unpatched `dev` that also
  passed.
- PCRE2 search, 20 runs with randomisation on: 20 pass. Before the `mmap`
  fallback, 10 of 20 failed.
- Under Docker's default seccomp (Debian trixie, no `--security-opt`): heap
  growth, compiled procedures, a 300 000-element list, GC, the `pop11`
  saved image, and `STACK EMPTY` on an empty pop. The old seed faults
  there as described above.
- The new seed (`nix/seeds/corepop-x86_64-linux`, sha256 `ef2a960f`) was
  built in an Ubuntu 18.04 container from a clean checkout of `684904c`,
  bootstrapped from the old seed, and needs only `GLIBC_2.15`. Run under
  Docker's default seccomp in Debian trixie, AlmaLinux 9 and Ubuntu 18.04
  containers, it grows its heap, compiles, and reports `STACK EMPTY`.
- A fresh tree bootstrapped from the new seed: `make all`, all 20 suites,
  `poplibr -ld` listing today's dates, and `tools/ci/build-and-verify.sh`
  OK (packaging, sandbox install, skill, MCP and LSP smoke tests).

On the SELinux-enforcing host from #85 (AlmaLinux 9.5, kernel
5.14.0-611.54.3.el9_7, `selinuxuser_execheap` off, Docker 29.10.0, Debian
trixie container), 2026-12-08, at `fe6765f`:

- On the host itself (`unconfined_t`), the new seed answers `1+1=>` and
  `initv(20000)`, the expression that faulted before.
- In Docker with no `--security-opt`: the same two checks;
  `./configure --with_no_x && make all` exits 0 with no access violation;
  the built system loads `jsonrpc`, makes a 300 000-element vector, runs
  `sysgarbage()`, and makes a 2 000 000-element vector after `popmemlim` is
  raised; Prolog evaluates `X is 6*7`.
- No personality warning and no SELinux denial.

`tools/test-libs.sh` was not run on that host.

At the final commit (`24e2faa`), on the same host, from the new seed:
`build-and-verify.sh` OK and `tools/test-libs.sh` 20 of 20, twice.

**x86-64 with X**, Debian trixie container (libX11 1.8.12) on the Ubuntu
host, 2026-12-09: `dev` as merged in #86 fails `make all` as above; this
change builds, and `pop11` starts in 20 runs of 20.

**arm64**, Raspberry Pi 5 (DietPi, Debian 13, kernel 6.18, 16 KB pages):

- The old seed runs with personality `0x440000` and its heap in the break.
  The new engine runs with personality `0` and its heap at `0x10000000`,
  the unused rest of the reserve inaccessible.
- `tools/ci/build-and-verify.sh` from the old seed, then
  `tools/test-libs.sh` 20 of 20 in three runs on the final engine.
- New seed `corepop-aarch64-linux`, sha256 `66f18909`, built in an Ubuntu
  22.04 arm64 container under qemu on the x86-64 host (a build on the Pi
  needed `GLIBC_2.38`, for `__isoc23_strtol`), needs `GLIBC_2.34` like the
  seed it replaces. On the Pi it runs with personality `0` and its heap in
  the reserve; a fresh tree bootstrapped from it passes
  `build-and-verify.sh` and 20 of 20 suites; `sys_file_stat` gives the
  right size and today's mtime; `poplibr -ld` lists today.

**riscv64**, StarFive VisionFive (machine1, Ubuntu 24.04, kernel 6.5):

- With X linked and randomisation on, before `pop_break_preinit`, the new
  engine failed to reserve its heap in 4 starts of 5; the old seed's break
  heap sat at `0x0fc27000`, across where the reserve now begins. After it,
  `pop11` started in 20 runs of 20 with no `setarch`.
- `tools/test-libs.sh` with `setarch -R` removed: 20 of 20, twice.
- New seed `corepop-riscv64-linux`, sha256 `788a5ef3`, built the same way
  as the arm64 one, needs `GLIBC_2.34`. On machine1 with randomisation on,
  it grows its heap in 10 runs of 10.
  A fresh tree bootstrapped from it, with no `setarch` anywhere
  (`POP11_CI_NOASLR=1`), passes `build-and-verify.sh` and 20 of 20 suites;
  `sys_file_stat` and `poplibr -ld` give today's dates.

**i386**, Debian 12 i386 containers on the x86-64 host (native, so the CPU
enforces no-execute), from the upstream seed `corepop.i386`:

- Under Docker's default seccomp, the old engine prints the personality
  warning and segfaults on the first `pop11` command; the new one grows its
  heap, compiles and runs a recursive procedure, makes a 300 000-element
  list, and reports `STACK EMPTY`. Unconfined, both behave identically.
- `tools/test-libs.sh`: 17 of 20 for both, the old engine unconfined and
  the new one under default seccomp, with the same eight failing checks
  (random-number spread, a date round trip, the HTTP server suite): i386
  faults of their own, not this change.

**32-bit ARM**, Debian 12 armhf containers under qemu on the x86-64 host,
from the upstream seed `corepop.arm`. qemu does not enforce no-execute the
way hardware does, so this checks the layout and the build, not the Docker
failure.

- With the first 32-bit reserve (768 MB, ending at 1 GB), `make all`
  failed at `startup.psv`: "cannot reserve the heap region". With 512 MB it
  builds, and the engine passes the same checks as on i386.
- `tools/test-libs.sh`: 14 of 20 for both engines, with the same failing
  checks. One differs in form: `test_fileutils` timed out on the old
  engine and reports a memory access violation on the new one. Both
  engines fault the same way when the user stack grows past about 50 000
  items (`repeat 50000 times 0 endrepeat`, PC equal to the fault address),
  which is what that suite runs into; that fault predates this change and
  may be qemu's.

Not verified: an SELinux host for anything but x86-64, and arm64 or
riscv64 under Docker on real hardware (neither board runs Docker; under
qemu the old arm64 seed prints the warning but qemu does not fault on the
missing exec permission).

## Not covered

- Saved images record heap addresses, so images saved by an engine without
  this change cannot be restored by one with it. `make all` rebuilds them.
- `Set_mem_prot` still discards `mprotect`'s result. A refusal from
  `_pop_brk` is now reported ("cannot make heap memory executable"), but a
  refused lock or unlock of the guard page is still silent.
- 32-bit ARM has not been run on hardware, only under qemu.
- No i386 or 32-bit ARM seed is vendored; those ports bootstrap from the
  upstream seeds, which still use the personality call. They work as seeds
  where the personality call is allowed (outside Docker, or with
  `--security-opt seccomp=unconfined`); the engine they build does not
  need it.
- On 32-bit targets the heap cannot exceed 512 MB; raising `popmemlim`
  past that gives Poplog's ordinary out-of-memory mishap.
