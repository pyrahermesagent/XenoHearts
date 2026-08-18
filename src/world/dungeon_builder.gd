class_name DungeonBuilder
## Carves one dungeon in seven deterministic passes (CONTRACT 6.3):
##
##   A reserve  — cut the arena, its gated antechamber and the secret chambers
##                out of the lattice before anything is carved
##   B prune    — BFS from the entrance; every free node it cannot reach becomes
##                solid rock, which is what makes connectivity a non-issue
##   C carve    — randomized-DFS spanning tree over what is left
##   D rooms    — widen node discs into open chambers by carving only
##   E braid    — give some dead ends a second exit, so the maze has loops
##   F specials — gates, keys, secret walls, chests, room contents, hazards
##   G raster   — write the PackedByteArray
##
## Why a recursive backtracker and not Prim/Kruskal: it produces long winding
## corridors with a low branching factor — "I have been walking this passage for
## twenty seconds and it keeps turning" — which is exactly what an auto-runner
## with only rotate-left/rotate-right wants. Prim's bushy short corridors read as
## noise at this tile scale.
##
## Every decision is a [Det] hash of (world seed, cell, node) under a [Salt]
## constant; nothing here touches engine RNG, wall-clock time or dictionary
## iteration order, so two runs — or a rebuild after a cache eviction — produce a
## byte-identical raster. Cost at tier 5 (R=12, 469 nodes, 1 951 tiles) is
## dominated by the 469 permutation hashes and lands well inside one frame.

## `_blocked` markers. RESERVED nodes are excluded from the maze and stamped by
## pass F; ROCK nodes are never carved and never written, so they are
## indistinguishable from wall.
const RESERVED := 1
const ROCK := 2

## Sideways jitter for the arena, measured RELATIVE to the entrance bearing.
## Absolute directions would let the jitter walk the arena back onto the lattice
## centre (a 120° step keeps its distance, a 60° step does not), and a centred
## arena leaves a tier-1 dungeon with nowhere legal to hide a secret chamber.
const BOSS_JITTER_DIRS: Array[int] = [1, 2, 4, 5]

# --- build state (one instance per dungeon; nothing is shared) ----------------
var _seed: int = 0
var _site: DungeonSite
var _cell: Vector2i
var _cfg: Dictionary = {}
var _tier: Dictionary = {}
var _r: int = 0
var _nn: int = 0
## Every in-disc node, in raster order: `_nodes[i]` is the node with index `i`.
var _nodes: Array[Vector2i] = []
var _nrow: PackedInt32Array = PackedInt32Array()
## Bit `d` set == the edge toward `n + Hex.DIRS[d]` is carved.
var _edges: PackedByteArray = PackedByteArray()
var _blocked: PackedByteArray = PackedByteArray()
var _visited: PackedByteArray = PackedByteArray()
## Per-node cursor into its 6-direction permutation.
var _progress: PackedByteArray = PackedByteArray()
var _order: PackedByteArray = PackedByteArray()
## DFS depth, the ranking that puts keys at the ends of the longest branches.
var _depth: PackedInt32Array = PackedInt32Array()

var _entrance: Vector2i
var _boss: Vector2i
var _rb: int = 4
var _rs: int = 1
var _out_dir: int = 0
var _secrets: Array[Vector2i] = []
var _vestibule: Array[Vector2i] = []
var _gate_chain: Array[Vector2i] = []
var _gate_tiles: Array[Vector2i] = []
var _gate_exit: Vector2i
var _has_gate_exit := false
var _rooms: Array = []
## Room index + 1 per node, 0 for none — a lookup table because the hazard pass
## asks "which room owns this node" for every node and every carved edge.
var _node_room: PackedByteArray = PackedByteArray()
var _secret_walls: Array[Vector2i] = []
var _secret_hosts: Dictionary = {}
var _keys: Array[Vector2i] = []
var _chests: Array[Vector2i] = []
## [{ "pos": Vector2i, "tile": int }] — everything pass G stamps over the floor.
var _content: Array = []
## Every tile already claimed by a special, so two passes cannot collide.
var _used: Dictionary = {}


static func build(world_seed: int, site: DungeonSite) -> DungeonLayout:
	var builder := DungeonBuilder.new()
	return builder._run(world_seed, site)


func _run(world_seed: int, site: DungeonSite) -> DungeonLayout:
	_setup(world_seed, site)
	_reserve()
	_prune()
	_carve()
	_stamp_rooms()
	_braid()
	_place_gates()
	_place_secret_walls()
	_place_keys_and_chests()
	_place_room_contents()
	_place_hazards()
	return _rasterize()


# --- lattice helpers ---------------------------------------------------------

