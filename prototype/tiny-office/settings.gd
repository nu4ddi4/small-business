extends RefCounted

## Player preferences kept on this computer only. The server never reads them.

const PATH := "user://settings.cfg"
## Every rebindable action: name, caption on the controls page, default key (physical position).
const ACTIONS := [
	[&"forward", "앞으로", KEY_W], [&"back", "뒤로", KEY_S], [&"left", "왼쪽", KEY_A], [&"right", "오른쪽", KEY_D],
	[&"jump", "점프", KEY_SPACE], [&"interact", "조작", KEY_E], [&"camera", "시점 바꾸기", KEY_V],
	[&"talk", "누르고 말하기", KEY_T], [&"mute_mic", "마이크 끄기", KEY_M], [&"mute_mate", "동료 음소거", KEY_N],
	[&"ping", "핑 찍기", -MOUSE_BUTTON_MIDDLE], [&"gesture", "손짓 고르기", KEY_R], [&"callout", "빠른 신호", KEY_Q],
]
## Keys offered to a new action whose default the player already uses for something else.
const SPARE_KEYS := [KEY_G, KEY_F, KEY_C, KEY_X, KEY_Z, KEY_B, KEY_H, KEY_J, KEY_K, KEY_L]
## Keys that stay fixed: Esc opens the menu, Tab shows the key strip, F12 saves a screenshot.
const RESERVED_KEYS := [KEY_ESCAPE, KEY_TAB, KEY_F12]
## A binding below zero is a mouse button. Left and right stay with the camera and menus.
const MOUSE_BUTTONS := {MOUSE_BUTTON_MIDDLE: "휠 클릭", MOUSE_BUTTON_XBUTTON1: "마우스 4", MOUSE_BUTTON_XBUTTON2: "마우스 5"}

var sensitivity := 1.0
var invert_y := false
var fov := 74.0
var volume := 0.8
## Game sounds (pings, falls, the chase) and the paper-and-stamp menu sounds, each 0..1 under `volume`.
var effects_volume := 1.0
var interface_volume := 1.0
## Camera shake, 0 (none) .. 1 (full), and whether the screen flashes and pulses red.
var shake := 1.0
var calm_flash := false
var fullscreen := false
## Screen brightness, 0.7..1.4, and the share of the window's pixels the 3D view draws, 0.5..1.
var brightness := 1.0
var render_scale := 1.0
## Hold the talk key to speak, or press it once to start and again to stop. The same for the
## gesture and callout wheels: hold and let go, or press to open and press again to send.
var hold_talk := true
var hold_wheels := true
## Graphics quality: 0 low, 1 medium, 2 high. Until the player picks one, it follows the GPU.
var quality := default_quality()
var best_seconds := 0
var best_by_size := [0, 0, 0]
var detailed_hints := false
var completed: Array[String] = []
const GOALS := ["무사고 탐험", "조용한 퇴근", "아슬아슬한 탈출", "환상의 호흡", "기록 단축"]
## Voice chat: 0 off, 1 push-to-talk (T), 2 automatic voice detection.
var voice_mode := 0
## Headphones need no echo cancellation; with speakers the coworker's voice is removed from the mic.
var voice_headphones := false
## Voice detection follows the room's noise when automatic, otherwise this microphone level.
var voice_auto := true
var voice_threshold := 0.05
## The coworker's voice volume, 0..2.
var voice_volume := 1.0
## Whether the first-time voice question has been answered.
var voice_asked := false
## Audio devices by name; "Default" follows the system's choice.
var input_device := "Default"
var output_device := "Default"
## Frame rate cap (0 = none) and vertical sync, which also holds frames to the monitor's rate.
const FPS_CAPS := [30, 60, 120, 144, 0]
var max_fps := 0
var vsync := true
## How big the in-run HUD is drawn, 0.6..1.4 of the standard size.
var ui_scale := 1.0
## Crosshair: 0 off, 1 dot, 2 cross, 3 ring; its size 0.5..2 and one of CROSSHAIR_COLORS.
var crosshair := 1
var crosshair_size := 1.0
var crosshair_color := 0
const CROSSHAIR_COLORS := [["흰색", Color("#ffffff")], ["노랑", Color("#ffd84a")], ["초록", Color("#6cf05a")], ["분홍", Color("#ff6fb5")]]
## Action -> physical keycode.
var keys := default_keys()

static func default_keys() -> Dictionary:
	var result := {}
	for action in ACTIONS:
		result[action[0]] = action[2]
	return result

## How a physical key is labelled on this keyboard layout, short enough for a keycap.
static func key_label(physical: int) -> String:
	if physical < 0:
		return MOUSE_BUTTONS.get(-physical, "?")
	var keycode := DisplayServer.keyboard_get_keycode_from_physical(physical) if DisplayServer.get_name() != "headless" else physical
	if keycode == KEY_NONE:
		keycode = physical
	var label := OS.get_keycode_string(keycode)
	return label if not label.is_empty() else "?"

func key_name(action: StringName) -> String:
	return key_label(int(keys.get(action, KEY_NONE)))

