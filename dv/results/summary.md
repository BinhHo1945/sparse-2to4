# SGEMM DV Regression Summary

Sign-off status **OPEN**.

RTL simulations passed 0, failed 0, blocked 54.
Host pytest and vector generation **PASS**.
Questa DV syntax/lint **PASS**.
Traceability **PASS**.

## Tests and seeds

| Test | Configuration | Seed | Result | Evidence |
|---|---|---:|---|---|
| T01 | arr8 | 1 | BLOCKED | rtl/rtl.f is absent |
| T02 | arr8 | 1 | BLOCKED | rtl/rtl.f is absent |
| T03 | arr8 | 1 | BLOCKED | rtl/rtl.f is absent |
| T04 | arr8 | 1 | BLOCKED | rtl/rtl.f is absent |
| T05 | arr8 | 1 | BLOCKED | rtl/rtl.f is absent |
| T06 selfcheck | arr8 | 1 | BLOCKED | rtl/rtl.f is absent |
| T07 | arr8 | 1 | BLOCKED | rtl/rtl.f is absent |
| T08 | arr8 | 1 | BLOCKED | rtl/rtl.f is absent |
| T08 | arr8 | 2 | BLOCKED | rtl/rtl.f is absent |
| T08 | arr8 | 3 | BLOCKED | rtl/rtl.f is absent |
| T08 | arr8 | 4 | BLOCKED | rtl/rtl.f is absent |
| T08 | arr8 | 5 | BLOCKED | rtl/rtl.f is absent |
| T08 | arr8 | 6 | BLOCKED | rtl/rtl.f is absent |
| T08 | arr8 | 7 | BLOCKED | rtl/rtl.f is absent |
| T08 | arr8 | 8 | BLOCKED | rtl/rtl.f is absent |
| T08 | arr8 | 9 | BLOCKED | rtl/rtl.f is absent |
| T08 | arr8 | 10 | BLOCKED | rtl/rtl.f is absent |
| T09 | arr8 | 1 | BLOCKED | rtl/rtl.f is absent |
| T09 | arr8 | 2 | BLOCKED | rtl/rtl.f is absent |
| T09 | arr8 | 3 | BLOCKED | rtl/rtl.f is absent |
| T09 | arr8 | 4 | BLOCKED | rtl/rtl.f is absent |
| T09 | arr8 | 5 | BLOCKED | rtl/rtl.f is absent |
| T09 | arr8 | 6 | BLOCKED | rtl/rtl.f is absent |
| T09 | arr8 | 7 | BLOCKED | rtl/rtl.f is absent |
| T09 | arr8 | 8 | BLOCKED | rtl/rtl.f is absent |
| T09 | arr8 | 9 | BLOCKED | rtl/rtl.f is absent |
| T09 | arr8 | 10 | BLOCKED | rtl/rtl.f is absent |
| T01 | arr16 | 1 | BLOCKED | rtl/rtl.f is absent |
| T02 | arr16 | 1 | BLOCKED | rtl/rtl.f is absent |
| T03 | arr16 | 1 | BLOCKED | rtl/rtl.f is absent |
| T04 | arr16 | 1 | BLOCKED | rtl/rtl.f is absent |
| T05 | arr16 | 1 | BLOCKED | rtl/rtl.f is absent |
| T06 selfcheck | arr16 | 1 | BLOCKED | rtl/rtl.f is absent |
| T07 | arr16 | 1 | BLOCKED | rtl/rtl.f is absent |
| T08 | arr16 | 1 | BLOCKED | rtl/rtl.f is absent |
| T08 | arr16 | 2 | BLOCKED | rtl/rtl.f is absent |
| T08 | arr16 | 3 | BLOCKED | rtl/rtl.f is absent |
| T08 | arr16 | 4 | BLOCKED | rtl/rtl.f is absent |
| T08 | arr16 | 5 | BLOCKED | rtl/rtl.f is absent |
| T08 | arr16 | 6 | BLOCKED | rtl/rtl.f is absent |
| T08 | arr16 | 7 | BLOCKED | rtl/rtl.f is absent |
| T08 | arr16 | 8 | BLOCKED | rtl/rtl.f is absent |
| T08 | arr16 | 9 | BLOCKED | rtl/rtl.f is absent |
| T08 | arr16 | 10 | BLOCKED | rtl/rtl.f is absent |
| T09 | arr16 | 1 | BLOCKED | rtl/rtl.f is absent |
| T09 | arr16 | 2 | BLOCKED | rtl/rtl.f is absent |
| T09 | arr16 | 3 | BLOCKED | rtl/rtl.f is absent |
| T09 | arr16 | 4 | BLOCKED | rtl/rtl.f is absent |
| T09 | arr16 | 5 | BLOCKED | rtl/rtl.f is absent |
| T09 | arr16 | 6 | BLOCKED | rtl/rtl.f is absent |
| T09 | arr16 | 7 | BLOCKED | rtl/rtl.f is absent |
| T09 | arr16 | 8 | BLOCKED | rtl/rtl.f is absent |
| T09 | arr16 | 9 | BLOCKED | rtl/rtl.f is absent |
| T09 | arr16 | 10 | BLOCKED | rtl/rtl.f is absent |
| T06 selfcheck | arr8 | 1 | BLOCKED | rtl/rtl.f is absent |
| T06 selfcheck | arr16 | 1 | BLOCKED | rtl/rtl.f is absent |
| T10 toolchain | arr8 | — | BLOCKED | compile and lint |
| T10 toolchain | arr16 | — | BLOCKED | compile and lint |

