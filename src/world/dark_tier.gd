class_name DarkTier
## Depth bands inside a dark area.
##
## A dark area is now ~20x larger than it was, so "inside darkness" is no longer
## one flat state: the walk from the rim to the crystal crosses four bands that
## get progressively darker, deadlier and richer. Everything that varies with
## depth — which monsters spawn, how many, how far they notice you, how long
## they chase, which chest table rolls, how thick the veil is — is read from
## `balance.json -> dark_tiers` through this class.
##
## Band membership is computed in pure integer arithmetic (permille of the
## area's radius) so world generation stays bit-identical across platforms.

const RIM := 0
const GLOOM := 1
const DEEP := 2
const HEART := 3

static var _revision := -1
static var _bands: Array = []
## Inner edge of each band as permille of the radius, measured from the centre.
static var _band_to_permille: PackedInt32Array = []


static func _ensure() -> void:
	if _revision == Balance.revision():
		return
	_revision = Balance.revision()
	_bands = Balance.dark_tiers()
	_band_to_permille = PackedInt32Array()
	_band_to_permille.resize(_bands.size())
	for i in _bands.size():
		_band_to_permille[i] = int(round(float(_bands[i].get("band_to", 0.0)) * 1000.0))


static func count() -> int:
	_ensure()
	return _bands.size()


## Depth band of a tile `dist` steps from the crystal of an area of `radius`.
## `dist > radius` is outside the area entirely and returns -1.
static func tier_for(dist: int, radius: int) -> int:
	_ensure()
	if radius <= 0 or _bands.is_empty():
		return 0
	if dist > radius:
		return -1
	# frac = dist / radius, compared in permille without ever touching a float:
	#   frac > band_to   <=>   dist * 1000 > band_to_permille * radius
	var scaled := dist * 1000
	for i in _bands.size():
		if scaled > _band_to_permille[i] * radius:
			return i
	return _bands.size() - 1


static func config(tier: int) -> Dictionary:
	_ensure()
	if _bands.is_empty():
		return {}
	return _bands[clampi(tier, 0, _bands.size() - 1)]


static func band_name(tier: int) -> String:
	return str(config(tier).get("name", "darkness"))


static func spawn_table(tier: int) -> String:
	return str(config(tier).get("spawn_table", "dark_rim"))


static func soft_cap(tier: int) -> int:
	return int(config(tier).get("soft_cap", 4))


static func spawn_chance_mult(tier: int) -> float:
	return float(config(tier).get("spawn_chance_mult", 1.0))


static func aggro_bonus(tier: int) -> int:
	return int(config(tier).get("aggro_bonus", 0))


## Ticks an enemy will keep chasing after losing contact before it turns home.
static func chase_leash_ticks(tier: int) -> int:
	return int(config(tier).get("chase_leash_ticks", 10))


## 0..1 strength of the screen veil while standing in this band.
static func veil_strength(tier: int) -> float:
	return float(config(tier).get("veil_strength", 0.2))


static func chest_loot_table(tier: int) -> String:
	return str(config(tier).get("chest_loot", "chest_rim"))


## Multiplier applied to one decoration's chance inside this band.
## Depth changes WHAT the darkness grows, not just how much: void veins only
## appear deep, trees thin out, ore and chests get denser the further in you go.
static func decor_multiplier(tier: int, tile_name: String) -> float:
	var table: Variant = config(tier).get("decor_multiplier", 1.0)
	if typeof(table) != TYPE_DICTIONARY:
		return float(table)
	if table.has(tile_name):
		return float(table[tile_name])
	return float(table.get("default", 1.0))


## Screen darkening applied to terrain fills inside this band (presentation).
static func darkness(tier: int) -> float:
	return float(config(tier).get("darkness", 0.0))


## The line shown when the player first crosses into this band.
static func enter_line(tier: int) -> String:
	return str(config(tier).get("enter_line", ""))
