"""Purpose: Compile all planned pin-level scenarios into replayable vectors.
Parameters: Test ID, ARR, seed, output file and optional checker injection.
Operation: Advance the reference protocol at pre-update sampled edges. Write
fixed field records with run lengths and a companion coverage manifest.
"""

import argparse
from collections import Counter
from dataclasses import dataclass
from itertools import product
import json
from pathlib import Path
import random

from .golden import (
    Buffers, Config, Geometry, ceil_div, dense_slots, done_cycle, pack,
    prune_and_compress,
)


TESTS = tuple(f"T{n:02d}" for n in range(1, 10))
RANDOM_TESTS = ("T08", "T09")
PORTS = "awip"
IDLE = Config(0, 0, 0, False, 0, 0, 0)


# Pack fields in the same order as the SystemVerilog drive structure.
def drive_word(geom, reset, start, cfg, writes, read):
    def width(depth):
        return max(1, (depth - 1).bit_length())

    fields = [(reset, 1), (start, 1), (cfg.sparse, 1)]
    fields += [
        (cfg.m, geom.max_m.bit_length()), (cfg.k, geom.max_k.bit_length()),
        (cfg.n, geom.max_n.bit_length()), (cfg.zp, 8), (cfg.low, 8), (cfg.high, 8),
    ]
    layouts = (
        ("a", geom.max_m * geom.ks, 32 * geom.arr), ("w", geom.wd, 16 * geom.arr),
        ("i", geom.wd, 4 * geom.arr), ("p", geom.max_n, 69),
    )
    for port, depth, bits in layouts:
        addr, data = writes.get(port, (0, 0))
        if port == "p" and port in writes:
            bias, mult, shift = data
            data = ((bias & 0xffffffff) << 37) | (mult << 6) | shift
        fields += [(port in writes, 1), (addr, width(depth)), (data, bits)]
    fields += [(read is not None, 1), (read or 0, width(geom.max_m * geom.nt_max))]
    word = 0
    for value, bits in fields:
        word = (word << bits) | (value & ((1 << bits) - 1))
    return word


@dataclass
class Operation:
    """Hold the accepted timing and the atomically observable final Y contents."""

    cycle: int
    due: int
    cfg: Config
    final: dict


