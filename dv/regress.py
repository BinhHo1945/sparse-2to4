"""Purpose: Run the complete SGEMM verification flow on both array sizes.
Parameters: Makefile target, test, seed, configuration and timeout environment.
Operation: Drive Questa in isolated directories, parse final markers and checker
counters, rerun failed simulations with waves, and produce a sign-off report.
"""

import argparse
from collections import Counter
import json
import os
from pathlib import Path
import re
import shlex
import shutil
import subprocess
import sys
import time

from check_trace import validate
from model.vectors import RANDOM_TESTS, TESTS, generate


ROOT = Path(__file__).resolve().parents[1]
DV = ROOT / "dv"
OUT = ROOT / "sim_out"
RESULT = DV / "results" / "summary.md"
FILELIST = ROOT / "rtl" / "rtl.f"
CONFIGS = (8, 16)
CHECKS = set(range(1, 9))
PASS = "ALL TESTS PASSED"
COUNTS = re.compile(r"SVA copy=(\d) id=A(\d+) attempts=(\d+) passed=(\d+) failed=(\d+)")
SIM_TIMEOUT = float(os.environ.get("DV_SIM_TIMEOUT", "180"))
DEADLINE = time.monotonic() + float(os.environ.get("DV_REGRESSION_TIMEOUT", "3600"))


# Keep all subprocess artifacts isolated and report timeouts as failed commands.
def command(argv, cwd, log, *, timeout=SIM_TIMEOUT):
    cwd.mkdir(parents=True, exist_ok=True)
    log.parent.mkdir(parents=True, exist_ok=True)
    try:
        child = subprocess.run(
            [arg.as_posix() if isinstance(arg, Path) else str(arg) for arg in argv],
            cwd=cwd, stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT, encoding="utf-8", errors="replace",
            timeout=max(0.1, min(timeout, DEADLINE - time.monotonic())), check=False,
        )
        code, output = child.returncode, child.stdout
    except (OSError, subprocess.TimeoutExpired) as error:
        partial = getattr(error, "stdout", None) or b""
        if isinstance(partial, bytes):
            partial = partial.decode("utf-8", "replace")
        output = f"{partial}\n{'TIMEOUT' if isinstance(error, subprocess.TimeoutExpired) else '[FAIL]'}: {error}\n"
        code = 124 if isinstance(error, subprocess.TimeoutExpired) else 127
    log.write_text(output, encoding="utf-8")
    return code, output


# Allow installations outside PATH to be selected explicitly.
def tool(name, fallback=None):
    return os.environ.get(name.upper(), fallback or name)


# Read only the authorized RTL filelist and resolve its relative path entries.
def source_arguments(path):
    args = []
    text = path.read_text(encoding="utf-8-sig")
    for line in text.splitlines():
        line = re.sub(r"(^|\s)//.*$", "", line).strip()
        if not line or line.startswith("#"):
            continue
        args.extend(token.strip('"') for token in shlex.split(line, posix=False, comments=True))
    normalized = []

    # Support filelists written relative to the repository or to their own directory.
    def absolute(token):
        item = Path(token)
        if item.is_absolute():
            return item.as_posix()
        relative_to_root = ROOT / item
        return (relative_to_root if relative_to_root.exists() else path.parent / item).resolve().as_posix()

    tokens = iter(args)
    for token in tokens:
        if token in ("-f", "-F"):
            normalized.extend(source_arguments(Path(absolute(next(tokens)))))
        elif token in ("-v", "-y"):
            normalized.extend((token, absolute(next(tokens))))
        elif token.startswith("+incdir+"):
            dirs = token.split("+")[2:]
            normalized.append("+incdir+" + "+".join(map(absolute, dirs)))
        elif token.startswith(("+", "-")):
            normalized.append(token)
        else:
            normalized.append(absolute(token))
    return normalized


# Build a private ModelSim library map shared by the test working directories.
def library(directory):
    directory.mkdir(parents=True, exist_ok=True)
    ini = directory / "modelsim.ini"
    if not ini.exists():
        if command([tool("vmap"), "-c"], directory, directory / "vmap_copy.log")[0]:
            return False
    if not (directory / "work").exists():
        if command([tool("vlib"), "work"], directory, directory / "vlib.log")[0]:
            return False
    return command(
        [tool("vmap"), "-ini", ini, "work", directory / "work"],
        directory, directory / "vmap.log",
    )[0] == 0


