# 2:4 Structured-Sparse INT8 GEMM Accelerator (`sparse_gemm_top`)

| Field | Value |
|---|---|
| Document ID | SGEMM-SPEC |
| Version | 1.1 |
| Date | 2026-12-27 |
| Status | FROZEN |
| Audience | RTL design engineer, design verification (DV) engineer |

| Version | Date | Change |
|---|---|---|
| 1.0 | 2026-12-26 | Initial frozen specification. |
| 1.1 | 2026-12-27 | Define Y reads that overlap reset (TIM-004, RST-007). |

Any change requires a version bump and a new history row.

## 1. Introduction

### 1.1 Purpose
This document specifies an INT8 GEMM accelerator with output post-processing. The accelerator has a dense mode and a 2:4 structured-sparse mode.

### 1.2 Scope
Synthesizable SystemVerilog RTL and simulation only. Synthesis, timing analysis, FPGA, PPA and backend work are not in scope.

### 1.3 Conventions
- "shall", "shall not", "should" and "may" are used as defined in RFC 2119.
- Bit 0 is the least significant bit. Lane `i` of a byte bus is `[8i+7 : 8i]`.
- Requirement codes are stable. A removed requirement is marked "removed" and its code is not reused.
- This document is the only source of truth for arbitration.

### 1.4 Definitions

| Term | Meaning |
|---|---|
| M, K, N | A is M x K, W is K x N, Y is M x N |
| G | Group size: 4 in sparse mode, 2 in dense mode |
| TK | K positions per K tile, `TK = G * ARR` |
| KT, NT, MB | `ceil(K/TK)`, `ceil(N/ARR)`, `ceil(M/M_BLK)` |
| R_mb | Rows in m-block `mb`: `min(M_BLK, M - mb*M_BLK)` |
| `rg` | Group index along K: `floor(k/G)` |
| Accepted start | `start = 1` sampled while `busy = 0` and `rst_n = 1` |

## 2. Overview

- ARR x ARR weight-stationary systolic array. Each processing element (PE) has two multipliers.
- The mode is selected per operation by `cfg_sparse`.
- In sparse mode each PE covers 4 K positions. In dense mode it covers 2. Both use the same array and the same FSM.
- INT32 accumulation, per-column bias and requantization, activation clamp, INT8 output.
- No backpressure. The host writes the buffers, issues `start`, waits for `done`, and reads Y.

## 3. Interface

Single clock domain. All sequential logic uses the rising edge of `clk`.

### 3.1 Parameters

| Parameter | Default | Constraint |
|---|---|---|
| `ARR` | 8 | Shall work for 8 and 16 |
| `MAX_M` | 64 | >= 1 |
| `MAX_K` | 128 | Multiple of `4*ARR` |
| `MAX_N` | 64 | Multiple of `ARR` |
| `M_BLK` | 16 | 1 <= M_BLK <= MAX_M |

Derived constants: `KS = MAX_K/(2*ARR)`, `NT_MAX = MAX_N/ARR`, `WD = (MAX_K/2)*NT_MAX`.

### 3.2 Ports

If `$clog2` of a depth is 0, the address width is 1.

| Port | Dir | Width | Reset value | Description |
|---|---|---|---|---|
| `clk` | in | 1 | - | Clock |
| `rst_n` | in | 1 | - | Active-low reset. Asynchronous assert, de-assert synchronous to `clk` |
| `start` | in | 1 | - | Start request |
| `cfg_sparse` | in | 1 | - | 1 = sparse, 0 = dense |
| `cfg_m` | in | `$clog2(MAX_M+1)` | - | M |
| `cfg_k` | in | `$clog2(MAX_K+1)` | - | K |
| `cfg_n` | in | `$clog2(MAX_N+1)` | - | N |
| `cfg_out_zp` | in | 8, signed | - | Output zero-point |
| `cfg_act_min` | in | 8, signed | - | Clamp lower bound |
| `cfg_act_max` | in | 8, signed | - | Clamp upper bound |
| `busy` | out | 1 | 0 | Operation in progress |
| `done` | out | 1 | 0 | Completion pulse |
| `err` | out | 1 | 0 | Invalid configuration, valid with `done` |
| `a_wr_en` | in | 1 | - | A buffer write enable |
| `a_wr_addr` | in | `$clog2(MAX_M*KS)` | - | A word address |
| `a_wr_data` | in | `32*ARR` | - | A word |
| `w_wr_en` | in | 1 | - | Weight buffer write enable |
| `w_wr_addr` | in | `$clog2(WD)` | - | Weight word address |
| `w_wr_data` | in | `16*ARR` | - | Weight word |
| `i_wr_en` | in | 1 | - | Index buffer write enable |
| `i_wr_addr` | in | `$clog2(WD)` | - | Index word address |
| `i_wr_data` | in | `4*ARR` | - | Index word |
| `p_wr_en` | in | 1 | - | Parameter table write enable |
| `p_wr_addr` | in | `$clog2(MAX_N)` | - | Output column n |
| `p_wr_bias` | in | 32, signed | - | `bias[n]` |
| `p_wr_mult` | in | 31, unsigned | - | `mult[n]` |
| `p_wr_shift` | in | 6, unsigned | - | `shift[n]` |
| `y_rd_en` | in | 1 | - | Y read request |
| `y_rd_addr` | in | `$clog2(MAX_M*NT_MAX)` | - | Y word address |
| `y_rd_data` | out | `8*ARR` | undefined | Y word |