func _in_disc(n: Vector2i) -> bool:
	return absi(n.x) <= _r and absi(n.y) <= _r and absi(n.x + n.y) <= _r


## Dense node index. Same row-major enumeration as [Hex.ring_area], so
## `_nodes[_ni(n)] == n` and the two can be used interchangeably.
func _ni(n: Vector2i) -> int:
	return _nrow[n.x + _r] + n.y - maxi(-_r, -n.x - _r)


func _node_tile(n: Vector2i) -> Vector2i:
	return _site.center + Vector2i(n.x * 2, n.y * 2)


static func _popcount(bits: int) -> int:
	var n := 0
	while bits != 0:
		bits &= bits - 1
		n += 1
	return n


## A deterministic walk that visits each of `count` candidate slots exactly
## once: start at a hashed offset, step by a hashed stride made coprime to
## `count`. Both come from one hash (the Lehmer trick used for direction
## permutations), so a walk costs one [Det] call and one [Salt].
##
## This replaces the spec's fixed-budget rejection sampling because the tier-1
## lattice is cramped — with a radius-4 arena inside R=8 only about one
## candidate in eight is legal — and a 30-attempt sample there quietly produces
## dungeons with one secret chamber instead of two. A full walk cannot.
func _walk(count: int, parts: Array, salt: int) -> Vector2i:
	if count <= 1:
		return Vector2i(0, 1)
	var h := Det.hash_ints([_seed, salt] + parts)
	var start := h % count
	var stride := 1 + (h / count) % (count - 1)
	while _gcd(stride, count) != 1:
		stride = (stride % (count - 1)) + 1
	return Vector2i(start, stride)


static func _gcd(a: int, b: int) -> int:
	while b != 0:
		var t := b
		b = a % b
		a = t
	return a


func _setup(world_seed: int, site: DungeonSite) -> void:
	_seed = world_seed
	_site = site
	_cell = site.cell
	_cfg = Balance.dungeons()
	_tier = site.tier_cfg()
	_r = maxi(1, site.node_radius)
	_nn = 3 * _r * _r + 3 * _r + 1
	_nodes = Hex.ring_area(Vector2i.ZERO, _r)
	_nrow = DungeonLayout.row_starts(_r)
	_edges.resize(_nn)
	_blocked.resize(_nn)
	_visited.resize(_nn)
	_progress.resize(_nn)
	_order.resize(_nn * 6)
	_depth.resize(_nn)
	_node_room.resize(_nn)
	# The node just inside the gateway. The gateway itself is the edge tile from
	# here to a node outside the disc, i.e. the one hole in the shell.
	_entrance = Hex.DIRS[site.gate_dir] * _r
	_rb = clampi(int(_tier.get("boss_room_node_radius", 4)), 1, maxi(1, _r - 2))
	_rs = maxi(1, int(_cfg.get("secret_chamber_node_radius", 1)))


# --- pass A: reserve ---------------------------------------------------------

func _reserve() -> void:
	_reserve_arena()
	_reserve_vestibule()
	_reserve_secrets()


## The arena sits antipodal to the entrance so the walk in is the length of the
## maze, then jitters sideways so two dungeons with the same gate bearing do not
## feel identical.
func _reserve_arena() -> void:
	var margin := int(_cfg.get("boss_room_inner_margin_nodes", 6))
	var inner := clampi(_r - margin, 0, maxi(0, _r - _rb))
	var base := Hex.DIRS[Hex.rotated(_site.gate_dir, 3)] * inner
	var pick := Det.range_int(_seed, [_cell.x, _cell.y], Salt.DUNGEON_BOSS_JITTER_DIR,
		0, BOSS_JITTER_DIRS.size() - 1)
	var jitter_dir := Hex.rotated(_site.gate_dir, BOSS_JITTER_DIRS[pick])
	var k := Det.range_int(_seed, [_cell.x, _cell.y], Salt.DUNGEON_BOSS_JITTER_LEN, 0, 2)
	_boss = base + Hex.DIRS[jitter_dir] * k
	while k > 0 and Hex.distance(_boss, Vector2i.ZERO) > inner:
		k -= 1
		_boss = base + Hex.DIRS[jitter_dir] * k
	_reserve_disc(_boss, _rb)


## The gated antechamber. CONTRACT 6.4 wants `keys_required` gates and CONTRACT
## 6.5 spends one key per gate, so the gates are strung in SERIES along a short
## corridor that is reserved out of the maze: each one is a bridge and the
## player must spend every key. Six doors side by side would mean the first key
## opens the arena and the rest are decoration.
func _reserve_vestibule() -> void:
	var toward := Hex.step_dir_toward(_boss, _entrance)
	_out_dir = toward if toward >= 0 else _site.gate_dir
	var mouth := _boss + Hex.DIRS[_out_dir] * _rb
	_gate_chain = [mouth]
	for i in range(1, _site.keys_required()):
		var node := mouth + Hex.DIRS[_out_dir] * i
		if not _in_disc(node) or _blocked[_ni(node)] != 0:
			break
		_blocked[_ni(node)] = RESERVED
		_vestibule.append(node)
		_gate_chain.append(node)


