extends CanvasLayer

## Everything the player sees and touches on the client: menus on a clipboard, the HUD as a
## sticky note and tape, in-world markers, and the cameras. None of it runs on the server.

const ConnectHistory = preload("res://connect_history.gd")
const UiKit = preload("res://ui_kit.gd")
const Settings = preload("res://settings.gd")
const Audio = preload("res://audio.gd")
const Run = preload("res://run.gd")
const Runner = preload("res://runner.gd")
const INK = UiKit.INK
const PAPER = UiKit.PAPER
const ACCENT = UiKit.GREEN_INK
const MUTED = Color("#5d6670")
const LIGHT_TEXT = Color("#fff8e6")
const VIGNETTE_SHADER := """
shader_type canvas_item;
uniform float intensity = 0.0;
uniform vec4 tint : source_color = vec4(0.85, 0.08, 0.05, 1.0);
void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float edge = smoothstep(0.45, 1.25, length(p * vec2(0.9, 1.1)));
	COLOR = vec4(tint.rgb, edge * intensity);
}
"""

var session: Node3D
var camera: Camera3D
var camera_anchor = Vector3.ZERO
var settings
var root: Control
var overlay: Control
var logo: Control
var sheet: PanelContainer
var form: VBoxContainer
var stamp_mark
var hud: Control
var stage_label: Label
var objective: Label
var coworker_label: Label
var current_help: Label
var checklist
var punch_clock
var hazard
var vignette: ColorRect
var slip
var key_prompt
var key_strip
var pointer
var guidance: PanelContainer
var replay_status: Label
var replay_button: Button
var paste_hint: Label
var release_button: Button
var audio
var address = "127.0.0.1"
var port = "30820"
var room = ""
## The last room code typed on the connect form.
var room_code_text = ""
## The lobby as last shown, so a ready press updates it in place.
var _lobby_seats: Array = []
var _lobby_button
var _lobby_hint: Label
var _lobby_state := [0, [], -1]
var screen = ""
var history

var _sheet_slide := 1.0
var _menu_time := 0.0
var _shake := 0.0
var _keys_left := 0.0
var _vignette_target := 0.0
var _last_chase := -1
var _settings_back := ""
var _wait_dots: Label
var _previews: Array = []
var _preview_mode := ""
var _preview_jump := 0.0
var _nametag: Label3D
var _marker: Node3D
var _goal: Node3D
var _marker_time := 0.0
var _blend_from := Transform3D()
var _blend_t := 1.0
var _blend_len := 1.0
var _pop_word: Label
var _wipe: ColorRect
var intercom
var _voice_waves: Label3D
var _live_meter
## The action waiting for a key on the controls page, and its keycap.
var _rebinding := &""
var _rebind_button
var gesture_wheel
var callout_wheel
var ping_pointer
## The server's notice, taped to the wall beside the lobby sheet.
var notice_note
var _notice_text: Label
## "Saved" slip for screenshots; it sits over the menus as well as the run.
var photo_slip
## The countdown to the server's maintenance stop, and the note offering the seat a crashed or
## closed game left behind.
var maintenance_note
var _maintenance_text: Label
var rejoin_note
var _pause_note: Label
var _first_person := true
var _help_text := ""
var _help_age := 0.0
## First-person arms for your own gestures: the rig on the camera and the gesture playing.
var _hands: Node3D
var link_bars
var crosshair
var _link_check := 0.0
var _hand_kind := -1
var _hand_t := 0.0
## Per seat: the thumbtack each player last pinged, and the bubble over their head.
var _pings: Array = [null, null]
var _ping_left := [0.0, 0.0]
var _bubbles: Array = [null, null]
var _bubble_left := [0.0, 0.0]

func configure(owner_node: Node3D) -> void:
	session = owner_node
	settings = Settings.new()
	settings.load_saved()
	settings.apply_keys()
	settings.apply_system()
	camera = Camera3D.new()
	camera.near = 0.012
	camera.far = 30
	camera.fov = settings.fov
	session.add_child(camera)
	camera.position = Vector3(-1.25, 1.72, 1.65)
	camera.look_at(Vector3(0, 0.80, 0))
	root = Control.new()
	add_child(root)
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.theme = _theme()
	_build_hud()
	_build_world_markers()
	audio = Audio.new()
	session.add_child(audio)
	overlay = Control.new()
	root.add_child(overlay)
	overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var backdrop = ColorRect.new()
	backdrop.color = Color(0.05, 0.06, 0.07, 0.22)
	backdrop.mouse_filter = Control.MOUSE_FILTER_IGNORE
	overlay.add_child(backdrop)
	backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	logo = UiKit.LogoTape.new()
	overlay.add_child(logo)
	logo.position = Vector2(46, 40)
	logo.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var byline := _label(logo, "책상에서 선반까지, 동료와 함께하는 작은 탐험", 26, LIGHT_TEXT)
	byline.position = Vector2(40, 206)
	byline.add_theme_constant_override("outline_size", 8)
	byline.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.55))
	byline.rotation = -0.02
	sheet = UiKit.Clipboard.new()
	overlay.add_child(sheet)
	sheet.anchor_left = 1.0
	sheet.anchor_right = 1.0
	sheet.custom_minimum_size.x = 500
	sheet.offset_top = 36
	form = VBoxContainer.new()
	sheet.add_child(form)
	stamp_mark = UiKit.StampMark.new()
	stamp_mark.mouse_filter = Control.MOUSE_FILTER_IGNORE
	stamp_mark.size = Vector2(200, 200)
	stamp_mark.scale = Vector2(0.8, 0.8)
	stamp_mark.visible = false
	stamp_mark.on_land = func() -> void:
		play_sound("stamp")
		_shake = maxf(_shake, 0.35)
	overlay.add_child(stamp_mark)
	# The voice intercom sits above the menus so it also shows in the lobby.
	intercom = UiKit.Intercom.new()
	intercom.name = "Intercom"
	intercom.mouse_filter = Control.MOUSE_FILTER_IGNORE
	intercom.visible = false
	root.add_child(intercom)
	intercom.anchor_left = 1.0
	intercom.anchor_right = 1.0
	intercom.anchor_top = 1.0
	intercom.anchor_bottom = 1.0
	intercom.offset_left = -296
	intercom.offset_right = -34
	intercom.offset_top = -122
	intercom.offset_bottom = -30
	intercom.rotation = -0.015
	notice_note = UiKit.StickyNote.new()
	notice_note.name = "ServerNotice"
	notice_note.color = Color("#c9e8ff")
	notice_note.mouse_filter = Control.MOUSE_FILTER_IGNORE
	notice_note.visible = false
	notice_note.position = Vector2(46, 40)
	notice_note.rotation = -0.025
	notice_note.custom_minimum_size.x = 380
	overlay.add_child(notice_note)
	var notice_box = VBoxContainer.new()
	notice_box.add_theme_constant_override("separation", 2)
	notice_note.add_child(notice_box)
	_label(notice_box, "서버 공지", 22, Color(INK, 0.6))
	_notice_text = _label(notice_box, "", 26, INK)
	_notice_text.custom_minimum_size.x = 336
	# Korean wraps between words here, not in the middle of one.
	_notice_text.autowrap_mode = TextServer.AUTOWRAP_WORD
	maintenance_note = UiKit.StickyNote.new()
	maintenance_note.name = "Maintenance"
	maintenance_note.color = Color("#ffc59a")
	maintenance_note.mouse_filter = Control.MOUSE_FILTER_IGNORE
	maintenance_note.visible = false
	maintenance_note.rotation = 0.02
	root.add_child(maintenance_note)
	maintenance_note.anchor_left = 0.5
	maintenance_note.anchor_right = 0.5
	# Left of centre, clear of the clipboard on the right.
	maintenance_note.offset_left = -420
	maintenance_note.offset_right = -80
	maintenance_note.offset_top = 8
	_maintenance_text = _label(maintenance_note, "", 26, UiKit.RED_INK, "Display")
	_maintenance_text.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	photo_slip = UiKit.Slip.new()
	photo_slip.name = "PhotoSlip"
	photo_slip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	photo_slip.visible = false
	root.add_child(photo_slip)
	photo_slip.anchor_right = 1.0
	photo_slip.offset_top = 70
	photo_slip.offset_bottom = 230
	_refresh_keys()
	history = session.get("client_history")
	var last: Dictionary = history.latest() if history != null else {}
	if session.uses_public_server():
		address = session.PUBLIC_SERVER
		port = "443"
		if last.get("address") != address:
			last.clear()
	if not last.is_empty():
		address = str(last["address"])
		port = str(int(last["port"]))
		room = str(last["key"])
	show_connect("")

func _font(names: Array) -> Font:
	for path in names:
		if ResourceLoader.exists(path):
			return load(path)
	var fallback = SystemFont.new()
	fallback.font_names = PackedStringArray(["Noto Sans CJK KR", "Malgun Gothic", "Noto Sans KR", "sans-serif"])
	return fallback

func _theme() -> Theme:
	var result = Theme.new()
	result.default_font_size = 18
	result.default_font = _font(["res://assets/fonts/NotoSansKR.ttf", "res://generated/NotoSansKR.ttf"])
	var display := _font(["res://assets/fonts/BlackHanSans-Regular.ttf"])
	var hand := _font(["res://assets/fonts/Gaegu-Bold.ttf"])
	result.set_font("font", "Display", display)
	result.set_font("font", "Hand", hand)
	result.set_color("font_color", "Label", INK)
	result.set_font("font", "LineEdit", hand)
	result.set_font_size("font_size", "LineEdit", 28)
	result.set_color("font_color", "LineEdit", UiKit.PEN)
	result.set_color("caret_color", "LineEdit", UiKit.RED_INK)
	result.set_color("font_placeholder_color", "LineEdit", Color(UiKit.PEN, 0.4))
	result.set_color("selection_color", "LineEdit", Color(UiKit.NOTE, 0.8))
	result.set_stylebox("normal", "LineEdit", _blank_line(Color(INK, 0.55), 2))
	result.set_stylebox("focus", "LineEdit", _blank_line(UiKit.PEN, 3))
	result.set_stylebox("read_only", "LineEdit", _blank_line(Color(INK, 0.3), 2))
	return result

## A form blank: nothing but the line you write on.
func _blank_line(color: Color, width: int) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = Color(1, 1, 1, 0.0)
	style.border_width_bottom = width
	style.border_color = color
	style.content_margin_left = 6
	style.content_margin_right = 6
	style.content_margin_top = 2
	style.content_margin_bottom = 4
	return style

func _label(parent: Control, value: String, size: int, color: Color = INK, kind := "Hand") -> Label:
	var label = Label.new()
	label.text = value
	label.add_theme_font_override("font", root.theme.get_font("font", kind))
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", color)
	if parent is VBoxContainer:
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	parent.add_child(label)
	return label

func _title(parent: Control, value: String) -> Label:
	return _label(parent, value, 44, INK, "Display")

func _wire_sounds(button: BaseButton) -> void:
	button.mouse_entered.connect(func() -> void:
		if not button.disabled:
			play_sound("hover")
	)
	button.pressed.connect(func() -> void: play_sound("click"))

func _button(parent: Control, text: String, action: Callable, solid := true, ink := UiKit.GREEN_INK) -> Button:
	var button = UiKit.Stamp.new()
	button.text = text
	button.solid = solid
	button.ink = ink
	parent.add_child(button)
	button.pressed.connect(action)
	_wire_sounds(button)
	return button

func _link(parent: Control, text: String, action: Callable, ink := UiKit.PEN) -> Button:
	var link = UiKit.PenLink.new()
	link.text = text
	link.ink = ink
	parent.add_child(link)
	link.pressed.connect(action)
	_wire_sounds(link)
	return link

func _field(parent: Control, caption: String, value: String, limit: int) -> LineEdit:
	var stack = VBoxContainer.new()
	stack.add_theme_constant_override("separation", 0)
	parent.add_child(stack)
	_label(stack, caption, 20, MUTED)
	var edit = LineEdit.new()
	edit.text = value
	edit.max_length = limit
	edit.custom_minimum_size.y = 42
	stack.add_child(edit)
	return edit

func _clear_form() -> void:
	_live_meter = null
	_rebinding = &""
	_rebind_button = null
	form.add_theme_constant_override("separation", 10)
	if _voice() != null:
		_voice().monitor(false)
	for child in form.get_children():
		form.remove_child(child)
		child.queue_free()
	overlay.show()
	stamp_mark.visible = false
	logo.visible = screen in ["connect", "wait", "update", "settings"] and _preview_mode == ""
	notice_note.visible = screen in ["lobby", "result"] and not _notice_text.text.is_empty()
	_wait_dots = null
	_pause_note = null
	if rejoin_note != null and is_instance_valid(rejoin_note):
		rejoin_note.queue_free()
	rejoin_note = null
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	# The clipboard slides in from the right with a little swing.
	_sheet_slide = 1.0
	var tween := create_tween()
	tween.tween_property(self, "_sheet_slide", 0.0, 0.42).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	play_sound("paper")