### 3.3 Data layout

All A and weight elements are INT8 two's complement.

| Buffer | Address | Content |
|---|---|---|
| A | `m*KS + kt` | Lane `i`, `0 <= i < TK`, is `A[m][kt*TK + i]`. Lanes `>= TK` are ignored |
| Weight | `rg*NT_MAX + nt` | For array column `c`, lane `2c+s` (s = 0, 1) is value `v[s]` |
| Index | `rg*NT_MAX + nt` | Bits `[4c+1 : 4c]` = `idx[0]`, bits `[4c+3 : 4c+2]` = `idx[1]` |
| P | `n` | `{bias, mult, shift}` |
| Y | `m*NT_MAX + nt` | Lane `c` is `Y[m][nt*ARR + c]` |

- PE row `g` in K tile `kt` holds group `rg = kt*ARR + g`. PE column `c` corresponds to `n = nt*ARR + c`.
- Sparse mode: `v[s] = W[4*rg + idx[s]][n]`.
- Dense mode: `v[s] = W[2*rg + s][n]`. The index buffer is ignored.
- The A and weight layouts depend on the mode. The host shall load each buffer in the layout of the mode it starts.

## 4. Functional description

### 4.1 Requirements

| Code | Requirement |
|---|---|
| FUNC-001 | The DUT shall compute `Y[m][n]` as defined in section 6 for all `m < M`, `n < N`. |
| FUNC-002 | In sparse mode, group `rg` shall contribute `v[0]*a[idx[0]] + v[1]*a[idx[1]]`, with `a[j] = A[m][4*rg + j]`. |
| FUNC-003 | In dense mode, group `rg` shall contribute `v[0]*a[0] + v[1]*a[1]`, with `a[j] = A[m][2*rg + j]`. |
| FUNC-004 | Activations at `k >= K` shall be treated as 0 before selection, whatever the A buffer holds. |
| FUNC-005 | Every pair `idx[0]`, `idx[1]` is legal. Both products shall be added, also when the two indices are equal. |
| FUNC-006 | The DUT shall not check the 2:4 pattern and shall not report index errors. |
| FUNC-007 | In every Y word written, lanes with `n >= N` shall be 0. |
| FUNC-008 | Y words with `m >= M` or `nt >= NT` shall not change. |
| FUNC-009 | A group with `G*rg >= K` shall contribute 0, whatever the weight and index buffers hold, including never-written (unknown) contents. |

The host shall write every weight word (and, in sparse mode, every index word) of each group with `G*rg < K`, for all column tiles `nt < NT`. In sparse mode, a group that is only partly below K is still written in full.

### 4.2 Microarchitecture

This section is informative. Internal signals are not an interface and are not verified directly.

- **PE:** two weight registers and two index registers, each with an active and a shadow copy. A registered 32-bit activation bus flows right. Two 4:1 multiplexers feed two multipliers. Both products are added to the INT32 partial sum that flows down. In dense mode the indices are forced to 0 and 1.
- **Skew and deskew:** array row `g` is delayed by `g` cycles. Bottom output of column `c` is delayed by `ARR-1-c` cycles.
- **Weight loading:** ARR rows, one row per cycle, weight and index read in parallel. The next tile is loaded into the shadow registers during STREAM.
- **Accumulator:** `M_BLK x ARR x INT32`. The `kt = 0` result overwrites. Later K tiles accumulate.
- **Post-processing:** 3-stage pipeline, one row of ARR lanes per cycle.