## Secret chambers are reserved, never carved into, which is what seals them by
## construction. Post-hoc wall surgery on a spanning tree disconnects subtrees —
## never do it.
func _reserve_secrets() -> void:
	var want := int(_tier.get("secret_rooms", 0))
	var lim := _r - _rs - int(_cfg.get("disc_edge_margin_nodes", 2))
	if want <= 0 or lim < 0:
		return
	var gap := int(_cfg.get("reserve_min_gap_nodes", 0))
	var clear := int(_cfg.get("entrance_clearance_nodes", 3))
	var cands := Hex.ring_area(Vector2i.ZERO, lim)
	var walk := _walk(cands.size(), [_cell.x, _cell.y], Salt.DUNGEON_SECRET_Q)
	var budget: int = maxi(int(_cfg.get("secret_attempts_max", 30)), cands.size())
	var idx: int = walk.x
	for _attempt in budget:
		if _secrets.size() >= want:
			break
		var c: Vector2i = cands[idx]
		idx = (idx + walk.y) % cands.size()
		if Hex.distance(c, _entrance) < _rs + clear:
			continue
		# One structural test does the work of three distance tests: a disc of
		# free nodes shares no node with any earlier reserve, so chambers can
		# never merge into the arena or into each other. Tangency is safe — the
		# tile between two discs belongs to neither, so it stays wall.
		if not _disc_is_free(c, _rs + gap):
			continue
		_secrets.append(c)
		_reserve_disc(c, _rs)


func _reserve_disc(center: Vector2i, radius: int) -> void:
	for n in Hex.ring_area(center, radius):
		if _in_disc(n):
			_blocked[_ni(n)] = RESERVED


## True when every node within `radius` of `center` is inside the lattice and
## still unclaimed. Written as a bare double loop rather than over
## [Hex.ring_area] because it is the inner test of every placement walk — at
## tier 5 that is a few thousand calls, and a fresh 19-element Array each time
## is the single most expensive thing in the build.
func _disc_is_free(center: Vector2i, radius: int) -> bool:
	for dq in range(-radius, radius + 1):
		for dr in range(maxi(-radius, -dq - radius), mini(radius, -dq + radius) + 1):
			var n := center + Vector2i(dq, dr)
			if not _in_disc(n) or _blocked[_ni(n)] != 0:
				return false
	return true


# --- pass B: prune -----------------------------------------------------------

## Rather than *proving* that "hex disc minus k interior discs is connected"
## (true, but fragile the moment jitter, tier variation or a new room shape
## arrives), make it true: anything the reserve pass isolated becomes rock.
func _prune() -> void:
	var ei := _ni(_entrance)
	# Must never fire: reserved discs all keep their distance from the entrance.
	if _blocked[ei] != 0:
		_blocked[ei] = 0
	var reached := PackedByteArray()
	reached.resize(_nn)
	reached[ei] = 1
	var queue: Array[Vector2i] = [_entrance]
	var head := 0
	while head < queue.size():
		var n: Vector2i = queue[head]
		head += 1
		for d in 6:
			var m: Vector2i = n + Hex.DIRS[d]
			if not _in_disc(m):
				continue
			var mi := _ni(m)
			if _blocked[mi] != 0 or reached[mi] == 1:
				continue
			reached[mi] = 1
			queue.append(m)
	for i in _nn:
		if _blocked[i] == 0 and reached[i] == 0:
			_blocked[i] = ROCK


# --- pass C: randomized DFS --------------------------------------------------

func _carve() -> void:
	for i in _nn:
		if _blocked[i] == 0:
			_dir_order(_nodes[i], i)
	var start := _ni(_entrance)
	_visited[start] = 1
	var stack: Array[Vector2i] = [_entrance]
	while not stack.is_empty():
		var cur: Vector2i = stack[stack.size() - 1]
		var ci := _ni(cur)
		var advanced := false
		# `_progress` guarantees each node examines its six directions exactly
		# once across the whole run: at most 6*NN inner steps, NN pushes.
		while _progress[ci] < 6:
			var d: int = _order[ci * 6 + _progress[ci]]
			_progress[ci] += 1
			var nb: Vector2i = cur + Hex.DIRS[d]
			if not _in_disc(nb):
				continue
			var nbi := _ni(nb)
			if _blocked[nbi] != 0 or _visited[nbi] == 1:
				continue
			_edges[ci] |= 1 << d
			_edges[nbi] |= 1 << ((d + 3) % 6)
			_visited[nbi] = 1
			_depth[nbi] = _depth[ci] + 1
			stack.append(nb)
			advanced = true
			break
		if not advanced:
			stack.pop_back()


