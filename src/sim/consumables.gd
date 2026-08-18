class_name Consumables
## Auto-triggered supplies — the whole answer to "how do you use an item when
## the game only has three buttons".
##
## Nothing is consumed by pressing anything. Each supply declares a trigger
## condition; once per tick the armed supplies are evaluated in a fixed order and
## the first one whose condition holds fires. The only UI is an Auto-use toggle
## per item in the inventory, so the player decides *policy* while paused and
## never has to react in the moment.
##
## Cooldowns live in [Effects] under a `cd:<item_id>` key, so they expire on the
## same tick-accurate clock as everything else and cost no extra bookkeeping.

const COOLDOWN_PREFIX := "cd:"


static func definition(id: String) -> Dictionary:
	return Balance.consumables().get(id, {})


static func ids() -> Array:
	var order := Balance.consumable_order()
	if not order.is_empty():
		return order
	var out: Array = Balance.consumables().keys()
	out.erase("consumable_order")
	out.sort()
	return out


## Whether the player has this supply armed (config default until they toggle).
static func is_armed(player: PlayerState, id: String) -> bool:
	if player.auto_use.has(id):
		return bool(player.auto_use[id])
	return bool(definition(id).get("default_auto", true))


static func set_armed(player: PlayerState, id: String, armed: bool) -> void:
	player.auto_use[id] = armed


static func on_cooldown(player: PlayerState, id: String) -> bool:
	return player.effects.has(COOLDOWN_PREFIX + id)


## Evaluates every armed supply once, in the configured order, firing the first
## whose trigger holds. Called at a fixed point in the tick pipeline, after all
## enemy action, so "surrounded" means what the player just saw.
static func tick(sim) -> void:
	var player: PlayerState = sim.player
	for id: String in ids():
		var def := definition(id)
		if def.is_empty():
			continue
		if player.inventory.count(id) <= 0:
			continue
		if not is_armed(player, id):
			continue
		if on_cooldown(player, id):
			continue
		var trigger: Dictionary = def.get("trigger", {})
		# Lethal-damage saves are consumed inside damage resolution, never here.
		if str(trigger.get("kind", "")) == "lethal":
			continue
		if not _condition_met(sim, trigger):
			continue
		if use(sim, id):
			return


## Consumes one `id` and applies its effect. Returns false when the player has
## none or it is on cooldown.
static func use(sim, id: String) -> bool:
	var player: PlayerState = sim.player
	var def := definition(id)
	if def.is_empty() or on_cooldown(player, id):
		return false
	if not player.inventory.remove(id, 1):
		return false
	_apply(sim, id, def.get("effect", {}))
	var cooldown := int(def.get("cooldown_ticks", 0))
	if cooldown > 0:
		player.effects.apply(COOLDOWN_PREFIX + id, 1, cooldown, sim.tick_count)
	sim.consumable_used.emit(id)
	return true


static func _condition_met(sim, trigger: Dictionary) -> bool:
	var player: PlayerState = sim.player
	match str(trigger.get("kind", "")):
		"hp_below":
			var fraction := float(trigger.get("fraction", 0.4))
			return float(player.hp) <= float(player.max_hp()) * fraction
		"in_darkness":
			if not sim.world.is_dark(player.pos):
				return false
			var guard := str(trigger.get("unless_effect", ""))
			return guard == "" or not player.effects.has(guard)
		"adjacent_enemies":
			return sim.count_enemies_within(player.pos, 1) >= int(trigger.get("count", 3))
		"threatened":
			var fraction := float(trigger.get("fraction", 0.6))
			if float(player.hp) > float(player.max_hp()) * fraction:
				return false
			return sim.count_enemies_within(player.pos, int(trigger.get("radius", 3))) \
				>= int(trigger.get("count", 2))
		_:
			return false


static func _apply(sim, id: String, effect: Dictionary) -> void:
	var player: PlayerState = sim.player
	match str(effect.get("kind", "")):
		"heal":
			player.heal(int(effect.get("amount", 1)))
		"effect":
			player.effects.apply(str(effect.get("key", id)), effect.get("value", 1),
				int(effect.get("ticks", 60)), sim.tick_count)
		"burst":
			var radius := int(effect.get("radius", 1))
			var damage := int(effect.get("damage", 2))
			var stun := int(effect.get("stun_ticks", 3))
			for enemy_id in sim.enemies.keys():
				if not sim.enemies.has(enemy_id):
					continue
				var enemy = sim.enemies[enemy_id]
				if Hex.distance(enemy.pos, player.pos) > radius:
					continue
				enemy.stun_ticks = maxi(enemy.stun_ticks, stun)
				if damage > 0:
					sim.hurt_enemy(enemy, damage, player.pos, "consumable:" + id)
			sim.effect_burst.emit(player.pos, radius, str(effect.get("fx", "ash")))
		"revive":
			player.hp = maxi(player.hp, int(effect.get("hp", 1)))
			player.effects.apply("immune", 1, int(effect.get("immune_ticks", 3)),
				sim.tick_count)


## Fires the first armed supply whose trigger is "lethal". Called from damage
## resolution the instant a blow would kill the player.
static func try_death_save(sim) -> bool:
	var player: PlayerState = sim.player
	for id: String in ids():
		var def := definition(id)
		if str(def.get("trigger", {}).get("kind", "")) != "lethal":
			continue
		if player.inventory.count(id) <= 0 or not is_armed(player, id):
			continue
		if on_cooldown(player, id):
			continue
		if use(sim, id):
			return true
	return false