## Binds a key to an action. A key already used elsewhere moves over: the two actions swap.
func bind_key(action: StringName, physical: int) -> void:
	for other in keys:
		if other != action and keys[other] == physical:
			keys[other] = keys[action]
	keys[action] = physical
	apply_keys()

## Puts the bindings into the input map, replacing whatever was there.
func apply_keys() -> void:
	for action in ACTIONS:
		var name: StringName = action[0]
		if not InputMap.has_action(name):
			InputMap.add_action(name)
		InputMap.action_erase_events(name)
		var binding := int(keys.get(name, action[2]))
		if binding < 0:
			var click := InputEventMouseButton.new()
			click.button_index = -binding as MouseButton
			InputMap.action_add_event(name, click)
		else:
			var event := InputEventKey.new()
			event.physical_keycode = binding as Key
			InputMap.action_add_event(name, event)

static func bindable(binding: int) -> bool:
	return (binding > 0 and not binding in RESERVED_KEYS) or (binding < 0 and MOUSE_BUTTONS.has(-binding))

static func default_quality() -> int:
	match RenderingServer.get_video_adapter_type():
		RenderingDevice.DEVICE_TYPE_DISCRETE_GPU:
			return 2
		RenderingDevice.DEVICE_TYPE_INTEGRATED_GPU:
			return 1
	return 0

func load_saved() -> void:
	var file := ConfigFile.new()
	if file.load(PATH) != OK:
		return
	sensitivity = clampf(float(file.get_value("controls", "sensitivity", sensitivity)), 0.3, 2.5)
	invert_y = bool(file.get_value("controls", "invert_y", invert_y))
	fov = clampf(float(file.get_value("video", "fov", fov)), 60.0, 95.0)
	fullscreen = bool(file.get_value("video", "fullscreen", fullscreen))
	quality = clampi(int(file.get_value("video", "quality", quality)), 0, 2)
	volume = clampf(float(file.get_value("audio", "volume", volume)), 0.0, 1.0)
	effects_volume = clampf(float(file.get_value("audio", "effects", effects_volume)), 0.0, 1.0)
	interface_volume = clampf(float(file.get_value("audio", "interface", interface_volume)), 0.0, 1.0)
	shake = clampf(float(file.get_value("video", "shake", shake)), 0.0, 1.0)
	calm_flash = bool(file.get_value("video", "calm_flash", calm_flash))
	brightness = clampf(float(file.get_value("video", "brightness", brightness)), 0.7, 1.4)
	render_scale = clampf(float(file.get_value("video", "render_scale", render_scale)), 0.5, 1.0)
	hold_talk = bool(file.get_value("controls", "hold_talk", hold_talk))
	hold_wheels = bool(file.get_value("controls", "hold_wheels", hold_wheels))
	detailed_hints = bool(file.get_value("controls", "detailed_hints", false))
	for size in [1, 2]:
		best_by_size[size] = maxi(0, int(file.get_value("records", "best_%d" % size, 0)))
	completed.clear()
	for goal in GOALS:
		if file.get_value("goals", goal.replace(" ", "_"), false):
			completed.append(goal)
	best_seconds = maxi(0, int(file.get_value("records", "best_seconds", 0)))
	voice_mode = clampi(int(file.get_value("voice", "mode", voice_mode)), 0, 2)
	voice_headphones = bool(file.get_value("voice", "headphones", voice_headphones))
	voice_auto = bool(file.get_value("voice", "auto_sensitivity", voice_auto))
	voice_threshold = clampf(float(file.get_value("voice", "threshold", voice_threshold)), 0.005, 0.3)
	voice_volume = clampf(float(file.get_value("voice", "volume", voice_volume)), 0.0, 2.0)
	voice_asked = bool(file.get_value("voice", "asked", voice_asked))
	input_device = str(file.get_value("audio", "input_device", input_device))
	max_fps = int(file.get_value("video", "max_fps", max_fps))
	if not max_fps in FPS_CAPS:
		max_fps = 0
	vsync = bool(file.get_value("video", "vsync", vsync))
	ui_scale = clampf(float(file.get_value("hud", "scale", ui_scale)), 0.6, 1.4)
	crosshair = clampi(int(file.get_value("hud", "crosshair", crosshair)), 0, 3)
	crosshair_size = clampf(float(file.get_value("hud", "crosshair_size", crosshair_size)), 0.5, 2.0)
	crosshair_color = clampi(int(file.get_value("hud", "crosshair_color", crosshair_color)), 0, CROSSHAIR_COLORS.size() - 1)
	output_device = str(file.get_value("audio", "output_device", output_device))
	var used := {}
	for action in ACTIONS:
		var physical := int(file.get_value("keys", String(action[0]), action[2]))
		# A broken or doubled entry falls back to the default rather than leaving an action unreachable.
		if not bindable(physical) or used.has(physical):
			physical = action[2]
		# An action added since the file was saved may find its default taken: use a free key.
		if used.has(physical):
			var saved := []
			for name in file.get_section_keys("keys"):
				saved.append(int(file.get_value("keys", name)))
			for spare in SPARE_KEYS:
				if not used.has(spare) and not spare in saved:
					physical = spare
					break
		keys[action[0]] = physical
		used[physical] = true
	if used.size() != ACTIONS.size():
		keys = default_keys()

