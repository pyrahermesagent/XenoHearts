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
	for i in 6:
		var angle := deg_to_rad(60.0 * i + 30.0)
		pts.append(center + Vector2(cos(angle), sin(angle)) * size)
	return pts


## All hexes within `radius` steps of `center` (inclusive).
static func ring_area(center: Vector2i, radius: int) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for dq in range(-radius, radius + 1):
		for dr in range(maxi(-radius, -dq - radius), mini(radius, -dq + radius) + 1):
			out.append(center + Vector2i(dq, dr))
	return out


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