## Live assertions

| Configuration | Assertion | Attempts | Pass | Fail |
|---|---|---:|---:|---:|
| arr8 | A01 | 0 | 0 | 0 |
| arr8 | A02 | 0 | 0 | 0 |
| arr8 | A03 | 0 | 0 | 0 |
| arr8 | A04 | 0 | 0 | 0 |
| arr8 | A05 | 0 | 0 | 0 |
| arr8 | A06 | 0 | 0 | 0 |
| arr8 | A07 | 0 | 0 | 0 |
| arr8 | A08 | 0 | 0 | 0 |
| arr16 | A01 | 0 | 0 | 0 |
| arr16 | A02 | 0 | 0 | 0 |
| arr16 | A03 | 0 | 0 | 0 |
| arr16 | A04 | 0 | 0 | 0 |
| arr16 | A05 | 0 | 0 | 0 |
| arr16 | A06 | 0 | 0 | 0 |
| arr16 | A07 | 0 | 0 | 0 |
| arr16 | A08 | 0 | 0 | 0 |

## Checker self-test

- arr8 BLOCKED. Assertion failures unavailable. Scoreboard faults caught unavailable.
- arr16 BLOCKED. Assertion failures unavailable. Scoreboard faults caught unavailable.

## Coverage

Required detailed bins hit 0/5241.

| Group | Observed bins | Required detailed bins hit |
|---|---:|---:|
| C_cfg | 0 | 0/0 |
| C_cfg_latch | 0 | 0/0 |
| C_equiv | 0 | 0/2 |
| C_example | 0 | 0/0 |
| C_guard | 1 | 0/0 |
| C_host | 1 | 0/0 |
| C_invalid | 0 | 0/6 |
| C_known | 0 | 0/0 |
| C_latency | 0 | 0/0 |
| C_layout | 0 | 0/0 |
| C_mode | 0 | 0/0 |
| C_output | 0 | 0/24 |
| C_pair | 0 | 0/5120 |
| C_ports | 0 | 0/0 |
| C_preserve | 0 | 0/0 |
| C_read | 0 | 0/4 |
| C_reset | 0 | 0/6 |
| C_round | 0 | 0/16 |
| C_schedule | 0 | 0/6 |
| C_shape | 0 | 0/12 |
| C_sign | 0 | 0/9 |
| C_stress | 0 | 0/0 |
| C_tail | 0 | 0/6 |
| C_tools | 1 | 0/0 |
| C_transition | 0 | 0/4 |
| C_width | 1 | 0/6 |
| C_write | 0 | 0/20 |

### Coverage gaps

- Unhit requirement families C_cfg, C_cfg_latch, C_equiv, C_example, C_invalid, C_known, C_latency, C_layout, C_mode, C_output, C_pair, C_ports, C_preserve, C_read, C_reset, C_round, C_schedule, C_shape, C_sign, C_stress, C_tail, C_transition, C_write.
- C_equiv: arr16, arr8 (RTL filelist unavailable).
- C_invalid: k:above, k:zero, m:above, m:zero, n:above, n:zero (RTL filelist unavailable).
- C_output: 24 named bins; see coverage_holes.json (RTL filelist unavailable).
- C_pair: 5120 named bins; see coverage_holes.json (RTL filelist unavailable).
- C_read: burst, busy, defined, done (RTL filelist unavailable).
- C_reset: early, first_release_start, first_release_valid_after_abort, last, middle, random (RTL filelist unavailable).
- C_round: neg:above, neg:below, neg:exact, neg:tie_even, neg:tie_odd, pos:above, pos:below, pos:exact, pos:tie_even, pos:tie_odd, shift=0, shift=1, shift=31, shift=32, shift=62, shift=63 (RTL filelist unavailable).
- C_schedule: accept_invalid, accept_valid, busy, done_err, done_ok, idle (RTL filelist unavailable).
- C_shape: dense:k:1, dense:k:128, dense:m:1, dense:m:64, dense:n:1, dense:n:64, sparse:k:1, sparse:k:128, sparse:m:1, sparse:m:64, sparse:n:1, sparse:n:64 (RTL filelist unavailable).
- C_sign: neg:neg, neg:pos, neg:zero, pos:neg, pos:pos, pos:zero, zero:neg, zero:pos, zero:zero (RTL filelist unavailable).
- C_tail: dense:k_mod=0, dense:k_mod=1, sparse:k_mod=0, sparse:k_mod=1, sparse:k_mod=2, sparse:k_mod=3 (RTL filelist unavailable).
- C_transition: invalid:invalid, invalid:valid, valid:invalid, valid:valid (RTL filelist unavailable).
- C_width: bias_wide_neg, bias_wide_pos, mult_max, mult_zero, product_wide, sum_at_least_17_bits (RTL filelist unavailable).
- C_write: a:busy, a:done, a:idle, a:start, a:start_done, i:busy, i:done, i:idle, i:start, i:start_done, p:busy, p:done, p:idle, p:start, p:start_done, w:busy, w:done, w:idle, w:start, w:start_done (RTL filelist unavailable).

### Code coverage

- Status: No code coverage. RTL filelist absent.

## Bugs and limitations

- No local RTL bug reports.
- Internal pipeline stages and reset register implementation are outside direct port observability.
- Default geometry does not reach signed INT32 accumulator wrap. The reference model tests modulo wrap directly.
- Undefined Y cycles, out-of-range host writes and post-abort memory contents have no specified value.
