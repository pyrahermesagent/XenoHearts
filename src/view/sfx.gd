class_name Sfx
extends Node
## Tiny procedural sound effects, synthesized once at startup into
## AudioStreamWAV instances — no audio assets shipped at all.
##
## Respecting the YouTube mute toggle happens globally: Platform mutes the
## Master bus, which covers every player spawned here.
##
## Two rules govern every cue in this file, and they are about the session, not
## the sound. This game is played for hours in one sitting, so:
##
## 1. NOTHING RINGS OUT. Every cue is under a third of a second except the two
##    that fire once per dungeon (`boss_roar`, `gate`). A tail you notice the
##    second time is a tail you resent the hundredth time.
## 2. THE FREQUENT CUES ARE THE QUIET ONES. `telegraph` fires on every enemy
##    wind-up in a room full of enemies, so it is a 40 ms tick at a third of the
##    gain of a hit, and [constant MIN_GAP_SECONDS] stops four wind-ups on one
##    tick from stacking into a chord.

const SAMPLE_RATE := 22050

## Per-cue re-trigger floor. Only the cues that several actors can fire on the
## same tick need one; everything else defaults to "always play".
const MIN_GAP_SECONDS := {
	"telegraph": 0.14,
	"beam": 0.08,
	"burst": 0.06,
	"hit": 0.03,
}

var _streams: Dictionary = {}
var _players: Array[AudioStreamPlayer] = []
var _next_player := 0
var _last_played: Dictionary = {}


func _ready() -> void:
	_streams = {
		"pickup": _tone([[880.0, 0.05], [1318.5, 0.09]], 0.25, 0.002),
		"chop": _noise_burst(0.09, 0.4, 900.0),
		"hit": _tone([[220.0, 0.06], [160.0, 0.08]], 0.4, 0.004),
		"hurt": _tone([[110.0, 0.16]], 0.5, 0.01),
		"chest": _tone([[659.3, 0.09], [784.0, 0.09], [1046.5, 0.16]], 0.3, 0.003),
		"crystal": _tone([[1567.98, 0.06], [1244.5, 0.06], [932.3, 0.1], [622.25, 0.14]], 0.3, 0.002),
		"craft": _tone([[392.0, 0.05], [523.25, 0.05], [659.3, 0.1]], 0.3, 0.003),
		"quest": _tone([[523.25, 0.09], [659.3, 0.09], [784.0, 0.09], [1046.5, 0.18]], 0.28, 0.003),
		"swing": _noise_burst(0.06, 0.22, 2400.0),
		"ui": _tone([[740.0, 0.04]], 0.2, 0.002),
		"death": _tone([[330.0, 0.12], [247.0, 0.12], [165.0, 0.24]], 0.45, 0.008),

		# --- expansion cues ---------------------------------------------------
		# Levelling: a fourth up and an octave over, one tone brighter than
		# "quest" so a level-up during a quest turn-in is still distinguishable.
		"level_up": _tone([[659.3, 0.06], [830.6, 0.06], [987.77, 0.06], [1318.5, 0.17]],
			0.26, 0.003),
		# The most-heard cue in the game: 40 ms, quiet, no tail. It has to say
		# "look at the floor" without ever becoming the thing you listen to.
		"telegraph": _tone([[1244.5, 0.02], [932.3, 0.02]], 0.14, 0.001),
		# A shot leaving something: a fast fall, so the ear tracks it outward.
		"beam": _sweep(1400.0, 380.0, 0.13, 0.24, 1.4),
		# Anything that detonates in place — death bursts, ash bombs, vents.
		"burst": _noise_burst(0.17, 0.42, 620.0),
		# Once per dungeon. The only cue allowed half a second, and it descends
		# below the music-box register everything else lives in.
		"boss_roar": _sweep(190.0, 62.0, 0.5, 0.5, 3.2),
		# A phase change is information, not spectacle: three low tones rising.
		"boss_phase": _tone([[196.0, 0.09], [233.08, 0.09], [293.66, 0.2]], 0.4, 0.006),
		# Stone and iron, all noise and no pitch, so it can never be mistaken
		# for a reward.
		"gate": _noise_burst(0.3, 0.4, 340.0),
		# A secret answering back: two notes, quiet, deliberately close to the
		# resonance chime's own voice.
		"secret": _tone([[1174.7, 0.05], [1567.98, 0.12]], 0.2, 0.002),
		# The shrine heals, so it is the one warm, slow-attacked cue here.
		"shrine": _tone([[880.0, 0.1], [1108.7, 0.1], [1318.5, 0.24]], 0.22, 0.02),
		# A relic is the rarest sound in the game; it may be the brightest.
		"relic": _tone([[783.99, 0.06], [987.77, 0.06], [1174.66, 0.06], [1567.98, 0.2]],
			0.3, 0.004),
	}
	# Eight voices: a boss phase change can coincide with a telegraph, a burst,
	# a hit and a level-up, and a stolen voice is heard as a dropped cue.
	for i in 8:
		var player := AudioStreamPlayer.new()
		add_child(player)
		_players.append(player)