func show_connect(message: String) -> void:
	apply_quality()
	screen = "connect"
	_show_previews("")
	_clear_form()
	hud.hide()
	_title(form, "출입 신청서")
	var subtitle = _label(form, "새 방을 만들거나, 받은 방 코드로 들어갑니다.", 22, MUTED)
	var recent_box = VBoxContainer.new()
	recent_box.name = "RecentBox"
	recent_box.add_theme_constant_override("separation", 0)
	form.add_child(recent_box)
	var row = HBoxContainer.new()
	row.add_theme_constant_override("separation", 14)
	form.add_child(row)
	var host_input = _field(row, "서버 주소", address, 253)
	host_input.name = "AddressField"
	host_input.get_parent().size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var port_input = _field(row, "UDP 포트", port, 5)
	port_input.name = "PortField"
	port_input.custom_minimum_size.x = 96
	var fixed: bool = session.uses_public_server()
	row.visible = not fixed
	# The server fields need the room: on a private server the hint line goes.
	subtitle.visible = fixed
	var update_port = func(): port_input.get_parent().visible = not ConnectHistory.is_websocket(host_input.text.strip_edges())
	host_input.text_changed.connect(func(_value): update_port.call())
	var key_stack = VBoxContainer.new()
	key_stack.add_theme_constant_override("separation", 0)
	form.add_child(key_stack)
	var key_caption = HBoxContainer.new()
	key_stack.add_child(key_caption)
	_label(key_caption, "서버 키 · 공개 서버면 비워 두세요", 20, MUTED).size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var reveal = UiKit.PenCheck.new()
	reveal.name = "KeyReveal"
	reveal.text = "보기"
	reveal.focus_mode = Control.FOCUS_NONE
	key_caption.add_child(reveal)
	var key_input = LineEdit.new()
	key_input.name = "KeyField"
	key_input.text = room
	# A whole connection line is pasted here, so this field holds more than a 64-character key:
	# "tiny-office.example.com:30820 " plus a 36-character key is already 66 characters.
	key_input.max_length = 384
	key_input.secret = true
	key_input.secret_character = "*"
	key_input.custom_minimum_size.y = 42
	key_input.placeholder_text = "서버 키나 접속 줄을 붙여 넣으세요"
	key_stack.add_child(key_input)
	# The public server needs no key: only the room code matters there.
	key_stack.visible = not fixed
	# One line: make a new room, or type a code and join it.
	var code_row = HBoxContainer.new()
	code_row.add_theme_constant_override("separation", 12)
	form.add_child(code_row)
	var code_input = LineEdit.new()
	code_input.name = "CodeField"
	code_input.text = room_code_text
	code_input.max_length = 12
	code_input.placeholder_text = "방 코드"
	code_input.custom_minimum_size.x = 150
	code_input.custom_minimum_size.y = 46
	code_input.add_theme_font_size_override("font_size", 24)
	code_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	code_row.add_child(code_input)
	reveal.toggled.connect(func(pressed: bool) -> void:
		key_input.secret = not pressed
		play_sound("check")
	)
	paste_hint = _label(form, "", 22, ACCENT)
	# Only takes a line on the form when it has something to say, and never wraps.
	paste_hint.autowrap_mode = TextServer.AUTOWRAP_OFF
	paste_hint.visible = false
	if not message.is_empty():
		_label(form, message, 22, UiKit.RED_INK)
	# An empty code makes a new room; a code enters that room.
	var go = func(code: String) -> void:
		room_code_text = code
		if fixed:
			session.connect_room(address, 443, "", false, code)
			return
		var values := _connection_values(host_input.text, port_input.text, key_input.text)
		address = str(values["address"])
		port = str(values["port"])
		room = str(values["key"])
		session.connect_room(address, int(port) if port.is_valid_int() else 0, room, false, code)
	var join = func() -> void:
		var code: String = code_input.text.strip_edges()
		if code.is_empty():
			_hint("받은 방 코드를 적거나 새 방을 만드세요.")
			code_input.grab_focus()
			return
		go.call(code)
	var create = _button(code_row, "방 만들기", func() -> void: go.call(""))
	create.name = "CreateButton"
	create.font_size = 24
	create.custom_minimum_size = Vector2(150, 52)
	code_row.move_child(create, 0)
	var enter = _button(code_row, "참가", join, false, UiKit.PEN)
	enter.name = "JoinButton"
	enter.font_size = 22
	enter.custom_minimum_size = Vector2(88, 46)
	enter.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	# Or no code at all: a free seat in any public room, or a public room to wait in.
	var quick_row = HBoxContainer.new()
	quick_row.add_theme_constant_override("separation", 12)
	form.add_child(quick_row)
	var quick = _button(quick_row, "빠른 참가", func() -> void:
		room_code_text = code_input.text.strip_edges()
		if fixed:
			session.connect_room(address, 443, "", false, "", "", true)
			return
		var values := _connection_values(host_input.text, port_input.text, key_input.text)
		address = str(values["address"])
		port = str(values["port"])
		room = str(values["key"])
		session.connect_room(address, int(port) if port.is_valid_int() else 0, room, false, "", "", true)
	, false, UiKit.PEN)
	quick.name = "QuickJoin"
	quick.font_size = 20
	quick.custom_minimum_size = Vector2(150, 38)
	var quick_note = _label(quick_row, "공개 방의 빈자리로 바로 들어갑니다.", 20, MUTED)
	quick_note.size_flags_vertical = Control.SIZE_SHRINK_CENTER

	if not fixed:
		_render_recent(recent_box, host_input, port_input, key_input)
		update_port.call()
	_offer_saved_room()
	release_button = _button(form, "", session.show_release_update, false, UiKit.ORANGE.darkened(0.2))
	set_release_offer(str(session.release_offer.get("version", "")))
	var footer = HBoxContainer.new()
	form.add_child(footer)
	var settings_link = _link(footer, "설정", func(): show_settings("connect"))
	settings_link.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var paste = _link(footer, "서버 접속 줄 붙여넣기", func(): _use_pasted(DisplayServer.clipboard_get(), host_input, port_input, key_input))
	paste.name = "PasteButton"
	paste.visible = not fixed
	key_input.text_submitted.connect(func(_value): code_input.grab_focus())
	code_input.text_submitted.connect(func(_value): join.call())
	if fixed:
		code_input.grab_focus()
	else:
		host_input.grab_focus()

## A game that crashed or was closed in a room left its seat on disk: a note offers it back.
func _offer_saved_room() -> void:
	var saved: Dictionary = session.saved_rejoin()
	if saved.is_empty():
		return
	rejoin_note = UiKit.StickyNote.new()
	rejoin_note.name = "RejoinNote"
	rejoin_note.color = Color("#bfeab0")
	rejoin_note.rotation = -0.03
	rejoin_note.position = Vector2(70, 330)
	rejoin_note.custom_minimum_size.x = 330
	overlay.add_child(rejoin_note)
	var box = VBoxContainer.new()
	box.add_theme_constant_override("separation", 4)
	rejoin_note.add_child(box)
	_label(box, "방금 있던 방", 22, Color(INK, 0.6))
	_label(box, session.show_code(str(saved.code)), 34, INK, "Display")
	_label(box, "자리가 %d초 더 비워져 있습니다." % ceili(float(saved.left)), 20, MUTED)
	var row = HBoxContainer.new()
	row.add_theme_constant_override("separation", 14)
	box.add_child(row)
	var back = _button(row, "자리로 돌아가기", session.resume_saved_room)
	back.name = "ResumeRoom"
	back.font_size = 22
	back.custom_minimum_size = Vector2(170, 46)
	var drop = _link(row, "잊기", func() -> void:
		session._forget_rejoin()
		rejoin_note.queue_free()
		rejoin_note = null
	, UiKit.RED_INK)
	drop.name = "ForgetRoom"
	drop.size_flags_vertical = Control.SIZE_SHRINK_CENTER

func set_release_offer(version: String) -> void:
	if screen == "connect" and is_instance_valid(release_button):
		release_button.visible = not version.is_empty()
		release_button.text = "새 버전 %s 받기" % version

func _hint(text: String) -> void:
	paste_hint.text = text
	paste_hint.visible = not text.is_empty()

## The address, port and key the join button uses.
##
## A complete connection line pasted into the room key field wins over the two fields beside
## it: the README tells players to paste the whole line there, and the fields still hold the
## previous room, so their values must not override the pasted address and port.
func _connection_values(host_text: String, port_text: String, key_text: String) -> Dictionary:
	var pasted := ConnectHistory.parse(key_text)
	if ConnectHistory.is_complete(pasted):
		return {"address": str(pasted["address"]), "port": str(int(pasted.get("port", 443))), "key": str(pasted["key"])}
	var combined := ConnectHistory.parse("%s %s %s" % [host_text, port_text, key_text])
	if ConnectHistory.is_complete(combined):
		return {"address": str(combined["address"]), "port": str(int(combined.get("port", 443))), "key": str(combined["key"])}
	return {"address": host_text.strip_edges(), "port": port_text.strip_edges(), "key": key_text}

## Fills the connect fields from one pasted line such as "1.2.3.4:30820 room key".
func _use_pasted(text: String, host_input: LineEdit, port_input: LineEdit, key_input: LineEdit) -> bool:
	var parsed := ConnectHistory.parse(text)
	if parsed.is_empty():
		_hint("클립보드에 옮길 접속 정보가 없습니다.")
		return false
	if parsed.has("address"):
		host_input.text = str(parsed["address"])
		host_input.text_changed.emit(host_input.text)
	if parsed.has("port"):
		port_input.text = str(int(parsed["port"]))
	if parsed.has("key"):
		key_input.text = str(parsed["key"])
	if ConnectHistory.is_complete(parsed):
		_hint("붙여넣은 접속 정보로 채웠습니다.")
		return true
	_hint("주소·포트·방 키를 모두 넣어 주세요.")
	return false

func _render_recent(box: VBoxContainer, host_input: LineEdit, port_input: LineEdit, key_input: LineEdit) -> void:
	var saved: Array = history.entries() if history != null else []
	if saved.is_empty():
		return
	var head = HBoxContainer.new()
	box.add_child(head)
	_label(head, "최근 출입 기록", 20, MUTED).size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var forget = _link(head, "기록 지우기", func() -> void:
		if history != null:
			history.clear()
		show_connect("")
	, UiKit.RED_INK)
	forget.name = "ForgetHistory"
	forget.font_size = 20
	forget.focus_mode = Control.FOCUS_NONE
	var index := 0
	for entry in saved:
		var pick = _link(box, "→ " + _recent_text(entry), _use_entry.bind(entry, host_input, port_input, key_input))
		pick.name = "Recent%d" % index
		pick.focus_mode = Control.FOCUS_NONE
		index += 1

func _recent_text(entry: Dictionary) -> String:
	if ConnectHistory.is_websocket(str(entry["address"])):
		return str(entry["address"])
	if str(entry["key"]) == session.OPEN_KEY:
		return "%s:%d · 공개 서버" % [entry["address"], int(entry["port"])]
	return "%s:%d · 서버 키 %d자" % [entry["address"], int(entry["port"]), str(entry["key"]).length()]

func _use_entry(entry: Dictionary, host_input: LineEdit, port_input: LineEdit, key_input: LineEdit) -> void:
	address = str(entry["address"])
	port = str(int(entry["port"]))
	room = str(entry["key"])
	host_input.text = address
	host_input.text_changed.emit(host_input.text)
	port_input.text = port
	key_input.text = room
	_hint("최근 접속 정보로 채웠습니다.")

func show_wait(message: String, heading := "서버에 연결 중") -> void:
	screen = "wait"
	_show_previews("")
	_clear_form()
	hud.hide()
	_title(form, heading)
	_wait_dots = _label(form, "", 34, UiKit.RED_INK, "Display")
	_label(form, message, 24, MUTED)
	_button(form, "연결 취소", session.leave_room, false, UiKit.RED_INK)

## Shown while the client tries to get back into the room it dropped out of.
func show_rejoin() -> void:
	var tries: int = session.rejoin_tries
	var note := "연결이 끊겼습니다. 예약된 자리로 돌아가는 중입니다."
	if tries > 0:
		note += "\n%d번째 시도 · 최대 %d초 더 기다립니다." % [tries, ceili(session.rejoin_left)]
	show_wait(note, "다시 연결하는 중")

func show_update(version: String, filename: String, required: bool, downloading: bool, directory: String, message := "", github_release := false) -> void:
	screen = "update"
	_show_previews("")
	_clear_form()
	hud.hide()
	_title(form, "업데이트 %s" % version)
	_label(form, filename, 22, MUTED)
	if not message.is_empty():
		_label(form, message, 22, UiKit.RED_INK)
	if downloading:
		_label(form, "서버에서 다운로드 중입니다.", 24, MUTED)
		_wait_dots = _label(form, "", 34, UiKit.RED_INK, "Display")
	elif directory.is_empty():
		var detail := "이 방에 참가하려면 업데이트가 필요합니다." if required else "이 방에서 새 버전을 받을 수 있습니다."
		if github_release:
			detail = "GitHub에서 새 버전을 받을 수 있습니다."
		_label(form, detail, 24, MUTED)
		_button(form, "업데이트 받기", session.download_update)
	else:
		_label(form, "검증한 설치 파일을 저장했습니다.", 24, MUTED)
		_button(form, "다운로드 폴더 열기", func(): OS.shell_open(ProjectSettings.globalize_path(directory)))
	if not required and not downloading and not github_release:
		_button(form, "현재 버전으로 참가", session.skip_update, false)
	_link(form, "돌아가기", session.dismiss_update)