# Compile DV only even when real RTL is unavailable. This is syntax/lint evidence.
def lint():
    folder = OUT / "lint"
    if not library(folder):
        print("[FAIL] Questa could not initialize the DV lint library")
        return False
    rc, output = command(
        [tool("vlog"), "-ini", folder / "modelsim.ini", "-sv", "-lint",
         DV / "sparse_gemm_sva.sv", DV / "tb_top.sv"],
        folder, folder / "lint.log",
    )
    ok = rc == 0 and not re.search(r"\*\* Warning:", output)
    print(f"[{'PASS' if ok else 'FAIL'}] DV Questa syntax/lint ({folder / 'lint.log'})")
    return ok


# Write a batch macro so onerror/onbreak apply to the run command.
def do_macro(directory, name, body):
    directory.mkdir(parents=True, exist_ok=True)
    (directory / name).write_text(body + "\n", encoding="ascii")
    return f"do {name}"


# Compile each ARR build using the original RTL source order, then elaborate its top.
def compile_design(arr, *, coverage=False):
    if not FILELIST.is_file():
        return False, "rtl/rtl.f is absent"
    folder = OUT / ("questa_cover" if coverage else "questa") / f"arr{arr}"
    if not library(folder):
        return False, "Questa library setup failed"
    ini = folder / "modelsim.ini"
    flags = ["+cover=bcesft"] if coverage else []
    rc, _ = command(
        [tool("vlog"), "-ini", ini, "-sv", "-lint", *flags, *source_arguments(FILELIST),
         DV / "sparse_gemm_sva.sv", DV / "tb_top.sv"],
        folder, folder / "compile.log",
    )
    if rc:
        return False, "Questa compile failed"
    options = ["-coverage"] if coverage else []
    script = do_macro(folder, "elaborate.do", "onerror {quit -code 2}\nputs SGEMM_ELABORATED\nquit -code 0")
    rc, output = command(
        [tool("vsim"), "-c", "-ini", ini, *options, f"-gARR={arr}", "work.tb_top", "-do", script],
        folder, folder / "elaborate.log",
    )
    if rc or not re.search(r"(?m)^SGEMM_ELABORATED\s*$", output):
        return False, "Questa elaboration failed"
    if not coverage:
        # Y depth one exercises the width floor in §3.2.
        rc, output = command(
            [tool("vsim"), "-c", "-ini", ini, f"-gARR={arr}", "-gMAX_M=1", f"-gMAX_K={4*arr}",
             f"-gMAX_N={arr}", "-gM_BLK=1", "work.sparse_gemm_top", "-do", script],
            folder, folder / "minimal_geometry.log",
        )
        if rc or not re.search(r"(?m)^SGEMM_ELABORATED\s*$", output):
            return False, "Questa minimum geometry elaboration failed"
    return True, ""


# Support the MSYS2 Perl launcher and ordinary POSIX Verilator installations.
def verilator_prefix():
    executable = os.environ.get("VERILATOR") or shutil.which("verilator")
    if not executable and os.name == "nt":
        default = Path("C:/msys64/ucrt64/bin/verilator")
        if default.is_file():
            executable = str(default)
    if os.name == "nt" and executable and Path(executable).suffix.lower() not in (".exe", ".bat", ".cmd"):
        perl = shutil.which("perl") or "C:/msys64/usr/bin/perl.exe"
        return [perl, executable]
    return [executable or "verilator"]


# Verify CON-002 on DUT without printing annotated RTL.
def verilator_lint(arr, coverage=False):
    folder = OUT / ("verilator_coverage" if coverage else "verilator_lint") / f"arr{arr}"
    mode = ["--cc", "--build", "--coverage", "-CFLAGS", "-O1"] if coverage else ["--lint-only"]
    rc, _ = command(
        [*verilator_prefix(), *mode, "-Wall", "--top-module", "sparse_gemm_top",
         f"-GARR={arr}", *source_arguments(FILELIST)],
        folder, folder / "verilator.log",
    )
    return rc == 0


