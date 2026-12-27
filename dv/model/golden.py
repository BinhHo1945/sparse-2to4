"""Purpose: Independent exact-integer model for SGEMM-SPEC 1.0.
Parameters: Geometry, configuration and host buffers indexed by word address.
Operation: Pack the host layout, evaluate GEMM and postprocess, and calculate
the sampled completion cycle. No simulator dependency.
"""

from dataclasses import dataclass, field


@dataclass(frozen=True)
class Geometry:
    """Describe the host buffer geometry in §3."""

    arr: int
    max_m: int = 64
    max_k: int = 128
    max_n: int = 64
    m_blk: int = 16

    def __post_init__(self):
        if (
            self.arr not in (8, 16)
            or not 1 <= self.m_blk <= self.max_m
            or self.max_k < 4 * self.arr
            or self.max_k % (4 * self.arr)
            or self.max_n < self.arr
            or self.max_n % self.arr
        ):
            raise ValueError("Illegal §3.1 geometry")

    @property
    def ks(self):
        return self.max_k // (2 * self.arr)

    @property
    def nt_max(self):
        return self.max_n // self.arr

    @property
    def wd(self):
        return self.max_k // 2 * self.nt_max


@dataclass(frozen=True)
class Config:
    """Capture values sampled by an accepted start."""

    m: int
    k: int
    n: int
    sparse: bool
    zp: int = 0
    low: int = -128
    high: int = 127

    @property
    def group(self):
        return 4 if self.sparse else 2

    def valid(self, geom):
        return 1 <= self.m <= geom.max_m and 1 <= self.k <= geom.max_k and 1 <= self.n <= geom.max_n


# Round a positive integer quotient up to the next tile if needed.
def ceil_div(value, divisor):
    return (value + divisor - 1) // divisor


# The returned value is the sampled done cycle relative to accepted start.
def done_cycle(geom, cfg):
    if not cfg.valid(geom):
        return 1
    kt = ceil_div(cfg.k, cfg.group * geom.arr)
    nt = ceil_div(cfg.n, geom.arr)
    return 1 + geom.arr + 1 + sum(
        nt * (kt * (1 + rows + 2 * geom.arr) + rows + 3)
        for rows in (min(geom.m_blk, cfg.m - base) for base in range(0, cfg.m, geom.m_blk))
    )


# Interpret an unsigned wire encoding with a specified sign bit.
def signed(value, bits):
    return ((value + (1 << (bits - 1))) % (1 << bits)) - (1 << (bits - 1))


# Pack right-aligned lanes in ascending address order, preserving signed bits.
def pack(values, bits=8):
    mask = (1 << bits) - 1
    return sum((value & mask) << (lane * bits) for lane, value in enumerate(values))


# Extract a single signed byte lane.
def byte(word, lane):
    return signed((word >> (8 * lane)) & 255, 8)


# Divide with exact nearest-even rounding on either sign.
def round_even(value, shift):
    if shift == 0:
        return value
    divisor = 1 << shift
    quotient, remainder = divmod(abs(value), divisor)
    if 2 * remainder > divisor or (2 * remainder == divisor and quotient & 1):
        quotient += 1
    return -quotient if value < 0 else quotient


# Retain enough detail for manual arithmetic coverage and exact Y checking.
def quantize(acc, parameter, cfg):
    bias, mult, shift = parameter
    total = signed(acc, 32) + bias
    product = total * mult
    rounded = round_even(product, shift)
    adjusted = rounded + cfg.zp
    saturated = min(max(adjusted, -128), 127)
    output = min(max(saturated, cfg.low), cfg.high)
    return output, total, product, adjusted, saturated


# Select by magnitude then index, put the selected slots in increasing order.
def prune_group(values):
    if not 1 <= len(values) <= 4:
        raise ValueError("A group contains one to four provided weights")
    padded = list(values) + [0] * (4 - len(values))
    first, second = sorted(sorted(range(4), key=lambda i: (-abs(padded[i]), i))[:2])
    return (padded[first], padded[second]), (first, second)


