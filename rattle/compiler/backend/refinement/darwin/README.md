# Darwin process model

A model of an arm64 Mach-O process on macOS, iOS and the iOS Simulator, and the proof that such a process does only what the shared machine of [`RattleThreads`](../threads) may. The model is part of the trusted base. The proof isn't.

| Module | Contents |
|---|---|
| `MachO` | File bytes, load commands, chained imports, exports and page permissions |
| `Dyld` | Segment loading and binding of the global offset table (GOT) without interposition |
| `Launch` | What dyld and the kernel choose when a process starts, and its first memory and registers |
| `LibSystem` | The calling convention and results of the `libSystem.B.dylib` functions that the runtime calls |
| `Process` | Threads, steps and fair runs, over `RattleArm64` |
| `Executable`, `Claim`, `Library` | `IsCompiledFrom`, `MeetsClaim` and `IsCompiledLibraryFrom` |
| `Launchable` | A launch for every executable that ends below the shared libraries |
| `Descriptors` | Every run keeps to the table of descriptors |
| `Services` | Which service of the shared machine's kernel each libSystem call asks for |
| `Follows` | The proof. `Links` says what a linker has to show, and `Runs` has the result |

## Stage 0

[The Stage 0 driver](../../../../reference/stage0/README.md#apple-targets) compiles Rattle source. For each executable AnTT checks [`compiled`](../../../../bootstrap/arm64/Compiled.antt), which says that the signed file is [`IsCompiledFrom`](src/Executable.antt) its MIR. [The backend's page](../../../../bootstrap/BACKEND.md#apple-arm64) has the theorem and what it trusts.

The [smoke test](../../../../bootstrap/arm64/smoke.sh) builds a fixed MIR program with the same linker. With AnTT and `build/mounts` ready, run these from `rattle/`.

```sh
bootstrap/arm64/smoke.sh
bootstrap/arm64/smoke.sh ios-simulator build/smoke-sim
bootstrap/arm64/smoke.sh ios build/smoke-ios
```

Each applies the theorem to the signed file. It also runs the file's bytes in the model, six times to an exit and three times into the stack guard, and each exit has the status and the trace of a possible MIR run. The first command then runs the program on macOS, also with stdout closed, with a pipe that nobody reads, and with descriptors 100 and 9999 taken. The others write ad hoc signed executables. For a provisioned app, run `bootstrap/arm64/smoke.sh --check-layout ios Example.app/Example` after signing. Stage 0 targets macOS 14.4 or iOS 17.4 and later.

## What the model says

**Files.** The checker recognizes the linker's own command order. It covers the header, the segment and section mappings, platform, entry point, stack size, chained bindings, exports and the signature's range. Signing changes the header page and `__LINKEDIT`, so each signed file is checked by itself.

**Launches.** They follow [XNU's stack layout](https://github.com/apple-oss-distributions/xnu/blob/main/bsd/kern/kern_exec.c#L5484-L5604): null-terminated `argv` and `envp` vectors above SP, and the strings above those, perhaps after a gap. SP starts strictly below `argv`, because dyld has a frame of its own when it calls the entry code, and at least one page of the stack is left below it.

**Memory.** A thread's stores wait in its buffer, as in [`RattleArm64`](../arm64/README.md). A call waits until they are in memory. A fair run lands every thread's oldest store in the end. Loads run in order here, while hardware may run a plain one early or late. [We assume](../arm64/README.md#what-is-assumed) that this shows only if another thread can change the bytes that such a load is about to read. `IsUnraced` says that none can: not with a store that lands or an atomic update, nor through the kernel or libSystem.

**libSystem.** A call needs an aligned stack with 4,048 writable bytes below SP, and may overwrite them. It keeps what the calling convention saves, returns 64-bit registers, and a C `int` leaves the upper half of X0 undefined. A failed call writes `errno`, and may have filled its buffers.

- *System calls* go through the [call table](../../../../logic/darwin/calls/src/Rows.antt). Each row names its symbol, and the trace shows the row's own name. Linux and Darwin share [one reading of a call's operands](../threads/src/Operands.antt). A C `int` must be a `u32`, a call that reads a buffer's size through a pointer needs 128 bytes of room, and a trace shows whether a pointer is null, not its address. Vectored calls read their list of buffers as Linux's do. `fcntl` takes only the commands `F_DUPFD`, `F_GETFD`, `F_SETFD`, `F_GETFL`, `F_SETFL` and `F_DUPFD_CLOEXEC`, because others write to the address in their argument. `getdirentries64` has no row, because the kernel also writes flags at the end of a large buffer. Stage 0 refuses a program that calls it.
- *Descriptors* follow the [table that Linux uses](../../../../logic/linux/descriptors/src/Table.antt). A launch says which are open, and the kernel never gives a number that is.
- *Mapping* covers private anonymous pages at an address of the kernel's choice, from 4 GiB. It may fail, and so may unmapping. Darwin has no `mremap`, so the runtime refuses to remap, as its contract allows. A heap then copies to a larger block, as it does whenever Linux refuses.
- *Waits* are on a private 32-bit word. One returns at once if the word differs, fails, or sleeps until it is woken, interrupted or timed out. A null or misaligned address gives `EINVAL`. A wake releases at least one sleeper or all of them, and a released thread returns in every fair run. The model allows two things that may never happen: a sleeper that returns without a wake, and a wake that succeeds when nobody sleeps.
- *Threads* start with default attributes on a stack that libpthread maps together with its own data, and end with `pthread_exit`. A thread learns its id from `pthread_self`. Only the main thread asks where its stack is.

**Signals.** A process may be killed at any time. `SIGPIPE` kills one that doesn't ignore it, at any call that it is waiting for, so the entry code ignores it, as Linux's does. A program can't send a signal or install a handler: `kill` and `sigaction` have no row, as on Linux.

## What is proved

[`runs_as`](src/Follows/Runs.antt) holds for every launch, every run and every thread. If the linker shows what `Links` asks for, then each thread that isn't asleep has a step, no thread races with a plain load, no page is both writable and executable, whatever the process shows is what its MIR may show, and every fair run is a fair run of the MIR. It goes through the machine of `RattleThreads`, which x86-64 also uses.

[`executable_meets_claim`](src/Claim.antt) carries a verified program's contract over to its file, by [the proof that x86-64 uses](../threads/src/Proofs/Claim.antt). The [tests](tests/src/Zero.antt) apply it to `fn main() -> u8 { 0 }`, and show that the program can't compile to a file that starts with a store to null, a load from null, a store to code or an invalid instruction.

## Open obligations

`Library` says what a compiled object file would have to meet, and takes its sections and exports as inputs. Stage 0 makes no object files, on x86-64 or here.

What follows is trusted, because it is about Apple's systems, which no proof here can reach:

- The kernel and dyld load a file as the model says, or not at all. AnTT doesn't check signatures, and doesn't see whether the system accepts one.
- libSystem's functions do what `LibSystem` and `Process` say.