class Trace:
    """Model port acceptance, defined read responses, and full-cycle status."""

    def __init__(self, geom, seed):
        self.g = geom
        self.rng = random.Random(seed)
        self.buf = Buffers()
        self.y = {}
        self.readback = None
        self.op = None
        self.cycle = 0
        self.origin = 0
        self.index = 0
        self.records = []
        self.cover = Counter()
        self.was_reset = False
        self.previous_read = False
        self.previous_start = None
        self.mutation_cycle = {}
        self.mark("C_cfg", f"arr{geom.arr}")
        self.mark("C_ports", f"arr{geom.arr}")

    # Maintain named manual bins and crosses, counted only for exercised data.
    def mark(self, family, key, count=1):
        self.cover[f"{family}/{key}"] += count

    # Record the earliest usable checker-corruption location for each kind.
    def probe(self, kind):
        self.mutation_cycle.setdefault(kind, self.cycle)

    # Classify exact numeric intermediates only for exercised output lanes.
    def numeric(self, cfg, parameter, acc, result):
        _, mult, shift = parameter
        output, total, p, adjusted, saturated = result
        mode = "sparse" if cfg.sparse else "dense"
        self.mark("C_round", f"shift={shift}")
        if shift and p:
            unit = 1 << shift
            quotient, residue = divmod(abs(p), unit)
            if not residue:
                rounding = "exact"
            elif 2 * residue == unit:
                rounding = "tie_odd" if quotient % 2 else "tie_even"
            else:
                rounding = "below" if 2 * residue < unit else "above"
            self.mark("C_round", f"{'neg' if p < 0 else 'pos'}:{rounding}")
        if total < -(2**31) or total >= 2**31:
            self.mark("C_width", "bias_wide_neg" if total < 0 else "bias_wide_pos")
        if abs(p) > 2**32:
            self.mark("C_width", "product_wide")
        if abs(acc) >= 32768:
            self.mark("C_width", "sum_at_least_17_bits")
        self.mark("C_width", "mult_zero" if mult == 0 else "mult_max" if mult == 2**31 - 1 else "mult_other")
        output_class = "low" if adjusted < -128 else "high" if adjusted > 127 else "inside"
        self.mark("C_output", f"sat:{output_class}")
        clamp_class = "low" if saturated < cfg.low else "high" if saturated > cfg.high else "inside"
        self.mark("C_output", f"clamp:{clamp_class}")
        if cfg.low >= cfg.high:
            self.mark("C_output", "clamp:equal" if cfg.low == cfg.high else "clamp:reversed")
        operand_class = "zero" if acc == 0 else "boundary" if abs(acc) >= 127 else "ordinary"
        self.mark("C_output", f"cross:{mode}:{operand_class}:{output_class}")
        if output in (-128, 127, 0):
            self.mark("C_output", f"value:{output}")

    # Emit one sampled cycle, write only on idle, and preserve known Y words.
    def edge(self, *, rst=1, start=0, cfg=IDLE, writes=None, read=None):
        writes = writes or {}
        if writes and not rst:
            raise ValueError("RST-006: writes during reset")
        op = self.op
        busy = bool(op and op.cycle < self.cycle < op.due)
        done = bool(op and self.cycle == op.due)
        err = bool(done and not op.cfg.valid(self.g))
        if done and not err:
            self.y.update(op.final)
        if not rst:
            if read is not None:
                self.mark("C_read", "reset_at_request")
            if self.readback is not None:
                self.mark("C_read", "reset_at_response")
            if busy:
                self.y.clear()
                self.buf = Buffers()
                self.mark("C_reset", f"abort_offset={self.cycle - op.cycle}")
            self.op = None
            self.readback = None
            busy = done = err = False
            self.probe("reset")
        elif done:
            self.op = None
        prior = self.readback
        self.readback = None
        if rst and not busy and read is not None:
            if read not in self.y:
                raise ValueError(f"Read of unknown Y at trace edge {self.cycle}, address {read}")
            self.readback = (read, self.y[read])
            self.mark("C_read", "defined")
            if self.was_reset:
                self.mark("C_read", "first_after_reset")
            if self.previous_read:
                self.mark("C_read", "burst")
            if done:
                self.mark("C_read", "done")
        if rst and busy and read is not None:
            self.mark("C_read", "busy")
        self.previous_read = bool(rst and not busy and read is not None)

        if rst:
            for port, (addr, data) in writes.items():
                if not busy:
                    self.buf.write(self.g, port, addr, data)
                event = "busy" if busy else "start_done" if start and done else "start" if start else "done" if done else "idle"
                self.mark("C_write", f"{port}:{event}")

        if rst and start and not busy:
            self.origin = self.cycle
            valid = cfg.valid(self.g)
            latency = done_cycle(self.g, cfg)
            self.op = Operation(self.cycle, self.cycle + latency, cfg, self.buf.evaluate(self.g, cfg, self.numeric))
            self.mark("C_latency", f"arr{self.g.arr}:{latency}")
            self.mark("C_schedule", "accept_valid" if valid else "accept_invalid")
            if self.was_reset:
                self.mark("C_reset", "first_release_start")
            if done:
                self.mark("C_transition", f"{'invalid' if err else 'valid'}:{'valid' if valid else 'invalid'}")
            if valid:
                mode = "sparse" if cfg.sparse else "dense"
                self.mark("C_mode", mode)
                if self.previous_start is not None:
                    self.mark("C_transition", f"mode:{self.previous_start}:{mode}")
                self.previous_start = mode
                for axis, value in (("m", cfg.m), ("k", cfg.k), ("n", cfg.n)):
                    self.mark("C_shape", f"{mode}:{axis}:{value}")
                self.mark("C_tail", f"{mode}:k_mod={cfg.k % cfg.group}")
                self.mark("C_tail", f"{mode}:n_mod={cfg.n % self.g.arr}")
            else:
                for axis, value, limit in (
                    ("m", cfg.m, self.g.max_m), ("k", cfg.k, self.g.max_k), ("n", cfg.n, self.g.max_n),
                ):
                    if value == 0 or value > limit:
                        self.mark("C_invalid", f"{axis}:{'zero' if value == 0 else 'above'}")
        elif rst and busy and start:
            self.mark("C_stress", "busy_start")
            self.mark("C_cfg_latch", "busy_change")

        if rst:
            phase = "busy" if busy else "done_err" if err else "done_ok" if done else "idle"
            self.mark("C_schedule", phase)
        if busy:
            self.probe("busy")
        if done:
            self.probe("done")
        if err:
            self.probe("err")
        if "a" in writes:
            self.probe("write")
        if prior is not None:
            self.probe("read")
        if rst and not (busy or done):
            self.probe("idle")
        status = int(busy) << 2 | int(done) << 1 | int(err)
        self.mark("C_known", "status")
        if prior is not None:
            self.mark("C_known", "y")
        packed = drive_word(self.g, rst, start, cfg, writes, read)
        payload = (
            self.origin, self.index, packed, status,
            prior[0] if prior is not None else -1, prior[1] if prior is not None else 0,
        )
        if self.records and self.records[-1][2:] == payload:
            previous = self.records[-1]
            self.records[-1] = (previous[0] + 1, *previous[1:])
        else:
            self.records.append((1, self.cycle, *payload))
        self.cycle += 1
        self.was_reset = not rst

    # Place writes to different host ports on the same idle cycles.
    def load(self, buf, reserve_last=False):
        pending = [list(sorted(getattr(buf, port).items())) for port in PORTS]
        batches = [
            {port: items[i] for port, items in zip(PORTS, pending) if i < len(items)}
            for i in range(max(map(len, pending), default=0))
        ]
        for writes in batches[:-1] if reserve_last else batches:
            self.edge(writes=writes)
        return batches[-1] if reserve_last and batches else {}

    # Wait until the done sample without consuming it. Interference is optional.
    def wait_done(self, *, disturb=False):
        assert self.op is not None
        deadline = self.op.due
        while self.cycle < deadline:
            if disturb and (self.cycle % 7 == 0 or self.cycle == deadline - 1):
                bad = Config(0, 255, 0, not self.op.cfg.sparse, -128, 30, -30)
                poison = {"a": (0, 0), "w": (0, 0), "i": (0, 0), "p": (0, (0, 0, 63))}
                self.edge(start=1, cfg=bad, writes=poison, read=0)
            else:
                self.edge()

    # Read initialized words as a consecutive burst. First request may be concurrent with done.
    def reads(self, addresses):
        for address in addresses:
            self.edge(read=address)
        self.edge()

    # Complete an isolated operation, including all active and any preserved words.
    def operation(self, cfg, buf=None, *, preserve=False, disturb=False):
        self.index += 1
        if buf is not None:
            self.load(buf)
        self.edge(start=1, cfg=cfg)
        addresses = sorted(self.op.final)
        self.wait_done(disturb=disturb)
        if preserve:
            addresses = sorted(set(addresses) | self.y.keys())
            self.mark("C_preserve", "outside_rectangle")
        self.reads(addresses)
        return {addr: self.y[addr] for addr in addresses}

    # Model-generated full records preserve expectations across run-length spans.
    def save(self, path):
        with path.open("w", encoding="ascii") as stream:
            for count, edge, origin, idx, drive, status, address, expected in self.records:
                stream.write(f"{count} {edge} {origin} {idx} {drive:x} {status:x} {address} {expected:x}\n")
        path.with_suffix(".json").write_text(
            json.dumps({"bins": self.cover, "probes": self.mutation_cycle, "cycles": self.cycle}, sort_keys=True),
            encoding="ascii",
        )