## 5. FSM and schedule

Loop order from outermost to innermost: `mb`, `nt`, `kt`, row `m`.

| State | Cycles | Action |
|---|---|---|
| IDLE | - | Wait for an accepted start and sample the configuration |
| LOAD_W | ARR + 1 | Load the first tile into the shadow registers |
| SWAP | 1 | Shadow to active |
| STREAM | R_mb + 2*ARR | With `s` the first cycle: read A row `m` in `s+m`; it enters the skew in `s+m+1` and is accumulated in `s+m+2*ARR`. The next tile is loaded in parallel |
| POST | R_mb + 3 | With `p` the first cycle: read accumulator row `m` in `p+m`; write the Y word in `p+m+3` |
| DONE | 1 | `done = 1`, `busy = 0` |

Sequence: IDLE, LOAD_W, then for each (`mb`, `nt`): `KT` times (SWAP, STREAM), then POST; finally DONE.

State names and internal schedule are informative. The port timing of section 7 is normative.

## 6. Numerics

| Code | Requirement |
|---|---|
| NUM-001 | A and weight values shall be INT8 two's complement. Each product is signed 16-bit. The sum of the two products in a PE shall keep its full 17 bits. |
| NUM-002 | `acc` shall equal the sum of all group contributions reduced modulo 2^32 into signed INT32 (wrap, no saturation). |
| NUM-003 | `s = acc + bias[n]` shall be exact. |
| NUM-004 | `p = s * mult[n]` shall be exact, with `mult` in [0, 2^31 - 1]. |
| NUM-005 | If `shift = 0`, `y = p`. Otherwise `y` shall be `p / 2^shift` rounded to nearest, ties to even, also for negative values. `shift` is in [0, 63]. |
| NUM-006 | `v = clamp(y + cfg_out_zp, -128, 127)`. |
| NUM-007 | `Y = min(max(v, cfg_act_min), cfg_act_max)`. If `cfg_act_min > cfg_act_max`, the result is `cfg_act_max`. |

## 7. Timing

### 7.1 Cycle numbering and sampling

- A signal "in cycle c" is its value at the rising edge that ends cycle c. All ports use this convention.
- **At each rising edge, sample all ports before any register updates caused by that edge. A request sampled at edge E produces a response sampled at edge E+L.**
- "Sampled at edge E" is the value just before edge E. It does not include updates caused by edge E.
- Cycle 0 is the cycle of an accepted start. It ends at edge `E0`. `Ec` is the c-th edge after `E0`.
- The testbench and SVA shall sample the value before the edge (mid-cycle negedge, or preponed values).
- Cycle numbers are defined by this section. They shall not be inferred from waveforms.

L is `T_end + 1` for `done` after a valid start, 1 for `done` after an invalid start, and 1 for Y read data.

### 7.2 Latency requirements

| Code | Requirement |
|---|---|
| TIM-001 | `T_end = (ARR+1) + sum over mb in 0..MB-1 of [ NT*KT*(1 + R_mb + 2*ARR) + NT*(R_mb + 3) ]` |
| TIM-002 | For a valid configuration, `busy` shall be 1 in cycles 1..T_end. In cycle `T_end+1`, `done = 1`, `busy = 0`, `err = 0`. The cycle shall match exactly. |
| TIM-003 | `done` shall be 1 for exactly one cycle per operation. `err` shall be 0 whenever `done` is 0. |
| TIM-004 | For `y_rd_en` sampled at edge E with `busy = 0` and `rst_n = 1`, `y_rd_data` shall be valid when sampled at edge E+1, provided `rst_n = 1` at edge E+1. |
| TIM-005 | `cfg_*` shall be sampled only at the edge of an accepted start. |
| TIM-006 | `start` while `busy = 1` shall be ignored. |
| TIM-007 | Writes to A, weight, index and P while `busy = 1` shall be ignored. |
| TIM-008 | Writes while `busy = 0` shall take effect, including in the `done` cycle and in the cycle of an accepted start. An operation started in that cycle shall use the new data. |
| TIM-009 | `y_rd_data` is undefined for a read issued while `busy = 1`, and in any cycle that does not follow a read. |