func show_lobby(participants: int, ready: Array = [], own := -1, rebuild := false) -> void:
	var previous: Array = _lobby_state
	_lobby_state = [participants, ready, own]
	# Same people, only a ready press: stamp the seats without pulling the sheet in again.
	if not rebuild and screen == "lobby" and previous[0] == participants and _lobby_seats.size() == 2 and is_instance_valid(_lobby_button):
		if ready.count(true) > previous[1].count(true):
			play_sound("check")
		_update_lobby(participants, ready, own)
		return
	var joined: bool = screen == "lobby" and participants == 2 and _previews.size() < 2
	screen = "lobby"
	_show_previews("lobby", participants)
	_clear_form()
	hud.hide()
	_title(form, "탐험 대기실")
	var code: String = session.room_code
	if not code.is_empty():
		var tag = UiKit.StickyNote.new()
		tag.name = "RoomCode"
		tag.rotation = -0.012
		form.add_child(tag)
		var line = HBoxContainer.new()
		line.add_theme_constant_override("separation", 12)
		tag.add_child(line)
		var caption = _label(line, "공개 방" if session.room_public else "방 코드", 22, Color(INK, 0.6))
		caption.name = "CodeCaption"
		caption.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		var shown = _label(line, session.show_code(code), 34, INK, "Display")
		shown.name = "CodeText"
		shown.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var copy = _button(line, "복사", func() -> void: pass, false, UiKit.PEN)
		copy.name = "CopyCode"
		copy.pressed.connect(func() -> void:
			DisplayServer.clipboard_set(session.show_code(code))
			copy.text = "복사됨"
			copy.queue_redraw()
		)
		copy.font_size = 22
		copy.custom_minimum_size = Vector2(80, 42)
		copy.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	# With a code tag the seats below already say who is here.
	if code.is_empty():
		_label(form, "참가자 %d/2" % participants, 26, MUTED)
	# Both seats on one line.
	var row = HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	form.add_child(row)
	_lobby_seats.clear()
	for seat in 2:
		var dot = _label(row, "●", 26, UiKit.TEAL if seat == 0 else UiKit.ORANGE, "Display")
		dot.custom_minimum_size.x = 26
		var seat_label = _label(row, "", 28, INK)
		seat_label.name = "Seat%d" % seat
		seat_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_lobby_seats.append(seat_label)
	var voice = _voice()
	# The one-time voice question takes this line's room.
	_lobby_hint = null
	if voice == null or not voice.available or settings.voice_asked:
		_lobby_hint = _label(form, "", 22, MUTED)
	_voice_question(participants)
	_lobby_button = _button(form, "", func() -> void:
		var state: Array = _lobby_state
		var mine: bool = state[2] >= 0 and state[2] < state[1].size() and state[1][state[2]]
		if mine:
			session.cancel_ready.rpc_id(1, session.expedition_id)
		else:
			session.request_expedition.rpc_id(1, session.expedition_id)
	)
	_lobby_button.name = "ReadyButton"
	_lobby_button.font_size = 30
	_lobby_button.custom_minimum_size.y = 68
	_leave_row(participants)
	_update_lobby(participants, ready, own)
	if joined:
		play_sound("join")

## Seats show who is in and who is ready; the big stamp starts alone, or readies and unreadies.
func _update_lobby(participants: int, ready: Array, own: int) -> void:
	for seat in 2:
		var label: Label = _lobby_seats[seat]
		var filled := seat < participants
		var is_ready: bool = filled and seat < ready.size() and ready[seat]
		var you := " (나)" if seat == own and participants > 1 else ""
		var away: bool = filled and seat != own and session.coworker_away and not is_ready
		label.text = "%dP%s · %s" % [seat + 1, you, "준비 완료" if is_ready else ("자리 비움" if away else ("대기 중" if filled else "빈자리"))]
		label.add_theme_color_override("font_color", UiKit.GREEN_INK if is_ready else (INK if filled else Color(INK, 0.45)))
	var mine: bool = own >= 0 and own < ready.size() and ready[own]
	if participants < 2:
		_lobby_button.text = "탐험 시작"
		_lobby_button.solid = true
	elif mine:
		_lobby_button.text = "준비 취소"
		_lobby_button.solid = false
	else:
		_lobby_button.text = "준비 완료"
		_lobby_button.solid = true
	_lobby_button.queue_redraw()
	if _lobby_hint != null:
		if participants < 2:
			_lobby_hint.text = "혼자 시작하거나 동료를 기다릴 수 있습니다."
		elif mine:
			_lobby_hint.text = "동료가 준비하면 바로 출발합니다."
		else:
			_lobby_hint.text = "둘 다 준비하면 출발합니다."

## "방 나가기", and for the host with a coworker in the room, a two-press "send away".
func _leave_row(participants: int) -> void:
	var row = HBoxContainer.new()
	row.name = "LeaveRow"
	form.add_child(row)
	_link(row, "방 나가기", session.leave_room, UiKit.RED_INK).size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if not session.is_host or participants < 2:
		return
	var kick = _link(row, "동료 내보내기", func() -> void: pass, UiKit.RED_INK)
	kick.name = "KickCoworker"
	kick.pressed.connect(func() -> void:
		if kick.has_meta("armed"):
			session.kick_coworker.rpc_id(1)
			kick.disabled = true
			return
		kick.set_meta("armed", true)
		kick.text = "정말 내보낼까요?"
	)

## The code tag and host links follow the server: a new code after a kick, a new host after a leave.
func show_room_code() -> void:
	match screen:
		"lobby":
			show_lobby(_lobby_state[0], _lobby_state[1], _lobby_state[2], true)
		"pause":
			show_pause(true)
		"result":
			var row = form.get_node_or_null("LeaveRow")
			if row != null:
				var at: int = row.get_index()
				form.remove_child(row)
				row.queue_free()
				_leave_row(2)
				form.move_child(form.get_child(form.get_child_count() - 1), at)

func show_notice(text: String) -> void:
	_notice_text.text = text
	notice_note.visible = screen in ["lobby", "result"] and not text.is_empty()

## Starts or ends the maintenance countdown; tick keeps the time on the note current.
func show_maintenance(seconds: float) -> void:
	maintenance_note.visible = seconds > 0.0
	_update_maintenance()

func _update_maintenance() -> void:
	var left: float = session.maintenance_left
	maintenance_note.visible = left > 0.0 and screen not in ["connect", "update", "settings", "wait"]
	if not maintenance_note.visible:
		return
	var whole := ceili(left)
	if whole >= 3600:
		_maintenance_text.text = "서버 점검 %d시간 %d분 뒤" % [whole / 3600, (whole % 3600) / 60]
	else:
		_maintenance_text.text = "서버 점검까지 %d:%02d" % [whole / 60, whole % 60]

## The coworker went away from the keyboard or came back.
func show_coworker_away(on: bool) -> void:
	match screen:
		"lobby":
			_update_lobby(_lobby_state[0], _lobby_state[1], _lobby_state[2])
		"result":
			if replay_status != null and is_instance_valid(replay_status):
				_replay_away()
		"play", "pause":
			notify("동료가 자리를 비웠습니다." if on else "동료가 돌아왔습니다.")
	_nametag.text = "동료 · 자리 비움" if on else "동료"

func _replay_away() -> void:
	var line: String = replay_status.text.split(" · ")[0]
	replay_status.text = line + (" · 동료 자리 비움" if session.coworker_away else "")

## The first lobby lets the player choose if and how to send voice.
func _voice_question(participants: int) -> void:
	var voice = _voice()
	if voice == null or not voice.available or settings.voice_asked:
		return
	var note = UiKit.StickyNote.new()
	note.name = "VoiceQuestion"
	note.rotation = 0.015
	form.add_child(note)
	var box = VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	note.add_child(box)
	_label(box, "마이크를 어떻게 사용할까요?", 23, INK, "Display")
	var answers = HBoxContainer.new()
	answers.add_theme_constant_override("separation", 10)
	box.add_child(answers)
	var answer := func(mode: int, headphones: bool) -> void:
		settings.voice_mode = mode
		settings.voice_headphones = headphones
		settings.voice_asked = true
		settings.save()
		voice.apply_settings()
		show_lobby(participants, _lobby_state[1], _lobby_state[2], true)
	var yes = _button(answers, "이어폰 · 자동 감지", answer.bind(2, true), false, UiKit.PEN)
	yes.name = "VoiceHeadphones"
	yes.font_size = 20
	yes.custom_minimum_size.y = 44
	var no = _button(answers, "%s 누르고 말하기" % settings.key_name(&"talk"), answer.bind(1, false), false, UiKit.PEN)
	no.name = "VoiceSpeakers"
	no.font_size = 20
	no.custom_minimum_size.y = 44
	var off = _link(box, "마이크 끈 채로 계속", answer.bind(0, false), UiKit.RED_INK)
	off.name = "VoiceOff"

func show_result(seconds: int, retries: int, report := {}) -> void:
	screen = "result"
	_show_previews("result", 2)
	_clear_form()
	hud.hide()
	completed_run = completed_run or report.get("participated", false)
	_title(form, "비상 정지 완료")
	if not report.is_empty():
		var previous: int = settings.best_by_size[report.players]
		var earned: Array = settings.record(seconds, retries, report)
		var record_line := "인원 변경 · 일반 완주"
		if not report.participated:
			record_line = "이전 탐험 결과"
		elif report.eligible:
			record_line = "%d인 · 첫 기록" % report.players if previous == 0 else "%d인 · 이전 최고 %s" % [report.players, _time(previous)]
		_label(form, record_line, 21, MUTED)
		var falls := "1P %d회 · 2P %d회" % report.falls
		if report.eligible and report.players == 1:
			falls = "%d회" % (report.falls[0] + report.falls[1])
		var paths := " / ".join(report.routes)
		_label(form, "추락 %s · %s 길 · 협동 %d종" % [falls, paths, report.cooperation.size()], 19, MUTED)
		if not earned.is_empty():
			_label(form, "달성  " + " · ".join(earned), 18, UiKit.RED_INK).autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		for goal in Settings.GOALS:
			if goal not in settings.completed and (goal != "환상의 호흡" or report.players == 2):
				_label(form, "다음 도전  " + goal, 19, MUTED)
				break
	_label(form, "탐험 시간 %s · 청소기에 붙잡힌 횟수 %d" % [_time(seconds), retries], 28, UiKit.PEN)
	play_sound("finish")
	replay_status = _label(form, "", 24, MUTED)
	replay_button = _button(form, "다시 탐험하기", func(): session.request_expedition.rpc_id(1, session.expedition_id))
	_leave_row(2)
	stamp_mark.visible = true
	stamp_mark.slam()

func update_replay(ready: int, participants: int, own_ready: bool) -> void:
	# The result sheet is built before the server says who is still here.
	var kick = form.find_child("KickCoworker", true, false)
	if kick != null:
		kick.visible = participants > 1
	replay_status.visible = participants > 1
	replay_status.text = "다시 탐험 %d/%d" % [ready, participants]
	_replay_away()
	replay_button.disabled = own_ready
	replay_button.text = "동료 기다리는 중" if own_ready else "다시 탐험하기"
	replay_button.queue_redraw()

func show_play() -> void:
	if screen != "play" and screen != "pause" and screen != "settings":
		slip.visible = false
		_keys_left = 22.0
		_last_chase = -1
		apply_quality()
		_start_blend(0.9)
		_pop("출근!")
	screen = "play"
	_show_previews("")
	overlay.hide()
	hud.show()
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED

func show_pause(pause: bool) -> void:
	if not pause:
		show_play()
		return
	screen = "pause"
	_clear_form()
	hud.hide()
	_title(form, "잠깐 멈춤")
	_pause_note = _label(form, "", 24, MUTED)
	_pause_note.name = "PauseNote"
	update_pause_note()
	_button(form, "돌아가기", func(): session.set_paused(false))
	_button(form, "설정", func(): show_settings("pause"), false, UiKit.PEN)
	var voice = _voice()
	if voice != null and voice.available:
		var checks = HBoxContainer.new()
		checks.add_theme_constant_override("separation", 24)
		form.add_child(checks)
		var mic = UiKit.PenCheck.new()
		mic.name = "MuteMic"
		mic.text = "내 마이크 끄기 (%s)" % settings.key_name(&"mute_mic")
		mic.button_pressed = voice.mic_muted
		checks.add_child(mic)
		mic.toggled.connect(func(on: bool) -> void:
			voice.set_mic_muted(on)
			play_sound("check")
		)
		var mate = UiKit.PenCheck.new()
		mate.name = "MuteCoworker"
		mate.text = "동료 음소거 (%s)" % settings.key_name(&"mute_mate")
		mate.button_pressed = voice.coworker_muted
		checks.add_child(mate)
		mate.toggled.connect(func(on: bool) -> void:
			voice.coworker_muted = on
			play_sound("check")
		)
	var link: Dictionary = session.link_quality()
	if not link.is_empty():
		var line := "연결 상태 %dms" % roundi(link.rtt)
		if link.loss >= 0.0:
			line += " · 손실 %d%%" % roundi(link.loss * 100.0)
		_label(form, line, 22, MUTED).name = "LinkLine"
	_leave_row(2 if session.get("remote_visible") == true else 1)

## Whether the run waits: held by the server for a lone player, otherwise it goes on.
func update_pause_note() -> void:
	if _pause_note == null or not is_instance_valid(_pause_note):
		return
	if session.get("run_paused") == true:
		_pause_note.text = "혼자 있어서 탐험을 멈췄습니다."
		_pause_note.add_theme_color_override("font_color", UiKit.GREEN_INK)
	else:
		_pause_note.text = "동료와 함께라 탐험은 계속 진행됩니다." if session.get("remote_visible") == true else "탐험은 계속 진행됩니다."
		_pause_note.add_theme_color_override("font_color", MUTED)

func show_settings(back: String, page := "general") -> void:
	_settings_back = back
	screen = "settings" if back == "connect" else "pause"
	_clear_form()
	hud.hide()
	_title(form, "환경 설정")
	var tabs = HBoxContainer.new()
	tabs.add_theme_constant_override("separation", 8)
	form.add_child(tabs)
	for tab in [["general", "기본"], ["screen", "화면"], ["sound", "소리"], ["controls", "조작"], ["voice", "음성"]]:
		var stamp = _button(tabs, tab[1], func() -> void: show_settings(back, tab[0]), tab[0] == page, UiKit.PEN)
		stamp.name = "Tab" + tab[0].capitalize()
		stamp.font_size = 22
		stamp.custom_minimum_size = Vector2(84, 46)
	match page:
		"voice":
			_voice_settings()
		"sound":
			_sound_settings()
		"controls":
			_controls_settings()
		"screen":
			_screen_settings()
		_:
			_general_settings()
	_button(form, "저장하고 돌아가기", func() -> void:
		settings.save()
		if _settings_back == "pause":
			show_pause(true)
		else:
			show_connect("")
	)