func save() -> void:
	var file := ConfigFile.new()
	file.set_value("controls", "sensitivity", sensitivity)
	file.set_value("controls", "invert_y", invert_y)
	file.set_value("video", "fov", fov)
	file.set_value("video", "fullscreen", fullscreen)
	file.set_value("video", "quality", quality)
	file.set_value("audio", "volume", volume)
	file.set_value("audio", "effects", effects_volume)
	file.set_value("audio", "interface", interface_volume)
	file.set_value("video", "shake", shake)
	file.set_value("video", "calm_flash", calm_flash)
	file.set_value("video", "brightness", brightness)
	file.set_value("video", "render_scale", render_scale)
	file.set_value("controls", "hold_talk", hold_talk)
	file.set_value("controls", "hold_wheels", hold_wheels)
	file.set_value("records", "best_seconds", best_seconds)
	file.set_value("controls", "detailed_hints", detailed_hints)
	for size in [1, 2]:
		file.set_value("records", "best_%d" % size, best_by_size[size])
	for goal in completed:
		file.set_value("goals", goal.replace(" ", "_"), true)
	file.set_value("voice", "mode", voice_mode)
	file.set_value("voice", "headphones", voice_headphones)
	file.set_value("voice", "auto_sensitivity", voice_auto)
	file.set_value("voice", "threshold", voice_threshold)
	file.set_value("voice", "volume", voice_volume)
	file.set_value("voice", "asked", voice_asked)
	file.set_value("audio", "input_device", input_device)
	file.set_value("audio", "output_device", output_device)
	file.set_value("video", "max_fps", max_fps)
	file.set_value("video", "vsync", vsync)
	file.set_value("hud", "scale", ui_scale)
	file.set_value("hud", "crosshair", crosshair)
	file.set_value("hud", "crosshair_size", crosshair_size)
	file.set_value("hud", "crosshair_color", crosshair_color)
	for action in ACTIONS:
		file.set_value("keys", String(action[0]), int(keys[action[0]]))
	file.save(PATH)

## The sound channels under Master. Game cues and menu sounds each get their own bus.
const BUSES := [&"Effects", &"Interface"]

static func ensure_buses() -> void:
	for bus in BUSES:
		if AudioServer.get_bus_index(bus) < 0:
			AudioServer.add_bus()
			var index := AudioServer.bus_count - 1
			AudioServer.set_bus_name(index, bus)
			AudioServer.set_bus_send(index, &"Master")

static func _set_bus(index: int, level: float) -> void:
	AudioServer.set_bus_volume_db(index, linear_to_db(maxf(level, 0.0001)))
	AudioServer.set_bus_mute(index, level <= 0.001)

## Applies everything that does not need a camera: volume, speakers and window mode.
func apply_system() -> void:
	ensure_buses()
	_set_bus(0, volume)
	_set_bus(AudioServer.get_bus_index(&"Effects"), effects_volume)
	_set_bus(AudioServer.get_bus_index(&"Interface"), interface_volume)
	# A device that is unplugged right now plays through the default; the choice is kept for later.
	var output := output_device if output_device in AudioServer.get_output_device_list() else "Default"
	if AudioServer.output_device != output:
		AudioServer.output_device = output
	if DisplayServer.get_name() == "headless":
		return
	Engine.max_fps = max_fps
	var sync := DisplayServer.VSYNC_ENABLED if vsync else DisplayServer.VSYNC_DISABLED
	if DisplayServer.window_get_vsync_mode() != sync:
		DisplayServer.window_set_vsync_mode(sync)
	var mode := DisplayServer.window_get_mode()
	var wanted := DisplayServer.WINDOW_MODE_FULLSCREEN if fullscreen else DisplayServer.WINDOW_MODE_WINDOWED
	if (mode == DisplayServer.WINDOW_MODE_FULLSCREEN or mode == DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN) != fullscreen:
		DisplayServer.window_set_mode(wanted)

func record(seconds: int, retries: int, report: Dictionary) -> Array[String]:
	var earned: Array[String] = []
	if not report.participated:
		return earned
	if retries == 0 and report.falls == [0, 0]:
		earned.append(GOALS[0])
	if not report.chase:
		earned.append(GOALS[1])
	if "금속" in report.routes and retries == 0:
		earned.append(GOALS[2])
	if report.cooperation.size() >= 2:
		earned.append(GOALS[3])
	var size: int = report.players
	var previous: int = best_by_size[size]
	if report.eligible and seconds > 0 and (previous == 0 or seconds < previous):
		best_by_size[size] = seconds
		if previous > 0:
			earned.append(GOALS[4])
	for goal in earned:
		if goal not in completed:
			completed.append(goal)
	save()
	return earned