# Run independent Python checks and generate every configured vector set.
def golden(seeds):
    basetemp = OUT / "pytest"
    if basetemp.resolve() != basetemp or basetemp.is_symlink():
        raise RuntimeError(f"Unexpected pytest work directory {basetemp}")
    rc, pylog = command(
        [sys.executable, "-m", "pytest", "-q", "--basetemp", basetemp, DV / "model"],
        ROOT, OUT / "golden.log",
    )
    print(pylog.strip())
    if rc:
        return False
    planned = Counter()
    for test, arr, seed in schedule(seeds):
        planned.update(generate(test, arr, seed, vector_path(test, arr, seed)).cover)
    holes = sorted(required_bins() - planned.keys())
    if holes:
        print(f"[FAIL] scheduled stimuli miss {len(holes)} required bins: {holes[:20]}")
        return False
    print(f"[PASS] {len(required_bins())} required bins scheduled across {len(schedule(seeds))} vector sets")
    return True


# Seed values are stable across reruns and independent between configurations.
def schedule(seeds):
    return [
        (test, arr, seed) for arr in CONFIGS for test in TESTS
        for seed in (range(1, seeds + 1) if test in RANDOM_TESTS else (1,))
    ]


# Keep vector products out of version control.
def vector_path(test, arr, seed):
    return OUT / "vectors" / f"arr{arr}" / f"{test}_{seed}.vec"


# Parse real pass/attempt/fail counters separately from the injected copy.
def parse_counts(output, copy):
    return {
        int(idx): (int(attempt), int(passed), int(failed))
        for variant, idx, attempt, passed, failed in COUNTS.findall(output)
        if int(variant) == copy
    }


# Start batch Questa and capture the exact final marker, runtime and waves.
def simulate(test, arr, seed, *, wave=False, selfcheck=False, coverage=False):
    path = vector_path(test, arr, seed)
    metadata = json.loads(path.with_suffix(".json").read_text(encoding="ascii"))
    root = OUT / ("selfcheck" if selfcheck else "runs") / f"arr{arr}" / f"{test}_{seed}"
    directory = root / ("wave" if wave else "coverage" if coverage else "batch")
    lib = OUT / ("questa_cover" if coverage else "questa") / f"arr{arr}"
    args = [f"+TEST={test}", f"+CFG=arr{arr}", f"+SEED={seed}", f"+VEC={path.as_posix()}"]
    if wave:
        args.append("+WAVE")
    if os.environ.get("VERBOSE"):
        args.append("+VERBOSE")
    if selfcheck:
        args.append("+SELFCHECK")
        args.extend(f"+M_{name.upper()}={cycle}" for name, cycle in metadata["probes"].items())
    do = "onerror {quit -code 2}\nonbreak {quit -code 0}\nrun -all\nquit -code 0"
    options = []
    if coverage:
        options = ["-coverage"]
        do = "coverage save -onexit -instance /tb_top/dut result.ucdb\n" + do
    script = do_macro(directory, "run.do", do)
    rc, output = command(
        [tool("vsim"), "-c", "-ini", lib / "modelsim.ini", "-onfinish", "stop",
         *options, f"-gARR={arr}", "work.tb_top", *args, "-do", script],
        directory, directory / "vsim.log",
    )
    counts = parse_counts(output, 0)
    good = (
        rc == 0 and PASS in output and "TEST FINISHED WITH" not in output and "TIMEOUT" not in output
        and set(counts) == CHECKS
        and all(attempt == passed and failed == 0 for attempt, passed, failed in counts.values())
    )
    return {
        "test": test, "cfg": f"arr{arr}", "seed": seed, "status": "PASS" if good else "FAIL",
        "log": str((directory / "vsim.log").relative_to(ROOT)), "assertion": counts,
        "fault_assertion": parse_counts(output, 1),
        "scoreboard": {int(kind): int(n) for kind, n in re.findall(r"SCOREBOARD kind=(\d+) detected=(\d+)", output)},
        "bins": metadata["bins"] if good else {}, "cycles": metadata["cycles"],
    }