func _general_settings() -> void:
	_ruler_line("Fov", "시야각", 60.0, 95.0, settings.fov, func(value):
		settings.fov = value
		camera.fov = value
	, func(value): return "%d°" % int(round(value)), 1.0)
	var full = UiKit.PenCheck.new()
	full.text = "전체 화면"
	full.custom_minimum_size.x = 150
	full.button_pressed = settings.fullscreen
	form.add_child(full)
	full.toggled.connect(func(on: bool) -> void:
		settings.fullscreen = on
		settings.apply_system()
		play_sound("check")
	)
	var grade = HBoxContainer.new()
	grade.add_theme_constant_override("separation", 12)
	form.add_child(grade)
	_label(grade, "그래픽", 24, INK).size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var stamps: Array = []
	for level in 3:
		var stamp = _button(grade, ["낮음", "보통", "높음"][level], func() -> void:
			settings.quality = level
			apply_quality()
			for i in stamps.size():
				stamps[i].solid = i == level
				stamps[i].queue_redraw()
		, level == settings.quality, UiKit.PEN)
		stamp.name = "Quality%d" % level
		stamp.font_size = 22
		stamp.custom_minimum_size = Vector2(96, 48)
		stamps.append(stamp)
	# For players who get motion sick or are bothered by flashing.
	_ruler_line("Shake", "화면 흔들림", 0.0, 1.0, settings.shake, func(value):
		settings.shake = value
	, func(value): return "끔" if value <= 0.0 else "%d%%" % int(round(value * 100.0)), 0.1)
	var calm = UiKit.PenCheck.new()
	calm.name = "CalmFlash"
	calm.text = "번쩍임·붉은 깜빡임 줄이기"
	calm.button_pressed = settings.calm_flash
	form.add_child(calm)
	calm.toggled.connect(func(on: bool) -> void:
		settings.calm_flash = on
		play_sound("check")
	)
	# Holding a key is hard for some hands: the wheels can open on one press and send on the next.
	var wheels = UiKit.PenCheck.new()
	wheels.name = "WheelToggle"
	wheels.text = "손짓·신호 휠은 눌러서 열고 다시 눌러 보내기"
	wheels.button_pressed = not settings.hold_wheels
	form.add_child(wheels)
	wheels.toggled.connect(func(on: bool) -> void:
		settings.hold_wheels = not on
		play_sound("check")
	)
	var hints = UiKit.PenCheck.new()
	hints.text = "항상 상세 힌트 표시"
	hints.button_pressed = settings.detailed_hints
	form.add_child(hints)
	hints.toggled.connect(func(on: bool) -> void:
		settings.detailed_hints = on
	)
	var folders = HBoxContainer.new()
	folders.name = "Folders"
	folders.add_theme_constant_override("separation", 18)
	form.add_child(folders)
	_link(folders, "스크린샷 폴더 (F12)", func(): _open_folder(SHOT_DIR)).name = "ShotFolder"
	_link(folders, "로그 폴더", func(): _open_folder("user://logs")).name = "LogFolder"

## Opens a folder under user:// in the system's file browser, making it first if need be.
func _open_folder(path: String) -> void:
	DirAccess.make_dir_recursive_absolute(path)
	OS.shell_open(ProjectSettings.globalize_path(path))

## The sound page: one ruler per channel on its own line, then the speakers.
func _sound_settings() -> void:
	_volume_line("VolumeMaster", "전체 음량", 1.0, settings.volume, func(value):
		settings.volume = value
		settings.apply_system()
	)
	_volume_line("VolumeEffects", "효과음", 1.0, settings.effects_volume, func(value):
		settings.effects_volume = value
		settings.apply_system()
	)
	_label(form, "핑, 경고, 추격, 떨어짐 같은 게임 소리", 20, MUTED)
	_volume_line("VolumeInterface", "메뉴 소리", 1.0, settings.interface_volume, func(value):
		settings.interface_volume = value
		settings.apply_system()
	)
	_label(form, "종이 넘기는 소리, 도장, 버튼", 20, MUTED)
	var voice = _voice()
	if voice != null and voice.available:
		_volume_line("VolumeVoice", "동료 목소리", 2.0, settings.voice_volume, func(value):
			settings.voice_volume = value
			voice.apply_settings()
		)
	_device_row("OutputDevice", "출력 장치", AudioServer.get_output_device_list(), settings.output_device, func(device: String) -> void:
		settings.output_device = device
		settings.apply_system()
		if _voice() != null:
			# Echo cancellation measures the new device's delay.
			_voice().apply_settings()
	)

## The screen page: how big the HUD is and what the aim mark looks like, with a preview.
func _screen_settings() -> void:
	form.add_theme_constant_override("separation", 4)
	var rate = HBoxContainer.new()
	rate.name = "FpsRow"
	rate.add_theme_constant_override("separation", 2)
	form.add_child(rate)
	_label(rate, "FPS 제한", 20, INK).size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var caps: Array = []
	for cap in Settings.FPS_CAPS:
		var stamp = _button(rate, str(cap) if cap > 0 else "없음", func() -> void:
			settings.max_fps = cap
			settings.apply_system()
			for other in caps:
				other.solid = other == caps[Settings.FPS_CAPS.find(cap)]
				other.queue_redraw()
		, cap == settings.max_fps, UiKit.PEN)
		stamp.name = "Fps%d" % cap
		stamp.font_size = 16
		stamp.custom_minimum_size = Vector2(52, 40)
		caps.append(stamp)
	var sync = UiKit.PenCheck.new()
	sync.name = "Vsync"
	sync.text = "수직 동기화 (화면 찢어짐 방지)"
	sync.button_pressed = settings.vsync
	form.add_child(sync)
	sync.toggled.connect(func(on: bool) -> void:
		settings.vsync = on
		settings.apply_system()
		play_sound("check")
	)
	_ruler_line("Brightness", "밝기", 0.7, 1.4, settings.brightness, func(value):
		settings.brightness = value
		apply_quality()
	)
	_ruler_line("RenderScale", "렌더 해상도", 0.5, 1.0, settings.render_scale, func(value):
		settings.render_scale = value
		apply_quality()
	)
	_ruler_line("UiScale", "UI 크기", 0.6, 1.4, settings.ui_scale, func(value):
		settings.ui_scale = value
		apply_hud_scale()
	)
	var preview = Panel.new()
	preview.name = "CrosshairPreview"
	preview.custom_minimum_size = Vector2(104, 104)
	preview.add_theme_stylebox_override("panel", UiKit.box(Color("#6f7a70"), 8, 0, Vector2.ZERO, 2, Color("#3a4046")))
	var mark = UiKit.Crosshair.new()
	mark.mouse_filter = Control.MOUSE_FILTER_IGNORE
	preview.add_child(mark)
	mark.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var refresh := func() -> void:
		_style_crosshair(mark)
		mark.queue_redraw()
		apply_crosshair()
	refresh.call()
	var row = HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	form.add_child(row)
	row.add_child(preview)
	var picks = VBoxContainer.new()
	picks.add_theme_constant_override("separation", 8)
	picks.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(picks)
	_label(picks, "조준점", 24, INK)
	var choose := func(parent: Control, prefix: String, labels: Array, current: int, apply: Callable) -> void:
		var line = HBoxContainer.new()
		line.add_theme_constant_override("separation", 4)
		parent.add_child(line)
		var stamps: Array = []
		for i in labels.size():
			var stamp = _button(line, labels[i], func() -> void:
				apply.call(i)
				for k in stamps.size():
					stamps[k].solid = k == i
					stamps[k].queue_redraw()
				refresh.call()
			, i == current, UiKit.PEN)
			stamp.name = prefix + str(i)
			stamp.font_size = 18
			stamp.custom_minimum_size = Vector2(62, 40)
			stamps.append(stamp)
	choose.call(picks, "Crosshair", ["끄기", "점", "십자", "원"], settings.crosshair, func(i: int) -> void: settings.crosshair = i)
	var colors: Array = []
	for entry in Settings.CROSSHAIR_COLORS:
		colors.append(entry[0])
	choose.call(picks, "CrosshairColor", colors, settings.crosshair_color, func(i: int) -> void: settings.crosshair_color = i)
	_ruler_line("CrosshairSize", "조준점 크기", 0.5, 2.0, settings.crosshair_size, func(value):
		settings.crosshair_size = value
		refresh.call()
	)

## The controls page: the mouse, then every key as a keycap. Click a key, press the new one.
func _controls_settings() -> void:
	form.add_theme_constant_override("separation", 4)
	# One line for the mouse so all the keys fit on the sheet.
	var mouse = HBoxContainer.new()
	mouse.add_theme_constant_override("separation", 12)
	form.add_child(mouse)
	_label(mouse, "마우스 감도", 22, INK)
	var ruler = UiKit.RulerSlider.new()
	ruler.min_value = 0.3
	ruler.max_value = 2.5
	ruler.step = 0.05
	ruler.value = settings.sensitivity
	ruler.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ruler.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	mouse.add_child(ruler)
	var readout = _label(mouse, "%.2f배" % settings.sensitivity, 22, UiKit.PEN)
	readout.custom_minimum_size.x = 64
	ruler.value_changed.connect(func(next: float) -> void:
		settings.sensitivity = next
		readout.text = "%.2f배" % next
	)
	ruler.drag_ended.connect(func(_changed: bool) -> void: play_sound("click"))
	var grid = GridContainer.new()
	grid.name = "KeyGrid"
	grid.columns = 4
	grid.add_theme_constant_override("h_separation", 10)
	grid.add_theme_constant_override("v_separation", 0)
	form.add_child(grid)
	for action in Settings.ACTIONS:
		var caption = _label(grid, action[1], 22, INK)
		caption.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var cap = UiKit.KeyButton.new()
		cap.name = "Key_" + String(action[0])
		cap.key = settings.key_name(action[0])
		grid.add_child(cap)
		_wire_sounds(cap)
		cap.pressed.connect(func() -> void:
			var again: bool = _rebinding == action[0]
			if _rebind_button != null and is_instance_valid(_rebind_button):
				_rebind_button.listening = false
			_rebinding = &"" if again else action[0]
			_rebind_button = null if again else cap
			cap.listening = not again
		)
	# The last row has a free half: the mouse inversion sits there.
	var invert = UiKit.PenCheck.new()
	invert.text = "마우스 상하 반전"
	invert.fit_text = false
	invert.button_pressed = settings.invert_y
	invert.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	grid.add_child(invert)
	grid.add_child(Control.new())
	invert.toggled.connect(func(on: bool) -> void:
		settings.invert_y = on
		play_sound("check")
	)
	var foot = HBoxContainer.new()
	form.add_child(foot)
	var hint = _label(foot, "키를 누른 뒤 새 키·마우스 버튼 · Esc 취소", 20, MUTED)
	hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var reset = _link(foot, "기본값으로", func() -> void:
		settings.keys = Settings.default_keys()
		settings.apply_keys()
		_refresh_keys()
		show_settings(_settings_back, "controls")
	, UiKit.RED_INK)
	reset.name = "ResetKeys"

## Takes the next key or mouse button for the action being rebound, before the game sees it,
## and steers the gesture wheel while it is open.
## Windows keeps a captured cursor locked even when the Start menu or another window takes
## over, so the mouse is let go as soon as the Windows key goes down or the window loses focus.
## A click in the game takes it back.
func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT or what == NOTIFICATION_WM_WINDOW_FOCUS_OUT:
		_release_mouse()

func _release_mouse() -> void:
	if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE

func _input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and event.keycode == KEY_META:
		_release_mouse()
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_F12:
		get_viewport().set_input_as_handled()
		take_screenshot()
		return
	for wheel in [gesture_wheel, callout_wheel]:
		if wheel != null and wheel.visible and event is InputEventMouseMotion:
			get_viewport().set_input_as_handled()
			wheel.steer(event.relative)
			return
	if _rebinding == &"" or not event.is_pressed() or event.is_echo():
		return
	var binding := 0
	if event is InputEventKey:
		binding = event.physical_keycode if event.physical_keycode != KEY_NONE else event.keycode
	elif event is InputEventMouseButton:
		if event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN, MOUSE_BUTTON_WHEEL_LEFT, MOUSE_BUTTON_WHEEL_RIGHT]:
			return
		binding = -event.button_index
	else:
		return
	get_viewport().set_input_as_handled()
	# Esc, a left or right click, or a key the game keeps fixed cancels.
	if Settings.bindable(binding):
		settings.bind_key(_rebinding, binding)
		_refresh_keys()
		play_sound("check")
		show_settings(_settings_back, "controls")
		return
	if _rebind_button != null and is_instance_valid(_rebind_button):
		_rebind_button.listening = false
	_rebinding = &""
	_rebind_button = null

## Every place that shows a key reads it from the bindings.
func _refresh_keys() -> void:
	var move := " ".join([settings.key_name(&"forward"), settings.key_name(&"left"), settings.key_name(&"back"), settings.key_name(&"right")])
	if key_strip != null:
		key_strip.keys = [[move, "이동"], [settings.key_name(&"jump"), "점프"], [settings.key_name(&"interact"), "조작"], [settings.key_name(&"camera"), "시점"], [settings.key_name(&"ping"), "핑"], [settings.key_name(&"gesture"), "손짓"], [settings.key_name(&"callout"), "신호"], ["Esc", "메뉴"]]
		key_strip.queue_redraw()
	if intercom != null:
		intercom.talk_key = settings.key_name(&"talk")
		intercom.talk_toggle = not settings.hold_talk
		intercom.mute_key = settings.key_name(&"mute_mic")
	if _marker != null:
		_marker.get_node("Letter").text = settings.key_name(&"interact")

func _voice():
	return session.get("voice") if session != null else null

