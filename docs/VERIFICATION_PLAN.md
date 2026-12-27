# 2:4 Sparse INT8 GEMM Verification Plan

| Field | Value |
|---|---|
| Specification | SGEMM-SPEC v1.1 (frozen) |
| DUT | `sparse_gemm_top` |
| Revision | 1.3 |
| Status | Verification passed for SPEC 1.1 |

| Revision | Change |
|---|---|
| 1.0 | Initial full-scope plan |
| 1.1 | Record tool validation and reset-read open point |
| 1.2 | Map SPEC 1.1 reset-overlap read behavior |
| 1.3 | Record the completed RTL regression and environment results |

The terms SHALL, SHALL NOT, SHOULD and MAY follow RFC 2119.

## 1. Introduction

DV shall verify the black-box accelerator and §12 host preprocessing. SGEMM-SPEC v1.1 shall arbitrate expected behavior. The verification plan shall link each requirement to stimulus, checking and coverage. The OpenTitan [DV methodology](https://opentitan.org/book/doc/contributing/dv/methodology/) and [testplanner](https://opentitan.org/book/util/dvsim/doc/testplanner/) provide structural references.

## 2. DUT and verification environment

| Component | Required implementation |
|---|---|
| Driver | One flat SystemVerilog `tb_top`, with one DUT per simulation. Elaborate `ARR=8` and `ARR=16` separately. Select a test using `+TEST` and verify `+CFG` against the elaboration. |
| Model | Python exact-integer model, packed buffer adapter, pruning and compression, and offline stimulus and expectation files. |
| Scoreboard | Compare status every cycle and each defined, initialized Y read at exactly one edge after request. Use case inequality and report requirement, test, seed, configuration, position, cycle, expected and observed values. |
| Assertions | One port-only SVA checker. Shadow timing from accepted port inputs. Use a second checker on corrupted copies and count action blocks. |
| Functional coverage | Per-check applied counters, arithmetic classes from Python, and a regression merger. Track attempts separately from passes. |
| Simulator | Questa FSE as primary. Verilator for portability and code coverage fallback. File I/O shall replace DPI. Procedural constraints and seeded `$urandom_range` shall replace constrained randomization. |

### Environment findings

| Item | Status |
|---|---|
| RTL input | CI used `rtl/rtl.f` to compile and elaborate the DUT for ARR=8 and ARR=16. All 54 RTL simulation runs passed. |
| Simulator | Questa Altera Starter FPGA Edition 2025.2 compiled the TB and checker with `vlog -lint`, with zero warnings. Verilator 5.054 was identified in MSYS2 UCRT64. |
| SVA and scoreboard | Checker self-tests with the elaborated DUT detected deliberate faults in A01–A08 and in all four scoreboard checks for both array sizes. |
| Code coverage | Questa collected RTL code coverage through `rtl/rtl.f` for both array sizes. See the [regression summary](../dv/results/summary.md) for the filtered totals and uncovered counts. |
| Host tools | MSYS2 UCRT64 Python with pytest and NumPy ran the arithmetic, preprocessing and vector protocol checks. GNU Make 4.4.1 drove CI. |
| Unsupported or excluded | UVM, built-in functional coverage, formal, DPI, gate-level, STA, synthesis and FPGA verification. |

## 3. Traceability matrix

Coverage family names are prefixed with `C_`. A dash in SVA denotes scoreboard, host test, or tool evidence.

| Requirement | Rule or case | Tests | SVA | Coverage |
|---|---|---|---|---|
| IF-001 | §3.1 ARR 8 and 16, default bounds, legal parameter constraints | T03 T10 | — | C_cfg C_tools |
| IF-002 | §3.2 port directions, signs, widths and address floor | T01 T04 T10 | A01 | C_ports C_tools |
| IF-003 | §3.3 A address, lane order and dense ignored upper lanes | T01 T03 T09 | — | C_layout |
| IF-004 | §3.3 W/I addressing, slot order and bit order | T01 T02 T03 | — | C_layout C_pair |
| IF-005 | §3.3 P/Y addressing and byte order | T01 T03 T04 | A06 | C_layout C_read |
| FUNC-001 | Complete active rectangle | T01 T03 T04 T09 | — | C_shape C_output |
| FUNC-002 | Sparse selection and both signed products | T01 T02 T04 | — | C_pair C_sign |
| FUNC-003 | Dense fixed positions and I ignored | T01 T03 T09 | — | C_mode C_layout |
| FUNC-004 | Mask all positions at or above K, including within a live group | T03 T09 | — | C_tail |
| FUNC-005 | All pairs legal, including equal and reversed indices | T02 | A03 | C_pair |
| FUNC-006 | Index patterns shall not report errors | T02 | A03 A04 | C_pair |
| FUNC-007 | Zero padded lanes in the last active Y word | T01 T03 T07 | — | C_tail |
| FUNC-008 | Preserve all initialized Y words outside active rows or tiles | T03 T05 T07 | — | C_preserve |
| FUNC-009 | Whole groups above K masked with stale and never-written W/I | T03 | — | C_tail |
| NUM-001 | Two's complement, product signs, positive 17th sum bit | T04 T09 | — | C_sign C_width |
| NUM-002 | Exact reachable sums and modulo reduction | T03 T04 T10 | — | C_width |
| NUM-003 | Bias addition beyond either signed 32-bit endpoint | T04 | — | C_width |
| NUM-004 | Exact wide product, mult zero and maximum | T04 | — | C_width |
| NUM-005 | Shift endpoints, below/at/above half, even/odd retained bit, both signs | T01 T04 | — | C_round |
| NUM-006 | Output zero point and INT8 saturation, at and around each limit | T04 T09 | — | C_output |
| NUM-007 | Clamp limits, equal bounds and reversed bounds | T04 T09 | — | C_output |
| TIM-001 | Runtime latency across MB/NT/KT and short last row block | T01 T03 T06 T09 | A02 A03 | C_latency |
| TIM-002 | §7.3 cycles 0, 1, 45, 46 and 47, exact busy interval and successful done | T01 T06 | A02 A03 | C_schedule |
| TIM-003 | One completion per start, consecutive invalid results allowed, err only with done | T05 T06 | A03 A04 | C_schedule C_transition |
| TIM-004 | §7.6 cycles c, c+1, c+2, back-to-back and done-cycle reads with reset released at both sample edges | T01 T06 T07 T08 | A06 | C_read |
| TIM-005 | Sample all configuration only on acceptance | T06 T09 | A02 A03 | C_transition C_cfg_latch |
| TIM-006 | Ignore start while busy, reaccept while idle or done | T06 T09 | A02 A03 | C_stress |
| TIM-007 | Ignore busy writes to all four buffers, check current and reused contents | T07 T09 | A02 A03 | C_write |
| TIM-008 | Accept idle, done-cycle and start-cycle writes and use new contents | T06 T07 | A02 A03 | C_write |
| TIM-009 | Busy-read and no-request Y undefined, then recover on a legal read | T06 T07 | — | C_read |
| ERR-001 | Each zero, each maximum plus one, all-ones and combined faults | T05 | A03 | C_invalid |
| ERR-002 | §7.4 cycles 0, 1, 2 with no busy and unchanged Y | T05 T06 | A02 A03 A04 | C_invalid C_preserve |
| ERR-003 | Host address guard for each buffer depth | T10 | A08 | C_guard |
| RST-001 | Initial and in-flight active-low reset, controls clear and start ignored | T08 | A01 A05 | C_reset |
| RST-002 | §8 sample r-1, r and r+1, abort and no old done | T08 T09 | A01 A03 A05 | C_reset |
| RST-003 | Reload before reuse after abort | T08 T09 | — | C_reset |
| RST-004 | Idle reset preserves initialized A/W/I/P and Y | T08 | A01 | C_preserve |
| RST-005 | Accept start at first released edge, after idle reset and abort | T08 | A02 A03 | C_reset |
| RST-006 | No write enables during reset | T08 T10 | A07 | C_guard |
| RST-007 | Suppress Y data checks when reset is asserted at request E or response E+1. Resume exact checks after release. | T08 T10 | A06 | C_read C_reset |
| OBS-001 | Every ordered pair at every PE position, both array sizes | T02 | A03 | C_pair |
| OBS-002 | Equivalent sparse and dense using the same pruned W | T03 T09 T10 | — | C_equiv |
| OBS-003 | Control requantization, signed extremes and clamp through ports | T04 | — | C_round C_output |
| OBS-004 | Throughput, including Appendix A.3 | T01 T03 | A03 | C_latency |
| CON-001 | Parameter elaboration and lint diagnostics | T10 | — | C_tools |
| CON-002 | Questa and Verilator compile, lint for both arrays | T10 | — | C_tools |
| CON-003 | Use permitted verification features | T10 | — | C_tools |
| CON-004 | No dependency on datapath initialization | T03 T08 | — | C_tail C_reset |
| HOST-001 | Top two by magnitude, ties by lower position, including -128 | T10 | — | C_host |
| HOST-002 | Sorted distinct slots, zero fill | T10 | — | C_host |
| HOST-003 | Partial groups padded with zeros | T03 T10 | — | C_host |
| TABLE-751 | §7.5 valid and invalid successors at D and D+1, held start | T05 T06 | A02 A03 | C_transition |
| EX-A1 | Appendix A.1 sparse packed words, unshifted and tied results, done 32 | T01 T10 | A03 | C_example |
| EX-A2 | Appendix A.2 dense packed words, K mask, result and latency | T01 T10 | A03 | C_example |
| EX-A3 | Appendix A.3 ARR8 dense 160 and sparse 94 T_end | T01 T10 | A03 | C_example |
| KNOWN-001 | Defined control and initialized Y reads contain no X/Z | T01 T03 T07 T08 | A05 A06 | C_known |

## 4. Test plan

| Test | Name and objective | Stimulus and checks | Requirements | Seeds |
|---|---|---|---|---|
| T01 | Specification examples | Appendix A.1/A.2 packed values and outcomes. A.3 timings. Drive §7.3 example with M=8, K=1, N=1 at ARR8. | EX-A1–A3, TIM-001–004 | 1 |
| T02 | Exhaustive selector | 16 operations per build. Broadcast a pair across all lanes and all groups. For each PE row use one active weight group per operation or distinct M rows with a one-group A pattern. Check all row/column/pair results. | FUNC-002/005/006, OBS-001 | 1 |
| T03 | Layout, tiling and preservation | Cold partial K with unwritten groups first, then full Y seed and smaller overwrite. Exercise minimal, maximum and either side of MB, NT, KT and G boundaries in both modes. Use poisoned A high lanes, W/I tails and dense I. Cross-check identical pruned W layouts. | IF-001/003–005, FUNC-001/003/004/007–009, OBS-002/004 | 1 |
| T04 | Numerics | Signed extrema and full 17-bit group sum, exact bias/product, positive and negative round classes across shifts, clamp and saturation, zero/walking/alternating patterns. | NUM-001–007, OBS-003 | 1 |
| T05 | Invalid and held start | Seed initialized Y, apply invalid components singly and together, contiguous held starts, read back all initialized Y, recover with valid config. | TIM-003, ERR-001/002, TABLE-751 | 1 |
| T06 | Start and read timing | All valid/invalid done-cycle transitions, start while busy, toggle all config fields, exact status and done-cycle read. | TIM-001–006/008/009, TABLE-751 | 1 |
| T07 | Concurrent buffer access | Simultaneous write/start in idle and done cycles, corrupt writes while busy, reuse and read back. Issue busy reads, legal burst reads and verify untouched Y. | TIM-004/007–009, FUNC-008 | 1 |
| T08 | Reset and recovery | Initial reset, idle reset with initialized data, abort early/middle/last busy cycle and at randomized offsets. Reload post-abort data, wait beyond old deadline, accept on release. Drive Y reads across each reset overlap and check the first defined response after release. | RST-001–007, KNOWN-001 | 10 |
| T09 | Weighted random and soak | Mix mode and size boundaries, operand classes, rounding and clamp choices, invalid starts, random idle gaps, busy start/write/read, and abort/reload. Check every defined response. | FUNC-001/003/004, TIM-001/005–007, RST-002/003, OBS-002 | 10 |
| T10 | Host and tools | Exhaustively check 8-bit product subdomain or bounds with exact integer arithmetic. Cross-check host algorithm, model examples, modular wrap, layout and latency. Compile and lint both ARR builds. | HOST-001–003, NUM-002, CON-001–003, ERR-003, EX-A1–A3 | 1 |

## 5. Assertion plan

| ID | Property | Requirements |
|---|---|---|
| A01 | Low reset clears status at sampled edges | RST-001/002/004 |
| A02 | Busy equals the predicted state at each sampled edge. A start during busy cannot alter the deadline. | TIM-001/002/005/006/007/008, RST-005 |
| A03 | Done and err match the pending valid/invalid deadline, including reset flush and consecutive accepted starts | TIM-001/002/003/005–008, ERR-001/002, FUNC-005/006, RST-002/005 |
| A04 | Err implies done and done excludes busy | TIM-003, ERR-002 |
| A05 | Sampled status is known, including during reset | KNOWN-001, RST-001 |
| A06 | A defined read of initialized Y has known data at E+1 when reset is released at both edges. The scoreboard shall compare the exact word at E+1. | TIM-004, RST-007, KNOWN-001 |
| A07 | Host drives no writes during reset | RST-006 |
| A08 | Host presents only in-range enabled write addresses | ERR-003 |

Each property shall count antecedents and non-vacuous pass/fail results. Reset shall clear timing history asynchronously. Check A01/A05/A07 during reset. Y read knownness shall apply only to reads whose word was initialized. Busy-write effects, idle reset retention and config effects on Y shall be checked by the scoreboard through later reads.

## 6. Coverage plan

| Family | Required bins or crosses |
|---|---|
| C_cfg, C_ports, C_tools | Array size, mode, optional legal parameter geometry, simulator/ARR, compile and lint; address width floor by elaboration or static check |
| C_shape, C_layout, C_tail | M/K/N minimum, maximum, around tile boundaries; mode × axis × boundary; A/W/I/P/Y address/lane order; K remainder by G; N partial tile; stale and never-written W/I |
| C_pair, C_equiv | ARR × PE row × column × all 16 ordered pairs; dense–sparse result agreement |
| C_sign, C_width | Zero, ordinary, signed endpoints, product sign pairs; 17-bit positive group sum; bias sum outside INT32; large exact multiplication; model-only positive/negative modulo wrap |
| C_round, C_output | Shift 0/1/31/32/62/63; signed below/tie-even/tie-odd/above classes; saturation and clamp low/interior/high, equal/reversed bounds; mode × operand class × output class where reachable |
| C_latency, C_schedule, C_transition | Predicted versus observed deadline; single/multiple tiles; idle, busy, done; all four previous/next valid/invalid transitions; consecutive invalid edges |
| C_read, C_write, C_stress, C_cfg_latch | Done read, burst, read gap, ignored busy read, reset at request, reset at response, first read after reset; each write port × idle/busy/start/done; busy start; config churn |
| C_invalid, C_reset, C_preserve | Invalid axis × zero/above max; combined invalid; reset idle/early/middle/last/random; first released start; inactive Y preserved |
| C_guard, C_host, C_example, C_known | Host address and reset guards; ties, zeros and partial compressed groups; each worked example; known status and initialized reads |

The goal shall be 100% of defined, applicable bins. Default MAX_K=128 bounds `|acc|` by 2,097,152 in both modes, so INT32 wrap shall be verified in the host model. Undefined Y and out-of-range host writes have no DUT oracle. Internal schedule and reset implementation have no direct port observability. Unreachable crosses shall be excluded only with an explicit reason. No backpressure coverage is applicable.

## 7. Reference model

The model shall unpack signed lanes using §3, mask K before index selection, keep both products for equal indices, wrap the sum to signed INT32, and perform exact bias addition and integer multiply. Ties-to-even shall use quotient and remainder on absolute magnitude, then restore sign. Separate saturating conversion and activation clamp shall follow §6. A dense mathematical GEMM using NumPy shall cross-validate pruned equivalents when available. Pytest shall check Appendix A, independent rational rounding, hand-derived extrema and pack/unpack behavior.

## 8. Sampling and worked timing

Let N(c) be the negedge immediately preceding the rising edge E(c). Drive at N(c), allow the pins and asynchronous reset to settle, and observe the same cycle c values that SVA samples in the preponed region at E(c). Advance a cycle counter once per N(c). Start acceptance at E0 gives operation-relative cycle zero. A read issued at N(c) shall be checked at N(c+1), using the value registered at E(c).

In §7.3, start at the 95 ns negedge and sample start with busy=0 and done=0 at E0=100 ns. The next negedge at 105 ns observes busy=1 for E1=110 ns. At 545 ns and E45=550 ns busy is still 1. At 555 ns and E46=560 ns done=1, busy=0 and err=0. At 565 ns and E47=570 ns done=0. The SVA counter shall load 45 at E0, see 45 at E1 and 1 at E45, and check the pending completion at E46. A06 shall use a one-cycle read delay. Section 7.5 allows an accepted start at E46 while done belongs to the previous operation.

## 9. Regression and sign-off

`make -C dv ci` shall run pytest, vector generation, lint, corruption checks, full simulation, traceability validation, coverage merge and reporting. Default random-lite count shall be at least ten seeds per configuration. A failing test shall be reproducible with `make -C dv run TEST=Txx SEED=n CFG=arr8` or `arr16` and shall automatically be repeated with waves. Tests shall reset independently, bound runtime with watchdogs and use the required final markers.

Sign-off shall require both ARR configurations to pass the full suite, every assertion and scoreboard check to catch deliberate corruption, no vacant required antecedents, no unexplained coverage holes, and a checked traceability matrix. The generated report shall list every test/seed result, assertion counts, coverage holes and bugs. File any demonstrated RTL deviation with stimulus, expected and observed ports, configuration, seed, cycle and spec section. Keep RTL and its private tests isolated.

## 10. Risks and open points

| Topic | Treatment |
|---|---|
| §5 internal load, swap, skew and post timing | Verify the external deadline and all Y results. Internal boundaries cannot be observed directly. |
| §8 post-abort and §7.2 TIM-009 Y data | Check control and recovery only until initialized, defined reads resume. |
| §10 CON-001 synthesizability and internal latch absence | Use permitted lint evidence. Full synthesis and direct internal inspection are outside scope. |
| §10 CON-004 physical reset implementation | Test observable retention and independence from uninitialized masked words. Physical register reset structure cannot be inspected. |
| §11 RTL-side basic tests | RTL team acceptance evidence. Isolation precludes opening the RTL-side tests. |
| §3.1 parameter breadth | Two required default-geometry ARR builds. Extra geometry should check width-floor elaboration where RTL becomes available. |
