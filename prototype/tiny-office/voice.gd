extends Node

## Voice chat with the coworker. Clients only: the server relays the packets and never decodes them.
##
## Microphone -> WebRTC conditioner (noise suppression, gain, echo cancellation on speakers) ->
## push-to-talk or voice gate -> Opus, 10 ms per packet -> server -> the coworker, where the voice
## plays from their worker's position through a jitter buffer that holds only as much as the
## network needs.
##
## The coworker's packets are decoded here on the main thread and fed to an ordinary audio
## generator, so the audio thread never holds a codec object. That matters on exit: the engine
## unloads the library while the audio thread may still be mixing.
##
## The codec is the TwoVoIP GDExtension. Godot cannot load a native library from inside the game
## data, so the library ships there as a plain file and is unpacked into the user folder on first
## use. That keeps every client a single executable, and a build without it simply has no voice.

# SHA-256 of the bundled upstream TwoVoIP 7.0.2 libraries.
const NATIVE := {
	"Windows": ["res://voice_native/twovoip.windows.x86_64.bin", "twovoip.dll", "windows.x86_64",
		"2c4ac562cefacebad2642ed3eae0db0099e1703013329facaa6601e578cecc8f"],
	"Linux": ["res://voice_native/twovoip.linux.x86_64.bin", "twovoip.so", "linux.x86_64",
		"e17867ca7c35055f971442dfca748d4f5d6063fe42ef1e7365187a82509a5e8c"],
}
const CHUNK_MS := 10
const RATE := 48000
const CHUNK := RATE * CHUNK_MS / 1000
const BITRATE := 24000
## How much audio before the voice gate opened is sent with it, so the first syllable is not cut.
const LEAD_CHUNKS := 10
const HANG_SECONDS := 0.3
## Push-to-talk keeps sending this long after the key comes up, so the last word is not cut.
const RELEASE_SECONDS := 0.2
## Receive buffer bounds; the target in between follows how unevenly packets arrive.
const JITTER_MIN_MS := 20
const JITTER_MAX_MS := 200
const SEQUENCE_BYTES := 2
const MAX_PACKET := 200
## Silence longer than this ends a talk spurt; the next packet starts a fresh one.
const SPURT_GAP_USEC := 400000
## Decoded audio kept ready for the mixer: enough to cover a slow frame, little enough to stay quick.
const OUTPUT_MIN_MS := 25
const OUTPUT_MAX_MS := 60

enum Mode { OFF, PUSH, AUTO }

## Every packet accepted from the coworker, by its sequence number.
signal heard(sequence: int)

var settings
var send: Callable
var available := false
var joined := false
var mic_muted := false
var coworker_muted := false
var monitoring := false
## True while this computer is sending voice.
var talking := false
## Conditioned microphone level, smoothed for meters (0..1).
var level := 0.0
var noise_floor := 0.01
## True while the coworker's voice is arriving.
var remote_talking := false
## How loud the coworker's voice is right now (0..1), for their worker's head and the meters.
var remote_level := 0.0

var _mic_open := false
var _conditioner: Object
var _encoder: Object
var _player: AudioStreamPlayer3D
## The Opus decoder and jitter buffer, used only from the main thread.
var _playback: Object
var _output: AudioStreamGeneratorPlayback
var _output_capacity := 0
var _capture: AudioEffectCapture
var _history: Array[PackedVector2Array] = []
var _hang := 0.0
var _release := 0.0
## With press-to-toggle talking: whether the talk key has switched sending on.
var talk_latched := false
var _sequence := 0
var _last_received := -1
var _received_usec := 0
var _spurt_index := 0
var _base_transit := -1.0
var _jitter_peak := 0.0
var _starve_pad := 0.0
var _jitter_target := JITTER_MIN_MS * RATE / 1000
var _last_underflow := 0

func _ready() -> void:
	available = load_native()
	if not available:
		return
	_player = AudioStreamPlayer3D.new()
	_player.name = "CoworkerVoice"
	# Full volume within arm's reach of the coworker, about 10 dB down across the office,
	# never silent: a teammate on the far side still has to be heard.
	_player.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
	_player.unit_size = 0.6
	_player.max_db = 3.0
	_player.panning_strength = 0.7
	_player.doppler_tracking = AudioStreamPlayer3D.DOPPLER_TRACKING_DISABLED
	var generator := AudioStreamGenerator.new()
	generator.mix_rate = RATE
	generator.buffer_length = 0.2
	_player.stream = generator
	add_child(_player)
	apply_settings()

