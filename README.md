# sparse-2to4

INT8 GEMM accelerator with dense and 2:4 structured-sparse modes and per-column requantization. Specification: `docs/SPEC.md`.

## RTL

Top module `sparse_gemm_top`; file list `rtl/rtl.f` (paths relative to the repository root).

| File | Content |
|---|---|
| `sgemm_pkg.sv` | Data widths, FSM state type, address-width helper |
| `sgemm_pe.sv` | Processing element: weight/index double buffer, two 4:1 muxes, two multipliers |
| `sgemm_array.sv` | PE grid with input skew and output deskew |
| `sgemm_acc_bank.sv` | M_BLK x ARR INT32 accumulators |
| `sgemm_postproc.sv` | 3-stage requantization and clamp |
| `sgemm_ctrl.sv` | FSM, tile loops, masks, cycle-exact timing |
| `sparse_gemm_top.sv` | Buffers, host ports, module wiring |

## Checks

Tools: Verilator 5.054, GCC and GNU Make from MSYS2 UCRT64, Questa Altera Starter FSE 2025.2. In an MSYS2 UCRT64 shell, add the Questa `win64` directory to `PATH` and set the Questa license variable (`SALT_LICENSE_SERVER`), then run from the repository root:

```sh
make -C rtl all              # Verilator -Wall lint and Questa compile, ARR=8 and 16
make -C rtl_tests test       # basic tests on Verilator and Questa, ARR=8
make -C rtl_tests test ARR=16
```

Build output goes under `sim_out/`.