func play(name: String, volume_db: float = 0.0) -> void:
	if not _streams.has(name):
		return
	var gap_ms := int(float(MIN_GAP_SECONDS.get(name, 0.0)) * 1000.0)
	if gap_ms > 0:
		var now := Time.get_ticks_msec()
		if _last_played.has(name) and now - int(_last_played[name]) < gap_ms:
			return
		_last_played[name] = now
	var player := _players[_next_player]
	_next_player = (_next_player + 1) % _players.size()
	player.stream = _streams[name]
	player.volume_db = volume_db
	player.play()


## Builds a soft-square melody: notes = [[frequency_hz, seconds], ...].
func _tone(notes: Array, gain: float, fade: float) -> AudioStreamWAV:
	var samples := PackedByteArray()
	var total_seconds := 0.0
	for note in notes:
		total_seconds += float(note[1])
	var _total := int(total_seconds * SAMPLE_RATE)
	var t := 0.0
	for note in notes:
		var freq := float(note[0])
		var count := int(float(note[1]) * SAMPLE_RATE)
		for i in count:
			var local := float(i) / SAMPLE_RATE
			var envelope := minf(local / fade, 1.0) * minf((float(note[1]) - local) / 0.03, 1.0)
			envelope = clampf(envelope, 0.0, 1.0)
			# Soft square: rounded edges via tanh keeps it chip-tune but gentle.
			var value := tanh(sin(TAU * freq * (t + local)) * 2.4)
			var sample := int(value * envelope * gain * 32767.0)
			samples.append(sample & 0xFF)
			samples.append((sample >> 8) & 0xFF)
		t += float(note[1])
	return _wav(samples)


## Filtered noise burst for swishes and chops.
func _noise_burst(seconds: float, gain: float, cutoff_hz: float) -> AudioStreamWAV:
	var samples := PackedByteArray()
	var count := int(seconds * SAMPLE_RATE)
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var alpha := clampf(cutoff_hz / float(SAMPLE_RATE), 0.01, 0.9)
	var filtered := 0.0
	for i in count:
		var envelope := minf(float(i) / (0.002 * SAMPLE_RATE), 1.0) \
			* (1.0 - float(i) / count)
		filtered += alpha * (rng.randf_range(-1.0, 1.0) - filtered)
		var sample := int(filtered * envelope * gain * 32767.0)
		samples.append(sample & 0xFF)
		samples.append((sample >> 8) & 0xFF)
	return _wav(samples)


## A continuous glide between two pitches — the one shape [method _tone] cannot
## make, and the one the ear reads as motion (a shot leaving, a throat opening).
## `drive` saturates: 1.0 is a clean sine, 3.0 is a growl.
##
## The phase is integrated rather than computed from `freq * t`, because the
## naive form makes the pitch jump as the frequency changes and the result
## clicks on every buffer.
func _sweep(from_hz: float, to_hz: float, seconds: float, gain: float,
		drive: float) -> AudioStreamWAV:
	var samples := PackedByteArray()
	var count := int(seconds * SAMPLE_RATE)
	var phase := 0.0
	for i in count:
		var t := float(i) / float(maxi(count - 1, 1))
		var freq := lerpf(from_hz, to_hz, t * t)
		phase = fmod(phase + TAU * freq / float(SAMPLE_RATE), TAU)
		var envelope := minf(float(i) / (0.004 * SAMPLE_RATE), 1.0) * (1.0 - t * t)
		var value := tanh(sin(phase) * drive) / tanh(drive)
		var sample := int(value * envelope * gain * 32767.0)
		samples.append(sample & 0xFF)
		samples.append((sample >> 8) & 0xFF)
	return _wav(samples)


func _wav(samples: PackedByteArray) -> AudioStreamWAV:
	var stream := AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = SAMPLE_RATE
	stream.stereo = false
	stream.data = samples
	return stream