## Lets go of every codec object while the library is still loaded.
func _exit_tree() -> void:
	if not available:
		return
	leave()
	monitor(false)
	_conditioner = null
	_encoder = null
	if _capture != null:
		for i in range(AudioServer.get_bus_effect_count(0) - 1, -1, -1):
			if AudioServer.get_bus_effect(0, i) == _capture:
				AudioServer.remove_bus_effect(0, i)
		_capture = null

## Unpacks the codec library into the user folder (once per library version) and loads it.
static func load_native() -> bool:
	if ClassDB.class_exists("TwoVoipOpusEncoder"):
		return true
	var target: Array = NATIVE.get(OS.get_name(), [])
	if target.is_empty() or Engine.get_architecture_name() != "x86_64" or not FileAccess.file_exists(target[0]):
		return false
	var data := FileAccess.get_file_as_bytes(target[0])
	var hashing := HashingContext.new()
	hashing.start(HashingContext.HASH_SHA256)
	hashing.update(data)
	var digest := hashing.finish().hex_encode()
	if digest != target[3]:
		return false
	var folder := "user://voice/" + digest.left(16)
	var library := folder.path_join(target[1])
	# Another copy of the game may already have this file open; an identical file is left as is.
	if FileAccess.get_sha256(library) != digest:
		if DirAccess.make_dir_recursive_absolute(folder) != OK:
			return false
		var partial := library + ".part"
		var file := FileAccess.open(partial, FileAccess.WRITE)
		if file == null:
			return false
		file.store_buffer(data)
		file.close()
		if DirAccess.rename_absolute(partial, library) != OK:
			DirAccess.remove_absolute(partial)
			return false
	var config := ConfigFile.new()
	config.set_value("configuration", "entry_symbol", "two_voip_library_init")
	config.set_value("configuration", "compatibility_minimum", "4.6.0")
	config.set_value("configuration", "reloadable", false)
	config.set_value("libraries", target[2], ProjectSettings.globalize_path(library))
	var extension := folder.path_join("twovoip.gdextension")
	if config.save(extension) != OK:
		return false
	var status := GDExtensionManager.load_extension(extension)
	return status in [GDExtensionManager.LOAD_STATUS_OK, GDExtensionManager.LOAD_STATUS_ALREADY_LOADED] \
		and ClassDB.class_exists("TwoVoipOpusEncoder")

## Entered a room: start listening for the coworker and, depending on the settings, the microphone.
func join() -> void:
	if not available or joined:
		return
	joined = true
	_player.play()
	_output = _player.get_stream_playback()
	_output_capacity = _output.get_frames_available()
	_playback = ClassDB.instantiate("AudioStreamPlaybackOpus")
	# One playback for the whole visit; a long stale timeout keeps it alive across silences.
	_playback.initialize(RATE, 1, CHUNK, 1.0, 1.0e6)
	_playback.start(0.0)
	_jitter_peak = 0.0
	_starve_pad = 0.0
	_jitter_target = JITTER_MIN_MS * RATE / 1000
	_playback.configure_playout_recovery(_jitter_target, 1.1)
	_last_underflow = 0
	_last_received = -1
	_sync_mic()

func leave() -> void:
	if not joined:
		return
	joined = false
	talking = false
	talk_latched = false
	remote_talking = false
	remote_level = 0.0
	_player.stop()
	_output = null
	_playback = null
	_sync_mic()

## The settings screen opens the microphone so the meter moves, without sending anything.
func monitor(on: bool) -> void:
	var active := on and available
	if monitoring == active:
		return
	monitoring = active
	talking = false
	_hang = 0.0
	_release = 0.0
	_history.clear()
	_sync_mic()

func set_mic_muted(on: bool) -> void:
	mic_muted = on
	_sync_mic()

func mode() -> int:
	return int(settings.voice_mode) if available else Mode.OFF

## Applies the saved preferences: mode, speakers or headphones, the coworker's volume.
func apply_settings() -> void:
	if not available:
		return
	_player.volume_db = linear_to_db(maxf(float(settings.voice_volume), 0.0001))
	var device: String = settings.input_device if settings.input_device in AudioServer.get_input_device_list() else "Default"
	if AudioServer.input_device != device:
		# A new microphone may run at another rate: close it and build the conditioner afresh.
		if _mic_open:
			AudioServer.set_input_device_active(false)
			_mic_open = false
			level = 0.0
		AudioServer.input_device = device
		_conditioner = null
		_encoder = null
	if _conditioner != null:
		_configure_conditioner()
	_sync_mic()

