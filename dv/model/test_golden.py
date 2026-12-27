"""Purpose: Validate exact arithmetic, layouts, pruning and latency.
Parameters: Pytest discovers these host tests without simulator files.
Operation: Compare worked examples, independent rationals, exhaustive signed
byte products, pruning rank, and one independent dense NumPy oracle.
"""

from fractions import Fraction
from itertools import product
import random

import pytest

from .golden import (
    Buffers, Config, Geometry, byte, dense_slots, done_cycle, pack,
    prune_and_compress, prune_group, quantize, round_even, signed,
)


# Match Appendix A payloads, signed outputs, ties and exact cycle numbers.
def test_appendix_a():
    geom = Geometry(8)
    a = [5, -3, 7, 2, 1, 4, -6, 8]
    sparse = Buffers(
        a={0: pack(a)}, w={0: 0x0601FE04, 8: 0x02FB0103},
        i={0: 0x8D, 8: 0x9C}, p={0: (0, 1, 0), 1: (0, 1, 0)},
    )
    cfg = Config(1, 8, 2, True)
    assert sparse.a[0] == 0x08FA04010207FD05
    assert sparse.evaluate(geom, cfg) == {0: 0x0FFB}
    assert done_cycle(geom, cfg) == 32
    sparse.p = {col: (0, 1, 1) for col in range(2)}
    assert sparse.evaluate(geom, cfg) == {0: 0x08FE}
    dense = Buffers(a=sparse.a, w={0: 0x00FF0201, 8: 0x01010403}, p={
        0: (0, 1, 0), 1: (0, 1, 0),
    })
    assert dense.evaluate(geom, Config(1, 4, 2, False)) == {0: 0x041C}
    assert done_cycle(geom, Config(1, 4, 2, False)) == 32
    assert done_cycle(geom, Config(16, 64, 8, False)) == 161
    assert done_cycle(geom, Config(16, 64, 8, True)) == 95
    assert done_cycle(geom, Config(8, 1, 1, False)) == 46


# Compare all one-byte products through the complete packed dense datapath.
def test_exhaustive_byte_product():
    geom = Geometry(8)
    cfg = Config(1, 1, 1, False)
    buf = Buffers(i={}, p={0: (0, 1, 8)})
    for a, w in product(range(-128, 128), repeat=2):
        buf.a[0] = a & 255
        buf.w[0] = w & 255
        assert buf.evaluate(geom, cfg)[0] == (round(Fraction(a * w, 256)) & 255)


# Guard against premature rounding and wrong signed behavior at wide ties.
@pytest.mark.parametrize("shift", [0, 1, 2, 15, 31, 32, 62, 63])
def test_rational_rounding(shift):
    d = 1 << shift
    for quotient, delta, sign in product((0, 1, 2, 3, 127, 128), (-1, 0, 1), (-1, 1)):
        numerator = sign * (quotient * d + d // 2 + delta)
        assert round_even(numerator, shift) == round(Fraction(numerator, d))


# Wrap is unreachable at default MAX_K and needs separate model evidence.
def test_wide_wrap_and_clamp():
    cfg = Config(1, 1, 1, False)
    assert signed(2**31, 32) == -2**31
    assert signed(-2**31 - 1, 32) == 2**31 - 1
    for acc, bias in ((32768, 2**31 - 1), (-32512, -2**31)):
        result = quantize(acc, (bias, 2**31 - 1, 62), cfg)
        assert result[1] == acc + bias
        assert result[2] == (acc + bias) * (2**31 - 1)
        assert result[0] == round(Fraction(result[2], 2**62))
    assert quantize(200, (0, 1, 0), Config(1, 1, 1, False, -1, 20, -20))[0] == -20
    assert quantize(-200, (0, 1, 0), Config(1, 1, 1, False, -128))[0] == -128


# Exercise all host ordering classes with exhaustive representative byte values.
@pytest.mark.parametrize("length", range(1, 5))
def test_prune_and_compress(length):
    for vector in product((-128, -127, -1, 0, 1, 127), repeat=length):
        pad = vector + (0,) * (4 - length)
        expected = sorted(sorted(range(4), key=lambda i: (abs(pad[i]), -i), reverse=True)[:2])
        vals, idx = prune_group(vector)
        assert list(idx) == expected
        assert vals == tuple(pad[i] for i in idx)
        pruned, slots = prune_and_compress([[v] for v in vector])
        assert slots[0, 0] == (vals, idx)
        assert [row[0] for row in pruned] == [v if i in idx else 0 for i, v in enumerate(vector)]


# Cross-check compression and packed GEMM with an unrelated dense implementation.
@pytest.mark.parametrize("arr", (8, 16))
@pytest.mark.parametrize("use_numpy", (False, True), ids=("plain", "numpy"))
def test_packed_against_independent_dense(arr, use_numpy):
    np = pytest.importorskip("numpy") if use_numpy else None
    geom = Geometry(arr)
    rng = random.Random(0x2400 + arr)
    m, k, n = 17, 4 * arr + 3, arr + 1
    a = [[rng.randint(-128, 127) for _ in range(k)] for _ in range(m)]
    w = [[rng.randint(-128, 127) for _ in range(n)] for _ in range(k)]
    pruned, sparse = prune_and_compress(w)
    if np is None:
        expected = [[sum(x * y for x, y in zip(row, col)) for col in zip(*pruned)] for row in a]
    else:
        expected = (np.array(a, dtype=np.int64) @ np.array(pruned, dtype=np.int64)).tolist()
    for mode in (False, True):
        cfg = Config(m, k, n, mode)
        buffers = Buffers().packed(geom, cfg, a, sparse if mode else dense_slots(pruned), [(0, 1, 9)] * n, 127)
        if not mode:
            buffers.i.clear()
        words = buffers.evaluate(geom, cfg)
        for row in range(m):
            for col in range(2 * arr):
                word = words[row * geom.nt_max + col // arr]
                y = min(max(round(Fraction(expected[row][col], 512)), -128), 127) if col < n else 0
                assert byte(word, col % arr) == y


# Ensure host writes reject negative and first illegal addresses at each depth.
def test_host_address_guard_and_mask():
    geom = Geometry(8, max_m=1, max_k=32, max_n=8, m_blk=1)
    buffers = Buffers()
    for port, depth in (("a", 2), ("w", 16), ("i", 16), ("p", 8)):
        for address in (-1, depth):
            with pytest.raises(ValueError, match="ERR-003"):
                buffers.write(geom, port, address, 0)
    cfg = Config(1, 1, 1, True)
    buf = Buffers(a={0: pack([5, 127, 127, 127])}, w={0: pack([2, 127])}, i={0: 12}, p={0: (0, 1, 0)})
    assert buf.evaluate(geom, cfg) == {0: 10}
    assert Buffers().evaluate(geom, Config(0, 1, 1, True)) == {}
