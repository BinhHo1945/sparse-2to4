# SGEMM DV Regression Summary

Sign-off status **PASS**.

RTL simulations passed 54, failed 0, blocked 0.
Host pytest and vector generation **PASS**.
Questa DV syntax/lint **PASS**.
Traceability **PASS**.

## Tests and seeds

| Test | Configuration | Seed | Result | Evidence |
|---|---|---:|---|---|
| T01 | arr8 | 1 | PASS | sim_out\runs\arr8\T01_1\batch\vsim.log |
| T02 | arr8 | 1 | PASS | sim_out\runs\arr8\T02_1\batch\vsim.log |
| T03 | arr8 | 1 | PASS | sim_out\runs\arr8\T03_1\batch\vsim.log |
| T04 | arr8 | 1 | PASS | sim_out\runs\arr8\T04_1\batch\vsim.log |
| T05 | arr8 | 1 | PASS | sim_out\runs\arr8\T05_1\batch\vsim.log |
| T06 | arr8 | 1 | PASS | sim_out\runs\arr8\T06_1\batch\vsim.log |
| T07 | arr8 | 1 | PASS | sim_out\runs\arr8\T07_1\batch\vsim.log |
| T08 | arr8 | 1 | PASS | sim_out\runs\arr8\T08_1\batch\vsim.log |
| T08 | arr8 | 2 | PASS | sim_out\runs\arr8\T08_2\batch\vsim.log |
| T08 | arr8 | 3 | PASS | sim_out\runs\arr8\T08_3\batch\vsim.log |
| T08 | arr8 | 4 | PASS | sim_out\runs\arr8\T08_4\batch\vsim.log |
| T08 | arr8 | 5 | PASS | sim_out\runs\arr8\T08_5\batch\vsim.log |
| T08 | arr8 | 6 | PASS | sim_out\runs\arr8\T08_6\batch\vsim.log |
| T08 | arr8 | 7 | PASS | sim_out\runs\arr8\T08_7\batch\vsim.log |
| T08 | arr8 | 8 | PASS | sim_out\runs\arr8\T08_8\batch\vsim.log |
| T08 | arr8 | 9 | PASS | sim_out\runs\arr8\T08_9\batch\vsim.log |
| T08 | arr8 | 10 | PASS | sim_out\runs\arr8\T08_10\batch\vsim.log |
| T09 | arr8 | 1 | PASS | sim_out\runs\arr8\T09_1\batch\vsim.log |
| T09 | arr8 | 2 | PASS | sim_out\runs\arr8\T09_2\batch\vsim.log |
| T09 | arr8 | 3 | PASS | sim_out\runs\arr8\T09_3\batch\vsim.log |
| T09 | arr8 | 4 | PASS | sim_out\runs\arr8\T09_4\batch\vsim.log |
| T09 | arr8 | 5 | PASS | sim_out\runs\arr8\T09_5\batch\vsim.log |
| T09 | arr8 | 6 | PASS | sim_out\runs\arr8\T09_6\batch\vsim.log |
| T09 | arr8 | 7 | PASS | sim_out\runs\arr8\T09_7\batch\vsim.log |
| T09 | arr8 | 8 | PASS | sim_out\runs\arr8\T09_8\batch\vsim.log |
| T09 | arr8 | 9 | PASS | sim_out\runs\arr8\T09_9\batch\vsim.log |
| T09 | arr8 | 10 | PASS | sim_out\runs\arr8\T09_10\batch\vsim.log |
| T01 | arr16 | 1 | PASS | sim_out\runs\arr16\T01_1\batch\vsim.log |
| T02 | arr16 | 1 | PASS | sim_out\runs\arr16\T02_1\batch\vsim.log |
| T03 | arr16 | 1 | PASS | sim_out\runs\arr16\T03_1\batch\vsim.log |
| T04 | arr16 | 1 | PASS | sim_out\runs\arr16\T04_1\batch\vsim.log |
| T05 | arr16 | 1 | PASS | sim_out\runs\arr16\T05_1\batch\vsim.log |
| T06 | arr16 | 1 | PASS | sim_out\runs\arr16\T06_1\batch\vsim.log |
| T07 | arr16 | 1 | PASS | sim_out\runs\arr16\T07_1\batch\vsim.log |
| T08 | arr16 | 1 | PASS | sim_out\runs\arr16\T08_1\batch\vsim.log |
| T08 | arr16 | 2 | PASS | sim_out\runs\arr16\T08_2\batch\vsim.log |
| T08 | arr16 | 3 | PASS | sim_out\runs\arr16\T08_3\batch\vsim.log |
| T08 | arr16 | 4 | PASS | sim_out\runs\arr16\T08_4\batch\vsim.log |
| T08 | arr16 | 5 | PASS | sim_out\runs\arr16\T08_5\batch\vsim.log |
| T08 | arr16 | 6 | PASS | sim_out\runs\arr16\T08_6\batch\vsim.log |
| T08 | arr16 | 7 | PASS | sim_out\runs\arr16\T08_7\batch\vsim.log |
| T08 | arr16 | 8 | PASS | sim_out\runs\arr16\T08_8\batch\vsim.log |
| T08 | arr16 | 9 | PASS | sim_out\runs\arr16\T08_9\batch\vsim.log |
| T08 | arr16 | 10 | PASS | sim_out\runs\arr16\T08_10\batch\vsim.log |
| T09 | arr16 | 1 | PASS | sim_out\runs\arr16\T09_1\batch\vsim.log |
| T09 | arr16 | 2 | PASS | sim_out\runs\arr16\T09_2\batch\vsim.log |
| T09 | arr16 | 3 | PASS | sim_out\runs\arr16\T09_3\batch\vsim.log |
| T09 | arr16 | 4 | PASS | sim_out\runs\arr16\T09_4\batch\vsim.log |
| T09 | arr16 | 5 | PASS | sim_out\runs\arr16\T09_5\batch\vsim.log |
| T09 | arr16 | 6 | PASS | sim_out\runs\arr16\T09_6\batch\vsim.log |
| T09 | arr16 | 7 | PASS | sim_out\runs\arr16\T09_7\batch\vsim.log |
| T09 | arr16 | 8 | PASS | sim_out\runs\arr16\T09_8\batch\vsim.log |
| T09 | arr16 | 9 | PASS | sim_out\runs\arr16\T09_9\batch\vsim.log |
| T09 | arr16 | 10 | PASS | sim_out\runs\arr16\T09_10\batch\vsim.log |
| T06 selfcheck | arr8 | 1 | PASS | sim_out\selfcheck\arr8\T06_1\batch\vsim.log |
| T06 selfcheck | arr16 | 1 | PASS | sim_out\selfcheck\arr16\T06_1\batch\vsim.log |
| T10 toolchain | arr8 | — | PASS | compile and lint |
| T10 toolchain | arr16 | — | PASS | compile and lint |