func threshold() -> float:
	if settings.voice_auto:
		return clampf(noise_floor * 4.0, 0.02, 0.3)
	return float(settings.voice_threshold)

func _sync_mic() -> void:
	var want := available and (monitoring or (joined and mode() != Mode.OFF and not mic_muted))
	if want == _mic_open:
		return
	_mic_open = want
	talking = false
	if want:
		AudioServer.set_input_device_active(true)
		if _conditioner == null:
			_conditioner = ClassDB.instantiate("TwoVoipWebRTCConditioner")
			_conditioner.initialize(CHUNK_MS, AudioServer.get_input_mix_rate(), RATE, 1)
			_conditioner.set_agc_enabled(true)
			_encoder = ClassDB.instantiate("TwoVoipOpusEncoder")
			_encoder.initialize(RATE, 1, CHUNK)
			_encoder.set_bitrate(BITRATE)
			_encoder.set_complexity(5)
			_encoder.set_signal_type(_encoder.SIGNAL_VOICE)
			_encoder.set_inband_perc(10)
		_configure_conditioner()
		_history.clear()
	else:
		AudioServer.set_input_device_active(false)
		level = 0.0

func _configure_conditioner() -> void:
	_conditioner.set_denoising_level(_conditioner.DENOISING_MODERATE)
	# Speakers let the coworker's voice back into the microphone; headphones do not.
	var cancel_echo: bool = not settings.voice_headphones
	_conditioner.set_echo_cancel_enabled(cancel_echo)
	_conditioner.set_stream_delay_ms(int(AudioServer.get_output_latency() * 1000.0) + 10)
	if cancel_echo and _capture == null:
		# What the speakers play is the echo reference: the whole master bus.
		_capture = AudioEffectCapture.new()
		_capture.buffer_length = 0.5
		AudioServer.add_bus_effect(0, _capture)
	if _capture != null:
		_capture.clear_buffer()

func _process(delta: float) -> void:
	if _mic_open:
		_capture_microphone(delta)
	if joined and _playback != null:
		_update_playback()
		_feed_output(delta)

func _capture_microphone(delta: float) -> void:
	var input_chunk: int = _conditioner.get_input_chunk_size()
	var cancel_echo: bool = _capture != null and not settings.voice_headphones
	while AudioServer.get_input_frames_available() >= input_chunk:
		var microphone := AudioServer.get_input_frames(input_chunk)
		var reference := PackedVector2Array()
		if cancel_echo:
			# Always a full chunk, padded with silence, so the reference stays aligned with the mic.
			reference = _capture.get_buffer(mini(_capture.get_frames_available(), input_chunk))
			if reference.size() < input_chunk:
				var pad := PackedVector2Array()
				pad.resize(input_chunk - reference.size())
				reference.append_array(pad)
		var clean: PackedVector2Array = _conditioner.condition(microphone, reference)
		if clean.size() != CHUNK:
			continue
		var peak: float = _conditioner.get_peak()
		level = maxf(peak, level * 0.9)
		# The noise floor falls quickly and rises slowly, so speech does not drag it up.
		noise_floor = lerpf(noise_floor, peak, 0.2 if peak < noise_floor else 0.002)
		_history.append(clean)
		if _history.size() > LEAD_CHUNKS + 1:
			_history.pop_front()
		if monitoring or not joined or mic_muted:
			continue
		var wants := false
		match mode():
			Mode.PUSH:
				var held: bool = Input.is_action_pressed("talk") if settings.hold_talk else talk_latched
				if held:
					_release = RELEASE_SECONDS
				else:
					_release -= CHUNK_MS / 1000.0
				wants = _release > 0.0
			Mode.AUTO:
				if peak >= threshold():
					_hang = HANG_SECONDS
				else:
					_hang -= CHUNK_MS / 1000.0
				wants = _hang > 0.0
		if wants and not talking:
			talking = true
			_encoder.reset()
			# The gate opens after speech has started, so it sends the lead-in; a key press needs none.
			for chunk in (_history if mode() == Mode.AUTO else [clean]):
				_send(chunk)
		elif wants:
			_send(clean)
		else:
			talking = false
	if cancel_echo and _capture.get_frames_available() > input_chunk * 8:
		# The reference fell behind (a stall): drop the backlog rather than cancel the wrong audio.
		_capture.clear_buffer()

