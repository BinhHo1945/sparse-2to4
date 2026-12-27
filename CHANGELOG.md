# Changelog

## [0.1.10] - 2026-12-27

### Changed

- Record the passing SPEC 1.1 RTL regression and confirmed toolchain results in the verification plan.

## [0.1.9] - 2026-12-27

### Added

- Frozen specification `docs/SPEC.md` (v1.1).

### Changed

- Expand the README with features, layout and verification commands.

## [0.1.8] - 2026-12-27

### Changed

- Verify Y reads across either reset-overlap edge and recovery under SGEMM-SPEC 1.1.

## [0.1.7] - 2026-12-27

### Fixed

- Normalize filesystem arguments for Questa elaboration and simulation on Windows.

### Changed

- Record the passing sparse GEMM regression and coverage for ARR 8 and ARR 16.

## [0.1.6] - 2026-12-27

### Removed

- Temporary RTL bring-up tests; they are not part of the deliverables.

## [0.1.5] - 2026-12-26

### Added

- `rtl_tests/`: basic spec-derived regression (15 cases) for Verilator and Questa.

## [0.1.4] - 2026-12-26

### Added

- RTL of `sparse_gemm_top`: dense and 2:4 sparse modes, ARR 8 and 16, file list `rtl/rtl.f`.
- `rtl/Makefile` with Verilator lint and Questa compile targets.

## [0.1.3] - 2026-12-27

### Changed

- Rename the verification plan to VERIFICATION_PLAN.md and update the traceability checker.

## [0.1.2] - 2026-12-27

### Added

- Complete ARR8 and ARR16 pin-level suite with exhaustive sparse selectors, protocol stress and reset recovery.
- Black-box assertions, fault injection, coverage accounting and reproducible Questa regression.
- Initial sign-off report with the missing RTL filelist recorded.

## [0.1.1] - 2026-12-27

### Added

- Exact integer golden model, host pruning and compression, and independent pytest checks.

## [0.1.0] - 2026-12-27

### Added

- Verification plan and requirement traceability for the 2:4 sparse GEMM accelerator.
- Ignore rules for local instructions and verification artifacts.