## The voice page: how to talk, speakers or headphones, the microphone meter and the coworker's
## volume. Players can turn on the microphone meter for this visit to the page.
func _voice_settings() -> void:
	var voice = _voice()
	if voice == null or not voice.available:
		_label(form, "이 컴퓨터에서는 음성 대화를 쓸 수 없습니다.", 24, MUTED)
		return
	form.add_theme_constant_override("separation", 4)
	var modes = HBoxContainer.new()
	modes.add_theme_constant_override("separation", 10)
	form.add_child(modes)
	var stamps: Array = []
	for choice in [[0, "마이크 끄기"], [1, "%s 누르고 말하기" % settings.key_name(&"talk")], [2, "자동 감지"]]:
		var stamp = _button(modes, choice[1], func() -> void:
			settings.voice_mode = choice[0]
			voice.apply_settings()
			for i in stamps.size():
				stamps[i].solid = i == choice[0]
				stamps[i].queue_redraw()
		, settings.voice_mode == choice[0], UiKit.PEN)
		stamp.name = "VoiceMode%d" % choice[0]
		stamp.font_size = 20
		stamp.custom_minimum_size = Vector2(0, 44)
		stamps.append(stamp)
	var latch = UiKit.PenCheck.new()
	latch.name = "TalkToggle"
	latch.text = "%s 한 번 눌러 켜고 다시 눌러 끄기" % settings.key_name(&"talk")
	latch.button_pressed = not settings.hold_talk
	form.add_child(latch)
	latch.toggled.connect(func(on: bool) -> void:
		settings.hold_talk = not on
		voice.talk_latched = false
		_refresh_keys()
		play_sound("check")
	)
	var headphones = UiKit.PenCheck.new()
	headphones.name = "Headphones"
	headphones.text = "헤드폰·이어폰 사용 (끄면 스피커 소리를 지움)"
	headphones.button_pressed = settings.voice_headphones
	form.add_child(headphones)
	headphones.toggled.connect(func(on: bool) -> void:
		settings.voice_headphones = on
		voice.apply_settings()
		play_sound("check")
	)
	var meter_row = HBoxContainer.new()
	meter_row.add_theme_constant_override("separation", 18)
	form.add_child(meter_row)
	var meter = UiKit.VuMeter.new()
	meter.name = "MicMeter"
	meter_row.add_child(meter)
	var side = VBoxContainer.new()
	side.add_theme_constant_override("separation", 6)
	meter_row.add_child(side)
	var auto = UiKit.PenCheck.new()
	auto.name = "AutoSensitivity"
	auto.text = "자동 감도"
	auto.button_pressed = settings.voice_auto
	side.add_child(auto)
	var hint = _label(side, "", 20, MUTED)
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.custom_minimum_size.x = 150
	var slider = UiKit.RulerSlider.new()
	slider.name = "Sensitivity"
	slider.min_value = 0.005
	slider.max_value = 0.3
	slider.step = 0.005
	slider.value = settings.voice_threshold
	slider.custom_minimum_size.x = 150
	side.add_child(slider)
	var refresh := func() -> void:
		slider.visible = not settings.voice_auto
		hint.text = "주변 소음에 맞춤" if settings.voice_auto else "표시를 넘으면 전송"
	refresh.call()
	auto.toggled.connect(func(on: bool) -> void:
		settings.voice_auto = on
		refresh.call()
		play_sound("check")
	)
	slider.value_changed.connect(func(next: float) -> void: settings.voice_threshold = next)
	slider.drag_ended.connect(func(_changed: bool) -> void: play_sound("click"))
	var test_mic = _button(side, "마이크 테스트", func() -> void:
		var button = side.get_node("TestMic")
		voice.monitor(not voice.monitoring)
		button.text = "테스트 종료" if voice.monitoring else "마이크 테스트"
		button.solid = voice.monitoring
		button.queue_redraw()
	, false, UiKit.PEN)
	test_mic.name = "TestMic"
	test_mic.font_size = 20
	test_mic.custom_minimum_size.y = 44
	# view.tick feeds the meter the live microphone level until the page goes away.
	_live_meter = meter
	_slider_row("동료 목소리", 0.0, 2.0, 0.05, settings.voice_volume, func(value):
		settings.voice_volume = value
		voice.apply_settings()
	, func(value): return "%d%%" % int(round(value * 100.0)))
	var mate = UiKit.PenCheck.new()
	mate.name = "MuteCoworker"
	mate.text = "동료 음소거 (%s)" % settings.key_name(&"mute_mate")
	mate.button_pressed = voice.coworker_muted
	form.add_child(mate)
	mate.toggled.connect(func(on: bool) -> void:
		voice.coworker_muted = on
		play_sound("check")
	)
	_device_row("InputDevice", "마이크", AudioServer.get_input_device_list(), settings.input_device, func(device: String) -> void:
		settings.input_device = device
		voice.apply_settings()
	)

## A device picker: arrows step through what the system offers; the name sits on a paper label.
func _device_row(row_name: String, caption: String, devices: PackedStringArray, current: String, apply: Callable) -> void:
	var names := Array(devices)
	if not "Default" in names:
		names.push_front("Default")
	var row = HBoxContainer.new()
	row.name = row_name
	row.add_theme_constant_override("separation", 8)
	form.add_child(row)
	var head = _label(row, caption, 24, INK)
	head.custom_minimum_size.x = 112
	var shown = _label(row, "", 20, UiKit.PEN)
	shown.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	shown.clip_text = true
	shown.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	shown.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var at := [maxi(0, names.find(current))]
	var describe := func() -> void:
		var name: String = names[at[0]]
		shown.text = "시스템 기본" if name == "Default" else name
		shown.tooltip_text = shown.text
	describe.call()
	if not current in names:
		# Saved but unplugged: say so instead of pretending the default was chosen.
		shown.text = current + " (연결 안 됨)"
	for step in [-1, 1]:
		var arrow = _button(row, "◀" if step < 0 else "▶", func() -> void:
			at[0] = posmod(at[0] + step, names.size())
			describe.call()
			apply.call(names[at[0]])
		, false, UiKit.PEN)
		arrow.name = "Previous" if step < 0 else "Next"
		arrow.font_size = 18
		arrow.custom_minimum_size = Vector2(52, 44)
		if step < 0:
			row.move_child(arrow, 1)

## A volume on one line: caption, ruler, percentage.
func _volume_line(row_name: String, caption: String, high: float, value: float, apply: Callable) -> void:
	_ruler_line(row_name, caption, 0.0, high, value, apply)

## A percentage setting on one line: caption, ruler, readout.
func _ruler_line(row_name: String, caption: String, low: float, high: float, value: float, apply: Callable, describe := Callable(), step := 0.05) -> void:
	if not describe.is_valid():
		describe = func(next: float) -> String: return "%d%%" % int(round(next * 100.0))
	var row = HBoxContainer.new()
	row.name = row_name
	row.add_theme_constant_override("separation", 12)
	form.add_child(row)
	_label(row, caption, 24, INK).custom_minimum_size.x = 128
	var ruler = UiKit.RulerSlider.new()
	ruler.min_value = low
	ruler.max_value = high
	ruler.step = step
	ruler.value = value
	ruler.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ruler.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(ruler)
	var readout = _label(row, describe.call(value), 24, UiKit.PEN)
	readout.custom_minimum_size.x = 64
	readout.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	ruler.value_changed.connect(func(next: float) -> void:
		apply.call(next)
		readout.text = describe.call(next)
	)
	ruler.drag_ended.connect(func(_changed: bool) -> void: play_sound("click"))

func _slider_row(caption: String, low: float, high: float, step: float, value: float, apply: Callable, describe: Callable) -> void:
	var head = HBoxContainer.new()
	form.add_child(head)
	_label(head, caption, 24, INK).size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var readout = _label(head, describe.call(value), 24, UiKit.PEN)
	var slider = UiKit.RulerSlider.new()
	slider.min_value = low
	slider.max_value = high
	slider.step = step
	slider.value = value
	form.add_child(slider)
	slider.value_changed.connect(func(next: float) -> void:
		apply.call(next)
		readout.text = describe.call(next)
	)
	slider.drag_ended.connect(func(_changed: bool) -> void: play_sound("click"))

## Applies the graphics quality to the office lights and the viewport. The compatibility
## renderer has none of these effects, so it is left alone there.
func apply_quality() -> void:
	if session == null or session.office == null or not session.office.is_inside_tree():
		return
	var level: int = settings.quality
	var viewport := get_viewport()
	# Brightness and the render scale are the player's own, on every renderer.
	viewport.scaling_3d_scale = (0.75 if level == 0 else 1.0) * settings.render_scale
	for node in session.office.find_children("*", "WorldEnvironment", true, false):
		var lit: Environment = node.environment
		if lit != null:
			lit.adjustment_enabled = lit.adjustment_enabled or not is_equal_approx(settings.brightness, 1.0)
			lit.adjustment_brightness = settings.brightness
	if RenderingServer.get_current_rendering_method() == "gl_compatibility":
		return
	viewport.msaa_3d = Viewport.MSAA_4X if level == 2 else Viewport.MSAA_DISABLED
	RenderingServer.directional_shadow_atlas_set_size([1024, 2048, 4096][level], true)
	RenderingServer.directional_soft_shadow_filter_set_quality([RenderingServer.SHADOW_QUALITY_SOFT_VERY_LOW, RenderingServer.SHADOW_QUALITY_SOFT_LOW, RenderingServer.SHADOW_QUALITY_SOFT_MEDIUM][level])
	for node in session.office.find_children("*", "WorldEnvironment", true, false):
		var environment: Environment = node.environment
		if environment == null:
			continue
		environment.sdfgi_enabled = level == 2
		environment.ssil_enabled = level == 2
		environment.ssao_enabled = level >= 1
		environment.glow_enabled = level >= 1
		# Without bounced light from SDFGI the room needs more flat ambient light.
		environment.ambient_light_energy = [0.75, 0.6, 0.35][level]

## Short notification over the play area.
func notify(text: String) -> void:
	if slip == null:
		return
	slip.pop(text)
	play_sound("tape")
	if text.contains("붙잡혔") or text.contains("떨어졌"):
		_shake = maxf(_shake, 0.5)
		if not settings.calm_flash:
			_flash_wipe()
		_start_blend(0.5)

func play_sound(cue: String) -> void:
	if audio != null:
		audio.play(cue)

var hint_age := 0.0
var hint_stage := ""
var hint_progress: Array = []
var completed_run := false

func start_hints() -> void:
	hint_age = 0.0
	hint_stage = ""
	hint_progress.clear()

func _stage_hint(stage: String, lines: Array) -> String:
	if stage != hint_stage:
		hint_stage = stage
		hint_age = 0.0
	var level := mini(3, int(hint_age / 15.0))
	if settings.detailed_hints:
		level = 3
	elif completed_run:
		level = 0
	return lines[level]

func tick(delta: float) -> void:
	if screen == "play" and not session.run_paused and not session.sync_pending:
		hint_age += delta
	_menu_time += delta
	_shake = maxf(0.0, _shake - delta * 1.8)
	_marker_time += delta
	if sheet != null:
		sheet.offset_left = -sheet.custom_minimum_size.x - 64 + _sheet_slide * 720.0
		sheet.offset_right = -64 + _sheet_slide * 720.0
		sheet.rotation = deg_to_rad(-1.2) + _sheet_slide * 0.12
		stamp_mark.position = sheet.position + Vector2(sheet.size.x - 190, 26)
	if _wait_dots != null and is_instance_valid(_wait_dots):
		_wait_dots.text = "●".repeat(1 + int(_menu_time * 3.0) % 3)
	if vignette != null:
		var pulse := 0.75 + 0.25 * sin(_menu_time * 7.0) if _vignette_target > 0.4 and not settings.calm_flash else 1.0
		var material: ShaderMaterial = vignette.material
		var now: float = material.get_shader_parameter("intensity")
		var target := _vignette_target * (0.4 if settings.calm_flash else 1.0)
		material.set_shader_parameter("intensity", lerpf(now, target * pulse, minf(1.0, delta * 6.0)))
	_update_voice()
	_update_maintenance()
	if screen == "play" or screen == "pause":
		_keys_left = maxf(0.0, _keys_left - delta)
		var show_keys := _keys_left > 0.0 or Input.is_key_pressed(KEY_TAB)
		key_strip.modulate.a = move_toward(key_strip.modulate.a, 1.0 if show_keys else 0.0, delta * 4.0)
		_fade_guidance(delta, Input.is_key_pressed(KEY_TAB))
		guidance.pivot_offset = Vector2(guidance.size.x / 2.0, guidance.size.y)
		crosshair.visible = settings.crosshair != 0 and not gesture_wheel.visible and not callout_wheel.visible and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED
		_link_check -= delta
		if _link_check <= 0.0:
			_link_check = 0.5
			var link: Dictionary = session.link_quality()
			link_bars.show_link(float(link.get("rtt", -1.0)), float(link.get("loss", -1.0)))
		_update_world_markers(delta)
		_update_hands(delta)
		return
	_hide_world_markers()
	_update_previews(delta)
	_menu_camera(delta)

