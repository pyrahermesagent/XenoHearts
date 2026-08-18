class_name Hex
## Axial-coordinate hex math for a pointy-top hex grid.
##
## Coordinates are Vector2i(q, r). The six movement directions are indexed
## clockwise in screen space (y-down) starting at East:
##   0=E, 1=SE, 2=SW, 3=W, 4=NW, 5=NE
## so `rotate right` is +1 mod 6 and every facing maps to an exact 60° angle.

const DIRS: Array[Vector2i] = [
	Vector2i(1, 0),   # E
	Vector2i(0, 1),   # SE
	Vector2i(-1, 1),  # SW
	Vector2i(-1, 0),  # W
	Vector2i(0, -1),  # NW
	Vector2i(1, -1),  # NE
]

const SQRT3 := 1.7320508075688772

## Unit corner offsets for a pointy-top hex, precomputed once. The chunk
## renderer draws ~256 hexes per canvas and used to pay 6 cos+sin per hex.
const CORNER_OFFSETS: PackedVector2Array = [
	Vector2(0.8660254037844387, 0.5),
	Vector2(0.0, 1.0),
	Vector2(-0.8660254037844387, 0.5),
	Vector2(-0.8660254037844387, -0.5),
	Vector2(-0.0, -1.0),
	Vector2(0.8660254037844387, -0.5),
]


static func neighbor(pos: Vector2i, dir: int) -> Vector2i:
	return pos + DIRS[posmod(dir, 6)]


static func rotated(dir: int, steps: int) -> int:
	return posmod(dir + steps, 6)


## Screen-space angle (radians) of a facing direction; 0 = East, y-down.
static func dir_angle(dir: int) -> float:
	return deg_to_rad(60.0 * posmod(dir, 6))


static func distance(a: Vector2i, b: Vector2i) -> int:
	var dq := a.x - b.x
	var dr := a.y - b.y
	return (absi(dq) + absi(dr) + absi(dq + dr)) / 2


## Center of a hex in pixels for a given hex radius (center-to-corner).
static func to_pixel(pos: Vector2i, size: float) -> Vector2:
	var x := size * SQRT3 * (float(pos.x) + float(pos.y) * 0.5)
	var y := size * 1.5 * float(pos.y)
	return Vector2(x, y)


## Inverse of to_pixel with proper cube rounding.
static func from_pixel(point: Vector2, size: float) -> Vector2i:
	var q := (SQRT3 / 3.0 * point.x - 1.0 / 3.0 * point.y) / size
	var r := (2.0 / 3.0 * point.y) / size
	return _cube_round(q, r)


static func _cube_round(fq: float, fr: float) -> Vector2i:
	var fs := -fq - fr
	var q := roundf(fq)
	var r := roundf(fr)
	var s := roundf(fs)
	var dq := absf(q - fq)
	var dr := absf(r - fr)
	var ds := absf(s - fs)
	if dq > dr and dq > ds:
		q = -r - s
	elif dr > ds:
		r = -q - s
	return Vector2i(int(q), int(r))


## The six corner points of a hex centered at `center` (pointy-top).
static func corners(center: Vector2, size: float) -> PackedVector2Array:
	var pts := PackedVector2Array()
	pts.resize(6)
	for i in 6:
		pts[i] = center + CORNER_OFFSETS[i] * size
	return pts


## All hexes within `radius` steps of `center` (inclusive).
static func ring_area(center: Vector2i, radius: int) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for dq in range(-radius, radius + 1):
		for dr in range(maxi(-radius, -dq - radius), mini(radius, -dq + radius) + 1):
			out.append(center + Vector2i(dq, dr))
	return out


## The hexes at exactly `radius` steps from `center`, walked clockwise starting
## from the E-most corner. Radius 0 returns just the centre.
static func ring(center: Vector2i, radius: int) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	if radius <= 0:
		out.append(center)
		return out
	# Start at the corner `radius` steps along direction 4 (NW), then walk each
	# of the six edges; this is the standard ring walk and keeps the order
	# stable, which matters for deterministic "first free hex" placement.
	var pos := center + DIRS[4] * radius
	for side in 6:
		for _step in radius:
			out.append(pos)
			pos = neighbor(pos, side)
	return out


## Direction index of the straight hex line from `from` to `to`, or -1 when the
## two are equal or not aligned on one of the six axes. Straight lines are
## exactly the integer multiples of the six [constant DIRS].
static func line_dir(from: Vector2i, to: Vector2i) -> int:
	var d := to - from
	if d == Vector2i.ZERO:
		return -1
	for i in 6:
		var step := DIRS[i]
		# Aligned iff d is a positive integer multiple of step.
		if step.x == 0:
			if d.x == 0 and d.y != 0 and (d.y > 0) == (step.y > 0):
				return i
		elif step.y == 0:
			if d.y == 0 and d.x != 0 and (d.x > 0) == (step.x > 0):
				return i
		else:
			if d.x % step.x == 0 and d.y % step.y == 0 \
					and d.x / step.x == d.y / step.y and d.x / step.x > 0:
				return i
	return -1


## Shortest turn from one facing toward another: -1, 0 or +1.
static func turn_step(from_dir: int, to_dir: int) -> int:
	var diff := posmod(to_dir - from_dir, 6)
	if diff == 0:
		return 0
	return 1 if diff <= 3 else -1


## Unsigned separation between two facings: 0 (identical) .. 3 (opposite).
static func arc_delta(a: int, b: int) -> int:
	var diff := posmod(a - b, 6)
	return mini(diff, 6 - diff)


## Best single-step direction to walk from `from` toward `to`.
## Returns -1 when already there.
static func step_dir_toward(from: Vector2i, to: Vector2i) -> int:
	if from == to:
		return -1
	var best_dir := 0
	var best_dist := 1 << 30
	for i in 6:
		var d := distance(neighbor(from, i), to)
		if d < best_dist:
			best_dist = d
			best_dir = i
	return best_dir