`T_end` is known only at run time. SVA `##N` needs a constant delay, so a check of TIM-002 shall use a cycle counter or equivalent.

### 7.3 Normal operation

Example with `T_end = 45`, 10 ns clock, `E0` at 100 ns.

| Cycle | Sampled at | `start` | `busy` | `done` | Register update after this edge |
|---|---|---|---|---|---|
| 0 | E0, 100 ns | 1 | 0 | 0 | `busy` rises |
| 1 | E1, 110 ns | 0 | 1 | 0 | - |
| 45 | E45, 550 ns | 0 | 1 | 0 | `busy` falls, `done` rises |
| 46 | E46, 560 ns | 0 | 0 | 1 | `done` falls |
| 47 | E47, 570 ns | 0 | 0 | 0 | - |

### 7.4 Invalid configuration

| Cycle | `start` | `busy` | `done` | `err` |
|---|---|---|---|---|
| 0 | 1 (invalid cfg) | 0 | 0 | 0 |
| 1 | 0 | 0 | 1 | 1 |
| 2 | 0 | 0 | 0 | 0 |

### 7.5 Start in the `done` cycle

Let D be a cycle with `done = 1`. The D cycle counts as idle. A `start` sampled in D is accepted and D becomes cycle 0 of the new operation. In D, `err` still belongs to the finished operation.

| Cycle | New configuration valid | New configuration invalid |
|---|---|---|
| D | `start=1`, `done=1`, `busy=0` | `start=1`, `done=1`, `busy=0` |
| D+1 | `busy=1`, `done=0` | `busy=0`, `done=1`, `err=1` |

A `start` held high is accepted in every cycle with `busy = 0`. Invalid starts in consecutive cycles give `done = 1` in consecutive cycles.

### 7.6 Y read

| Cycle | `y_rd_en` | `y_rd_addr` | `y_rd_data` |
|---|---|---|---|
| c | 1 | X | - |
| c+1 | 1 | Z | Word X |
| c+2 | 0 | - | Word Z |

A read in the `done` cycle returns the final result.

## 8. Errors and reset

| Code | Requirement |
|---|---|
| ERR-001 | A configuration is invalid if M, K or N is 0 or greater than `MAX_M`, `MAX_K`, `MAX_N` respectively. |
| ERR-002 | For an invalid configuration the DUT shall not compute, shall not change Y, shall keep `busy` at 0, and shall respond as in 7.4. |
| ERR-003 | The host shall not write an address at or above a buffer depth. The behavior is undefined. |
| RST-001 | While `rst_n = 0`, `busy`, `done` and `err` shall be 0 and `start` shall be ignored. |
| RST-002 | A reset during an operation shall abort it. No `done` shall be issued for it. |
| RST-003 | After an abort, the contents of the A, weight, index, P and Y buffers are undefined. The host shall reload them. |
| RST-004 | A reset while idle shall keep the buffer contents. |
| RST-005 | The first rising edge with `rst_n = 1` may accept a start. |
| RST-006 | The host shall not assert any write enable while `rst_n = 0`. |
| RST-007 | `y_rd_data` is undefined for a read if `rst_n = 0` at its request edge E or at its response edge E+1. Verification shall not check it. |

Reset during operation:

| Cycle | `rst_n` | `busy` | `done` | Note |
|---|---|---|---|---|
| r-1 | 1 | 1 | 0 | Running |
| r | 0 | 0 | 0 | Aborted at once (asynchronous) |
| r+1 | 1 | 0 | 0 | A start may be accepted |

## 9. Controllability and observability

| Code | Feature | Method through the top-level ports |
|---|---|---|
| OBS-001 | Activation selection, all 16 index pairs, every PE position | `bias=0, mult=1, shift=0`, `out_zp=0`, full clamp range. The group under test has `a = [1,2,4,8]` and `v = [1,8]`. All other groups have `v = 0`. Then `Y = a[idx0] + 8*a[idx1]`, which does not saturate and is different for every index pair |
| OBS-002 | Dense against sparse | The same A and pruned W, each loaded in the layout of its mode, shall give the same Y |
| OBS-003 | Requantization and clamp | Set `acc` through A and W; control `bias`, `mult`, `shift` and `cfg_*` |
| OBS-004 | Throughput | Measure the `done` cycle |

## 10. Implementation constraints

