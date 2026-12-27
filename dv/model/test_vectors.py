"""Purpose: Check the cycle reference and file encoding with small fixtures.
Parameters: Pytest temporary directories and both ARR configurations.
Operation: Verify exact pre-update completion/read ages, accepted writes,
ignored busy writes, reset cancellation and decoded record ordering.
"""

from dataclasses import replace

import pytest

from .golden import Buffers, Config, Geometry, done_cycle
from .vectors import Trace, drive_word, generate


# Expand records to permit direct assertions at specific sampled cycles.
def samples(trace):
    for count, start, origin, index, drive, status, address, y in trace.records:
        for edge in range(start, start + count):
            yield edge, origin, index, drive, status, address, y


# Verify status around each table row and the read sequence with a hand-derived example.
def test_spec_timing_sequence():
    geom = Geometry(8)
    cfg = Config(8, 1, 1, False)
    trace = Trace(geom, 1)
    trace.edge(rst=0)
    trace.edge(rst=0)
    data = Buffers().packed(geom, cfg, [[row + 1] for row in range(8)], {(0, 0): ((2, 0), (0, 1))}, [(0, 1, 0)])
    trace.load(data)
    start = trace.cycle
    trace.edge(start=1, cfg=cfg)
    trace.wait_done()
    assert trace.cycle == start + 46
    trace.edge(start=1, cfg=replace(cfg, m=0), read=0)
    trace.edge(start=1, cfg=replace(cfg, n=0), read=geom.nt_max)
    trace.edge()
    trace.edge()
    vectors = list(samples(trace))
    assert [record[4] for record in vectors[start:start + 50]] == [0] + [4] * 45 + [2, 3, 3, 0]
    assert vectors[start + 47][5:] == (0, 2)
    assert vectors[start + 48][5:] == (geom.nt_max, 4)
    assert vectors[start + 49][5:] == (-1, 0)


# Verify each write port is latched at accepted start and preserved against busy writes.
@pytest.mark.parametrize("arr", [8, 16])
def test_busy_writes_and_abort(arr):
    geom = Geometry(arr)
    cfg = Config(1, 4, 1, True)
    trace = Trace(geom, 2)
    trace.edge(rst=0)
    trace.edge(rst=0)
    payload = Buffers(a={0: 0x04030201}, w={0: 0x0302}, i={0: 0x04}, p={0: (1, 1, 0)})
    writes = trace.load(payload, reserve_last=True)
    trace.edge(start=1, cfg=cfg, writes=writes)
    trace.edge(writes={"a": (0, 0), "w": (0, 0), "i": (0, 0), "p": (0, (0, 0, 63))}, start=1)
    trace.wait_done()
    trace.reads([0])
    assert trace.y == {0: 9}
    assert trace.buf.a == payload.a and trace.buf.w == payload.w
    assert trace.buf.i == payload.i and trace.buf.p == payload.p
    trace.edge(start=1, cfg=cfg)
    trace.edge()
    reset = trace.cycle
    trace.edge(rst=0, start=1, cfg=cfg)
    for _ in range(done_cycle(geom, cfg)):
        trace.edge()
    assert not trace.y and not trace.buf.a
    assert all(sample[4] == 0 for sample in list(samples(trace))[reset:])


# A known word survives idle reset, but neither reset-overlap read is checked.
@pytest.mark.parametrize("arr", [8, 16])
def test_read_overlap_reset(arr):
    trace = Trace(Geometry(arr), 1)
    trace.y[0] = 0x5A
    trace.edge(read=0)
    trace.edge(rst=0)
    trace.edge(rst=0, read=0)
    trace.edge(read=0)
    trace.edge()
    assert [record[5:] for record in samples(trace)] == [(-1, 0)] * 4 + [(0, 0x5A)]
    assert all(trace.cover[f"C_read/{kind}"] == 1 for kind in (
        "reset_at_request", "reset_at_response", "first_after_reset",
    ))


# Ensure file records remain deterministic and fit their packed bus widths.
@pytest.mark.parametrize("arr", [8, 16])
def test_record_format_and_seed(tmp_path, arr):
    first = tmp_path / "a.vec"
    second = tmp_path / "b.vec"
    trace = generate("T08", arr, 3, first)
    generate("T08", arr, 3, second)
    assert first.read_bytes() == second.read_bytes()
    assert first.with_suffix(".json").read_bytes() == second.with_suffix(".json").read_bytes()
    assert sum(record[0] for record in trace.records) == trace.cycle
    probe = max(trace.records, key=lambda record: record[4])
    assert probe[4].bit_length() <= drive_word(
        trace.g, 1, 1, Config(1, 1, 1, True), {}, None
    ).bit_length()
