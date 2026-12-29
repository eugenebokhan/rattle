# User-space AArch64 model

A model of user-space ARMv8-A (A64) for `apple_arm64`. The model is part of the trusted base. Hardware comparisons cover a small subset of the instruction set.

| Module | Contents |
|---|---|
| `Words` | Fixed-width arithmetic, shifts, bitfields, bitmask immediates, widening multiplies, divides, condition flags, and little-endian byte packing |
| `Simd` | `V0..V31`, scalar `f32`/`f64` through `RattleIeee`, and NEON integer, bitwise, shift, compare, permute and float operations |
| `Syntax`, `Decode` | The instruction AST and 32-bit encoding and decoding. `svc` doesn't decode, so code can't make raw system calls |
| `Step`, `Processor` | One thread's step, an instance of `RattleFunction.Processor` |
| `Memory` | Stores buffered per thread, acquire and release, LSE atomics and `dmb ish` |
| `Rights`, `Keeping`, `Acting` | What an instruction may touch, what it always keeps, and what it does to a process of `RattleThreads` |

## What is proved

`decode` inverts `encode` on the instructions that `encode` produces. The tests also check 46 encodings against the words that clang assembles, and a few bitfield results measured on an M-series CPU.

A thread [sees its own stores](src/Memory.antt) in order, including partial overlaps. A plain store may reach memory before older ones to other bytes, a release only after all of them. An acquire may read a store of its own thread that still waits. An atomic update waits until its thread's stores are in memory, and then reads and writes in one step. The [litmus tests](tests/src/Litmus.antt) check store buffering, message passing and that updates are atomic.

[`Acting`](src/Acting.antt) proves that each instruction does what the machine of `RattleThreads` lets a thread do. The model has no exclusive loads and stores, which stage 0 never emits.

## What is assumed

Little-endian EL0, round-to-nearest-even with no trapping floating-point exceptions, and a read-only thread pointer in `TPIDRRO_EL0`. An instruction the model can't decode or execute has no step.

The model runs loads in order, and hardware may run a plain one early or late, though not across an acquire before it or a barrier. We assume that no program can tell if its plain loads have no races, which is what Arm's memory model is designed to give to code that synchronizes with acquires, releases and atomic updates. Whoever uses the model has to show that there are none, as [the Darwin proof](../darwin/src/Follows/Racing.antt) does.
