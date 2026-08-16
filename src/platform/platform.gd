extends Node
## Autoload: platform abstraction for saves, YouTube Playables lifecycle,
## and audio policy.
##
## Save backend selection (see docs/PLAYABLES.md):
##   - Inside YouTube Playables  -> ytgame saveData/loadData (cloud), via the
##     official YTGameWrapper autoload. Playables certification forbids
##     localStorage there.
##   - Web build outside YouTube -> browser localStorage.
##   - Editor / native / tests   -> a file under user://.
##
## Save payloads are base64-wrapped ("b64:<data>") before being handed to the
## official wrapper because its save_data() interpolates the string into a
## JavaScript eval without escaping; base64 keeps the payload eval-safe
## without modifying Google's file.

signal yt_paused
signal yt_resumed
## Cloud data that arrived after the load timeout (see _on_yt_load_data).
signal late_save_arrived(json_text: String)

const SAVE_KEY := "xenoheart_save_v1"
const LOCAL_SAVE_PATH := "user://xenoheart_save.json"
const B64_PREFIX := "b64:"
const YT_LOAD_TIMEOUT_SECONDS := 6.0

## Latched pause state, so a YouTube onPause that fires during the boot /
## cloud-load window (before Main has connected yt_paused) is not lost.
var yt_is_paused := false

var _pending_load := false
var _load_finished_result := ""
## True once the YouTube cloud load has actually responded. Until then the
## YouTube save backend refuses to write — a slow loadData must never let a
## fresh session overwrite the player's real cloud save.
var _yt_load_answered := false
## Late-arriving cloud data cached for the next load_save() call.
var _late_save_text := ""

signal _load_finished


func _ready() -> void:
	if is_web():
		# MUST fire as early as possible or YouTube never shows the game.
		YTGameWrapper.first_frame_ready()
		YTGameWrapper.load_data_received.connect(_on_yt_load_data)
		YTGameWrapper.game_paused.connect(func() -> void:
			yt_is_paused = true
			yt_paused.emit())
		YTGameWrapper.game_resumed.connect(func() -> void:
			yt_is_paused = false
			yt_resumed.emit())
		YTGameWrapper.audio_enabled_changed.connect(_apply_audio_enabled)
		_apply_audio_enabled(YTGameWrapper.is_audio_enabled())


func is_web() -> bool:
	return OS.has_feature("web")


func in_youtube() -> bool:
	return is_web() and YTGameWrapper.in_playables_env()


## Call once the game is fully interactive (Playables requirement).
func notify_game_ready() -> void:
	if is_web():
		YTGameWrapper.game_ready()


func _apply_audio_enabled(enabled: bool) -> void:
	AudioServer.set_bus_mute(0, not enabled)


# --- Saving ------------------------------------------------------------------

func store_save(json_text: String) -> void:
	if in_youtube():
		if not _yt_load_answered:
			push_warning("Platform: cloud load unanswered — refusing to overwrite cloud save")
			return
		YTGameWrapper.save_data(_encode(json_text))
	elif is_web():
		var ok: Variant = JavaScriptBridge.eval(
			"(function(){try{localStorage.setItem('%s','%s');return true}catch(e){return false}})()"
			% [SAVE_KEY, _encode(json_text)])
		if not ok:
			push_warning("Platform: localStorage save failed")
	else:
		var file := FileAccess.open(LOCAL_SAVE_PATH, FileAccess.WRITE)
		if file:
			file.store_string(json_text)


## Loads the saved game JSON, or "" when there is none.
## Async because the YouTube cloud load is a round trip.
func load_save() -> String:
	if _late_save_text != "":
		# Cloud data that arrived after a previous attempt timed out
		# (consumed by the scene reload in Main._on_late_save).
		var cached := _late_save_text
		_late_save_text = ""
		return cached
	if in_youtube():
		return await _load_from_youtube()
	if is_web():
		var raw: Variant = JavaScriptBridge.eval(
			"(function(){try{return localStorage.getItem('%s')||''}catch(e){return ''}})()"
			% SAVE_KEY)
		return _decode(str(raw))
	if FileAccess.file_exists(LOCAL_SAVE_PATH):
		var file := FileAccess.open(LOCAL_SAVE_PATH, FileAccess.READ)
		if file:
			return file.get_as_text()
	return ""


func clear_save() -> void:
	if in_youtube():
		YTGameWrapper.save_data(_encode("{}"))
	elif is_web():
		JavaScriptBridge.eval(
			"(function(){try{localStorage.removeItem('%s')}catch(e){}})()" % SAVE_KEY)
	elif FileAccess.file_exists(LOCAL_SAVE_PATH):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(LOCAL_SAVE_PATH))


func _load_from_youtube() -> String:
	_pending_load = true
	YTGameWrapper.load_data()
	# The official wrapper never reports load *failures* (its loadData promise
	# has no rejection handler), so guard with a timeout and start fresh.
	get_tree().create_timer(YT_LOAD_TIMEOUT_SECONDS).timeout.connect(
		func() -> void:
			if _pending_load:
				_pending_load = false
				_load_finished_result = ""
				_load_finished.emit())
	await _load_finished
	return _decode(_load_finished_result)


func _on_yt_load_data(data: String) -> void:
	_yt_load_answered = true
	if _pending_load:
		_pending_load = false
		_load_finished_result = data
		_load_finished.emit()
	elif data != "":
		# The cloud answered after our timeout already started a fresh
		# session. Cache it and let Main decide whether to restart into it.
		_late_save_text = _decode(data)
		late_save_arrived.emit(_late_save_text)


static func _encode(text: String) -> String:
	return B64_PREFIX + Marshalls.utf8_to_base64(text)


static func _decode(stored: String) -> String:
	if stored.begins_with(B64_PREFIX):
		return Marshalls.base64_to_utf8(stored.trim_prefix(B64_PREFIX))
	# Tolerate raw JSON (e.g. hand-edited saves during development).
	return stored