## Live assertions

| Configuration | Assertion | Attempts | Pass | Fail |
|---|---|---:|---:|---:|
| arr8 | A01 | 381 | 381 | 0 |
| arr8 | A02 | 133539 | 133539 | 0 |
| arr8 | A03 | 133539 | 133539 | 0 |
| arr8 | A04 | 133539 | 133539 | 0 |
| arr8 | A05 | 133920 | 133920 | 0 |
| arr8 | A06 | 19584 | 19584 | 0 |
| arr8 | A07 | 381 | 381 | 0 |
| arr8 | A08 | 20260 | 20260 | 0 |
| arr16 | A01 | 381 | 381 | 0 |
| arr16 | A02 | 171644 | 171644 | 0 |
| arr16 | A03 | 171644 | 171644 | 0 |
| arr16 | A04 | 171644 | 171644 | 0 |
| arr16 | A05 | 172025 | 172025 | 0 |
| arr16 | A06 | 15280 | 15280 | 0 |
| arr16 | A07 | 381 | 381 | 0 |
| arr16 | A08 | 28163 | 28163 | 0 |

## Checker self-test

- arr8 PASS. Assertion failures A01=1, A02=1, A03=2, A04=1, A05=1, A06=1, A07=1, A08=1. Scoreboard faults caught 0=1, 1=1, 2=1, 3=1.
- arr16 PASS. Assertion failures A01=1, A02=1, A03=2, A04=1, A05=1, A06=1, A07=1, A08=1. Scoreboard faults caught 0=1, 1=1, 2=1, 3=1.

## Coverage

Required detailed bins hit 5244/5244.

| Group | Observed bins | Required detailed bins hit |
|---|---:|---:|
| C_cfg | 2 | 0/0 |
| C_cfg_latch | 1 | 0/0 |
| C_equiv | 2 | 2/2 |
| C_example | 5 | 0/0 |
| C_guard | 1 | 0/0 |
| C_host | 1 | 0/0 |
| C_invalid | 7 | 6/6 |
| C_known | 2 | 0/0 |
| C_latency | 64 | 0/0 |
| C_layout | 2 | 0/0 |
| C_mode | 2 | 0/0 |
| C_output | 29 | 24/24 |
| C_pair | 5120 | 5120/5120 |
| C_ports | 2 | 0/0 |
| C_preserve | 3 | 0/0 |
| C_read | 7 | 7/7 |
| C_reset | 65 | 6/6 |
| C_round | 24 | 16/16 |
| C_schedule | 6 | 6/6 |
| C_shape | 78 | 12/12 |
| C_sign | 9 | 9/9 |
| C_stress | 1 | 0/0 |
| C_tail | 28 | 6/6 |
| C_tools | 3 | 0/0 |
| C_transition | 8 | 4/4 |
| C_width | 8 | 6/6 |
| C_write | 20 | 20/20 |

### Coverage gaps


### Code coverage

- arr8: Branches                       356       356         0         1   100.00%; Conditions                      28        28         0         1   100.00%; Expressions                     59        59         0         1   100.00%; FSM States                       6         6         0         1   100.00%; FSM Transitions                 14        13         1         1    92.85%; Statements                    1223      1219         4         1    99.67%; Toggles                      22094     21902       192         1    99.13%; Total coverage (filtered view): 98.80%
- arr16: Branches                      1124      1124         0         1   100.00%; Conditions                      28        28         0         1   100.00%; Expressions                     75        75         0         1   100.00%; FSM States                       6         6         0         1   100.00%; FSM Transitions                 14        13         1         1    92.85%; Statements                    4183      4179         4         1    99.90%; Toggles                      81470     81278       192         1    99.76%; Total coverage (filtered view): 98.93%

## Bugs and limitations

- No local RTL bug reports.
- Internal pipeline stages and reset register implementation are outside direct port observability.
- Default geometry does not reach signed INT32 accumulator wrap. The reference model tests modulo wrap directly.
- Undefined Y cycles, out-of-range host writes and post-abort memory contents have no specified value.