## Writes a permutation of 0..5 into `_order` at 6*ni, decoded from ONE hash by
## its Lehmer code. Sorting six hashed floats per node would cost six times the
## hashes for the same result; 2^32 mod 720 == 256, so 256 of the 720
## permutations are over-represented by one part in six million — irrelevant.
func _dir_order(n: Vector2i, ni: int) -> void:
	var h := Det.hash_ints([_seed, Salt.DUNGEON_ORDER, _cell.x, _cell.y, n.x, n.y])
	var pool := [0, 1, 2, 3, 4, 5]
	for k in range(6, 0, -1):
		var i: int = h % k
		h = h / k
		_order[ni * 6 + (6 - k)] = pool[i]
		pool.remove_at(i)


# --- pass D: rooms -----------------------------------------------------------

## Rooms need no connectors: the spanning tree already reaches every one of
## their nodes, so carving the internal edges just widens the tree locally into
## a hall with however many mouths the tree happened to route there. That is why
## this pass may only ever ADD edges.
func _stamp_rooms() -> void:
	var want := int(_tier.get("rooms", 0))
	var kinds: Array = _cfg.get("room_kinds", [])
	if want <= 0 or kinds.is_empty():
		return
	var weights: Array = []
	for entry in kinds:
		weights.append(float(entry.get("weight", 1)))
	var margin := int(_cfg.get("disc_edge_margin_nodes", 2))
	var gap := int(_cfg.get("room_min_gap_nodes", 1))
	var clear := int(_cfg.get("entrance_clearance_nodes", 3))
	var max_sanctums := int(_cfg.get("max_sanctums_per_dungeon", 1))
	var sanctums := 0
	for i in want:
		# Lattice radius 1 (19 tiles) or 2 (61 tiles), so no two dungeons pace
		# their chambers the same way. A radius-2 room that cannot be placed
		# falls back to radius 1 rather than being dropped.
		var roll_rr := 1 + (Det.hash_ints([_seed, Salt.DUNGEON_ROOM_RADIUS,
			_cell.x, _cell.y, i]) & 1)
		var radius := 1
		var spot := Vector2i.ZERO
		var found := false
		# Shrink, then let the room sit closer to the shell, before giving up:
		# a tier-1 lattice with a radius-4 arena in the middle of R=8 has a free
		# annulus only two or three nodes wide, and honouring the cosmetic edge
		# margin there costs whole rooms.
		var relax := 0
		while not found and relax <= margin:
			var rr := roll_rr
			while rr >= 1 and not found:
				var lim := _r - rr - (margin - relax)
				if lim >= 0:
					var cands := Hex.ring_area(Vector2i.ZERO, lim)
					var walk := _walk(cands.size(), [_cell.x, _cell.y, i], Salt.DUNGEON_ROOM_Q)
					var budget: int = maxi(int(_cfg.get("room_attempts_max", 40)), cands.size())
					var idx: int = walk.x
					for _attempt in budget:
						var c: Vector2i = cands[idx]
						idx = (idx + walk.y) % cands.size()
						if Hex.distance(c, _entrance) < rr + clear:
							continue
						if not _disc_is_free(c, rr):
							continue
						if _crowds_a_room(c, rr, gap):
							continue
						spot = c
						found = true
						radius = rr
						break
				if not found:
					rr -= 1
			relax += 1
		if not found:
			continue
		var kind_index := Det.weighted_index(_seed, [_cell.x, _cell.y, i],
			Salt.DUNGEON_ROOM_KIND, weights)
		var entry: Dictionary = kinds[kind_index]
		var kind := str(entry.get("kind", "hall"))
		# The shrine is a landmark; more than one per dungeon devalues it.
		if kind == "sanctum" and sanctums >= max_sanctums:
			entry = kinds[0]
			kind = str(entry.get("kind", "vault"))
		if kind == "sanctum":
			sanctums += 1
		_carve_disc(spot, radius)
		for n in Hex.ring_area(spot, radius):
			if _in_disc(n):
				_node_room[_ni(n)] = _rooms.size() + 1
		_rooms.append({"ab": spot, "rr": radius, "kind": kind, "cfg": entry})


func _crowds_a_room(center: Vector2i, radius: int, gap: int) -> bool:
	for room in _rooms:
		if Hex.distance(center, room["ab"]) < radius + int(room["rr"]) + 1 + gap:
			return true
	return false


