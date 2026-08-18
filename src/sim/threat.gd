class_name Threat
## Threat rank — the single authority on "how dangerous is this hex".
##
## Three things used to want to scale enemies independently (distance from
## spawn, darkness depth, dungeon tier). Multiplying three curves together turns
## a 3 HP zombie into a 160 HP zombie, so instead they *add* into one integer
## rank, and exactly one multiplication happens, once, when an enemy is built.
##
## The same rank drives XP value, which is what stops the classic infinite-world
## degenerate strategy: farming the safe ring around spawn forever pays almost
## nothing, while pushing outward pays more for the same kill.
##
## All arithmetic is integer (permille) so a save that crosses platforms cannot
## disagree about how strong a monster was.

static var _revision := -1
static var _cfg: Dictionary = {}
static var _thresholds: PackedInt32Array = []


static func _ensure() -> void:
	if _revision == Balance.revision():
		return
	_revision = Balance.revision()
	_cfg = Balance.threat()
	_thresholds = PackedInt32Array()
	for v in _cfg.get("distance_rank_thresholds", []):
		_thresholds.append(int(v))


## How many distance thresholds a hex this far from the spawn has crossed.
static func distance_rank(dist_from_origin: int) -> int:
	_ensure()
	var rank := 0
	for t in _thresholds:
		if dist_from_origin >= t:
			rank += 1
		else:
			break
	return rank


## Full threat rank of a hex.
## `dark_tier` is -1 outside darkness, 0..3 inside; `dungeon_tier` is 0 outside a
## dungeon and 1..5 inside one.
static func rank(dist_from_origin: int, dark_tier: int, dungeon_tier: int,
		in_boss_arena: bool = false) -> int:
	_ensure()
	var total := distance_rank(dist_from_origin)
	if dark_tier >= 0:
		total += mini(dark_tier + 1, int(_cfg.get("dark_depth_ranks", 4)))
	if dungeon_tier > 0:
		total += dungeon_tier
		if in_boss_arena:
			total += 1
	return clampi(total, 0, int(_cfg.get("max_rank", 24)))


## The rank used for enemy STATS. The grace keeps the first darkness the player
## ever walks into exactly as easy as it was before the expansion.
static func stat_rank(threat_rank: int) -> int:
	_ensure()
	return maxi(0, threat_rank - int(_cfg.get("stat_grace_ranks", 1)))


static func scaled_hp(base_hp: int, threat_rank: int) -> int:
	_ensure()
	var permille := 1000 + int(_cfg.get("enemy_hp_permille_per_rank", 800)) * stat_rank(threat_rank)
	# Ceil division keeps a 1 HP creature from ever rounding down to 0.
	return maxi(1, (base_hp * permille + 999) / 1000)


static func scaled_damage(base_damage: int, threat_rank: int) -> int:
	_ensure()
	var per_point := maxi(1, int(_cfg.get("enemy_damage_ranks_per_point", 3)))
	return base_damage + stat_rank(threat_rank) / per_point


## Multiplier (permille) applied to every XP award earned at this rank.
static func xp_permille(threat_rank: int) -> int:
	_ensure()
	return 1000 + int(_cfg.get("xp_permille_per_rank", 450)) * threat_rank


## Coarse content tier of a rank, used to decide how "relevant" an XP source is
## to the player's current level.
static func content_tier(threat_rank: int) -> int:
	_ensure()
	var per := maxi(1, int(_cfg.get("tier_per_rank", 3)))
	return threat_rank / per
