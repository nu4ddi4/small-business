extends Node

## Short synthesized cues, so every action answers with a sound without shipping audio files.
## Streams are built once at startup; `counts` is kept so the headless checks can prove that the
## gameplay events are actually wired to a cue.

const Settings = preload("res://settings.gd")
const RATE := 22050
const POOL := 6
const VOLUME_DB := -7.0

## name: [start hertz, end hertz, seconds, amplitude]
const CUES := {
	"pickup": [720.0, 940.0, 0.09, 0.34],
	"deliver": [880.0, 1320.0, 0.20, 0.34],
	"metal": [1580.0, 560.0, 0.18, 0.37],
	"warning": [960.0, 460.0, 0.32, 0.42],
	"finish": [520.0, 1040.0, 0.48, 0.34],
	"fall": [540.0, 160.0, 0.28, 0.30],
	"join": [600.0, 780.0, 0.14, 0.26],
	"leave": [700.0, 470.0, 0.16, 0.26],
	"start": [480.0, 760.0, 0.22, 0.30],
	"hover": [1900.0, 2300.0, 0.03, 0.10],
	"ping": [1180.0, 1760.0, 0.13, 0.30],
	"gesture": [640.0, 900.0, 0.10, 0.20],
}

## Paper and rubber sounds for the UI. name: [seconds, amplitude, brightness 0..1, thump hertz]
const NOISES := {
	"click": [0.07, 0.40, 0.25, 210.0],
	"stamp": [0.22, 0.62, 0.18, 90.0],
	"paper": [0.26, 0.26, 0.55, 0.0],
	"check": [0.16, 0.22, 0.85, 0.0],
	"tape": [0.34, 0.30, 0.70, 0.0],
}

var streams: Dictionary = {}
var counts: Dictionary = {}
var players: Array[AudioStreamPlayer] = []
var next := 0

func _ready() -> void:
	Settings.ensure_buses()
	for i in range(POOL):
		var player := AudioStreamPlayer.new()
		player.bus = &"Effects"
		player.volume_db = VOLUME_DB
		add_child(player)
		players.append(player)
	for cue_name in CUES:
		var cue: Array = CUES[cue_name]
		streams[cue_name] = _tone(cue[0], cue[1], cue[2], cue[3])
	for cue_name in NOISES:
		var noise: Array = NOISES[cue_name]
		streams[cue_name] = _noise(cue_name.hash(), noise[0], noise[1], noise[2], noise[3])

func play(cue: String) -> bool:
	counts[cue] = int(counts.get(cue, 0)) + 1
	if players.is_empty() or not streams.has(cue):
		return false
	var player := players[next % players.size()]
	next += 1
	# Paper, stamps and the hover tick belong to the menus; everything else is the game.
	player.bus = &"Interface" if NOISES.has(cue) or cue == "hover" else &"Effects"
	player.stream = streams[cue]
	player.play()
	return true

func _tone(from_hz: float, to_hz: float, seconds: float, amplitude: float) -> AudioStreamWAV:
	var count := maxi(1, int(RATE * seconds))
	var data := PackedByteArray()
	data.resize(count * 2)
	var phase := 0.0
	for i in range(count):
		var t := float(i) / float(count)
		phase += TAU * lerpf(from_hz, to_hz, t) / RATE
		var envelope := minf(1.0, t * 45.0) * pow(1.0 - t, 1.7)
		var sample := (sin(phase) + 0.3 * sin(phase * 2.0)) * envelope * amplitude
		data.encode_s16(i * 2, int(clampf(sample, -1.0, 1.0) * 32767.0))
	return _wav(data)

func _noise(seed: int, seconds: float, amplitude: float, brightness: float, thump_hz: float) -> AudioStreamWAV:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	var count := maxi(1, int(RATE * seconds))
	var data := PackedByteArray()
	data.resize(count * 2)
	var low := 0.0
	var phase := 0.0
	for i in range(count):
		var t := float(i) / float(count)
		low += (rng.randf_range(-1.0, 1.0) - low) * brightness
		var envelope := minf(1.0, t * 80.0) * pow(1.0 - t, 2.4)
		var sample := low * envelope
		if thump_hz > 0.0:
			phase += TAU * lerpf(thump_hz * 1.6, thump_hz, t) / RATE
			sample += sin(phase) * pow(1.0 - t, 4.0) * 0.9
		data.encode_s16(i * 2, int(clampf(sample * amplitude, -1.0, 1.0) * 32767.0))
	return _wav(data)

func _wav(data: PackedByteArray) -> AudioStreamWAV:
	var stream := AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = RATE
	stream.stereo = false
	stream.data = data
	return stream