func _update_voice() -> void:
	var voice = _voice()
	if _live_meter != null and is_instance_valid(_live_meter) and voice != null:
		_live_meter.level = voice.level
		_live_meter.threshold = voice.threshold()
		_live_meter.show_threshold = settings.voice_mode == 2
	if intercom == null:
		return
	intercom.visible = voice != null and voice.joined and screen in ["play", "lobby", "result"]
	# During a run a switched-off intercom only shows up when it has something to say.
	if intercom.visible and screen == "play" and voice.mode() == voice.Mode.OFF and not voice.mic_muted and not voice.coworker_muted and not voice.remote_talking:
		intercom.visible = false
	if not intercom.visible:
		return
	# Bottom right during a run; bottom left in the menus, clear of the clipboard.
	var left: bool = screen != "play"
	intercom.anchor_left = 0.0 if left else 1.0
	intercom.anchor_right = intercom.anchor_left
	intercom.offset_left = 34.0 if left else -296.0
	intercom.offset_right = intercom.offset_left + 262.0
	intercom.pivot_offset = Vector2(0.0 if left else 262.0, 92.0)
	intercom.scale = Vector2.ONE * (hud_scale() if screen == "play" else 1.0)
	if intercom.muted != voice.mic_muted:
		play_sound("check")
	intercom.mode = voice.mode()
	intercom.muted = voice.mic_muted
	intercom.sending = voice.talking
	intercom.level = voice.level
	intercom.coworker = voice.remote_talking and not voice.coworker_muted
	if intercom.mate_muted != voice.coworker_muted:
		intercom.mate_muted = voice.coworker_muted
		play_sound("check")
	var slot: int = int(session.get("slot")) if session.get("slot") != null else 0
	intercom.mate_color = UiKit.ORANGE if slot == 0 else UiKit.TEAL

func _menu_camera(delta: float) -> void:
	if camera == null or not camera.is_inside_tree():
		return
	var at: Vector3
	var look: Vector3
	match _preview_mode:
		"lobby":
			var sway := sin(_menu_time * 0.4) * 0.05
			at = Vector3(-1.30 + sway, 0.12, 0.30)
			look = Vector3(-1.75, 0.05, -0.45)
		"result":
			var sway := sin(_menu_time * 0.4) * 0.05
			at = Vector3(2.24 + sway, 1.0, 0.36)
			look = Vector3(2.02, 0.93, -0.5)
		_:
			var t := _menu_time * 0.06
			at = Vector3(0.3 + cos(t) * 2.3, 1.25 + sin(t * 0.7) * 0.12, 0.2 + sin(t) * 1.75)
			look = Vector3(0.45, 0.42, 0.0)
	camera.global_transform = _blended(Transform3D(Basis(), at).looking_at(look), delta)

## Remembers where the camera is now so the next shots glide there instead of cutting.
func _start_blend(seconds: float) -> void:
	if camera == null or not camera.is_inside_tree():
		return
	_blend_from = camera.global_transform
	_blend_t = 0.0
	_blend_len = seconds

func _blended(target: Transform3D, delta: float) -> Transform3D:
	if _blend_t >= 1.0:
		return target
	_blend_t = minf(1.0, _blend_t + delta / _blend_len)
	var k := _blend_t * _blend_t * (3.0 - 2.0 * _blend_t)
	var from := Quaternion(_blend_from.basis.orthonormalized())
	var to := Quaternion(target.basis.orthonormalized())
	return Transform3D(Basis(from.slerp(to, k)), _blend_from.origin.lerp(target.origin, k))

## A big stamped word that slams onto the middle of the screen, then fades.
func _pop(text: String) -> void:
	_pop_word.text = text
	_pop_word.visible = true
	_pop_word.modulate.a = 1.0
	_pop_word.scale = Vector2(2.4, 2.4)
	_pop_word.rotation = -0.2
	var tween := _pop_word.create_tween()
	tween.tween_property(_pop_word, "scale", Vector2.ONE, 0.32).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	tween.parallel().tween_property(_pop_word, "rotation", -0.06, 0.32)
	tween.tween_callback(func() -> void:
		play_sound("stamp")
		_shake = maxf(_shake, 0.35)
	)
	tween.tween_interval(0.7)
	tween.tween_property(_pop_word, "modulate:a", 0.0, 0.35)
	tween.tween_callback(func() -> void: _pop_word.visible = false)

## An ink blink over the screen while the runner is put back.
func _flash_wipe() -> void:
	_wipe.modulate.a = 0.9
	var tween := _wipe.create_tween()
	tween.tween_property(_wipe, "modulate:a", 0.0, 0.55).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)

func _build_hud() -> void:
	hud = Control.new()
	root.add_child(hud)
	hud.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	hud.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vignette = ColorRect.new()
	var shader := Shader.new()
	shader.code = VIGNETTE_SHADER
	var material := ShaderMaterial.new()
	material.shader = shader
	material.set_shader_parameter("intensity", 0.0)
	vignette.material = material
	vignette.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hud.add_child(vignette)
	vignette.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	# The task list: a sticky note in the top-left corner.
	var card = UiKit.StickyNote.new()
	card.name = "HudCard"
	hud.add_child(card)
	card.position = Vector2(22, 18)
	card.rotation = -0.03
	card.custom_minimum_size.x = 330
	card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var content = VBoxContainer.new()
	content.add_theme_constant_override("separation", 2)
	card.add_child(content)
	stage_label = _label(content, "", 22, Color(INK, 0.6))
	objective = _label(content, "", 23, INK, "Display")
	objective.custom_minimum_size.x = 300
	checklist = UiKit.Checklist.new()
	checklist.on_check = func() -> void: play_sound("check")
	content.add_child(checklist)
	coworker_label = _label(content, "", 22, UiKit.ORANGE.darkened(0.25))
	# Punch clock in the top-right corner.
	punch_clock = UiKit.PunchClock.new()
	hud.add_child(punch_clock)
	punch_clock.anchor_left = 1.0
	punch_clock.anchor_right = 1.0
	punch_clock.offset_left = -190
	punch_clock.offset_right = -30
	punch_clock.offset_top = 26
	punch_clock.offset_bottom = 92
	punch_clock.rotation = 0.02
	punch_clock.pivot_offset = Vector2(160, 0)
	# The link to the server, as antenna bars under the clock.
	link_bars = UiKit.SignalBars.new()
	link_bars.name = "LinkBars"
	link_bars.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hud.add_child(link_bars)
	link_bars.anchor_left = 1.0
	link_bars.anchor_right = 1.0
	link_bars.offset_left = -180
	link_bars.offset_right = -30
	link_bars.rotation = 0.02
	link_bars.pivot_offset = Vector2(150, 0)
	crosshair = UiKit.Crosshair.new()
	crosshair.name = "Crosshair"
	crosshair.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hud.add_child(crosshair)
	crosshair.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	hazard = UiKit.HazardTape.new()
	hazard.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hud.add_child(hazard)
	hazard.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	slip = UiKit.Slip.new()
	slip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	slip.visible = false
	hud.add_child(slip)
	slip.anchor_right = 1.0
	slip.offset_top = 70
	slip.offset_bottom = 230
	key_prompt = UiKit.KeyPrompt.new()
	key_prompt.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hud.add_child(key_prompt)
	key_prompt.anchor_left = 0.5
	key_prompt.anchor_right = 0.5
	key_prompt.anchor_top = 0.62
	key_prompt.anchor_bottom = 0.62
	key_prompt.offset_left = -300
	key_prompt.offset_right = 300
	key_prompt.offset_top = -40
	key_prompt.offset_bottom = 40
	pointer = UiKit.Pointer.new()
	pointer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pointer.visible = false
	hud.add_child(pointer)
	pointer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	ping_pointer = UiKit.Pointer.new()
	ping_pointer.label = "핑"
	ping_pointer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ping_pointer.visible = false
	hud.add_child(ping_pointer)
	ping_pointer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	gesture_wheel = UiKit.GestureWheel.new()
	gesture_wheel.name = "GestureWheel"
	gesture_wheel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	gesture_wheel.visible = false
	hud.add_child(gesture_wheel)
	gesture_wheel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	callout_wheel = UiKit.GestureWheel.new()
	callout_wheel.name = "CalloutWheel"
	callout_wheel.choices = UiKit.GestureWheel.CALLOUTS
	callout_wheel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	callout_wheel.visible = false
	hud.add_child(callout_wheel)
	callout_wheel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	# The current hint, on a strip of paper taped to the bottom of the screen.
	guidance = UiKit.Strip.new()
	guidance.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hud.add_child(guidance)
	guidance.anchor_left = 0.5
	guidance.anchor_right = 0.5
	guidance.anchor_top = 1.0
	guidance.anchor_bottom = 1.0
	guidance.grow_horizontal = Control.GROW_DIRECTION_BOTH
	guidance.grow_vertical = Control.GROW_DIRECTION_BEGIN
	guidance.offset_bottom = -26
	guidance.rotation = 0.008
	current_help = _label(guidance, "", 22, INK)
	current_help.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	key_strip = UiKit.KeyStrip.new()
	key_strip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hud.add_child(key_strip)
	key_strip.anchor_top = 1.0
	key_strip.anchor_bottom = 1.0
	key_strip.offset_left = 34
	key_strip.offset_top = -190
	key_strip.offset_bottom = -106
	key_strip.modulate.a = 0.0
	key_strip.pivot_offset = Vector2(0, 84)
	_pop_word = _label(hud, "", 120, UiKit.HAZARD, "Display")
	_pop_word.add_theme_color_override("font_outline_color", INK)
	_pop_word.add_theme_constant_override("outline_size", 26)
	_pop_word.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.45))
	_pop_word.add_theme_constant_override("shadow_offset_x", 6)
	_pop_word.add_theme_constant_override("shadow_offset_y", 8)
	_pop_word.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_pop_word.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_pop_word.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_pop_word.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	_pop_word.offset_left = -360
	_pop_word.offset_right = 360
	_pop_word.offset_top = -170
	_pop_word.offset_bottom = -10
	_pop_word.pivot_offset = Vector2(360, 80)
	_pop_word.visible = false
	_wipe = ColorRect.new()
	_wipe.color = INK.darkened(0.4)
	_wipe.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_wipe.modulate.a = 0.0
	hud.add_child(_wipe)
	_wipe.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	apply_hud_scale()
	apply_crosshair()

## The in-run HUD at the player's chosen size. 1.0 on the slider is the standard, compact size.
func hud_scale() -> float:
	return HUD_SCALE * settings.ui_scale

func apply_hud_scale() -> void:
	var size := Vector2.ONE * hud_scale()
	hud.get_node("HudCard").scale = size
	punch_clock.scale = size
	key_strip.scale = size
	link_bars.scale = size
	# The bars hang just under the clock, whatever size both are.
	link_bars.offset_top = punch_clock.offset_top + 66.0 * hud_scale() + 10.0
	link_bars.offset_bottom = link_bars.offset_top + 46.0
	guidance.scale = Vector2.ONE * settings.ui_scale

func _style_crosshair(mark) -> void:
	mark.shape = settings.crosshair
	mark.amount = settings.crosshair_size
	mark.color = Settings.CROSSHAIR_COLORS[settings.crosshair_color][1]

func apply_crosshair() -> void:
	_style_crosshair(crosshair)
	crosshair.queue_redraw()

func _build_world_markers() -> void:
	var display: Font = root.theme.get_font("font", "Display")
	# Name badge over the coworker.
	_nametag = Label3D.new()
	_nametag.text = "동료"
	_nametag.font = display
	_nametag.font_size = 72
	_nametag.pixel_size = 0.00045
	_nametag.outline_size = 22
	_nametag.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_nametag.no_depth_test = true
	_nametag.render_priority = 10
	_nametag.visible = false
	session.add_child(_nametag)
	_voice_waves = _nametag.duplicate()
	_voice_waves.name = "VoiceWaves"
	_voice_waves.text = ")))"
	session.add_child(_voice_waves)
	# A keycap that floats over whatever can be used right now.
	_marker = Node3D.new()
	_marker.visible = false
	session.add_child(_marker)
	var cap := MeshInstance3D.new()
	var cap_mesh := BoxMesh.new()
	cap_mesh.size = Vector3(0.07, 0.07, 0.024)
	cap.mesh = cap_mesh
	cap.material_override = _marker_material(Color("#f3f1ea"))
	_marker.add_child(cap)
	var skirt := MeshInstance3D.new()
	var skirt_mesh := BoxMesh.new()
	skirt_mesh.size = Vector3(0.076, 0.076, 0.014)
	skirt.mesh = skirt_mesh
	skirt.position = Vector3(0, -0.006, -0.012)
	skirt.material_override = _marker_material(Color("#5b636b"))
	_marker.add_child(skirt)
	var letter := Label3D.new()
	letter.name = "Letter"
	letter.text = "E"
	letter.font = display
	letter.font_size = 96
	letter.pixel_size = 0.00045
	letter.modulate = INK
	letter.outline_size = 0
	letter.no_depth_test = true
	letter.render_priority = 12
	letter.position = Vector3(0, 0, 0.0125)
	_marker.add_child(letter)
	# A small arrow over the next goal while nothing is in reach.
	_goal = Node3D.new()
	_goal.visible = false
	session.add_child(_goal)
	var arrow := MeshInstance3D.new()
	var cone := CylinderMesh.new()
	cone.top_radius = 0.022
	cone.bottom_radius = 0.0
	cone.height = 0.04
	cone.radial_segments = 4
	arrow.mesh = cone
	arrow.material_override = _marker_material(Color("#ffb347"))
	_goal.add_child(arrow)

func _marker_material(color: Color) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.no_depth_test = true
	material.render_priority = 11
	return material

var _prompt_at := Vector3.ZERO
var _goal_at := Vector3.ZERO

func _hide_world_markers() -> void:
	if _marker != null:
		_marker.visible = false
		_goal.visible = false
		_nametag.visible = false
		_voice_waves.visible = false
		pointer.visible = false
		ping_pointer.visible = false
		for seat in 2:
			if _pings[seat] != null:
				_pings[seat].visible = false
			if _bubbles[seat] != null:
				_bubbles[seat].visible = false
			_ping_left[seat] = 0.0
			_bubble_left[seat] = 0.0
		if gesture_wheel.visible:
			gesture_wheel.close()
		if callout_wheel.visible:
			callout_wheel.close()

