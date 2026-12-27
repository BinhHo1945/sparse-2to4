# sparse-2to4

INT8 GEMM accelerator with dense and 2:4 structured-sparse modes and per-column requantization, written in synthesizable SystemVerilog and verified against an independent Python golden model.

- `ARR` x `ARR` weight-stationary systolic array (`ARR` = 8 or 16), two multipliers per processing element.
- Mode is selected per operation: a PE covers 4 K positions in sparse mode and 2 in dense mode.
- INT32 accumulation, per-column bias, multiplier and round-half-even shift, zero-point and activation clamp.
- Cycle-exact completion time. For M=64, K=128, N=64 and `ARR`=8: 9065 cycles dense, 4841 sparse.

## Layout

| Path | Content |
|---|---|
| `docs/SPEC.md` | Frozen design specification (v1.1) |
| `docs/VERIFICATION_PLAN.md` | Verification plan and traceability matrix |
| `rtl/` | Synthesizable RTL, file list, lint and compile Makefile |
| `dv/` | Testbench, assertions, golden model and host tool, regression runner |
| `dv/results/summary.md` | Latest regression report |
| `CHANGELOG.md` | Project history |

Generated outputs go to `sim_out/` (git-ignored).

## RTL

Top module `sparse_gemm_top`; file list `rtl/rtl.f` (paths relative to the repository root). Ports, parameters and data layout are in section 3 of the specification.

| File | Content |
|---|---|
| `sgemm_pkg.sv` | Data widths, FSM state type, address-width helper |
| `sgemm_pe.sv` | Processing element: weight/index double buffer, two 4:1 muxes, two multipliers |
| `sgemm_array.sv` | PE grid with input skew and output deskew |
| `sgemm_acc_bank.sv` | M_BLK x ARR INT32 accumulators |
| `sgemm_postproc.sv` | 3-stage requantization and clamp |
| `sgemm_ctrl.sv` | FSM, tile loops, masks, cycle-exact timing |
| `sparse_gemm_top.sv` | Buffers, host ports, module wiring |

## Running the checks

Tools: Verilator 5.054, GCC, GNU Make and Python 3 with pytest from MSYS2 UCRT64, and Questa Altera Starter FSE 2025.2. In an MSYS2 UCRT64 shell, add the Questa `win64` directory to `PATH` and set the Questa license variable (`SALT_LICENSE_SERVER`). Run from the repository root.

```sh
make -C rtl all                            # Verilator -Wall lint and Questa compile, ARR=8 and 16
make -C dv run TEST=T01 SEED=1 CFG=arr8    # one test
make -C dv regress                         # all tests on ARR=8 and 16
make -C dv ci                              # regression plus checker self-test and coverage
```

`regress` and `ci` rewrite `dv/results/summary.md`.

## Status

The last recorded regression passes 54 of 54 RTL simulations on `ARR`=8 and 16, with all required coverage bins hit. Synthesis, timing analysis, FPGA and backend work are out of scope.
