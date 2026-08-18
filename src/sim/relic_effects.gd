class_name RelicEffects
## Folds the equipped trinket into one flat modifier dictionary.
##
## There is exactly one trinket slot, which is the whole point: twenty uniques
## competing for one socket is a decision, whereas six sockets is a checklist.
## The aggregation layer still exists (rather than reading the trinket inline)
## because a mod key must have exactly one documented merge rule — `add`, `max`
## or `or` — declared in `balance.json -> relic_rules.mod_merge`. A key that is
## not declared there is ignored with a warning, so a typo in the data can never
## silently do nothing at runtime and look like a balance problem.

const MERGE_ADD := "add"
const MERGE_MAX := "max"
const MERGE_OR := "or"


static func merge_rules() -> Dictionary:
	return Balance.relic_rules().get("mod_merge", {})


## Aggregates the given trinket ids (0 or 1 today; the loop keeps the door open
## for a future second socket without changing any caller).
static func aggregate(trinket_ids: Array) -> Dictionary:
	var rules := merge_rules()
	var out: Dictionary = {}
	for id in trinket_ids:
		var mods := Relics.mods_for(str(id))
		for key: String in mods:
			var rule := str(rules.get(key, ""))
			if rule == "":
				push_warning("RelicEffects: mod key '%s' has no merge rule" % key)
				continue
			var value: Variant = mods[key]
			match rule:
				MERGE_OR:
					out[key] = bool(value) or bool(out.get(key, false))
				MERGE_MAX:
					if typeof(value) == TYPE_FLOAT:
						out[key] = maxf(float(value), float(out.get(key, 0.0)))
					else:
						out[key] = maxi(int(value), int(out.get(key, 0)))
				_:
					if typeof(value) == TYPE_FLOAT:
						out[key] = float(out.get(key, 0.0)) + float(value)
					elif typeof(value) == TYPE_ARRAY:
						var merged: Array = out.get(key, [])
						for v in value:
							if not merged.has(v):
								merged.append(v)
						out[key] = merged
					else:
						out[key] = int(out.get(key, 0)) + int(value)
	return out


## Convenience readers used by PlayerState / GameSim.
static func int_of(mods: Dictionary, key: String, default_value: int = 0) -> int:
	return int(mods.get(key, default_value))


static func float_of(mods: Dictionary, key: String, default_value: float = 0.0) -> float:
	return float(mods.get(key, default_value))


static func flag_of(mods: Dictionary, key: String) -> bool:
	return bool(mods.get(key, false))