func _update_world_markers(delta: float) -> void:
	_update_pings(delta)
	_update_bubbles(delta, _first_person)
	_update_gesture_wheel()
	var bob := sin(_marker_time * 4.0) * 0.008
	_marker.visible = _prompt_at != Vector3.ZERO and screen == "play"
	if _marker.visible:
		_marker.position = _prompt_at + Vector3.UP * (0.09 + bob)
		_marker.look_at(camera.global_position, Vector3.UP, true)
		var press := clampf(sin(_marker_time * 5.0) * 3.0, 0.0, 1.0)
		_marker.scale = Vector3.ONE * (1.0 - press * 0.08)
	_goal.visible = _goal_at != Vector3.ZERO and not _marker.visible and screen == "play"
	if _goal.visible:
		_goal.position = _goal_at + Vector3.UP * (0.12 + bob * 1.5)
		_goal.rotation.y += delta * 2.0
	var remote_visible: bool = session.get("remote_visible") == true and session.get("playing") == true
	var slot: int = int(session.get("slot")) if session.get("slot") != null else 0
	var mate_color := UiKit.ORANGE if slot == 0 else UiKit.TEAL
	_nametag.visible = remote_visible
	_voice_waves.visible = false
	pointer.visible = false
	if not remote_visible:
		return
	var mate: Vector3 = session.get("remote_position")
	_nametag.text = "동료 · 자리 비움" if session.get("coworker_away") == true else "동료"
	_nametag.position = mate + Vector3.UP * 0.17
	_nametag.modulate = mate_color
	_nametag.outline_modulate = Color(0.08, 0.08, 0.08, 0.9)
	# Sound waves beside the badge while the coworker talks.
	var voice = _voice()
	var speaking: bool = voice != null and voice.remote_talking and not voice.coworker_muted
	_voice_waves.visible = speaking
	if speaking:
		var beat := 1.0 + absf(sin(_marker_time * 9.0)) * 0.25
		_voice_waves.position = _nametag.position + camera.global_basis.x * 0.07 + Vector3.UP * 0.004
		_voice_waves.scale = Vector3(beat, beat, beat)
		_voice_waves.modulate = mate_color
		_voice_waves.outline_modulate = _nametag.outline_modulate
	_point_at(pointer, mate + Vector3.UP * 0.1, mate_color)

## Shows `arrow` at the screen edge toward `world` when that spot is off screen.
func _point_at(arrow, world: Vector3, color: Color) -> void:
	var view_size := hud.size
	var behind := camera.is_position_behind(world)
	var spot := Vector2.ZERO
	if not behind:
		spot = camera.unproject_position(world)
		if Rect2(Vector2(40, 40), view_size - Vector2(80, 80)).has_point(spot):
			arrow.visible = false
			return
	var center := view_size / 2.0
	var direction := spot - center
	if behind:
		var local := camera.global_transform.affine_inverse() * world
		direction = Vector2(local.x, -local.y).normalized() * 100.0
		if direction.length() < 0.01:
			direction = Vector2(0, 100)
	var bounds := center - Vector2(70, 70)
	var scale := minf(bounds.x / maxf(absf(direction.x), 0.001), bounds.y / maxf(absf(direction.y), 0.001))
	arrow.target = center + direction * scale
	arrow.angle = direction.angle()
	arrow.color = color
	arrow.visible = true

static func seat_color(seat: int) -> Color:
	return UiKit.TEAL if seat == 0 else UiKit.ORANGE

## A thumbtack pushed in where a player pinged, in their colour, with a ripple and a word over
## it that shows through walls. Each player has one; a new ping moves it.
func show_ping(seat: int, at: Vector3, facing := Vector3.UP) -> void:
	if seat < 0 or seat > 1:
		return
	var pin: Node3D = _pings[seat]
	if pin == null:
		pin = _build_thumbtack(seat_color(seat))
		_pings[seat] = pin
	# The tack stands out of the surface and the ripple lies flat on it, on a desk or a wall alike.
	var up := facing.normalized() if facing.length_squared() > 0.01 else Vector3.UP
	var across := up.cross(Vector3.FORWARD if absf(up.dot(Vector3.FORWARD)) < 0.9 else Vector3.RIGHT).normalized()
	pin.global_transform = Transform3D(Basis(across, up, across.cross(up)), at)
	pin.visible = true
	_ping_left[seat] = PING_SECONDS
	var tack: Node3D = pin.get_node("Tack")
	tack.position.y = 0.09
	var drop := create_tween()
	drop.tween_property(tack, "position:y", 0.0, 0.32).set_trans(Tween.TRANS_BOUNCE).set_ease(Tween.EASE_OUT)
	play_sound("ping")

const PING_SECONDS := 5.0
const SHOT_DIR := "user://screenshots"

## Saves what is on screen now as a PNG under user://screenshots and says so on a slip. The
## slip appears after the capture, so it is never in the picture. Returns the path, or "".
func take_screenshot() -> String:
	var texture := get_viewport().get_texture()
	var image: Image = texture.get_image() if texture != null else null
	if image == null or image.is_empty():
		return ""
	DirAccess.make_dir_recursive_absolute(SHOT_DIR)
	var when := Time.get_datetime_string_from_system().replace(":", "").replace("T", "_")
	var path := SHOT_DIR.path_join("SmallBusiness_%s.png" % when)
	var copy := 2
	while FileAccess.file_exists(path):
		path = SHOT_DIR.path_join("SmallBusiness_%s_%d.png" % [when, copy])
		copy += 1
	if image.save_png(path) != OK:
		photo_slip.pop("스크린샷을 저장하지 못했습니다.")
		return ""
	photo_slip.pop("스크린샷 저장 · 설정 > 기본에서 폴더 열기")
	play_sound("stamp")
	return path
## The in-run HUD is drawn smaller than the menus so the office stays in view.
const HUD_SCALE := 0.74

func _build_thumbtack(color: Color) -> Node3D:
	var pin := Node3D.new()
	pin.name = "Ping"
	session.add_child(pin)
	var tack := Node3D.new()
	tack.name = "Tack"
	pin.add_child(tack)
	var plastic := StandardMaterial3D.new()
	plastic.albedo_color = color
	plastic.roughness = 0.35
	plastic.emission_enabled = true
	plastic.emission = color
	plastic.emission_energy_multiplier = 0.35
	var steel := StandardMaterial3D.new()
	steel.albedo_color = Color("#c9ced3")
	steel.metallic = 0.8
	steel.roughness = 0.3
	for part in [[0.016, 0.016, 0.01, 0.034, plastic], [0.008, 0.011, 0.016, 0.021, plastic], [0.0015, 0.0015, 0.014, 0.007, steel]]:
		var piece := MeshInstance3D.new()
		var cylinder := CylinderMesh.new()
		cylinder.top_radius = part[0]
		cylinder.bottom_radius = part[1]
		cylinder.height = part[2]
		cylinder.radial_segments = 14
		piece.mesh = cylinder
		piece.material_override = part[4]
		piece.position.y = part[3]
		tack.add_child(piece)
	var ring := MeshInstance3D.new()
	ring.name = "Ring"
	var torus := TorusMesh.new()
	torus.inner_radius = 0.02
	torus.outer_radius = 0.026
	torus.rings = 24
	ring.mesh = torus
	var glow := _marker_material(color)
	glow.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	glow.no_depth_test = false
	ring.material_override = glow
	ring.position.y = 0.002
	pin.add_child(ring)
	var word := _nametag.duplicate() as Label3D
	word.name = "Word"
	word.text = "여기!"
	word.visible = true
	word.modulate = color
	word.outline_modulate = Color(0.08, 0.08, 0.08, 0.9)
	word.position.y = 0.075
	word.top_level = true
	pin.add_child(word)
	return pin

func _update_pings(delta: float) -> void:
	var newest := -1
	for seat in 2:
		var pin: Node3D = _pings[seat]
		if pin == null or not pin.visible:
			continue
		_ping_left[seat] -= delta
		if _ping_left[seat] <= 0.0:
			pin.visible = false
			continue
		var age: float = PING_SECONDS - _ping_left[seat]
		var fade := clampf(_ping_left[seat] / 0.6, 0.0, 1.0)
		var ring: MeshInstance3D = pin.get_node("Ring")
		var wave := fmod(age, 1.1) / 1.1
		ring.scale = Vector3.ONE * (1.0 + wave * 2.6)
		(ring.material_override as StandardMaterial3D).albedo_color.a = (1.0 - wave) * 0.8 * fade
		var word: Label3D = pin.get_node("Word")
		word.modulate.a = fade
		word.outline_modulate.a = 0.9 * fade
		# The word always floats straight up, whichever way the tack points.
		word.global_position = pin.global_position + pin.global_basis.y * 0.03 + Vector3.UP * (0.05 + sin(age * 5.0) * 0.004)
		if newest < 0 or _ping_left[seat] > _ping_left[newest]:
			newest = seat
	if newest >= 0:
		_point_at(ping_pointer, _pings[newest].global_position + Vector3.UP * 0.04, seat_color(newest))
	else:
		ping_pointer.visible = false

## A word bubble over a worker while they make a gesture.
func show_gesture(seat: int, kind: int) -> void:
	if seat < 0 or seat > 1 or kind < 0 or kind >= UiKit.GestureWheel.CHOICES.size():
		return
	var bubble: Label3D = _bubbles[seat]
	if bubble == null:
		bubble = _nametag.duplicate() as Label3D
		bubble.name = "Gesture%d" % seat
		bubble.font_size = 96
		session.add_child(bubble)
		_bubbles[seat] = bubble
	bubble.text = UiKit.GestureWheel.CHOICES[kind][0]
	bubble.modulate = seat_color(seat)
	bubble.outline_modulate = Color(0.08, 0.08, 0.08, 0.9)
	_bubble_left[seat] = 1.8
	if seat == int(session.get("slot")):
		_hand_kind = kind
		_hand_t = 0.0
	bubble.scale = Vector3.ONE * 0.2
	var pop := create_tween()
	pop.tween_property(bubble, "scale", Vector3.ONE, 0.25).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	play_sound("gesture")

## A callout: a bubble over the worker who sent it, and for the coworker's callouts a slip on
## screen as well, so it is read even when that worker is out of view.
func show_callout(seat: int, kind: int, incoming: bool) -> void:
	var lines: Array = UiKit.GestureWheel.CALLOUTS
	if seat < 0 or seat > 1 or kind < 0 or kind >= lines.size():
		return
	var bubble: Label3D = _bubbles[seat]
	if bubble == null:
		bubble = _nametag.duplicate() as Label3D
		bubble.name = "Gesture%d" % seat
		bubble.font_size = 96
		session.add_child(bubble)
		_bubbles[seat] = bubble
	bubble.text = lines[kind][0]
	bubble.modulate = seat_color(seat)
	bubble.outline_modulate = Color(0.08, 0.08, 0.08, 0.9)
	_bubble_left[seat] = 2.6
	bubble.scale = Vector3.ONE * 0.2
	var pop := create_tween()
	pop.tween_property(bubble, "scale", Vector3.ONE, 0.25).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	callouts_shown += 1
	if incoming:
		slip.pop("%dP: %s" % [seat + 1, lines[kind][0]])
	play_sound("gesture")

var callouts_shown := 0

func _update_bubbles(delta: float, first_person: bool) -> void:
	var runners: Array = session.get("runners") if session.get("runners") != null else []
	var own: int = int(session.get("slot")) if session.get("slot") != null else -1
	for seat in 2:
		var bubble: Label3D = _bubbles[seat]
		if bubble == null:
			continue
		_bubble_left[seat] -= delta
		var body = runners[seat] if seat < runners.size() else null
		var shown: bool = _bubble_left[seat] > 0.0 and body != null and is_instance_valid(body) and not (seat == own and first_person)
		if seat != own and session.get("remote_visible") != true:
			shown = false
		bubble.visible = shown
		if shown:
			# Above the badge for the coworker, just over the head for your own worker.
			var lift := 0.21 if seat != own else 0.18
			bubble.position = (session.get("remote_position") if seat != own else body.position) + Vector3.UP * (lift + sin(_marker_time * 6.0) * 0.004)
			bubble.modulate.a = clampf(_bubble_left[seat] / 0.3, 0.0, 1.0)

func _prompt_target(prompt: String) -> Vector3:
	if prompt.is_empty():
		return Vector3.ZERO
	if prompt.contains("서랍"):
		return Run.Office.DRAWER_HANDLE
	if prompt.contains("집게 챙기기"):
		return Run.Office.CLIP
	if prompt.contains("판자를 홈에"):
		return Run.Office.BOARD_NOTCH
	if prompt.contains("판자"):
		return Run.Office.BOARD_HANDLE
	if prompt.contains("받침대") or prompt.contains("청소기"):
		return Run.Office.TRAY_HANDLE
	if prompt.contains("버튼"):
		return Run.Office.STOP_BUTTON
	return Vector3.ZERO

## Preview workers stand in the menus: on the box in the lobby, cheering on the shelf after.
func _show_previews(mode: String, count := 0) -> void:
	if mode != _preview_mode and screen != "play":
		_start_blend(1.1)
	if mode != _preview_mode or count != _previews.size():
		var keep := _previews.size()
		if mode != _preview_mode:
			for runner in _previews:
				runner.queue_free()
			_previews.clear()
			keep = 0
		while _previews.size() > count:
			_previews.pop_back().queue_free()
		while _previews.size() < count:
			var slot := _previews.size()
			var runner = Runner.new()
			runner.configure(slot, true)
			session.add_child(runner)
			if mode == "lobby":
				runner.place_at(Run.Office.START + Vector3(-0.15, 0.0, -0.10 + slot * 0.12))
				if slot >= keep and keep > 0:
					# A coworker who just joined drops in from above.
					runner.place_at(Run.Office.START + Vector3(-0.15, 0.35, 0.02))
			else:
				runner.place_at(Vector3(2.02, 0.875, -0.1 + slot * 0.2))
			runner.last_y = runner.position.y
			_previews.append(runner)
	_preview_mode = mode

