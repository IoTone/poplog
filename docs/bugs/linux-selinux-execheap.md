# x86-64 Linux: no heap growth under SELinux, no start under Docker's default seccomp

**Status:** FIXED 2026-12-08, with a new x86-64 seed; verified on an
SELinux-enforcing host the same day ·
**Severity:** high · **Issue:** #85, blocks #77 ·
**Area:** `pop/extern/lib/c_core.c` (`_pop_brk`, `linux_setper`,
`get_ext_mem_block`), `pop/src/syscomp/x86_64/sysdefs.p` ·
**Platform:** x86-64 Linux

## What it looked like

On an SELinux-enforcing host (AlmaLinux 9.5, `selinuxuser_execheap` off,
the default for the RHEL and Fedora family) the seed corepop ran small
expressions but faulted the first time its heap grew, on the host and in
any container:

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

## Cause

The Pop heap was the program break. `linux_setper` set two personality
flags at start-up: `ADDR_NO_RANDOMIZE`, re-executing itself so the break
started at the same address every run (saved images hold absolute heap
addresses), and `READ_IMPLIES_EXEC`, so that pages the break gained were
executable (Poplog generates code into its heap).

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

**Docker.** The default seccomp profile allows `personality(2)` only for
0x0, 0x8, 0x20000, 0x20008 and 0xffffffff. `linux_setper` asks for 0x40000
and then 0x440000, so both are refused; without `READ_IMPLIES_EXEC` the
break is not executable and the first generated code faults with PC equal
to the fault address. The warning's guess about `/proc` is wrong in this
case.

## Fix

x86-64 Linux now takes its heap the way the Cygwin port does: a fixed
anonymous reserve at `0x10000000`–`0x70000000` (below 2 GB, where the
x86-64 backend has always had its heap), mapped `PROT_NONE` with
`MAP_FIXED_NOREPLACE` and opened with `mprotect` as the emulated break
rises; lowering it maps fresh inaccessible pages over the top, so memory is
returned and reads zero if the break rises again, as with `brk(2)`.
`GET_REAL_BREAK`/`SET_REAL_BREAK` call `_pop_sbrk`/`_pop_brk`.

- Making anonymous memory executable is SELinux `execmem`, which ordinary
  user and container domains have; `execheap` is never needed, guard page
  included.
- The address is fixed by the reserve, not by the personality, so
  `linux_setper` does nothing on x86-64 and no personality call is made.

One consequence had to be handled. With randomisation no longer turned off,
the kernel starts the real program break anywhere in the first 1 GB after
the executable (64-bit `arch_randomize_brk`), which about half the time is
inside the reserve. Nothing of Poplog's lives there any more, but Poplog's
own `malloc`, used by C libraries during external calls, took its blocks
only from `sbrk`, which then cannot grow: PCRE2 failed with "failed to
allocate heap memory" in half of all runs. `get_ext_mem_block` now falls
back to `mmap` when `sbrk` fails, as glibc's `malloc` does.

## Verified

On x86-64 Ubuntu 22.04 (kernel 6.8, no SELinux), 2026-12-08:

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

## Not covered

- aarch64, riscv64 and i386 Linux still use the program break with
  `READ_IMPLIES_EXEC`, so they should fail the same way under SELinux and
  Docker's default seccomp. Not tested.
- Saved images record heap addresses, so images saved by an engine without
  this change cannot be restored by one with it. `make all` rebuilds them.
- `Set_mem_prot` still discards `mprotect`'s result. A refusal from
  `_pop_brk` is now reported ("cannot make heap memory executable"), but a
  refused lock or unlock of the guard page is still silent.