func _send(chunk: PackedVector2Array) -> void:
	var prefix := PackedByteArray([0, 0])
	prefix.encode_u16(0, _sequence)
	_sequence = (_sequence + 1) & 0xFFFF
	var packet: PackedByteArray = _encoder.encode_chunk(chunk, prefix)
	if packet.size() > SEQUENCE_BYTES and packet.size() <= MAX_PACKET and send.is_valid():
		send.call(packet)

## A packet from the coworker, as relayed by the server.
func receive(packet: PackedByteArray) -> void:
	if not joined or packet.size() <= SEQUENCE_BYTES or packet.size() > MAX_PACKET:
		return
	var now := Time.get_ticks_usec()
	var sequence := packet.decode_u16(0)
	var fresh := _last_received < 0 or now - _received_usec > SPURT_GAP_USEC
	var step := 1 if fresh else (sequence - _last_received) & 0xFFFF
	if step == 0 or step >= 0x8000:
		return  # a duplicate or a packet that arrived after a later one
	if fresh:
		_spurt_index = 0
		_base_transit = -1.0
	else:
		_spurt_index += step
	_last_received = sequence
	_received_usec = now
	heard.emit(sequence)
	remote_talking = true
	if coworker_muted:
		return
	if step == 2:
		# Exactly one packet went missing: this one carries a rough copy of it.
		_playback.push_opus_packet(packet, SEQUENCE_BYTES, 1)
	_playback.push_opus_packet(packet, SEQUENCE_BYTES, 0)
	_track_jitter(now - _spurt_index * CHUNK_MS * 1000.0)

func _track_jitter(transit_usec: float) -> void:
	# The earliest packet of the spurt sets the baseline; how much later the others arrive is
	# jitter. Both forget slowly, so the buffer shrinks again when the network calms down.
	_base_transit = transit_usec if _base_transit < 0.0 else minf(_base_transit + 50.0, transit_usec)
	_jitter_peak = maxf(_jitter_peak * 0.995, transit_usec - _base_transit)
	_retarget()

func _retarget() -> void:
	var target := clampi(int(((_jitter_peak + _starve_pad) / 1000.0 + JITTER_MIN_MS) * RATE / 1000.0),
			JITTER_MIN_MS * RATE / 1000, JITTER_MAX_MS * RATE / 1000)
	if _playback != null and absi(target - _jitter_target) > RATE / 200:
		_jitter_target = target
		_playback.configure_playout_recovery(_jitter_target, 1.1)

func _update_playback() -> void:
	var now := Time.get_ticks_usec()
	if remote_talking and now - _received_usec > 150000:
		remote_talking = false
	var underflow: int = _playback.get_underflow_frames()
	var gap := underflow - _last_underflow
	_last_underflow = underflow
	if gap > 0 and remote_talking and now - _received_usec < 60000:
		# Ran dry in the middle of speech: arrivals are burstier than measured, so hold a bit more.
		_starve_pad = minf(_starve_pad + 5000.0, JITTER_MAX_MS * 1000.0)
		_retarget()
	_starve_pad = maxf(0.0, _starve_pad - 16.0)
	# Whatever is queued beyond the target is only delay: play it back slightly faster.
	var excess: int = _playback.queue_length_frames() - _jitter_target
	if excess > CHUNK / 2 and _playback.get_playout_recovery_remaining_frames() == 0:
		_playback.request_playout_recovery(excess)

## Decodes just enough to keep the mixer from running dry until the next frame.
func _feed_output(delta: float) -> void:
	var ready := _output_capacity - _output.get_frames_available()
	var want := int(clampf(delta * 1500.0, OUTPUT_MIN_MS, OUTPUT_MAX_MS) * RATE / 1000.0)
	remote_level = maxf(remote_level - delta * 2.5, 0.0)
	if ready < want:
		var audio: PackedVector2Array = _playback.mix_audio(1.0, want - ready)
		_output.push_buffer(audio)
		var peak := 0.0
		for i in range(0, audio.size(), 8):
			peak = maxf(peak, absf(audio[i].x))
		remote_level = maxf(remote_level, minf(peak * 2.5, 1.0))

## Where the coworker's voice comes from: their worker during a run, otherwise right at the camera.
func place(at: Vector3) -> void:
	if _player != null:
		_player.global_position = at

func _unhandled_input(event: InputEvent) -> void:
	if joined and event.is_action_pressed("talk") and not event.is_echo() and not settings.hold_talk and mode() == Mode.PUSH:
		talk_latched = not talk_latched
	elif joined and event.is_action_pressed("mute_mic"):
		set_mic_muted(not mic_muted)
	elif joined and event.is_action_pressed("mute_mate"):
		coworker_muted = not coworker_muted