# Refresh one case and keep the first failure as evidence even if its retry passes.
def run_case(test, arr, seed, *, rebuild_vectors=False):
    path = vector_path(test, arr, seed)
    if rebuild_vectors or not path.exists():
        generate(test, arr, seed, path)
    record = simulate(test, arr, seed)
    if record["status"] == "FAIL" and time.monotonic() < DEADLINE:
        repeat = simulate(test, arr, seed, wave=True)
        record["wave_replay"] = repeat["log"]
    print(f"[{record['status']}] {test} arr{arr} seed={seed} {record['log']}", flush=True)
    return record


# Aggregate mutation hits across T06. A real DUT pass is mandatory in the same run.
def selfcheck_result(arr):
    record = simulate("T06", arr, 1, selfcheck=True)
    caught_assertions = {idx for idx, values in record["fault_assertion"].items() if values[2]}
    caught_scoreboard = {idx for idx, detected in record["scoreboard"].items() if detected == 1}
    ok = record["status"] == "PASS" and caught_assertions == CHECKS and caught_scoreboard == {0, 1, 2, 3}
    record["status"] = "PASS" if ok else "FAIL"
    print(f"[{record['status']}] checker injection arr{arr} assertions={sorted(caught_assertions)} "
          f"scoreboard={sorted(caught_scoreboard)}")
    return record


# Probe vendor coverage and retain summary-only code coverage statistics.
def code_coverage(seeds):
    records = {}
    for arr in CONFIGS:
        built, detail = compile_design(arr, coverage=True)
        passes = []
        if built:
            for test, _, seed in (case for case in schedule(seeds) if case[1] == arr):
                run = simulate(test, arr, seed, coverage=True)
                data = OUT / "runs" / f"arr{arr}" / f"{test}_{seed}" / "coverage" / "result.ucdb"
                if run["status"] == "PASS" and data.is_file():
                    passes.append(data)
            folder = OUT / "code_coverage" / f"arr{arr}"
            merged = folder / "merged.ucdb"
            if passes and command(
                [tool("vcover"), "merge", merged, *passes], folder, folder / "merge.log"
            )[0] == 0:
                rc, output = command(
                    [tool("vcover"), "report", "-summary", merged], folder, folder / "summary.log"
                )
                percentages = [line.strip() for line in output.splitlines() if re.search(r"\d+(?:\.\d+)?\s*%", line)]
                if rc == 0 and percentages:
                    records[f"arr{arr}"] = "; ".join(percentages)
                    continue
            detail = "no usable Questa UCDB summary"
        fallback = verilator_lint(arr, coverage=True)
        records[f"arr{arr}"] = (
            f"No code coverage percentages. {detail}. "
            + ("Verilator coverage translation passed; a sampled runtime report is unavailable."
               if fallback else "Verilator coverage translation failed.")
        )
    return records


# Required bins are derived independently of the generated stimulus manifests.
def required_bins():
    bins = {
        f"C_pair/{arr}:{row}:{col}:{i}:{j}" for arr in CONFIGS for row in range(arr)
        for col in range(arr) for i in range(4) for j in range(4)
    }
    bins.update(f"C_transition/{a}:{b}" for a in ("valid", "invalid") for b in ("valid", "invalid"))
    bins.update(f"C_invalid/{axis}:{case}" for axis in ("m", "k", "n") for case in ("zero", "above"))
    bins.update(f"C_reset/{case}" for case in ("early", "middle", "last", "random", "first_release_start"))
    bins.update(f"C_round/shift={shift}" for shift in (0, 1, 31, 32, 62, 63))
    bins.update(f"C_round/{sign}:{case}" for sign in ("pos", "neg") for case in ("exact", "below", "above", "tie_even", "tie_odd"))
    bins.update(f"C_write/{port}:{phase}" for port in "awip" for phase in ("idle", "busy", "start", "done", "start_done"))
    bins.update(f"C_output/{group}:{kind}" for group in ("sat", "clamp") for kind in ("low", "inside", "high"))
    bins.update(f"C_read/{kind}" for kind in ("defined", "burst", "busy", "done",
                                                     "reset_at_request", "reset_at_response", "first_after_reset"))
    bins.update(f"C_equiv/arr{arr}" for arr in CONFIGS)
    bins.add("C_reset/first_release_valid_after_abort")
    bins.update(f"C_schedule/{phase}" for phase in ("idle", "busy", "done_ok", "done_err", "accept_valid", "accept_invalid"))
    bins.update(f"C_width/{name}" for name in ("bias_wide_neg", "bias_wide_pos", "product_wide",
                                              "sum_at_least_17_bits", "mult_zero", "mult_max"))
    bins.update(f"C_sign/{a}:{w}" for a in ("neg", "zero", "pos") for w in ("neg", "zero", "pos"))
    bins.update(f"C_output/cross:{mode}:{operand}:{output}" for mode in ("dense", "sparse")
                for operand in ("zero", "ordinary", "boundary") for output in ("low", "inside", "high"))
    bins.update(f"C_shape/{mode}:{axis}:{size}" for mode in ("dense", "sparse")
                for axis, max_size in (("m", 64), ("k", 128), ("n", 64)) for size in (1, max_size))
    bins.update(f"C_tail/{mode}:k_mod={rem}" for mode, group in (("dense", 2), ("sparse", 4)) for rem in range(group))
    return bins