func _carve_disc(center: Vector2i, radius: int) -> void:
	for n in Hex.ring_area(center, radius):
		var ni := _ni(n)
		for d in 6:
			if Hex.distance(n + Hex.DIRS[d], center) <= radius:
				_edges[ni] |= 1 << d


# --- pass E: braid -----------------------------------------------------------

## Braiding only ADDS edges, so it cannot disconnect anything; the
## `_blocked == 0` test is what keeps it from opening the arena or a chamber.
func _braid() -> void:
	var chance := float(_tier.get("braid_chance", 0.0))
	if chance <= 0.0:
		return
	for i in _nn:
		if _blocked[i] != 0 or _popcount(_edges[i]) != 1:
			continue
		var n := _nodes[i]
		if not Det.chance(_seed, [_cell.x, _cell.y, n.x, n.y], Salt.DUNGEON_BRAID, chance):
			continue
		var cands: Array[int] = []
		for d in 6:
			var m: Vector2i = n + Hex.DIRS[d]
			if not _in_disc(m) or _blocked[_ni(m)] != 0:
				continue
			if (_edges[i] >> d) & 1 == 1:
				continue
			cands.append(d)
		if cands.is_empty():
			continue
		var d2: int = cands[Det.range_int(_seed, [_cell.x, _cell.y, n.x, n.y],
			Salt.DUNGEON_BRAID_DIR, 0, cands.size() - 1)]
		_edges[i] |= 1 << d2
		_edges[_ni(n + Hex.DIRS[d2])] |= 1 << ((d2 + 3) % 6)


# --- pass F: specials --------------------------------------------------------

func _place_gates() -> void:
	var tail: Vector2i = _gate_chain[_gate_chain.size() - 1]
	var exit_dir := -1
	# Straight on first, then the shallow turns: the corridor out of the arena
	# should read as a corridor, not a hook.
	for step in [0, 1, 5, 2, 4, 3]:
		var d := Hex.rotated(_out_dir, step)
		var m: Vector2i = tail + Hex.DIRS[d]
		if _in_disc(m) and _blocked[_ni(m)] == 0:
			exit_dir = d
			break
	if exit_dir < 0:
		_fallback_gate()
		return
	for i in range(_gate_chain.size() - 1):
		_gate_tiles.append(_node_tile(_gate_chain[i]) + Hex.DIRS[_out_dir])
	_gate_tiles.append(_node_tile(tail) + Hex.DIRS[exit_dir])
	_gate_exit = tail + Hex.DIRS[exit_dir]
	_has_gate_exit = true
	for pos in _gate_tiles:
		_used[pos] = true


## Must never fire: the arena is ringed by a free annulus and pass B guarantees
## everything free is reachable. If it ever does, drop the antechamber (its
## nodes go back to rock) and hang a single gate anywhere on the arena rim, so
## the boss is still reachable and still gated.
func _fallback_gate() -> void:
	for node in _vestibule:
		_blocked[_ni(node)] = ROCK
	_vestibule.clear()
	for node in Hex.ring_area(_boss, _rb):
		if not _in_disc(node) or Hex.distance(node, _boss) != _rb:
			continue
		for d in 6:
			var m: Vector2i = node + Hex.DIRS[d]
			if not _in_disc(m) or _blocked[_ni(m)] != 0:
				continue
			_gate_chain = [node]
			_gate_tiles = [_node_tile(node) + Hex.DIRS[d]]
			_gate_exit = m
			_has_gate_exit = true
			_used[_gate_tiles[0]] = true
			return


## Each chamber is joined to the maze by exactly one tile, scored so that it is
## the straight-ahead continuation of a dead-end corridor whenever possible.
## That is the whole mechanic: at a dead end the auto-runner is *already*
## walking into the wall once per tick, so finding a secret costs zero inputs
## and teaches itself the first time it happens.
func _place_secret_walls() -> void:
	# Chambers that fail to attach are dropped, so this rebuilds the list rather
	# than editing it: `_secret_walls[i]` must be the wall of `_secrets[i]`, and
	# a hole in the middle of the list would silently pair a wall with the wrong
	# chamber.
	var kept: Array[Vector2i] = []
	for c in _secrets:
		var best_score := -1
		var best_host := Vector2i.ZERO
		var best_dir := -1
		for m in Hex.ring_area(c, _rs + 1):
			if not _in_disc(m) or Hex.distance(m, c) != _rs + 1:
				continue
			var mi := _ni(m)
			if _blocked[mi] != 0:
				continue
			var dead_end := _popcount(_edges[mi]) == 1
			for d in 6:
				if Hex.distance(m + Hex.DIRS[d], c) > _rs:
					continue
				var score := 0
				if dead_end:
					score += 2
					if (_edges[mi] >> ((d + 3) % 6)) & 1 == 1:
						score += 1
				if score > best_score:
					best_score = score
					best_host = m
					best_dir = d
		if best_dir < 0:
			# The chamber got ringed by rock: turn it back into rock as well.
			# Deterministic, and it cannot fail.
			for n in Hex.ring_area(c, _rs):
				if _in_disc(n):
					_blocked[_ni(n)] = ROCK
			continue
		var wall := _node_tile(best_host) + Hex.DIRS[best_dir]
		_secret_walls.append(wall)
		_secret_hosts[_ni(best_host)] = true
		_used[wall] = true
		# Claim the host node too: a chest parked in front of a secret wall
		# would make the chamber unopenable.
		_used[_node_tile(best_host)] = true
		_stock_secret_chamber(c, kept.size())
		kept.append(c)
	_secrets = kept