# Generate nonuniform values so wrong lane and address selection are distinguishable.
def patterned(g, cfg, *, poison=127):
    a = [[(7 * row + 3 * k) % 15 - 7 for k in range(cfg.k)] for row in range(cfg.m)]
    w = [[(11 * k + 5 * col) % 17 - 8 for col in range(cfg.n)] for k in range(cfg.k)]
    slots = prune_and_compress(w)[1] if cfg.sparse else dense_slots(w)
    params = [(col % 9 - 4, 1 + col % 3, 2 + col % 4) for col in range(cfg.n)]
    return Buffers().packed(g, cfg, a, slots, params, poison)


# T01: Appendix A vectors, including the timing examples and explicit packed literals.
def examples(t):
    g = t.g
    cfg = Config(1, 8, 2, True)
    buf = Buffers(
        a={0: 0x08FA04010207FD05}, w={0: 0x0601FE04, g.nt_max: 0x02FB0103},
        i={0: 0x8D, g.nt_max: 0x9C}, p={0: (0, 1, 0), 1: (0, 1, 0)},
    )
    assert t.operation(cfg, buf)[0] == 0x0FFB
    buf.p = {col: (0, 1, 1) for col in range(2)}
    assert t.operation(cfg, buf)[0] == 0x08FE
    t.mark("C_example", "A1")
    cfg = Config(1, 4, 2, False)
    buf.w = {0: 0x00FF0201, g.nt_max: 0x01010403}
    buf.p = {col: (0, 1, 0) for col in range(2)}
    assert t.operation(cfg, buf)[0] == 0x041C
    t.mark("C_example", "A2")
    for sparse in (False, True):
        cfg = Config(16, 64, 8, sparse)
        t.operation(cfg, patterned(g, cfg))
        if g.arr == 8:
            assert done_cycle(g, cfg) == (95 if sparse else 161)
            t.mark("C_example", f"A3:{'sparse' if sparse else 'dense'}")
    cfg = Config(8, 1, 1, False)
    t.operation(cfg, patterned(g, cfg))
    if g.arr == 8:
        assert done_cycle(g, cfg) == 46
        t.mark("C_example", "7.3")