# Return both the dense pruned matrix and the two-slot host representation.
def prune_and_compress(weights):
    if not weights or not weights[0] or any(len(row) != len(weights[0]) for row in weights):
        raise ValueError("Weights must be a nonempty rectangular K by N matrix")
    if any(not -128 <= value <= 127 for row in weights for value in row):
        raise ValueError("Weights must be signed INT8")
    n = len(weights[0])
    pruned = [[0] * n for _ in weights]
    slots = {}
    for base in range(0, len(weights), 4):
        for col in range(n):
            values, indices = prune_group([row[col] for row in weights[base:base + 4]])
            slots[base // 4, col] = values, indices
            for value, idx in zip(values, indices):
                if base + idx < len(weights):
                    pruned[base + idx][col] = value
    return pruned, slots


@dataclass
class Buffers:
    """Provide independent word stores for the four host write ports."""

    a: dict = field(default_factory=dict)
    w: dict = field(default_factory=dict)
    i: dict = field(default_factory=dict)
    p: dict = field(default_factory=dict)

    def write(self, geom, port, address, value):
        depths = {"a": geom.max_m * geom.ks, "w": geom.wd, "i": geom.wd, "p": geom.max_n}
        if not 0 <= address < depths[port]:
            raise ValueError(f"§8 ERR-003: {port} address {address} outside {depths[port]}")
        getattr(self, port)[address] = value

    def packed(self, geom, cfg, activations, slots, parameters, poison=0):
        """Load active words with optional poison in unused A lanes and W/I columns."""

        tk = cfg.group * geom.arr
        for row, values in enumerate(activations):
            for base in range(0, cfg.k, tk):
                lanes = list(values[base:base + tk])
                lanes.extend([poison] * (4 * geom.arr - len(lanes)))
                self.write(geom, "a", row * geom.ks + base // tk, pack(lanes))
        for group in range(ceil_div(cfg.k, cfg.group)):
            for tile in range(ceil_div(cfg.n, geom.arr)):
                values, indices = [], []
                for col in range(tile * geom.arr, (tile + 1) * geom.arr):
                    pair, sel = slots.get((group, col), ((poison, poison), (3, 3)))
                    values.extend(pair)
                    indices.extend(sel)
                address = group * geom.nt_max + tile
                self.write(geom, "w", address, pack(values))
                self.write(geom, "i", address, pack(indices, 2))
        for column, parameter in enumerate(parameters):
            self.write(geom, "p", column, parameter)
        return self

    def evaluate(self, geom, cfg, observer=None):
        """Compute only active words. Whole groups above K require no store lookups."""

        if not cfg.valid(geom):
            return {}
        words = {}
        tk = cfg.group * geom.arr
        for row in range(cfg.m):
            for tile in range(ceil_div(cfg.n, geom.arr)):
                lanes = []
                for col in range(tile * geom.arr, min(cfg.n, (tile + 1) * geom.arr)):
                    acc = 0
                    lane = col % geom.arr
                    for group in range(ceil_div(cfg.k, cfg.group)):
                        addr = group * geom.nt_max + tile
                        a_word = self.a[row * geom.ks + group // geom.arr]
                        w_word = self.w[addr]
                        sel = (0, 1)
                        if cfg.sparse:
                            i_word = self.i[addr] >> (4 * lane)
                            sel = (i_word & 3, (i_word >> 2) & 3)
                        for slot, index in enumerate(sel):
                            k = group * cfg.group + index
                            if k < cfg.k:
                                acc += byte(a_word, k % tk) * byte(w_word, 2 * lane + slot)
                    parameter = self.p[col]
                    result = quantize(acc, parameter, cfg)
                    lanes.append(result[0])
                    if observer:
                        observer(cfg, parameter, acc, result)
                words[row * geom.nt_max + tile] = pack(lanes)
        return words


# Translate dense W into the corresponding two-position host layout.
def dense_slots(weights):
    return {
        (group // 2, col): ((weights[group][col], weights[group + 1][col] if group + 1 < len(weights) else 0), (3, 2))
        for group in range(0, len(weights), 2)
        for col in range(len(weights[0]))
    }