## Chamber 0 hides the shrine (a real strategic pickup before a boss attempt);
## the rest hide loot and ore. Never a key and never the boss route, so a player
## who finds none can still finish the dungeon.
func _stock_secret_chamber(c: Vector2i, index: int) -> void:
	if index == 0:
		_stock(_node_tile(c), T.Tile.SHRINE)
		_stock(_node_tile(c + Hex.DIRS[0]), T.Tile.DUNGEON_CHEST)
	else:
		_stock(_node_tile(c), T.Tile.DUNGEON_CHEST)
		_stock(_node_tile(c + Hex.DIRS[2]), T.Tile.DUNGEON_ORE)
		_stock(_node_tile(c + Hex.DIRS[4]), T.Tile.DUNGEON_ORE)


func _stock(pos: Vector2i, tile: int) -> void:
	if _used.has(pos):
		return
	_used[pos] = true
	_content.append({"pos": pos, "tile": tile})


## Keys sit at the deepest dead ends, so the gate cannot be beelined — and every
## one of them is a free maze node, which is what structurally guarantees they
## are reachable WITHOUT crossing a gate: the arena and the antechamber are the
## only things behind the gates, and nothing else is ever routed through them.
##
## A dead end has exactly one carved edge, hence exactly one floor neighbour, so
## putting a solid pedestal or chest on it can never strand a tile.
func _place_keys_and_chests() -> void:
	var dead: Array[Vector2i] = []
	for i in _nn:
		if _blocked[i] != 0 or _popcount(_edges[i]) != 1:
			continue
		var n := _nodes[i]
		if n == _entrance or _secret_hosts.has(i):
			continue
		if _has_gate_exit and n == _gate_exit:
			continue
		dead.append(n)
	dead.sort_custom(_deeper_first)
	var want_keys := _site.keys_required()
	var want_chests := int(_tier.get("maze_chests", 0))
	var at := 0
	while _keys.size() < want_keys and at < dead.size():
		var pos := _node_tile(dead[at])
		at += 1
		if _used.has(pos):
			continue
		_used[pos] = true
		_keys.append(pos)
	while _chests.size() < want_chests and at < dead.size():
		var pos := _node_tile(dead[at])
		at += 1
		if _used.has(pos):
			continue
		_used[pos] = true
		_chests.append(pos)


func _deeper_first(a: Vector2i, b: Vector2i) -> bool:
	var da := _depth[_ni(a)]
	var db := _depth[_ni(b)]
	if da != db:
		return da > db
	if a.x != b.x:
		return a.x < b.x
	return a.y < b.y