# T02: One row per PE group isolates that group's contribution to every column.
def selector(t):
    g = t.g
    arr = g.arr
    cfg = Config(arr, 4 * arr, arr, True)
    basis = (1, 2, 4, 8)
    activations = [[0] * (4 * group) + list(basis) + [0] * (4 * (arr - group - 1)) for group in range(arr)]
    for i, j in product(range(4), repeat=2):
        slots = {(group, col): ((1, 8), (i, j)) for group, col in product(range(arr), repeat=2)}
        buf = Buffers().packed(g, cfg, activations, slots, [(0, 1, 0)] * arr)
        y = t.operation(cfg, buf)
        target = pack([basis[i] + 8 * basis[j]] * arr)
        assert len(y) == arr and all(word == target for word in y.values())
        for group, col in product(range(arr), repeat=2):
            t.mark("C_pair", f"{arr}:{group}:{col}:{i}:{j}")


# Compare mode layouts using exactly the same matrix after pruning.
def equivalence(t, m, k, n, rng):
    g = t.g
    a = [[rng.randint(-32, 31) for _ in range(k)] for _ in range(m)]
    w = [[rng.randint(-32, 31) for _ in range(n)] for _ in range(k)]
    pruned, compressed = prune_and_compress(w)
    p = [(col - 5, 3, 7) for col in range(n)]
    result = []
    for sparse, slots in ((True, compressed), (False, dense_slots(pruned))):
        cfg = Config(m, k, n, sparse)
        result.append(t.operation(cfg, Buffers().packed(g, cfg, a, slots, p, 127)))
    assert result[0] == result[1]
    t.mark("C_equiv", f"arr{g.arr}")


# T03: Traverse both layouts with cold tails, stale tails and initialized sentinels.
def layouts(t):
    g = t.g
    for sparse in (True, False):
        cfg = Config(1, 1, 1, sparse)
        buf = patterned(g, cfg)
        if not sparse:
            buf.i.clear()
        t.operation(cfg, buf)
        t.mark("C_tail", f"cold:{sparse}")
    for sparse in (False, True):
        full = Config(g.max_m, g.max_k, g.max_n, sparse)
        t.operation(full, patterned(g, full))
        tk = full.group * g.arr
        shapes = [(1, 1, 1), (2, 2, 2), (3, 3, 3), (4, 4, 4), (5, 5, 5)]
        shapes += [
            (g.m_blk + step, tk + step, g.arr + step) for step in (-1, 0, 1)
        ]
        for m, k, n in shapes:
            cfg = Config(m, k, n, sparse)
            t.operation(cfg, patterned(g, cfg), preserve=True)
        t.mark("C_layout", f"mode:{sparse}")
        t.mark("C_tail", f"stale:{sparse}")
    equivalence(t, 3, 4 * g.arr + 1, g.arr + 1, t.rng)


