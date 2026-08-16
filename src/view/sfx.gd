class_name Sfx
extends Node
## Tiny procedural sound effects, synthesized once at startup into
## AudioStreamWAV instances — no audio assets shipped at all.
##
## Respecting the YouTube mute toggle happens globally: Platform mutes the
## Master bus, which covers every player spawned here.

const SAMPLE_RATE := 22050

var _streams: Dictionary = {}
var _players: Array[AudioStreamPlayer] = []
var _next_player := 0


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
	}
	for i in 6:
		var player := AudioStreamPlayer.new()
		add_child(player)
		_players.append(player)


func play(name: String, volume_db: float = 0.0) -> void:
	if not _streams.has(name):
		return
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


func _wav(samples: PackedByteArray) -> AudioStreamWAV:
	var stream := AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = SAMPLE_RATE
	stream.stereo = false
	stream.data = samples
	return stream