# Merge only observed passes and compare planned families and explicit crosses.
def coverage_summary(data):
    counts = Counter()
    for run in data["runs"]:
        counts.update(run.get("bins", {}) if run["status"] == "PASS" else {})
    if data.get("golden"):
        counts.update({"C_guard/host": 1, "C_width/host_wrap": 1, "C_host/host_pytest": 1})
    if data.get("lint"):
        counts["C_tools/dv_questa_lint"] += 1
    for cfg, status in data.get("tools", {}).items():
        if status == "PASS":
            counts[f"C_tools/{cfg}:rtl_compile_lint"] += 1
    rows, _ = validate(ROOT)
    required = required_bins()
    families = {name for row in rows.values() for name in row}
    totals = Counter(key.split("/", 1)[0] for key in required)
    covered = Counter(key.split("/", 1)[0] for key in required if counts[key])
    missing = sorted(key for key in required if not counts[key])
    missing_families = sorted(family for family in families if not any(key.startswith(family + "/") for key in counts))
    return counts, totals, covered, missing, missing_families


# Write deterministic reports with skipped tests shown explicitly as blocked.
def report(data):
    counts, totals, covered, missing, missing_families = coverage_summary(data)
    runs = data["runs"]
    tally = Counter(run["status"] for run in runs)
    complete = (
        all(data.get(item) for item in ("golden", "lint", "trace"))
        and len(runs) == len(schedule(data["seeds"]))
        and tally["PASS"] == len(runs)
        and all(data.get("tools", {}).get(f"arr{arr}") == "PASS" for arr in CONFIGS)
        and len(data.get("selfchecks", [])) == len(CONFIGS)
        and all(item["status"] == "PASS" for item in data.get("selfchecks", []))
        and not missing and not missing_families
    )
    title = "PASS" if complete else "OPEN"
    lines = [
        "# SGEMM DV Regression Summary", "", f"Sign-off status **{title}**.", "",
        f"RTL simulations passed {tally['PASS']}, failed {tally['FAIL']}, blocked {tally['BLOCKED']}.",
        f"Host pytest and vector generation **{'PASS' if data.get('golden') else 'OPEN'}**.",
        f"Questa DV syntax/lint **{'PASS' if data.get('lint') else 'OPEN'}**.",
        f"Traceability **{'PASS' if data.get('trace') else 'OPEN'}**.", "",
        "## Tests and seeds", "", "| Test | Configuration | Seed | Result | Evidence |",
        "|---|---|---:|---|---|",
    ]
    for run in runs + data.get("selfchecks", []):
        name = run["test"] + (" selfcheck" if run in data.get("selfchecks", []) else "")
        evidence = run.get("reason", run.get("log", ""))
        if run.get("wave_replay"):
            evidence += f"; waveform replay {run['wave_replay']}"
        lines.append(f"| {name} | {run['cfg']} | {run['seed']} | {run['status']} | {evidence} |")
    for cfg, result in data.get("tools", {}).items():
        lines.append(f"| T10 toolchain | {cfg} | — | {result} | compile and lint |")
    lines.extend(("", "## Live assertions", "", "| Configuration | Assertion | Attempts | Pass | Fail |",
                  "|---|---|---:|---:|---:|"))
    for arr in CONFIGS:
        cfg = f"arr{arr}"
        for assertion in sorted(CHECKS):
            counts_list = [run.get("assertion", {}).get(str(assertion), (0, 0, 0)) for run in runs if run["cfg"] == cfg]
            attempt, passed, failed = (sum(values[i] for values in counts_list) for i in range(3))
            lines.append(f"| {cfg} | A{assertion:02d} | {attempt} | {passed} | {failed} |")
            complete &= attempt > 0 and failed == 0
    lines[2] = f"Sign-off status **{'PASS' if complete else 'OPEN'}**."
    lines.extend(("", "## Checker self-test", ""))
    for item in data.get("selfchecks", []):
        faults = ", ".join(f"A{int(idx):02d}={values[2]}" for idx, values in item.get("fault_assertion", {}).items())
        score = ", ".join(f"{kind}={count}" for kind, count in item.get("scoreboard", {}).items())
        lines.append(f"- {item['cfg']} {item['status']}. Assertion failures {faults or 'unavailable'}. "
                     f"Scoreboard faults caught {score or 'unavailable'}.")
    lines.extend(("", "## Coverage", "", f"Required detailed bins hit {sum(covered.values())}/{sum(totals.values())}.",
                  "", "| Group | Observed bins | Required detailed bins hit |",
                  "|---|---:|---:|"))
    observed = Counter(key.split("/", 1)[0] for key in counts)
    for family in sorted(totals.keys() | observed.keys() | set(missing_families)):
        lines.append(f"| {family} | {observed[family]} | {covered[family]}/{totals[family]} |")
    lines.extend(("", "### Coverage gaps", ""))
    if missing_families:
        lines.append("- Unhit requirement families " + ", ".join(missing_families) + ".")
    for family in sorted(totals):
        holes = [name.split("/", 1)[1] for name in missing if name.startswith(family + "/")]
        if holes:
            reason = "RTL filelist unavailable" if not FILELIST.is_file() else "no passing execution covered this bin"
            detail = ", ".join(holes) if len(holes) <= 20 else f"{len(holes)} named bins; see coverage_holes.json"
            lines.append(f"- {family}: {detail} ({reason}).")
    lines.extend(("", "### Code coverage", ""))
    detail = "RTL filelist absent" if not FILELIST.is_file() else "RTL coverage run pending"
    coverage = data.get("code_coverage") or {"Status": f"No code coverage. {detail}."}
    lines.extend(f"- {cfg}: {value}" for cfg, value in coverage.items())
    lines.extend(("", "## Bugs and limitations", ""))
    bugs = sorted((ROOT / "bug_reports").glob("BUG-*.md"))
    if bugs:
        for bug in bugs:
            closed = re.search(r"(?im)^status\s*:?\s*closed\s*$", bug.read_text(encoding="utf-8-sig"))
            lines.append(f"- {'Closed' if closed else 'Open'} {bug.name}.")
    else:
        lines.append("- No local RTL bug reports.")
    lines.extend((
        "- Internal pipeline stages and reset register implementation are outside direct port observability.",
        "- Default geometry does not reach signed INT32 accumulator wrap. The reference model tests modulo wrap directly.",
        "- Undefined Y cycles, out-of-range host writes and post-abort memory contents have no specified value.",
    ))
    RESULT.parent.mkdir(parents=True, exist_ok=True)
    RESULT.write_text("\n".join(lines) + "\n", encoding="utf-8")
    (OUT / "coverage_holes.json").write_text(json.dumps(missing, indent=2) + "\n", encoding="ascii")
    print(f"[INFO] sign-off report {RESULT}")
    return complete