| Code | Requirement |
|---|---|
| CON-001 | The RTL shall be synthesizable, parameterized and free of unintended latches. |
| CON-002 | The RTL shall compile on Verilator and on Questa Altera Starter FSE, and shall pass `-Wall` lint. |
| CON-003 | Verification shall not depend on UVM, `randomize`, `covergroup`, `program` blocks or DPI. |
| CON-004 | Buffers, accumulator and datapath registers need no reset. |

## 11. Acceptance criteria and deliverables

| Deliverable | Acceptance |
|---|---|
| RTL | Top module matches section 3; lint and compile clean for ARR = 8 and 16; basic RTL tests pass |
| DV | Bit-accurate golden model; testbench and SVA cover every requirement code; regression passes for ARR = 8 and 16 |
| Host tool | Pruning and compression as in section 12, part of the golden model |

## 12. Host-side preprocessing

This section applies to the host tool, not to the RTL.

| Code | Requirement |
|---|---|
| HOST-001 | For each column `n` and each group of 4 positions along K, the tool shall keep the 2 values of largest magnitude. On a tie it shall keep the lower position. |
| HOST-002 | The tool shall always fill both slots with `idx[0] < idx[1]`. A slot without a non-zero value holds 0. |
| HOST-003 | If K is not a multiple of 4, the tool shall treat the missing positions as 0. |

The host computes `mult` and `shift` and folds any input zero-point into `bias`.

## 13. Out of scope

Backpressure, soft abort, RTL im2col, input zero-point in RTL, fine-tuning after pruning, other N:M patterns, activation sparsity, data widths other than INT8 with INT32 accumulation.

## Appendix A: Worked examples

ARR = 8, `bias = 0`, `cfg_out_zp = 0`, clamp [-128, 127].

`A[0] = [5, -3, 7, 2, 1, 4, -6, 8]`, M = 1, K = 8, N = 2.

### A.1 Sparse

| Column | Group 0: weights, `v`, `idx` | Group 1: weights, `v`, `idx` | `acc` |
|---|---|---|---|
| n=0 | `[0,4,0,-2]`, `[4,-2]`, `[1,3]` | `[3,0,0,1]`, `[3,1]`, `[0,3]` | -16 + 11 = -5 |
| n=1 | `[1,0,6,0]`, `[1,6]`, `[0,2]` | `[0,-5,2,0]`, `[-5,2]`, `[1,2]` | 47 - 32 = 15 |

Written data (all other bits 0):

| Buffer | Address | Value |
|---|---|---|
| A | 0 | `0x08FA04010207FD05` |
| Weight | 0 (`rg=0`) | `0x0601FE04` |
| Index | 0 | `0x8D` |
| Weight | 8 (`rg=1`) | `0x02FB0103` |
| Index | 8 | `0x9C` |

`T_end = 9 + (1+1+16) + (1+3) = 31`. `done` is in cycle 32.

| `mult`, `shift` | Y word 0, lane 0 | lane 1 | other lanes |
|---|---|---|---|
| 1, 0 | -5 | 15 | 0 |
| 1, 1 | -2 (-2.5 to even) | 8 (7.5 to even) | 0 |

### A.2 Dense

K = 4, N = 2. Weights by column: n=0 is `[1,2,3,4]`, n=1 is `[-1,0,1,1]`. A is as in A.1; positions `k >= 4` are masked.

| Buffer | Address | Value |
|---|---|---|
| Weight | 0 | `0x00FF0201` |
| Weight | 8 | `0x01010403` |

With `mult = 1`, `shift = 0`: lane 0 = 28, lane 1 = 4. `T_end = 31`.

### A.3 Cycle counts

ARR = 8, M = 16, N = 8, K = 64.

| Mode | KT | `T_end` |
|---|---|---|
| Dense | 4 | `9 + 4*33 + 19 = 160` |
| Sparse | 2 | `9 + 2*33 + 19 = 94` |

## Appendix B: Requirement summary

| Group | Codes |
|---|---|
| Function | FUNC-001 to FUNC-009 |
| Numerics | NUM-001 to NUM-007 |
| Timing | TIM-001 to TIM-009 |
| Errors | ERR-001 to ERR-003 |
| Reset | RST-001 to RST-007 |
| Observability | OBS-001 to OBS-004 |
| Constraints | CON-001 to CON-004 |
| Host tool | HOST-001 to HOST-003 |

The port table, parameter table and data layout (section 3) are also normative.