"""Purpose: Validate the frozen requirement inventory against the DV plan.
Parameters: Repository root containing docs/ and dv/.
Operation: Check that each spec code maps to known runnable tests, labeled
assertions where declared, and named coverage families.
"""

import re

from model.vectors import TESTS


# Read only the specification, verification plan and DV checker sources.
def validate(root):
    spec = (root / "docs/SPEC.md").read_text(encoding="utf-8-sig")
    plan = (root / "docs/verification_plan.md").read_text(encoding="utf-8-sig")
    sva = (root / "dv/sparse_gemm_sva.sv").read_text(encoding="utf-8-sig")
    tb = (root / "dv/tb_top.sv").read_text(encoding="utf-8-sig")
    spec_ids = set(re.findall(r"(?m)^\| ((?:FUNC|NUM|TIM|ERR|RST|OBS|CON|HOST)-\d{3}) \|", spec))
    extra_ids = {"IF-001", "IF-002", "IF-003", "IF-004", "IF-005", "TABLE-751", "EX-A1", "EX-A2", "EX-A3", "KNOWN-001"}
    matrix = plan.split("## 3. Traceability matrix", 1)[1].split("## 4. Test plan", 1)[0]
    known_assertions = set(re.findall(r"\b(A\d{2}):\s*assert property", sva))
    known_tests = set(TESTS) | {"T10"}
    rows = {}
    issues = []
    for line in matrix.splitlines():
        fields = [part.strip() for part in line.strip("|").split("|")]
        if len(fields) != 5 or fields[0] not in spec_ids | extra_ids:
            continue
        req, _, tests, assertions, coverage = fields
        if req in rows:
            issues.append(f"{req}: duplicate matrix row")
        rows[req] = coverage.split()
        if not tests.split() or set(tests.split()) - known_tests:
            issues.append(f"{req}: invalid tests {tests}")
        for test in tests.split():
            if test != "T10" and f'"{test}":' not in tb:
                issues.append(f"{req}: test {test} is absent from tb_top")
        if assertions != "—" and (not assertions.split() or set(assertions.split()) - known_assertions):
            issues.append(f"{req}: invalid assertions {assertions}")
        if req.startswith("TIM-") and req != "TIM-009" and assertions == "—":
            issues.append(f"{req}: missing timing assertion")
        if not coverage.split() or any(not re.fullmatch(r"C_\w+", name) for name in coverage.split()):
            issues.append(f"{req}: missing or invalid coverage family")
    for req in sorted((spec_ids | extra_ids) - rows.keys()):
        issues.append(f"{req}: no traceability row")
    if not spec_ids:
        issues.append("No normative requirement codes extracted")
    return rows, issues