# Use one manifest for report/cov reruns and normalize assertion keys to JSON.
def save(data):
    OUT.mkdir(parents=True, exist_ok=True)
    (OUT / "regression.json").write_text(json.dumps(data, indent=2) + "\n", encoding="utf-8")
    return json.loads(json.dumps(data))


# Run all independent stages even if an RTL dependency blocks simulation.
def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("target", choices=("compile", "lint", "golden", "run", "regress", "selfcheck",
                                           "report", "cov", "ci", "clean", "trace"))
    parser.add_argument("--test", default="T01", choices=TESTS)
    parser.add_argument("--seed", default=1, type=int)
    parser.add_argument("--cfg", default="arr8", choices=("arr8", "arr16"))
    parser.add_argument("--seeds", default=10, type=int)
    opt = parser.parse_args()
    if opt.seeds < 1 or not 0 <= opt.seed <= 2**31 - 1:
        parser.error("Expected SEEDS >= 1 and 0 <= SEED <= 2147483647")
    target = opt.target
    if target == "clean":
        if OUT.parent != ROOT or OUT.name != "sim_out" or OUT.resolve() != OUT or OUT.is_symlink():
            raise RuntimeError(f"Unexpected build product target {OUT}")
        if OUT.is_dir():
            shutil.rmtree(OUT)
        return 0
    if target in ("report", "cov"):
        manifest = OUT / "regression.json"
        if not manifest.is_file():
            print("[FAIL] no regression manifest")
            return 1
        data = json.loads(manifest.read_text(encoding="utf-8"))
        complete = report(data)
        return 0 if complete else 1
    if target == "lint":
        return 0 if lint() else 1
    if target == "golden":
        return 0 if golden(opt.seeds) else 1
    if target == "trace":
        rows, issues = validate(ROOT)
        for issue in issues:
            print(f"[FAIL] {issue}")
        if not issues:
            print(f"[PASS] {len(rows)} traceability rows")
        return int(bool(issues))

    data = {"seeds": opt.seeds, "runs": [], "selfchecks": [], "tools": {}}
    if target in ("ci", "regress"):
        data["golden"] = golden(opt.seeds)
        data["lint"] = lint()
        rows, issues = validate(ROOT)
        data["trace"] = not issues
        for issue in issues:
            print(f"[FAIL] {issue}")
        print(f"[INFO] traceability rows={len(rows)}")
    configs = (int(opt.cfg[3:]),) if target == "run" else CONFIGS
    build = {}
    for arr in configs:
        build[arr] = compile_design(arr)
        ok, reason = build[arr]
        print(f"[{'PASS' if ok else 'FAIL'}] compile arr{arr} {reason}")
        data["tools"][f"arr{arr}"] = (
            "PASS" if ok and verilator_lint(arr) else "FAIL" if FILELIST.is_file() else "BLOCKED"
        )

    if target == "compile":
        return 0 if all(build[arr][0] and data["tools"][f"arr{arr}"] == "PASS" for arr in configs) else 1

    if target in ("run", "regress", "ci"):
        cases = [(opt.test, configs[0], opt.seed)] if target == "run" else schedule(opt.seeds)
        for test, arr, seed in cases:
            if build[arr][0] and time.monotonic() < DEADLINE and data.get("golden", True):
                data["runs"].append(run_case(test, arr, seed, rebuild_vectors=target == "run"))
            else:
                reason = build[arr][1] or ("global TIMEOUT" if time.monotonic() >= DEADLINE else "golden stage failed")
                data["runs"].append({"test": test, "cfg": f"arr{arr}", "seed": seed, "status": "BLOCKED", "reason": reason})
    if target in ("ci", "selfcheck"):
        for arr in configs:
            if not build[arr][0]:
                data["selfchecks"].append({
                    "test": "T06", "cfg": f"arr{arr}", "seed": 1,
                    "status": "BLOCKED", "reason": build[arr][1],
                })
                continue
            generate("T06", arr, 1, vector_path("T06", arr, 1))
            data["selfchecks"].append(selfcheck_result(arr))
    if target == "ci" and FILELIST.is_file() and all(build[arr][0] for arr in configs):
        data["code_coverage"] = code_coverage(opt.seeds)
    if target == "run":
        return 0 if data["runs"][0]["status"] == "PASS" else 1
    if target == "selfcheck":
        return 0 if all(row["status"] == "PASS" for row in data["selfchecks"]) else 1
    complete = report(save(data))
    if target == "regress":
        return 0 if all(run["status"] == "PASS" for run in data["runs"]) and all(
            data.get(item) for item in ("golden", "lint", "trace")
        ) else 1
    return 0 if complete else 1


if __name__ == "__main__":
    raise SystemExit(main())