## Room contents are placed against a connectivity check rather than a rule of
## thumb: a chest that happens to plug the only mouth of a hall would soft-lock
## whatever the maze routed through it, and rooms are the one place where solid
## tiles land on nodes that are not dead ends.
func _place_room_contents() -> void:
	for i in _rooms.size():
		var room: Dictionary = _rooms[i]
		var entry: Dictionary = room["cfg"]
		var c: Vector2i = room["ab"]
		var rr: int = room["rr"]
		var center_tile := _node_tile(c)
		var tile_radius := rr * 2
		var room_tiles := Hex.ring_area(center_tile, tile_radius)
		var doors := _room_doors(c, rr)
		var door_set: Dictionary = {}
		for pos in doors:
			door_set[pos] = true
		var blocked_tiles: Dictionary = {}
		for pos in room_tiles:
			if _used.has(pos):
				blocked_tiles[pos] = true
		# A permanent blocker on a mouth would sever whatever the maze routed
		# through this room — the room itself would still read as fine, which is
		# exactly why this is a rule and not a judgement call. Gather nodes are
		# exempt: ore is a three-bump toll, not a wall.
		var solid: Array[Vector2i] = []
		var any: Array[Vector2i] = []
		for n in Hex.ring_area(c, rr):
			var pos := _node_tile(n)
			any.append(pos)
			if not door_set.has(pos):
				solid.append(pos)
		var inner: Array[Vector2i] = []
		for n in Hex.ring_area(c, rr):
			if Hex.distance(n, c) <= rr - 1:
				inner.append(_node_tile(n))
		# Priority: shrine anchors the room, then loot, then ore, then pillars.
		# The shrine anchors the room's centre, so its "slot list" holds one
		# entry and [Det.range_int] returns it without drawing a hash at all.
		if int(entry.get("shrine", 0)) > 0 and not door_set.has(center_tile):
			_fill_slots(i, [center_tile], 1, T.Tile.SHRINE, Salt.DUNGEON_SHRINE_SLOT,
				room_tiles, doors, blocked_tiles)
		_fill_slots(i, solid, int(entry.get("chests", 0)), T.Tile.DUNGEON_CHEST,
			Salt.DUNGEON_CHEST_SLOT, room_tiles, doors, blocked_tiles)
		_fill_slots(i, any, int(entry.get("ore", 0)), T.Tile.DUNGEON_ORE,
			Salt.DUNGEON_ORE_SLOT, room_tiles, doors, blocked_tiles)
		# Pillars break sightlines and give the auto-runner something to circle;
		# they are restricted to strictly interior nodes, whose whole
		# surrounding ring is inter-carved.
		_fill_slots(i, inner, int(entry.get("pillars", 0)), T.Tile.DUNGEON_WALL,
			Salt.DUNGEON_PILLAR_SLOT, room_tiles, doors, blocked_tiles)


## Places `count` copies of `tile` on `slots`, starting at a hashed slot and
## probing forward past taken or unsafe ones.
func _fill_slots(room_index: int, slots: Array, count: int, tile: int, salt: int,
		room_tiles: Array, doors: Array, blocked_tiles: Dictionary) -> void:
	if count <= 0 or slots.is_empty():
		return
	var placed := 0
	var start := Det.range_int(_seed, [_cell.x, _cell.y, room_index], salt, 0, slots.size() - 1)
	for step in slots.size():
		if placed >= count:
			return
		var pos: Vector2i = slots[(start + step) % slots.size()]
		if _used.has(pos):
			continue
		if not _room_stays_open(room_tiles, doors, blocked_tiles, pos):
			continue
		blocked_tiles[pos] = true
		_used[pos] = true
		_content.append({"pos": pos, "tile": tile})
		placed += 1


## The room's own node tiles that a corridor arrives at.
func _room_doors(c: Vector2i, rr: int) -> Array:
	var out: Array = []
	for n in Hex.ring_area(c, rr):
		var ni := _ni(n)
		for d in 6:
			if Hex.distance(n + Hex.DIRS[d], c) <= rr:
				continue
			if (_edges[ni] >> d) & 1 == 1:
				out.append(_node_tile(n))
				break
	return out


## True when a solid tile at `cand` still leaves every floor tile of the room
## joined to one of its mouths.
func _room_stays_open(room_tiles: Array, doors: Array,
		blocked_tiles: Dictionary, cand: Vector2i) -> bool:
	var open: Dictionary = {}
	for pos in room_tiles:
		if pos != cand and not blocked_tiles.has(pos):
			open[pos] = true
	var seen: Dictionary = {}
	var queue: Array[Vector2i] = []
	for door in doors:
		if open.has(door) and not seen.has(door):
			seen[door] = true
			queue.append(door)
	if queue.is_empty():
		return false
	var head := 0
	while head < queue.size():
		var n: Vector2i = queue[head]
		head += 1
		for d in 6:
			var m: Vector2i = n + Hex.DIRS[d]
			if not open.has(m) or seen.has(m):
				continue
			seen[m] = true
			queue.append(m)
	return seen.size() == open.size()


## Bone piles and spike traps live in corridors only — rooms stay clean fight
## arenas. A bone pile is a gather node, so it is a two-bump toll on the way
## through rather than a wall; a spike trap is walkable and retracts, so
## backtracking over a sprung one is free.
func _place_hazards() -> void:
	var corridors := _corridor_tiles()
	if corridors.is_empty():
		return
	_scatter(corridors, int(_tier.get("bone_piles", 0)), T.Tile.BONE_PILE,
		Salt.DUNGEON_BONE_SLOT, 0, 0)
	_scatter(corridors, int(_tier.get("spike_traps", 0)), T.Tile.SPIKE_TRAP,
		Salt.DUNGEON_TRAP,
		int(_cfg.get("spike_trap_min_distance_from_gateway", 6)),
		int(_cfg.get("spike_trap_min_separation_tiles", 6)))