# T04: Generate exact tie, overflow, width and clamp cases in both modes.
def numerics(t):
    g = t.g
    for sparse in (False, True):
        for shift in (0, 1, 2, 3, 15, 31, 32, 62, 63):
            cases = []
            for sign in (-1, 1):
                for q, offset in product((0, 1, 2, 3), (-1, 0, 1)):
                    if shift < 31:
                        numerator = sign * max(0, (q << shift) + ((1 << shift) // 2) + offset)
                        cases.append((numerator, 1, shift))
                    else:
                        cases.append((sign * (2**31 - 1 - q), 2**31 - 1 - (offset + 1), shift))
            cfg = Config(1, 1, len(cases), sparse)
            zero_weights = {(0, col): ((0, 0), (0, 0)) for col in range(cfg.n)}
            t.operation(cfg, Buffers().packed(g, cfg, [[0]], zero_weights, cases))
        for a, w in product((-128, -1, 0, 1, 127), repeat=2):
            cfg = Config(1, 2, 4, sparse)
            slots = {(0, col): ((w, w), (0, 1)) for col in range(4)}
            params = [(2**31 - 1, 2**31 - 1, 55), (-2**31, 2**31 - 1, 55), (0, 1, 8), (0, 0, 63)]
            t.operation(cfg, Buffers().packed(g, cfg, [[a, a]], slots, params))
            t.mark("C_sign", f"{'neg' if a < 0 else 'pos' if a else 'zero'}:{'neg' if w < 0 else 'pos' if w else 'zero'}")
        for low, high, zp in ((-128, 127, -128), (-128, 127, 127), (-9, 9, -1), (7, 7, 0), (20, -20, 0)):
            offsets = [-300, -257, -129, -128, -127, -10, -9, -8, 0, 8, 9, 10, 126, 127, 128, 254, 300]
            cfg = Config(1, 1, len(offsets), sparse, zp, low, high)
            slots = {(0, col): ((0, 0), (0, 0)) for col in range(cfg.n)}
            t.operation(cfg, Buffers().packed(g, cfg, [[0]], slots, [(v, 1, 0) for v in offsets]))
        cfg = Config(1, 8, 3, sparse)
        a = [[1 << i if i < 7 else -128 for i in range(8)]]
        w = [[-1, -86, 85] for _ in range(8)]
        slots = prune_and_compress(w)[1] if sparse else dense_slots(w)
        t.operation(cfg, Buffers().packed(g, cfg, a, slots, [(0, 1, 7)] * 3))


# T05: Cover each invalid axis independently and jointly, and keep known Y.
def invalid(t):
    g = t.g
    good = Config(2, 4, g.arr + 1, True)
    target = t.operation(good, patterned(g, good))
    for sparse in (False, True):
        for axis, floor in enumerate((g.max_m, g.max_k, g.max_n)):
            for val in (0, floor + 1, (1 << floor.bit_length()) - 1):
                dims = [1, 1, 1]
                dims[axis] = val
                t.edge(start=1, cfg=Config(*dims, sparse))
                t.wait_done()
                t.reads(sorted(target))
                assert t.y == target
                t.mark("C_preserve", "invalid")
        t.edge(start=1, cfg=Config(0, 0, 0, sparse))
        t.edge(start=1, cfg=Config(127, 255, 127, sparse))
        t.edge(start=1, cfg=Config(0, 255, 0, sparse))
        t.reads(sorted(target))
        t.mark("C_invalid", "combined")
    t.operation(good)


# T06: Exercise all accepted successor types at done without an intervening cycle.
def timing(t):
    g = t.g
    cfg = Config(8, 4, 3, True, 1, -33, 33)
    bad = Config(0, 4, 3, True)
    t.load(patterned(g, cfg))
    t.edge(start=1, cfg=cfg)
    t.wait_done(disturb=True)
    t.edge(start=1, cfg=cfg, read=0)
    t.wait_done()
    t.edge(start=1, cfg=bad, read=0)
    t.edge(start=1, cfg=bad, read=0)
    t.edge(start=1, cfg=cfg, read=0)
    t.wait_done(disturb=True)
    t.reads(range(0, cfg.m * g.nt_max, g.nt_max))


# T07: Prove all four write enables jointly affect same-edge starts.
def concurrent(t):
    g = t.g
    cfg = Config(1, 4, 1, True)
    first = Buffers().packed(g, cfg, [[1, 2, 3, 4]], {(0, 0): ((1, -3), (1, 3))}, [(7, 1, 0)])
    second = Buffers().packed(g, cfg, [[4, 5, 6, 7]], {(0, 0): ((2, 3), (0, 2))}, [(0, 2, 1)])
    t.load(first)
    writes = t.load(second, reserve_last=True)
    t.edge(start=1, cfg=cfg, writes=writes)
    t.wait_done(disturb=True)
    writes = t.load(first, reserve_last=True)
    t.edge(start=1, cfg=cfg, writes=writes, read=0)
    t.wait_done(disturb=True)
    t.reads([0])
    t.operation(cfg)
    t.edge(start=1, cfg=cfg)
    t.wait_done()
    t.edge(writes=t.load(second, reserve_last=True), read=0)
    t.operation(cfg)
    dense = Config(2, 3, g.arr + 1, False)
    t.operation(dense, patterned(g, dense))
    t.operation(cfg, first, preserve=True)


# T08: Keep idle buffers, discard in-flight state, and reload after each abort.
def resets(t):
    g = t.g
    cfg = Config(1, 4, 1, True)
    buf = patterned(g, cfg)
    t.operation(cfg, buf)
    # Drop a pending response on reset, then launch a read on the last reset edge.
    t.edge(read=0)
    t.edge(rst=0, start=1, cfg=cfg)
    t.edge(rst=0, start=1, cfg=cfg, read=0)
    t.edge(start=1, cfg=cfg, read=0)
    t.wait_done()
    t.reads([0])
    t.mark("C_preserve", "idle_reset")
    delay = done_cycle(g, cfg)
    for kind, point in (("early", 1), ("middle", delay // 2), ("last", delay - 1), ("random", t.rng.randrange(1, delay))):
        t.edge(start=1, cfg=cfg)
        for _ in range(point - 1):
            t.edge()
        t.edge(rst=0, start=1, cfg=cfg)
        t.edge(rst=0, start=1, cfg=cfg)
        t.mark("C_reset", kind)
        t.edge(start=1, cfg=Config(0, cfg.k, cfg.n, cfg.sparse))
        t.edge()
        for _ in range(delay):
            t.edge()
        t.operation(cfg, buf)
    t.edge(start=1, cfg=cfg)
    t.edge()
    t.edge(rst=0)
    t.edge(rst=0)
    writes = t.load(buf, reserve_last=True)
    t.edge(start=1, cfg=cfg, writes=writes)
    t.wait_done()
    t.reads([0])
    t.mark("C_reset", "first_release_valid_after_abort")


# T09: Run weighted random payloads and protocol stress without resetting every operation.
def soak(t):
    g = t.g
    rng = t.rng
    weights = (-128, -128, -1, 0, 0, 1, 127, 127)
    for step in range(100):
        sparse = bool(rng.getrandbits(1))
        k_tile = g.arr * (4 if sparse else 2)
        m = rng.choice((1, 1, 2, 3, g.m_blk - 1, g.m_blk, g.m_blk + 1))
        k = rng.choice((1, 2, 3, 4, k_tile - 1, k_tile, k_tile + 1, 2 * k_tile))
        n = rng.choice((1, 2, g.arr - 1, g.arr, g.arr + 1))
        low, high = rng.choice(((-128, 127), (-128, 127), (-7, 7), (0, 0), (31, -31)))
        cfg = Config(m, k, n, sparse, rng.choice(weights), low, high)
        a = [[rng.choice(weights) if rng.randrange(4) else rng.randint(-128, 127) for _ in range(k)] for _ in range(m)]
        w = [[rng.choice(weights) for _ in range(n)] for _ in range(k)]
        slots = prune_and_compress(w)[1] if sparse else dense_slots(w)
        p = [
            (rng.choice((0, -2**31, 2**31 - 1, rng.randrange(-100, 101))),
             rng.choice((0, 1, 3, 2**31 - 1)), rng.choice((0, 1, 7, 15, 31, 32, 63)))
            for _ in range(n)
        ]
        buf = Buffers().packed(g, cfg, a, slots, p, rng.choice(weights))
        for _ in range(rng.randrange(5)):
            t.edge()
        if step % 19 == 0:
            t.edge(start=1, cfg=Config(m, 0, n, sparse))
            t.edge()
        if step % 31 == 0:
            t.load(buf)
            t.edge(start=1, cfg=cfg)
            for _ in range(rng.randrange(0, done_cycle(g, cfg) - 1)):
                t.edge()
            t.edge(rst=0)
            t.edge(rst=0)
        t.operation(cfg, buf, disturb=step % 3 == 0)
    equivalence(t, 5, 4 * g.arr + 3, g.arr + 1, rng)


# Create standalone stimulus for either simulator in the selected configuration.
def generate(test, arr, seed, path):
    trace = Trace(Geometry(arr), seed)
    trace.edge(rst=0)
    trace.edge(rst=0)
    tests = dict(zip(TESTS, (examples, selector, layouts, numerics, invalid, timing, concurrent, resets, soak)))
    tests[test](trace)
    trace.edge()
    trace.edge()
    path.parent.mkdir(parents=True, exist_ok=True)
    trace.save(path)
    return trace


# CLI for manual replay outside the regression driver.
def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--test", required=True, choices=TESTS)
    parser.add_argument("--arr", required=True, type=int, choices=(8, 16))
    parser.add_argument("--seed", type=int, default=1)
    parser.add_argument("--output", required=True, type=Path)
    args = parser.parse_args()
    generate(args.test, args.arr, args.seed, args.output)


if __name__ == "__main__":
    main()