func _update_previews(delta: float) -> void:
	if _previews.is_empty():
		return
	_preview_jump += delta
	for i in _previews.size():
		var runner = _previews[i]
		var hop := false
		if _preview_mode == "result":
			hop = fmod(_preview_jump + i * 0.55, 1.3) < delta
		runner.move_input(Vector2.ZERO, hop, delta)
		runner.animate_runner(Vector2.ZERO, delta, true)
		var to_camera: Vector3 = camera.global_position - runner.global_position
		runner.body_visual.rotation.y = atan2(-to_camera.x, -to_camera.z)

func _time(seconds: int) -> String:
	return "%02d:%02d" % [floori(seconds / 60.0), seconds % 60]

func update_expedition(progress: Dictionary, at: Vector3, seconds: int, prompt: String, coworker: String, first_person: bool) -> void:
	var milestones := [progress.drawer, progress.checkpoint, progress.turned, progress.fixed, progress.tray, progress.clip, progress.assist, progress.braked, progress.retries]
	if hint_progress != milestones:
		hint_progress = milestones
		hint_age = 0.0
	punch_clock.set_time(_time(seconds))
	objective.text = "선반 위 비상 정지 버튼에 도착"
	var below_desk := at.x < Run.Office.DESK_START or at.y < Run.Office.DESK_TOP - 0.012
	var on_shelf := Run.on_shelf(at)
	var on_quiet_path := at.x > Run.Office.DESK_END and at.z < 0.0
	stage_label.text = "책상 체크포인트"
	stage_label.add_theme_color_override("font_color", Color(INK, 0.6))
	match progress.chase:
		Run.Chase.ARMED:
			stage_label.text = "주의 · 금속판에 오르면 추격 시작"
			stage_label.add_theme_color_override("font_color", UiKit.RED_INK)
		Run.Chase.WARNING:
			stage_label.text = "청소기가 켜집니다! · 높은 선반으로"
			stage_label.add_theme_color_override("font_color", UiKit.RED_INK)
		Run.Chase.PURSUING:
			stage_label.text = "추격 중 · 높은 선반으로!"
			stage_label.add_theme_color_override("font_color", UiKit.RED_INK)
	if below_desk:
		stage_label.text = "책상 아래"
	elif on_shelf:
		stage_label.text = "비상 정지 선반"
	elif on_quiet_path:
		stage_label.text = "초록 판자 길"
	coworker_label.text = coworker
	coworker_label.visible = not coworker.is_empty()
	var path_open: bool = progress.fixed or progress.tray
	checklist.set_items([
		["서랍 열기", progress.drawer],
		["책상 위 체크포인트", progress.checkpoint],
		["길 열기 · 판자나 받침대", path_open],
		["선반에서 비상 정지", false],
	])
	# The chase: hazard tape, a red pulse at the edges and a jolt when it starts.
	var chase: int = progress.chase
	if chase != _last_chase:
		if chase == Run.Chase.WARNING:
			_shake = maxf(_shake, 0.6)
			play_sound("tape")
		_last_chase = chase
	match chase:
		Run.Chase.WARNING:
			hazard.show_text("청소기 출동!")
			_vignette_target = 0.35
		Run.Chase.PURSUING:
			hazard.show_text("추격 중! 높은 선반으로")
			_vignette_target = 0.55
		_:
			hazard.hide_tape()
			_vignette_target = 0.0
	if Input.mouse_mode != Input.MOUSE_MODE_CAPTURED and DisplayServer.get_name() != "headless":
		current_help.text = "클릭하면 시점 조작을 다시 켭니다."
	elif not prompt.is_empty():
		current_help.text = prompt
	elif progress.puller >= 0 and below_desk:
		current_help.text = "서랍을 당기는 중 · 동료가 책 더미에서 잠금을 풀 수 있습니다."
	elif below_desk or not progress.checkpoint:
		if progress.drawer:
			current_help.text = _stage_hint("climb", ["열린 서랍을 딛고 책상에 올라가세요.", "서랍 위에서 다음 발판을 찾으세요.", "책상 가장자리까지 점프하세요.", "서랍 끝에서 앞으로 점프해 책상 위에 착지하세요."])
		else:
			current_help.text = _stage_hint("drawer", ["책상 위로 올라가세요.", "움직일 수 있는 가구를 찾아보세요.", "서랍 손잡이를 살펴보세요.", "책 더미에서 손잡이에 다가가 %s 키를 누르세요." % settings.key_name(&"interact")])
	elif on_shelf:
		current_help.text = "선반 위 비상 정지 버튼에 다가가세요."
	elif on_quiet_path:
		current_help.text = "초록 발판을 따라 선반으로 올라가세요."
	elif progress.chase in [Run.Chase.WARNING, Run.Chase.PURSUING]:
		if at.x <= Run.Office.DESK_END:
			current_help.text = "책상 위는 안전합니다. 동료를 기다리거나 초록 길로 가세요."
		else:
			current_help.text = "받침대를 건너 발판을 딛고 선반으로 올라가세요."
	elif progress.turned and not progress.fixed:
		current_help.text = _stage_hint("notch", ["판자를 고정하세요.", "판자 끝을 살펴보세요.", "초록 판자 끝의 홈을 찾으세요.", "홈에 다가가 %s 키로 고정하세요." % settings.key_name(&"interact")])
	elif not progress.fixed and not progress.tray:
		current_help.text = _stage_hint("route" if progress.clip < 0 else "clip", ["선반으로 갈 길을 여세요.", "두 길 중 하나를 골라 보세요.", "초록 손잡이나 금속 받침대를 살펴보세요.", "손잡이를 돌려 홈에 고정하거나 금속 받침대를 내리세요."])
	else:
		current_help.text = "열린 길을 따라 선반으로 올라가세요."
	# A prompt goes to the keycap under the crosshair; the strip keeps the general hint.
	var acting := not prompt.is_empty() and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED
	# Prompts are written with the default E; show the key this player actually uses.
	var shown := prompt
	if shown.begins_with("E  "):
		shown = settings.key_name(&"interact") + shown.substr(1)
	key_prompt.set_prompt(shown if acting else "")
	guidance.visible = not acting
	_prompt_at = _prompt_target(prompt) if acting else Vector3.ZERO
	_goal_at = Vector3.ZERO
	if not progress.drawer and (settings.detailed_hints or (not completed_run and hint_age >= 30.0)):
		_goal_at = Run.Office.DRAWER_HANDLE
	elif progress.drawer and not progress.checkpoint:
		_goal_at = Run.Office.CHECKPOINT
	elif path_open and not on_shelf:
		_goal_at = Run.Office.STOP_BUTTON
	key_strip.first_person = first_person
	key_strip.queue_redraw()
	_first_person = first_person

func reset_camera(at: Vector3) -> void:
	camera_anchor = at + Vector3.UP * 0.108

func follow(at: Vector3, yaw: float, pitch: float, first_person: bool, delta: float) -> void:
	var head = at + Vector3(0, 0.105, 0)
	camera_anchor = head if camera_anchor.distance_to(head) > 0.34 else camera_anchor.lerp(head, 1.0 - exp(-delta * 25))
	var orientation = Basis.from_euler(Vector3(pitch, yaw, 0), EULER_ORDER_YXZ)
	var proposed = camera_anchor if first_person else camera_anchor + orientation * Vector3(0.115, 0.088, 0.425)
	if not first_person:
		var query = PhysicsRayQueryParameters3D.create(head, proposed, 1)
		var obstruction = session.get_world_3d().direct_space_state.intersect_ray(query)
		if not obstruction.is_empty():
			proposed = obstruction.position.move_toward(head, 0.03)
	if _shake > 0.0:
		var amount: float = _shake * _shake * 0.02 * settings.shake
		proposed += orientation * Vector3(randf_range(-amount, amount), randf_range(-amount, amount), 0.0)
	camera.fov = settings.fov
	camera.global_transform = _blended(Transform3D(orientation, proposed), delta)

## Hold the gesture or callout key to open its wheel; letting go sends what it points at.
## Only one wheel is open at a time.
func _update_gesture_wheel() -> void:
	var captured := Input.mouse_mode == Input.MOUSE_MODE_CAPTURED
	var able: bool = screen == "play" and captured and session.get("suppress_input") != true
	for pair in [[gesture_wheel, &"gesture", callout_wheel], [callout_wheel, &"callout", gesture_wheel]]:
		var wheel = pair[0]
		var holding: bool = able and Input.is_action_pressed(pair[1]) and not pair[2].visible
		if not settings.hold_wheels:
			# Press to open, press again to send; the menu or a lost mouse closes it unsent.
			var pressed := Input.is_action_just_pressed(pair[1])
			holding = able and not pair[2].visible and (wheel.visible != pressed)
			if not able and wheel.visible:
				wheel.close()
				continue
		if holding and not wheel.visible:
			var own: int = int(session.get("slot")) if session.get("slot") != null else 0
			wheel.color = seat_color(own)
			wheel.open()
			play_sound("paper")
		elif not holding and wheel.visible:
			var choice: int = wheel.close()
			if choice >= 0 and able:
				if wheel == gesture_wheel:
					session.send_gesture(choice)
				else:
					session.send_callout(choice)

## The hint strip says something new loudly, then gets out of the way; Tab brings it back.
func _fade_guidance(delta: float, asked: bool) -> void:
	if current_help.text != _help_text:
		_help_text = current_help.text
		_help_age = 0.0
	_help_age += delta
	var shown := asked or _help_age < 7.0 or Input.mouse_mode != Input.MOUSE_MODE_CAPTURED
	guidance.modulate.a = move_toward(guidance.modulate.a, 1.0 if shown else 0.0, delta * (4.0 if shown else 1.5))

## Your own arms in first person while you gesture: blocky sleeves and hands that swing up from
## below the view. Third person shows the whole worker instead.
func _update_hands(delta: float) -> void:
	if _hand_kind < 0:
		if _hands != null:
			_hands.visible = false
		return
	_hand_t += delta
	var length: float = Runner.GestureArms.LENGTH[_hand_kind]
	if _hand_t >= length or not _first_person or screen != "play":
		_hand_kind = -1
		if _hands != null:
			_hands.visible = false
		return
	if _hands == null:
		_hands = _build_hands()
	_hands.visible = true
	var weight := minf(smoothstep(0.0, 0.22, _hand_t), 1.0 - smoothstep(length - 0.3, length, _hand_t))
	var t := _hand_t
	# [pitch up, yaw toward the middle, roll] per arm; the hand pose shows the finger or thumb.
	var right := Vector3.ZERO
	var left := Vector3(-1.2, 0, 0)
	var finger := false
	var thumb := false
	match _hand_kind:
		Runner.GestureArms.Kind.WAVE:
			right = Vector3(0.85, 0.2, sin(t * 11.0) * 0.45)
		Runner.GestureArms.Kind.POINT:
			right = Vector3(0.45, 0.5, 0.0)
			finger = true
		Runner.GestureArms.Kind.THUMBS_UP:
			right = Vector3(0.5, 0.52, 0.0)
			thumb = true
		Runner.GestureArms.Kind.CHEER:
			var pump := sin(t * 10.0) * 0.12
			right = Vector3(0.95 + pump, 0.3, 0.0)
			left = Vector3(0.95 - pump, 0.3, 0.0)
	for side in [1, -1]:
		var arm: Node3D = _hands.get_node("Right" if side == 1 else "Left")
		var pose: Vector3 = right if side == 1 else left
		var lowered := Vector3(-1.2, 0, 0)
		var now := lowered.lerp(pose, weight)
		arm.rotation = Vector3(now.x, now.y * side, now.z * side)
		arm.visible = pose != lowered
	_hands.get_node("Right/Finger").visible = finger
	_hands.get_node("Right/Thumb").visible = thumb

func _build_hands() -> Node3D:
	var rig := Node3D.new()
	rig.name = "FirstPersonArms"
	camera.add_child(rig)
	var own: int = int(session.get("slot")) if session.get("slot") != null else 0
	var skin := StandardMaterial3D.new()
	skin.albedo_color = Color("#e98a63")
	skin.roughness = 0.7
	var shirt := StandardMaterial3D.new()
	shirt.albedo_color = Color("#f3f1ea")
	shirt.roughness = 0.8
	# Worker 2 wears rolled-up sleeves.
	var forearm := shirt if own == 0 else skin
	for side in [1, -1]:
		var shoulder := Node3D.new()
		shoulder.name = "Right" if side == 1 else "Left"
		# The shoulder sits below the view, so only the forearm and hand reach into it.
		shoulder.position = Vector3(side * 0.06, -0.07, 0.0)
		rig.add_child(shoulder)
		_hand_box(shoulder, "Sleeve", Vector3(0.012, 0.012, 0.05), Vector3(0, 0, -0.025), shirt)
		_hand_box(shoulder, "Forearm", Vector3(0.01, 0.01, 0.035), Vector3(0, 0, -0.0675), forearm)
		_hand_box(shoulder, "Hand", Vector3(0.011, 0.013, 0.011), Vector3(0, 0, -0.09), skin)
		if side == 1:
			_hand_box(shoulder, "Finger", Vector3(0.003, 0.003, 0.011), Vector3(-0.003, 0.003, -0.1), skin)
			_hand_box(shoulder, "Thumb", Vector3(0.004, 0.01, 0.004), Vector3(-0.006, 0.01, -0.088), skin)
	return rig

func _hand_box(parent: Node3D, part_name: String, extent: Vector3, at: Vector3, material: Material) -> void:
	var part := MeshInstance3D.new()
	part.name = part_name
	var box := BoxMesh.new()
	box.size = extent
	part.mesh = box
	part.material_override = material
	part.position = at
	part.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(part)
