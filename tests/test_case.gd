class_name TestCase
extends RefCounted
## Minimal assertion collector for the headless test runner.
## Test suites extend this and define `test_*` methods.

var failures: PackedStringArray = []
var checks := 0
var _current_test := ""


func check(condition: bool, message: String) -> void:
	checks += 1
	if not condition:
		failures.append("%s: %s" % [_current_test, message])


func eq(actual: Variant, expected: Variant, label: String) -> void:
	check(deep_equals(actual, expected),
		"%s — expected %s, got %s" % [label, str(expected), str(actual)])


func ne(actual: Variant, other: Variant, label: String) -> void:
	check(not deep_equals(actual, other), "%s — values unexpectedly equal: %s" % [label, str(actual)])


## Order-insensitive deep comparison for Dictionaries/Arrays, with numeric
## tolerance so JSON round trips (int -> float) compare cleanly.
static func deep_equals(a: Variant, b: Variant) -> bool:
	if typeof(a) in [TYPE_INT, TYPE_FLOAT] and typeof(b) in [TYPE_INT, TYPE_FLOAT]:
		return is_equal_approx(float(a), float(b))
	if typeof(a) != typeof(b):
		return false
	match typeof(a):
		TYPE_DICTIONARY:
			if a.size() != b.size():
				return false
			for key in a:
				if not b.has(key) or not deep_equals(a[key], b[key]):
					return false
			return true
		TYPE_ARRAY:
			if a.size() != b.size():
				return false
			for i in a.size():
				if not deep_equals(a[i], b[i]):
					return false
			return true
		_:
			return a == b


## Runs every `test_*` method; returns [passed_count, failure_messages].
func run() -> Dictionary:
	var passed := 0
	for method in get_method_list():
		var method_name: String = method["name"]
		if not method_name.begins_with("test_"):
			continue
		_current_test = method_name
		var before := failures.size()
		call(method_name)
		if failures.size() == before:
			passed += 1
	return {"passed": passed, "failures": failures, "checks": checks}
