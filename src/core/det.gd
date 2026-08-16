class_name Det
## Deterministic hashing / pseudo-random helpers for procedural generation.
##
## World generation must be perfectly reproducible from a seed, across runs and
## exports. We therefore avoid engine RNG state and derive every random decision
## from pure integer hashes of (world seed, coordinates, purpose salt).
##
## All mixing is done on 32-bit lanes (masked after each multiply) so results
## are identical regardless of platform int behavior.

const MASK32 := 0xFFFFFFFF


## Core 32-bit mixer (murmur3 finalizer style). Input any int, output [0, 2^32).
static func mix(h: int) -> int:
	h = h & MASK32
	h = (h ^ (h >> 16)) & MASK32
	h = (h * 0x85EBCA6B) & MASK32
	h = (h ^ (h >> 13)) & MASK32
	h = (h * 0xC2B2AE35) & MASK32
	h = (h ^ (h >> 16)) & MASK32
	return h


## Hash an arbitrary list of ints into one 32-bit value.
static func hash_ints(values: Array) -> int:
	var h := 0x9E3779B9
	for v in values:
		var x: int = int(v) & MASK32
		# Fold the upper half in so large ints contribute fully — but mix it
		# first: a plain XOR of the arithmetic-shift lane (all-ones for any
		# negative) would make fold(v) == fold(-v-1) and mirror every
		# generation decision across the coordinate axes. mix(0) == 0, so
		# non-negative values are unaffected by the extra mix.
		x = (x ^ mix((int(v) >> 32) & MASK32)) & MASK32
		h = (h ^ mix(x + h)) & MASK32
		h = ((h << 5 | h >> 27) & MASK32)
	return mix(h)


## Deterministic float in [0, 1) from (seed, coords..., salt).
static func value(seed_: int, parts: Array, salt: int = 0) -> float:
	var all: Array = [seed_, salt]
	all.append_array(parts)
	return float(hash_ints(all)) / 4294967296.0


## Deterministic bool with probability p.
static func chance(seed_: int, parts: Array, salt: int, p: float) -> bool:
	return value(seed_, parts, salt) < p


## Deterministic int in [lo, hi] inclusive.
static func range_int(seed_: int, parts: Array, salt: int, lo: int, hi: int) -> int:
	if hi <= lo:
		return lo
	var span := hi - lo + 1
	return lo + int(hash_ints([seed_, salt] + parts)) % span


## Deterministic pick of an index from an array of weights.
static func weighted_index(seed_: int, parts: Array, salt: int, weights: Array) -> int:
	var total := 0.0
	for w in weights:
		total += float(w)
	if total <= 0.0:
		return 0
	var roll := value(seed_, parts, salt) * total
	var acc := 0.0
	for i in weights.size():
		acc += float(weights[i])
		if roll < acc:
			return i
	return weights.size() - 1