func _corridor_tiles() -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for i in _nn:
		if _blocked[i] != 0:
			continue
		var n := _nodes[i]
		var room := _room_of(n)
		for d in 3:
			if (_edges[i] >> d) & 1 == 0:
				continue
			var m: Vector2i = n + Hex.DIRS[d]
			if room >= 0 and room == _room_of(m):
				continue
			out.append(_node_tile(n) + Hex.DIRS[d])
	return out


func _room_of(n: Vector2i) -> int:
	if not _in_disc(n):
		return -1
	return _node_room[_ni(n)] - 1


func _scatter(cands: Array, count: int, tile: int, salt: int,
		gateway_clear: int, separation: int) -> void:
	if count <= 0 or cands.is_empty():
		return
	var walk := _walk(cands.size(), [_cell.x, _cell.y], salt)
	var idx: int = walk.x
	var placed: Array[Vector2i] = []
	for _step in cands.size():
		if placed.size() >= count:
			return
		var pos: Vector2i = cands[idx]
		idx = (idx + walk.y) % cands.size()
		if _used.has(pos):
			continue
		if Hex.distance(pos, _site.entrance) < gateway_clear:
			continue
		var crowded := false
		for other in placed:
			if Hex.distance(pos, other) < separation:
				crowded = true
				break
		if crowded:
			continue
		_used[pos] = true
		placed.append(pos)
		_content.append({"pos": pos, "tile": tile})


# --- pass G: raster ----------------------------------------------------------

func _rasterize() -> DungeonLayout:
	var layout := DungeonLayout.new()
	layout.prepare(_site)
	# The shell: every tile at the outer radius is an edge to a node outside the
	# lattice, so it is guaranteed solid. Weathered stone, visible from outside.
	for pos in Hex.ring(_site.center, _site.tile_radius):
		layout.write(pos, T.Tile.RUIN_WALL)
	# Corridors. Directions 0/1/2 cover every carved edge exactly once.
	for i in _nn:
		if _blocked[i] != 0:
			continue
		var tile := _node_tile(_nodes[i])
		layout.write(tile, T.Tile.DUNGEON_FLOOR)
		for d in 3:
			if (_edges[i] >> d) & 1 == 1:
				layout.write(tile + Hex.DIRS[d], T.Tile.DUNGEON_FLOOR)
	# Discs: a lattice disc of radius n covers exactly the tile disc of radius
	# 2n (nodes plus internal edges, no leftovers), so a room is one fill.
	for room in _rooms:
		_fill_disc(layout, _node_tile(room["ab"]), int(room["rr"]) * 2, T.Tile.ROOM_FLOOR)
		layout.rooms.append({
			"center": _node_tile(room["ab"]),
			"radius": int(room["rr"]) * 2,
			"kind": str(room["kind"]),
		})
	var boss_tile := _node_tile(_boss)
	_fill_disc(layout, boss_tile, _rb * 2, T.Tile.ROOM_FLOOR)
	for i in 6:
		layout.write(boss_tile + (Hex.DIRS[i] + Hex.DIRS[(i + 1) % 6]) * 2, T.Tile.DUNGEON_WALL)
	for i in _secrets.size():
		var chamber := _node_tile(_secrets[i])
		_fill_disc(layout, chamber, _rs * 2, T.Tile.ROOM_FLOOR)
		layout.secret_rooms.append({
			"center": chamber,
			"radius": _rs * 2,
			"index": i,
		})
	# The antechamber, then the gates that seal it.
	for node in _vestibule:
		var pos := _node_tile(node)
		layout.write(pos, T.Tile.DUNGEON_FLOOR)
		layout.vestibule_tiles.append(pos)
	for pos in _gate_tiles:
		layout.write(pos, T.Tile.BOSS_GATE)
		layout.gate_positions.append(pos)
	for pos in _secret_walls:
		layout.write(pos, T.Tile.SECRET_WALL)
		layout.secret_walls.append(pos)
	layout.write(boss_tile, T.Tile.BOSS_SIGIL)
	for entry in _content:
		layout.write(entry["pos"], int(entry["tile"]))
	for pos in _keys:
		layout.write(pos, T.Tile.KEY_PEDESTAL)
		layout.key_positions.append(pos)
	for pos in _chests:
		layout.write(pos, T.Tile.DUNGEON_CHEST)
		layout.chest_positions.append(pos)
	# The one hole in the shell, written last so nothing can seal the player out.
	layout.write(_site.entrance, T.Tile.DUNGEON_GATEWAY)

	layout.boss_center = boss_tile
	layout.boss_sigil = boss_tile
	layout.boss_room_radius = _rb * 2
	layout.keys_required = _site.keys_required()
	return layout


func _fill_disc(layout: DungeonLayout, center: Vector2i, radius: int, tile: int) -> void:
	for pos in Hex.ring_area(center, radius):
		layout.write(pos, tile)
