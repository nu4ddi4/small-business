extends RefCounted

## Game UI pieces drawn in code as office stationery: clipboards, sticky notes, masking tape,
## rubber stamps, keycaps and a ruler slider. Nothing here needs an image file, and every piece
## reads its fonts from the theme types "Display" (chunky headings) and "Hand" (pen writing).

## Inner classes reach the static helpers through this; constants they can use directly.
const UiKit = preload("res://ui_kit.gd")

const PAPER := Color("#f6f1e3")
const PAPER_SHADE := Color("#e7dfca")
const RULE := Color("#b8cbe0")
const MARGIN := Color("#e6a39b")
const INK := Color("#26303a")
const PEN := Color("#24408f")
const RED_INK := Color("#c8372c")
const GREEN_INK := Color("#1d6b57")
const BOARD := Color("#9a6a3e")
const BOARD_DARK := Color("#7a5130")
const METAL := Color("#c6ccd2")
const METAL_DARK := Color("#8d969e")
const NOTE := Color("#ffe17a")
const TAPE := Color(0.95, 0.90, 0.76, 0.86)
const HAZARD := Color("#f6c419")
const TEAL := Color("#3cbcaf")
const ORANGE := Color("#f28a45")

static func box(color: Color, radius := 6, shadow := 0, shadow_offset := Vector2.ZERO, border := 0, border_color := Color.TRANSPARENT) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = color
	style.set_corner_radius_all(radius)
	style.shadow_size = shadow
	style.shadow_offset = shadow_offset
	style.shadow_color = Color(0, 0, 0, 0.32)
	style.set_border_width_all(border)
	style.border_color = border_color
	style.anti_aliasing = true
	return style

## Masking tape with torn ends, centred on `at`.
static func tape(canvas: CanvasItem, at: Vector2, length: float, width: float, angle: float, color := TAPE, seed := 1) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	var points := PackedVector2Array()
	var half := Vector2(length / 2.0, width / 2.0)
	var teeth := 5
	for i in teeth + 1:
		points.append(Vector2(half.x + rng.randf_range(-3, 3), -half.y + width * i / teeth))
	for i in teeth + 1:
		points.append(Vector2(-half.x + rng.randf_range(-3, 3), half.y - width * i / teeth))
	var rotated := PackedVector2Array()
	for point in points:
		rotated.append(at + point.rotated(angle))
	canvas.draw_colored_polygon(rotated, color)
	canvas.draw_line(at + Vector2(-half.x + 4, -half.y + 3).rotated(angle), at + Vector2(half.x - 4, -half.y + 3).rotated(angle), Color(1, 1, 1, 0.25), 2.0)

static func text_width(font: Font, value: String, size: int) -> float:
	return font.get_string_size(value, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x

## Draws `value` centred on `center` with an optional outline.
static func centered(canvas: CanvasItem, font: Font, center: Vector2, value: String, size: int, color: Color, outline := 0, outline_color := Color.BLACK) -> void:
	var width := text_width(font, value, size)
	var baseline := center + Vector2(-width / 2.0, (font.get_ascent(size) - font.get_descent(size)) / 2.0)
	if outline > 0:
		canvas.draw_string_outline(font, baseline, value, HORIZONTAL_ALIGNMENT_LEFT, -1, size, outline, outline_color)
	canvas.draw_string(font, baseline, value, HORIZONTAL_ALIGNMENT_LEFT, -1, size, color)

## A keyboard key: a light cap with a darker skirt, so it reads as something to press.
static func keycap(canvas: CanvasItem, font: Font, rect: Rect2, label: String, size := 20, pressed := 0.0) -> void:
	var drop := 5.0 * (1.0 - pressed)
	box(Color("#5b636b"), 7, 4, Vector2(0, 3)).draw(canvas.get_canvas_item(), Rect2(rect.position + Vector2(0, 5), rect.size))
	box(Color("#f3f1ea"), 7, 0, Vector2.ZERO, 2, Color("#b9bdc2")).draw(canvas.get_canvas_item(), Rect2(rect.position + Vector2(0, 5 - drop), rect.size))
	centered(canvas, font, rect.get_center() + Vector2(0, 5 - drop), label, size, INK)

## Strips a button's own boxes and text colour so a class can draw it as stationery instead.
static func flatten(button: BaseButton) -> void:
	for style in ["normal", "hover", "pressed", "disabled", "focus", "hover_pressed"]:
		button.add_theme_stylebox_override(style, StyleBoxEmpty.new())
	for color in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color", "font_disabled_color", "font_hover_pressed_color"]:
		button.add_theme_color_override(color, Color(0, 0, 0, 0))


## A clipboard with a sheet of ruled paper. Children sit on the paper.
class Clipboard extends PanelContainer:
	var seed := 7

	func _init() -> void:
		var margins := StyleBoxEmpty.new()
		margins.content_margin_left = 74
		margins.content_margin_right = 48
		margins.content_margin_top = 92
		margins.content_margin_bottom = 52
		add_theme_stylebox_override("panel", margins)
		resized.connect(func() -> void:
			pivot_offset = size / 2.0
			queue_redraw()
		)

	func _draw() -> void:
		var ci := get_canvas_item()
		var outer := Rect2(Vector2.ZERO, size)
		UiKit.box(UiKit.BOARD, 20, 22, Vector2(8, 14)).draw(ci, outer)
		var rng := RandomNumberGenerator.new()
		rng.seed = seed
		for i in 14:
			var y := rng.randf_range(10, size.y - 10)
			draw_line(Vector2(14, y), Vector2(size.x - 14, y + rng.randf_range(-6, 6)), Color(UiKit.BOARD_DARK, 0.35), rng.randf_range(1, 3))
		var sheet := Rect2(Vector2(22, 46), size - Vector2(44, 66))
		UiKit.box(UiKit.PAPER_SHADE, 3, 3, Vector2(0, 2)).draw(ci, Rect2(sheet.position + Vector2(5, -3), sheet.size))
		UiKit.box(UiKit.PAPER, 3, 4, Vector2(0, 3)).draw(ci, sheet)
		var line_y := sheet.position.y + 86
		while line_y < sheet.end.y - 12:
			draw_line(Vector2(sheet.position.x + 6, line_y), Vector2(sheet.end.x - 6, line_y), Color(UiKit.RULE, 0.55), 1.5)
			line_y += 34
		draw_line(Vector2(sheet.position.x + 40, sheet.position.y + 4), Vector2(sheet.position.x + 40, sheet.end.y - 4), Color(UiKit.MARGIN, 0.8), 2.0)
		# The clip.
		var clip := Rect2(Vector2(size.x / 2.0 - 92, 12), Vector2(184, 48))
		UiKit.box(UiKit.METAL_DARK, 12, 6, Vector2(0, 4)).draw(ci, clip)
		UiKit.box(UiKit.METAL, 10).draw(ci, clip.grow(-4))
		draw_line(clip.position + Vector2(14, 12), Vector2(clip.end.x - 14, clip.position.y + 12), Color(1, 1, 1, 0.7), 3.0)
		var lever := Rect2(Vector2(size.x / 2.0 - 58, 0), Vector2(116, 24))
		UiKit.box(UiKit.METAL_DARK, 9).draw(ci, lever)
		draw_circle(Vector2(size.x / 2.0, 12), 6, Color("#4d555c"))


## A sticky note held by a strip of tape.
class StickyNote extends PanelContainer:
	var color := Color("#ffe17a")
	var tape_seed := 3

	func _init() -> void:
		var margins := StyleBoxEmpty.new()
		margins.content_margin_left = 22
		margins.content_margin_right = 22
		margins.content_margin_top = 30
		margins.content_margin_bottom = 22
		add_theme_stylebox_override("panel", margins)
		resized.connect(func() -> void:
			pivot_offset = Vector2(size.x / 2.0, 0)
			queue_redraw()
		)

	func _draw() -> void:
		var ci := get_canvas_item()
		UiKit.box(color, 2, 10, Vector2(4, 8)).draw(ci, Rect2(Vector2.ZERO, size))
		# A darker band where the glue strip is, and a lifted corner.
		draw_rect(Rect2(0, 0, size.x, 16), Color(color.darkened(0.08), 0.6))
		var corner := PackedVector2Array([Vector2(size.x - 30, size.y), Vector2(size.x, size.y - 30), Vector2(size.x, size.y)])
		draw_colored_polygon(corner, Color(0, 0, 0, 0.10))
		draw_colored_polygon(PackedVector2Array([Vector2(size.x - 30, size.y), Vector2(size.x, size.y - 30), Vector2(size.x - 24, size.y - 24)]), color.lightened(0.25))
		UiKit.tape(self, Vector2(size.x / 2.0, 2), 110, 30, -0.04, UiKit.TAPE, tape_seed)


## A rubber stamp button. `solid` stamps are the main action on a screen; outline stamps are
## the alternatives. The button keeps its `text`, but draws it in its own stamp style.
class Stamp extends Button:
	var ink := Color("#1d6b57")
	var solid := true
	var font_size := 26:
		set(value):
			font_size = value
			if is_inside_tree():
				add_theme_font_size_override("font_size", value)
			queue_redraw()
	var tilt := 0.0
	var _hover := 0.0
	var _press := 0.0

	func _init() -> void:
		UiKit.flatten(self)
		custom_minimum_size.y = 60
		mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND

	func _ready() -> void:
		tilt = deg_to_rad(float(absi(text.hash()) % 40 - 20) / 10.0)

	func _notification(what: int) -> void:
		if what == NOTIFICATION_ENTER_TREE:
			add_theme_font_override("font", get_theme_font("font", "Display"))
			add_theme_font_size_override("font_size", font_size)
			var pad := StyleBoxEmpty.new()
			pad.content_margin_left = 26
			pad.content_margin_right = 26
			add_theme_stylebox_override("normal", pad)

	func _process(delta: float) -> void:
		var hover := 1.0 if (is_hovered() or has_focus()) and not disabled else 0.0
		var mode := get_draw_mode()
		var press := 1.0 if mode == DRAW_PRESSED or mode == DRAW_HOVER_PRESSED else 0.0
		var before := _hover + _press
		_hover = move_toward(_hover, hover, delta * 9.0)
		_press = move_toward(_press, press, delta * 16.0)
		if not is_equal_approx(before, _hover + _press):
			queue_redraw()

	func _draw() -> void:
		var ci := get_canvas_item()
		var grow := 1.0 + 0.05 * _hover - 0.07 * _press
		draw_set_transform(size / 2.0, tilt * (1.0 + _hover * 0.6), Vector2(grow, grow))
		var rect := Rect2(-size / 2.0 + Vector2(5, 5), size - Vector2(10, 10))
		var color := ink if not disabled else ink.lerp(UiKit.PAPER, 0.5)
		if solid:
			UiKit.box(color, 8).draw(ci, rect)
			var inner: StyleBoxFlat = UiKit.box(Color.TRANSPARENT, 5, 0, Vector2.ZERO, 2, Color(UiKit.PAPER, 0.55))
			inner.draw(ci, rect.grow(-6))
			# Worn rubber: flecks where the ink did not take.
			var rng := RandomNumberGenerator.new()
			rng.seed = text.hash()
			for i in 22:
				draw_circle(Vector2(rng.randf_range(rect.position.x, rect.end.x), rng.randf_range(rect.position.y, rect.end.y)), rng.randf_range(0.8, 2.2), Color(UiKit.PAPER, 0.22))
		else:
			UiKit.box(Color(color, 0.06 + 0.08 * _hover), 8, 0, Vector2.ZERO, 3, color).draw(ci, rect)
			UiKit.box(Color.TRANSPARENT, 5, 0, Vector2.ZERO, 1, Color(color, 0.7)).draw(ci, rect.grow(-6))
		var label_color: Color = UiKit.PAPER if solid else color
		UiKit.centered(self, get_theme_font("font", "Display"), Vector2.ZERO, text, font_size, label_color)
		draw_set_transform(Vector2.ZERO)


## A pen-written link for minor actions.
class PenLink extends Button:
	var ink := Color("#24408f")
	var font_size := 24:
		set(value):
			font_size = value
			if is_inside_tree():
				add_theme_font_size_override("font_size", value)
			queue_redraw()

	func _init() -> void:
		UiKit.flatten(self)
		custom_minimum_size.y = 34
		mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		mouse_entered.connect(queue_redraw)
		mouse_exited.connect(queue_redraw)

	func _notification(what: int) -> void:
		# Button measures its own text, so it must measure it in the pen font it is drawn with.
		if what == NOTIFICATION_ENTER_TREE:
			add_theme_font_override("font", get_theme_font("font", "Hand"))
			add_theme_font_size_override("font_size", font_size)
			var pad := StyleBoxEmpty.new()
			pad.content_margin_left = 6
			pad.content_margin_right = 10
			add_theme_stylebox_override("normal", pad)

	func _draw() -> void:
		var font := get_theme_font("font", "Hand")
		var baseline := Vector2(4, size.y / 2.0 + (font.get_ascent(font_size) - font.get_descent(font_size)) / 2.0)
		var lift := -2.0 if is_hovered() else 0.0
		draw_string(font, baseline + Vector2(0, lift), text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, ink)
		if is_hovered() or has_focus():
			var width := minf(size.x - 6, font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x)
			var points := PackedVector2Array()
			for i in 13:
				points.append(Vector2(4 + width * i / 12.0, baseline.y + 5 + sin(i * 1.7) * 1.6))
			draw_polyline(points, ink, 2.0, true)


## A pen-drawn tick box (the "show key" toggle).
class PenCheck extends CheckButton:
	var font_size := 22
	## Off where the text may run into an empty neighbour, as in the controls grid.
	var fit_text := true

	func _init() -> void:
		UiKit.flatten(self)
		var blank := ImageTexture.create_from_image(Image.create(1, 1, false, Image.FORMAT_RGBA8))
		for icon in ["checked", "unchecked", "checked_disabled", "unchecked_disabled", "checked_mirrored", "unchecked_mirrored"]:
			add_theme_icon_override(icon, blank)
		custom_minimum_size = Vector2(96, 32)
		mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		toggled.connect(func(_on: bool) -> void: queue_redraw())

	## Measured in the hand font it is drawn in, so two checks on one line do not overlap.
	func _notification(what: int) -> void:
		if what == NOTIFICATION_THEME_CHANGED and fit_text:
			var font := get_theme_font("font", "Hand")
			custom_minimum_size.x = maxf(96.0, 38.0 + font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x)

	func _draw() -> void:
		var font := get_theme_font("font", "Hand")
		var square := Rect2(Vector2(4, size.y / 2.0 - 10), Vector2(20, 20))
		draw_rect(square, UiKit.PEN, false, 2.0)
		if button_pressed:
			draw_polyline(PackedVector2Array([square.position + Vector2(3, 10), square.position + Vector2(9, 17), square.position + Vector2(24, -4)]), UiKit.RED_INK, 3.0, true)
		draw_string(font, Vector2(32, size.y / 2.0 + 8), text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, UiKit.PEN)


## A ruler with a binder clip as the handle.
class RulerSlider extends HSlider:
	func _init() -> void:
		for style in ["slider", "grabber_area", "grabber_area_highlight"]:
			add_theme_stylebox_override(style, StyleBoxEmpty.new())
		var blank := ImageTexture.create_from_image(Image.create(30, 40, false, Image.FORMAT_RGBA8))
		for icon in ["grabber", "grabber_highlight", "grabber_disabled", "tick"]:
			add_theme_icon_override(icon, blank)
		custom_minimum_size = Vector2(220, 46)
		value_changed.connect(func(_value: float) -> void: queue_redraw())
		mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND

	func _draw() -> void:
		var ci := get_canvas_item()
		var track := Rect2(Vector2(0, size.y / 2.0 - 10), Vector2(size.x, 20))
		UiKit.box(Color("#e9d9a8"), 3, 2, Vector2(0, 2), 1, Color("#b89c5a")).draw(ci, track)
		var marks := 40
		for i in marks + 1:
			var x := 6 + (size.x - 12) * i / marks
			var long := 9.0 if i % 5 == 0 else 5.0
			draw_line(Vector2(x, track.position.y), Vector2(x, track.position.y + long), Color(UiKit.INK, 0.7), 1.2)
		var t := (value - min_value) / maxf(0.0001, max_value - min_value)
		var x := 6 + (size.x - 12) * t
		# Binder clip: a dark body and two silver wire handles.
		var clip := Rect2(Vector2(x - 11, track.position.y - 6), Vector2(22, 32))
		UiKit.box(Color("#2b2f33"), 4, 3, Vector2(0, 2)).draw(ci, clip)
		draw_line(Vector2(x - 6, clip.position.y), Vector2(x - 9, clip.position.y - 12), UiKit.METAL, 2.5)
		draw_line(Vector2(x + 6, clip.position.y), Vector2(x + 9, clip.position.y - 12), UiKit.METAL, 2.5)
		draw_line(Vector2(x - 9, clip.position.y - 12), Vector2(x + 9, clip.position.y - 12), UiKit.METAL, 2.5)


## The to-do list on the HUD's sticky note. Finished lines get a red pen stroke.
class Checklist extends Control:
	var items: Array = []  # [text, done]
	var current := -1
	var _strike: Array = []
	var font_size := 25
	var on_check: Callable

	func set_items(next: Array) -> void:
		while _strike.size() < next.size():
			_strike.append(0.0)
		for i in next.size():
			var was_done: bool = i < items.size() and items[i][1]
			if next[i][1] and not was_done and on_check.is_valid() and not items.is_empty():
				on_check.call()
			if not next[i][1]:
				_strike[i] = 0.0
		var grew := next.size() != items.size()
		items = next
		if grew:
			update_minimum_size()
		current = -1
		for i in items.size():
			if not items[i][1]:
				current = i
				break
		queue_redraw()

	func _get_minimum_size() -> Vector2:
		return Vector2(250, items.size() * 34 + 4)

	func _process(delta: float) -> void:
		var moving := false
		for i in items.size():
			if items[i][1] and _strike[i] < 1.0:
				_strike[i] = minf(1.0, _strike[i] + delta * 2.6)
				moving = true
		if moving or current >= 0:
			queue_redraw()

	func _draw() -> void:
		var font := get_theme_font("font", "Hand")
		var bob := sin(Time.get_ticks_msec() / 220.0) * 3.0
		for i in items.size():
			var y := 4 + i * 34
			var done: bool = items[i][1]
			var color: Color = Color(UiKit.INK, 0.55) if done else UiKit.INK
			var box_rect := Rect2(Vector2(24, y + 6), Vector2(18, 18))
			draw_rect(box_rect, Color(UiKit.INK, 0.8), false, 2.0)
			if done and _strike[i] > 0.2:
				draw_polyline(PackedVector2Array([box_rect.position + Vector2(2, 9), box_rect.position + Vector2(8, 16), box_rect.position + Vector2(22, -5)]), UiKit.RED_INK, 3.0, true)
			var text: String = items[i][0]
			draw_string(font, Vector2(52, y + 24), text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, color)
			if done:
				var width: float = font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x * _strike[i]
				draw_line(Vector2(48, y + 16), Vector2(52 + width, y + 14), Color(UiKit.RED_INK, 0.85), 3.0, true)
			if i == current:
				var tip := Vector2(2 + bob, y + 15)
				draw_polyline(PackedVector2Array([tip + Vector2(-2, -7), tip + Vector2(14, 0), tip + Vector2(-2, 7)]), UiKit.RED_INK, 3.0, true)


## The punch-clock style timer.
class PunchClock extends Control:
	var text := "00:00"

	func _get_minimum_size() -> Vector2:
		return Vector2(150, 64)

	func set_time(value: String) -> void:
		if value != text:
			text = value
			queue_redraw()

	func _draw() -> void:
		var ci := get_canvas_item()
		UiKit.box(Color("#d9d4c5"), 10, 8, Vector2(3, 6), 2, Color("#9e9886")).draw(ci, Rect2(Vector2.ZERO, size))
		var screen := Rect2(Vector2(12, 12), size - Vector2(24, 24))
		UiKit.box(Color("#9fb48a"), 4, 0, Vector2.ZERO, 2, Color("#56664a")).draw(ci, screen)
		var font := get_theme_font("font", "Display")
		UiKit.centered(self, font, screen.get_center() + Vector2(2, 2), "88:88", 32, Color(0.2, 0.28, 0.16, 0.12))
		UiKit.centered(self, font, screen.get_center() + Vector2(2, 2), text, 32, Color("#22301c"))


## Black-and-yellow hazard tape that slaps across the top of the screen during a chase.
class HazardTape extends Control:
	var text := ""
	var shown := false
	var _t := 0.0
	var _flash := 0.0

	func show_text(value: String) -> void:
		if not shown or value != text:
			_flash = 1.0
		text = value
		shown = true

	func hide_tape() -> void:
		shown = false

	func _process(delta: float) -> void:
		var target := 1.0 if shown else 0.0
		if not is_equal_approx(_t, target) or _flash > 0.0 or shown:
			_t = move_toward(_t, target, delta * (3.2 if shown else 4.0))
			_flash = maxf(0.0, _flash - delta * 2.0)
			queue_redraw()
		visible = _t > 0.0

	func _draw() -> void:
		var eased := 1.0 - pow(1.0 - _t, 3.0)
		var overshoot := sin(_t * PI) * 0.06 if shown else 0.0
		var center := Vector2(size.x / 2.0, 70)
		var angle := -0.035
		var width := size.x + 200.0
		var height := 58.0
		var offset := Vector2(-(1.0 - eased) * width, 0) if shown else Vector2(0, -(1.0 - eased) * 140.0)
		draw_set_transform(center + offset, angle + overshoot, Vector2.ONE)
		draw_rect(Rect2(-width / 2.0, -height / 2.0 + 6, width, height), Color(0, 0, 0, 0.25))
		draw_rect(Rect2(-width / 2.0, -height / 2.0, width, height), UiKit.HAZARD)
		var stripe := 46.0
		var x := -width / 2.0 - fmod(Time.get_ticks_msec() / 12.0, stripe * 2.0)
		while x < width / 2.0:
			var poly := PackedVector2Array([Vector2(x, -height / 2.0), Vector2(x + stripe, -height / 2.0), Vector2(x + stripe - 26, height / 2.0), Vector2(x - 26, height / 2.0)])
			var clipped := Geometry2D.intersect_polygons(poly, PackedVector2Array([Vector2(-width / 2.0, -height / 2.0), Vector2(width / 2.0, -height / 2.0), Vector2(width / 2.0, height / 2.0), Vector2(-width / 2.0, height / 2.0)]))
			for part in clipped:
				draw_colored_polygon(part, Color("#1d1d1b"))
			x += stripe * 2.0
		var font := get_theme_font("font", "Display")
		var label_width: float = UiKit.text_width(font, text, 34) + 60
		var plate := Rect2(-label_width / 2.0, -height / 2.0 + 5, label_width, height - 10)
		draw_rect(plate, UiKit.HAZARD.lerp(Color.WHITE, _flash * 0.7))
		draw_rect(plate, Color("#1d1d1b"), false, 3.0)
		UiKit.centered(self, font, Vector2(0, 1), text, 34, Color("#1d1d1b"))
		draw_set_transform(Vector2.ZERO)


## A paper slip that drops in for short notices.
class Slip extends Control:
	var text := ""
	var _t := 0.0
	var _left := 0.0

	func pop(value: String, seconds := 2.6) -> void:
		text = value
		_left = seconds
		_t = 0.0
		visible = true

	func _process(delta: float) -> void:
		if _left > 0.0:
			_left -= delta
			_t = minf(1.0, _t + delta * 5.0)
		else:
			_t = maxf(0.0, _t - delta * 4.0)
		visible = _t > 0.0
		if visible:
			queue_redraw()

	func _draw() -> void:
		var font := get_theme_font("font", "Hand")
		var width: float = UiKit.text_width(font, text, 28) + 70
		var bounce := 1.0 - pow(1.0 - _t, 3.0) + sin(_t * PI) * 0.12
		var center := Vector2(size.x / 2.0, -40 + 120 * bounce)
		draw_set_transform(center, 0.025, Vector2.ONE)
		var rect := Rect2(-width / 2.0, -26, width, 54)
		UiKit.box(UiKit.PAPER, 2, 8, Vector2(3, 6)).draw(get_canvas_item(), rect)
		UiKit.tape(self, Vector2(-width / 2.0 + 10, -22), 60, 22, -0.5, UiKit.TAPE, 5)
		UiKit.tape(self, Vector2(width / 2.0 - 10, -22), 60, 22, 0.5, UiKit.TAPE, 9)
		UiKit.centered(self, font, Vector2(0, 1), text, 28, UiKit.INK)
		draw_set_transform(Vector2.ZERO)


## The "SMALL BUSINESS" logo punched on label-maker tape.
class LogoTape extends Control:
	func _get_minimum_size() -> Vector2:
		return Vector2(500, 200)

	func _draw() -> void:
		var font := get_theme_font("font", "Display")
		_strip(font, Vector2(20, 22), "SMALL", -0.05, Color("#1f3b73"), 78)
		_strip(font, Vector2(46, 110), "BUSINESS", 0.03, Color("#c8372c"), 64)

	func _strip(font: Font, at: Vector2, word: String, angle: float, color: Color, size_px: int) -> void:
		var spacing := size_px * 0.74
		var width := spacing * word.length() + 50
		draw_set_transform(at, angle, Vector2.ONE)
		var rect := Rect2(Vector2.ZERO, Vector2(width, size_px * 1.08))
		UiKit.box(color, 6, 12, Vector2(6, 10)).draw(get_canvas_item(), rect)
		draw_line(Vector2(8, 6), Vector2(width - 8, 6), Color(1, 1, 1, 0.18), 3.0)
		for i in word.length():
			var letter := word[i]
			var jitter := Vector2(0, sin(i * 2.3) * 3.0)
			var center := Vector2(25 + spacing * (i + 0.5), rect.size.y / 2.0) + jitter
			UiKit.centered(self, font, center + Vector2(2, 3), letter, size_px, color.darkened(0.35))
			UiKit.centered(self, font, center, letter, size_px, Color("#f8f6ef"))
		draw_set_transform(Vector2.ZERO)


## The keys the game uses, drawn as keycaps with a pen caption under each.
class KeyStrip extends Control:
	## [label, caption] pairs; the view fills them from the key bindings. The camera key is third
	## from the end and its caption says which view it switches to.
	var keys := [["W A S D", "이동"], ["Space", "점프"], ["E", "조작"], ["V", "시점"], ["Esc", "메뉴"]]
	var first_person := false

	func _get_minimum_size() -> Vector2:
		return Vector2(560, 84)

	func _draw() -> void:
		var display := get_theme_font("font", "Display")
		var hand := get_theme_font("font", "Hand")
		var x := 0.0
		for index in keys.size():
			var key: Array = keys[index]
			var width := maxf(48.0, UiKit.text_width(display, key[0], 18) + 26)
			UiKit.keycap(self, display, Rect2(Vector2(x, 0), Vector2(width, 40)), key[0], 18)
			var caption: String = key[1]
			if caption == "시점":
				caption = "3인칭" if first_person else "1인칭"
			UiKit.centered(self, hand, Vector2(x + width / 2.0, 66), caption, 24, Color("#f8f6ef"), 6, Color(0, 0, 0, 0.55))
			x += width + 18


## Below the crosshair: the key to press and what it does.
class KeyPrompt extends Control:
	var key := ""
	var action := ""
	var _t := 0.0

	func set_prompt(value: String) -> void:
		var parts := value.split("  ", false, 1)
		if parts.size() == 2 and parts[0].length() <= 10:
			key = parts[0]
			action = parts[1]
		else:
			key = ""
			action = value

	func _process(delta: float) -> void:
		var target := 0.0 if action.is_empty() else 1.0
		_t = move_toward(_t, target, delta * 8.0)
		visible = _t > 0.0
		if visible:
			queue_redraw()

	func _draw() -> void:
		var display := get_theme_font("font", "Display")
		var scale := 0.85 + 0.15 * _t
		var press := clampf(sin(Time.get_ticks_msec() / 260.0) * 2.0, 0.0, 1.0)
		draw_set_transform(size / 2.0, 0.0, Vector2(scale, scale))
		var label_width: float = UiKit.text_width(display, action, 28)
		var key_width := maxf(56.0, UiKit.text_width(display, key, 26) + 28) if not key.is_empty() else 0.0
		var total := key_width + 16 + label_width
		var x := -total / 2.0
		var fade := Color(1, 1, 1, _t)
		if not key.is_empty():
			UiKit.keycap(self, display, Rect2(Vector2(x, -26), Vector2(key_width, 46)), key, 26, press)
			x += key_width + 16
		var baseline := Vector2(x, (display.get_ascent(28) - display.get_descent(28)) / 2.0)
		draw_string_outline(display, baseline, action, HORIZONTAL_ALIGNMENT_LEFT, -1, 28, 10, Color(0, 0, 0, 0.6 * _t))
		draw_string(display, baseline, action, HORIZONTAL_ALIGNMENT_LEFT, -1, 28, Color(Color("#fff8e6"), _t))
		draw_set_transform(Vector2.ZERO)


## Edge arrow that points at the coworker when they are off screen.
class Pointer extends Control:
	var target := Vector2.ZERO
	var angle := 0.0
	var color := Color("#f28a45")
	var label := "동료"

	func _draw() -> void:
		var hand := get_theme_font("font", "Hand")
		var pulse := 1.0 + sin(Time.get_ticks_msec() / 160.0) * 0.08
		draw_set_transform(target, angle, Vector2(pulse, pulse))
		draw_colored_polygon(PackedVector2Array([Vector2(26, 0), Vector2(-12, -18), Vector2(-4, 0), Vector2(-12, 18)]), Color(0, 0, 0, 0.35))
		draw_colored_polygon(PackedVector2Array([Vector2(22, -2), Vector2(-14, -20), Vector2(-6, -2), Vector2(-14, 16)]), color)
		draw_set_transform(target - Vector2.from_angle(angle) * 38.0, 0.0, Vector2.ONE)
		UiKit.centered(self, hand, Vector2.ZERO, label, 24, color, 6, Color(0, 0, 0, 0.6))
		draw_set_transform(Vector2.ZERO)

	func _process(_delta: float) -> void:
		if visible:
			queue_redraw()


## A rubber stamp mark that slams onto the result sheet.
class StampMark extends Control:
	var text := "업무 완료"
	var color := Color("#c8372c")
	var _t := 0.0
	var landed := false
	var on_land: Callable

	func slam() -> void:
		_t = 0.0
		landed = false

	func _process(delta: float) -> void:
		if _t < 1.0:
			_t = minf(1.0, _t + delta * 3.2)
			if _t >= 0.55 and not landed:
				landed = true
				if on_land.is_valid():
					on_land.call()
			queue_redraw()

	func _draw() -> void:
		if _t < 0.25:
			return
		var k := clampf((_t - 0.25) / 0.3, 0.0, 1.0)
		var scale := lerpf(2.6, 1.0, k * k)
		var alpha := clampf(k * 1.4, 0.0, 0.9)
		draw_set_transform(size / 2.0, -0.21, Vector2(scale, scale))
		var ink := Color(color, alpha)
		draw_arc(Vector2.ZERO, 86, 0, TAU, 64, ink, 7.0, true)
		draw_arc(Vector2.ZERO, 74, 0, TAU, 64, ink, 2.5, true)
		var font := get_theme_font("font", "Display")
		UiKit.centered(self, font, Vector2(0, -4), text, 34, ink)
		UiKit.centered(self, font, Vector2(0, 38), "SMALL BUSINESS", 13, ink)
		draw_set_transform(Vector2.ZERO)


## A torn strip of paper held by two pieces of tape, for the guidance line.
class Strip extends PanelContainer:
	func _init() -> void:
		var margins := StyleBoxEmpty.new()
		margins.content_margin_left = 34
		margins.content_margin_right = 34
		margins.content_margin_top = 10
		margins.content_margin_bottom = 12
		add_theme_stylebox_override("panel", margins)
		resized.connect(queue_redraw)

	func _draw() -> void:
		var rng := RandomNumberGenerator.new()
		rng.seed = 11
		var points := PackedVector2Array([Vector2(0, 0), Vector2(size.x, 2)])
		var steps := 18
		for i in steps + 1:
			points.append(Vector2(size.x - size.x * i / steps, size.y + rng.randf_range(-3, 2)))
		draw_colored_polygon(PackedVector2Array(Array(points).map(func(p): return p + Vector2(3, 6))), Color(0, 0, 0, 0.25))
		draw_colored_polygon(points, UiKit.PAPER)
		UiKit.tape(self, Vector2(8, 6), 50, 20, -0.7, UiKit.TAPE, 4)
		UiKit.tape(self, Vector2(size.x - 8, 6), 50, 20, 0.7, UiKit.TAPE, 8)


## The voice intercom in the corner: a speaker grille whose slots light up with the microphone,
## a lamp that glows while sending, how to talk, and sound waves while the coworker speaks.
class Intercom extends Control:
	enum Mode { OFF, PUSH, AUTO }
	var mode: int = Mode.PUSH
	var muted := false
	var sending := false
	var level := 0.0
	var coworker := false
	## The coworker is muted on this computer: the speaker cone gets a red cross.
	var mate_muted := false
	var mate_color := UiKit.ORANGE
	var talk_key := "T"
	var mute_key := "M"
	## Press once to start talking and again to stop, instead of holding the key.
	var talk_toggle := false
	var _t := 0.0
	var _waves := 0.0

	func _get_minimum_size() -> Vector2:
		return Vector2(262, 92)

	func _process(delta: float) -> void:
		_t += delta
		_waves = move_toward(_waves, 1.0 if coworker else 0.0, delta * 6.0)
		if visible:
			queue_redraw()

	func _draw() -> void:
		var ci := get_canvas_item()
		var display := get_theme_font("font", "Display")
		var hand := get_theme_font("font", "Hand")
		UiKit.box(Color("#d9d4c5"), 14, 8, Vector2(3, 6), 2, Color("#9e9886")).draw(ci, Rect2(Vector2.ZERO, size))
		# Speaker grille: slots light from the bottom with the microphone level.
		var grille := Rect2(Vector2(12, 12), Vector2(58, size.y - 24))
		UiKit.box(Color("#3a4046"), 8, 0, Vector2.ZERO, 2, Color("#23282c")).draw(ci, grille)
		var slots := 5
		var lit := 0 if muted or mode == Mode.OFF else int(round(clampf(sqrt(level / 0.5), 0.0, 1.0) * slots))
		for i in slots:
			var y := grille.end.y - 10 - i * (grille.size.y - 16) / (slots - 1)
			var on := i < lit
			var glow := Color("#8fe07a") if i < 3 else (Color("#f6c419") if i < 4 else Color("#ef6b4a"))
			draw_line(Vector2(grille.position.x + 10, y), Vector2(grille.end.x - 10, y), glow if on else Color("#5b636b"), 5.0, true)
		if muted:
			draw_line(grille.position + Vector2(4, 4), grille.end - Vector2(4, 4), UiKit.RED_INK, 6.0, true)
		# Lamp: green while sending.
		var lamp := Vector2(grille.end.x + 16, 22)
		draw_circle(lamp, 8, Color("#2b2f33"))
		var lamp_on := sending and not muted
		draw_circle(lamp, 6, Color("#7cf06a") if lamp_on else Color("#56664a"))
		if lamp_on:
			draw_circle(lamp, 11 + sin(_t * 12.0) * 1.5, Color(0.5, 1.0, 0.4, 0.25))
		# How to talk.
		var x := grille.end.x + 32
		var line := 32.0
		if muted:
			draw_string(hand, Vector2(x, line), "마이크 꺼짐", HORIZONTAL_ALIGNMENT_LEFT, -1, 22, UiKit.RED_INK)
			var mute_width := maxf(32.0, UiKit.text_width(display, mute_key, 16) + 14)
			UiKit.keycap(self, display, Rect2(Vector2(size.x - 12 - mute_width, 8), Vector2(mute_width, 28)), mute_key, 16)
		else:
			match mode:
				Mode.PUSH:
					var talk_width := maxf(32.0, UiKit.text_width(display, talk_key, 16) + 14)
					UiKit.keycap(self, display, Rect2(Vector2(x, 8), Vector2(talk_width, 28)), talk_key, 16, 1.0 if sending else 0.0)
					draw_string(hand, Vector2(x + talk_width + 8, line), "눌러 켜고 끄기" if talk_toggle else "누르고 말하기", HORIZONTAL_ALIGNMENT_LEFT, -1, 21, UiKit.INK)
				Mode.AUTO:
					draw_string(hand, Vector2(x, line), "말하면 전송", HORIZONTAL_ALIGNMENT_LEFT, -1, 22, UiKit.INK)
				Mode.OFF:
					draw_string(hand, Vector2(x, line), "음성 꺼짐", HORIZONTAL_ALIGNMENT_LEFT, -1, 22, Color(UiKit.INK, 0.5))
		# The coworker's voice: waves out of a little speaker cone.
		var mouth := Vector2(x + 8, size.y - 24)
		var cone_color := Color(mate_color, 0.35 + 0.65 * _waves)
		draw_colored_polygon(PackedVector2Array([mouth + Vector2(-8, -5), mouth + Vector2(-2, -5), mouth + Vector2(6, -11), mouth + Vector2(6, 11), mouth + Vector2(-2, 5), mouth + Vector2(-8, 5)]), cone_color)
		for i in 3:
			var phase := fmod(_t * 2.4 + i / 3.0, 1.0)
			var radius := 10.0 + i * 7.0 + phase * 3.0
			var alpha := _waves * (1.0 - phase * 0.6)
			if alpha > 0.02:
				draw_arc(mouth + Vector2(4, 0), radius, -0.8, 0.8, 10, Color(mate_color, alpha), 3.0, true)
		if mate_muted:
			draw_line(mouth + Vector2(-10, -12), mouth + Vector2(14, 12), UiKit.RED_INK, 4.0, true)
			draw_line(mouth + Vector2(-10, 12), mouth + Vector2(14, -12), UiKit.RED_INK, 4.0, true)
			draw_string(hand, Vector2(x + 44, size.y - 16), "동료 음소거", HORIZONTAL_ALIGNMENT_LEFT, -1, 21, UiKit.RED_INK)
		else:
			draw_string(hand, Vector2(x + 44, size.y - 16), "동료", HORIZONTAL_ALIGNMENT_LEFT, -1, 21, Color(UiKit.INK, 0.45 + 0.55 * _waves))


## A needle level meter for the microphone, with a red pen mark where voice detection starts.
class VuMeter extends Control:
	var level := 0.0
	var threshold := 0.05
	var show_threshold := true
	var _needle := 0.0
	var _speed := 0.0

	func _get_minimum_size() -> Vector2:
		return Vector2(250, 118)

	static func position_of(value: float) -> float:
		return clampf(sqrt(maxf(value, 0.0) / 0.5), 0.0, 1.0)

	func _process(delta: float) -> void:
		# A damped spring, so the needle swings and settles like a real one.
		var target := position_of(level)
		_speed += (target - _needle) * 90.0 * delta
		_speed *= exp(-delta * 11.0)
		_needle = clampf(_needle + _speed * delta, -0.02, 1.04)
		if visible:
			queue_redraw()

	func _draw() -> void:
		var ci := get_canvas_item()
		var display := get_theme_font("font", "Display")
		var hand := get_theme_font("font", "Hand")
		UiKit.box(Color("#2b2f33"), 12, 6, Vector2(2, 5)).draw(ci, Rect2(Vector2.ZERO, size))
		var face := Rect2(Vector2(10, 10), size - Vector2(20, 20))
		UiKit.box(Color("#f3ead0"), 8, 0, Vector2.ZERO, 2, Color("#b89c5a")).draw(ci, face)
		var pivot := Vector2(size.x / 2.0, face.end.y - 8)
		var radius := face.size.y - 4
		var start := -PI / 2.0 - 1.05
		var span := 2.1
		var angle_at := func(t: float) -> float: return start + span * t
		# Scale with a red zone at the top end.
		draw_arc(pivot, radius - 18, start, start + span * 0.8, 32, Color(UiKit.INK, 0.8), 2.0, true)
		draw_arc(pivot, radius - 18, start + span * 0.8, start + span, 12, UiKit.RED_INK, 5.0, true)
		for i in 11:
			var a: float = angle_at.call(i / 10.0)
			var long := 12.0 if i % 5 == 0 else 7.0
			draw_line(pivot + Vector2.from_angle(a) * (radius - 18), pivot + Vector2.from_angle(a) * (radius - 18 + long), Color(UiKit.INK, 0.8), 2.0, true)
		UiKit.centered(self, display, Vector2(face.position.x + 34, face.end.y - 18), "MIC", 18, Color(UiKit.INK, 0.7))
		if show_threshold:
			var a: float = angle_at.call(position_of(threshold))
			var tip := pivot + Vector2.from_angle(a) * (radius - 22)
			var side := Vector2.from_angle(a + PI / 2.0) * 7.0
			var back := Vector2.from_angle(a) * -13.0
			draw_colored_polygon(PackedVector2Array([tip, tip + back + side, tip + back - side]), UiKit.RED_INK)
			var lit := level >= threshold
			draw_circle(Vector2(face.end.x - 26, face.end.y - 22), 8, Color("#2b2f33"))
			draw_circle(Vector2(face.end.x - 26, face.end.y - 22), 6, Color("#7cf06a") if lit else Color("#56664a"))
			draw_string(hand, Vector2(face.end.x - 92, face.end.y - 14), "전송", HORIZONTAL_ALIGNMENT_LEFT, -1, 20, Color(UiKit.INK, 0.7))
		var needle_angle: float = angle_at.call(_needle)
		draw_line(pivot, pivot + Vector2.from_angle(needle_angle) * (radius - 6), Color(0, 0, 0, 0.18), 5.0, true)
		draw_line(pivot, pivot + Vector2.from_angle(needle_angle) * (radius - 8), UiKit.INK, 3.0, true)
		# Glass glare.
		draw_line(face.position + Vector2(14, 10), face.position + Vector2(face.size.x * 0.45, 10), Color(1, 1, 1, 0.5), 3.0, true)


## A key on the controls page. Click it, then press the new key; it blinks while it waits.
class KeyButton extends Button:
	var key := ""
	var listening := false:
		set(value):
			listening = value
			queue_redraw()
	var _hover := 0.0
	var _t := 0.0

	func _init() -> void:
		UiKit.flatten(self)
		custom_minimum_size = Vector2(92, 46)
		mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND

	func _process(delta: float) -> void:
		_t += delta
		var hover := 1.0 if is_hovered() or has_focus() else 0.0
		if listening or not is_equal_approx(_hover, hover):
			_hover = move_toward(_hover, hover, delta * 9.0)
			queue_redraw()

	func _draw() -> void:
		var display := get_theme_font("font", "Display")
		var label := key
		var press := 0.0
		if listening:
			label = "?" if fmod(_t, 0.8) < 0.4 else "…"
			press = 1.0
		var width := clampf(UiKit.text_width(display, label, 20) + 30, 56.0, size.x - 4)
		var rect := Rect2(Vector2((size.x - width) / 2.0, 2 - 2 * _hover), Vector2(width, size.y - 12))
		if listening:
			# A red pen circle round the key that is waiting for a press.
			draw_arc(rect.get_center() + Vector2(0, 4), maxf(rect.size.x, rect.size.y) * 0.62, 0, TAU, 32, UiKit.RED_INK, 2.5, true)
		UiKit.keycap(self, display, rect, label, 20, press)


## Hold the gesture key: four sticky notes round the crosshair. Nudge the mouse toward one and
## let go to make that gesture; letting go in the middle cancels.
class GestureWheel extends Control:
	const CHOICES := [["안녕!", "손 흔들기"], ["저기!", "가리키기"], ["좋아!", "엄지 척"], ["와아!", "만세"]]
	## Quick callouts for players without a microphone: what the coworker reads on screen.
	const CALLOUTS := [["여기로!", "모이자"], ["기다려!", "잠깐만"], ["가자!", "출발"], ["고마워!", "감사"], ["도와줘!", "도움 요청"], ["준비됐어!", "언제든"]]
	## The notes around the hub, clockwise from the top.
	var choices: Array = CHOICES
	var choice := -1
	var color := UiKit.TEAL
	var _aim := Vector2.ZERO
	var _t := 0.0
	var _grow: Array = []

	func open() -> void:
		_aim = Vector2.ZERO
		choice = -1
		_t = 0.0
		_grow.resize(choices.size())
		_grow.fill(0.0)
		visible = true

	func close() -> int:
		visible = false
		return choice

	func steer(relative: Vector2) -> void:
		_aim = (_aim + relative).limit_length(90.0)
		if _aim.length() < 24.0:
			choice = -1
		else:
			var count := choices.size()
			choice = posmod(int(round((_aim.angle() + PI / 2.0) / (TAU / count))), count)

	func _process(delta: float) -> void:
		if not visible:
			return
		_t = minf(_t + delta * 7.0, 1.0)
		for i in _grow.size():
			_grow[i] = move_toward(_grow[i], 1.0 if i == choice else 0.0, delta * 10.0)
		queue_redraw()

	func _draw() -> void:
		var ci := get_canvas_item()
		var display := get_theme_font("font", "Display")
		var hand := get_theme_font("font", "Hand")
		var pop := 1.0 - pow(1.0 - _t, 3.0)
		var center := size / 2.0
		draw_set_transform(center, 0.0, Vector2(pop, pop))
		# Hub: a pushpin head with a pen line to where the mouse leans.
		draw_circle(Vector2.ZERO, 34, Color(0, 0, 0, 0.35))
		draw_circle(Vector2.ZERO, 26, Color("#2d3237"))
		if _aim.length() > 4.0:
			draw_line(Vector2.ZERO, _aim * 0.3, color, 5.0, true)
		draw_circle(_aim * 0.3, 7, color)
		var count := choices.size()
		# Six notes need a wider ring and smaller notes to stay apart.
		var reach := 150.0 if count <= 4 else 178.0
		var base := Vector2(150, 84) if count <= 4 else Vector2(142, 78)
		for i in mini(count, _grow.size()):
			var grow: float = _grow[i]
			var at: Vector2 = Vector2.from_angle(-PI / 2.0 + TAU * i / count) * (reach + grow * 10.0)
			var note_size := base * (1.0 + grow * 0.15)
			var tilt := (0.05 if i % 2 == 0 else -0.04) * (1.0 + grow)
			draw_set_transform(center + at * pop, tilt, Vector2(pop, pop))
			var rect := Rect2(-note_size / 2.0, note_size)
			var paper := Color("#ffe27a").lerp(color.lightened(0.35), grow)
			UiKit.box(paper, 6, 8, Vector2(3, 6)).draw(ci, rect)
			UiKit.tape(self, Vector2(0, rect.position.y + 2), 50, 16, tilt * -2.0, UiKit.TAPE, i + 3)
			UiKit.centered(self, display, Vector2(0, -8), choices[i][0], 30 + int(grow * 4.0) - (2 if count > 4 else 0), UiKit.INK)
			UiKit.centered(self, hand, Vector2(0, 24), choices[i][1], 20, Color(UiKit.INK, 0.7))
		draw_set_transform(Vector2.ZERO)


## The link to the server as an antenna's bars on a little plastic tag: more bars, better link.
## Round trip in milliseconds underneath; loss is shown only when there is some.
class SignalBars extends Control:
	## Round trip in ms; below zero while there is no measurement yet.
	var rtt := -1.0
	## Share of packets lost, 0..1; below zero when the transport cannot tell.
	var loss := -1.0

	func _get_minimum_size() -> Vector2:
		return Vector2(150, 46)

	func show_link(next_rtt: float, next_loss: float) -> void:
		if roundi(next_rtt) != roundi(rtt) or roundi(next_loss * 100.0) != roundi(loss * 100.0):
			rtt = next_rtt
			loss = next_loss
			queue_redraw()

	## 4 bars for a quick, clean link down to 1 for a poor one.
	func bars() -> int:
		if rtt < 0.0:
			return 0
		var count := 4 if rtt < 80.0 else (3 if rtt < 150.0 else (2 if rtt < 250.0 else 1))
		if loss >= 0.05:
			count -= 2
		elif loss >= 0.02:
			count -= 1
		return clampi(count, 1, 4)

	func _draw() -> void:
		var ci := get_canvas_item()
		var display := get_theme_font("font", "Display")
		UiKit.box(Color("#d9d4c5"), 10, 6, Vector2(2, 4), 2, Color("#9e9886")).draw(ci, Rect2(Vector2.ZERO, size))
		var count := bars()
		var glow := Color("#5fc24f") if count >= 3 else (UiKit.HAZARD if count == 2 else UiKit.RED_INK)
		for i in 4:
			var tall := 8.0 + i * 7.0
			var bar := Rect2(Vector2(14 + i * 11, size.y - 9 - tall), Vector2(7, tall))
			UiKit.box(glow if i < count else Color("#8d8a7e"), 2).draw(ci, bar)
		var text := "--" if rtt < 0.0 else "%dms" % roundi(rtt)
		var color := UiKit.INK if count != 1 else UiKit.RED_INK
		if loss >= 0.01:
			UiKit.centered(self, display, Vector2(size.x - 48, 16), text, 18, color)
			UiKit.centered(self, display, Vector2(size.x - 48, 34), "손실 %d%%" % roundi(loss * 100.0), 14, UiKit.RED_INK)
		else:
			UiKit.centered(self, display, Vector2(size.x - 48, size.y / 2.0), text, 20, color)


## The aim mark in the middle of the screen; pings land where it points.
class Crosshair extends Control:
	enum Shape { OFF, DOT, CROSS, RING }
	var shape: int = Shape.DOT
	## Scale of the mark, 0.5..2.
	var amount := 1.0
	var color := Color.WHITE

	func _draw() -> void:
		var middle := size / 2.0
		var r := 3.0 * amount
		var edge := Color(0, 0, 0, 0.7)
		match shape:
			Shape.DOT:
				draw_circle(middle, r + 1.5, edge)
				draw_circle(middle, r, color)
			Shape.CROSS:
				var gap := 3.0 * amount
				var arm := 8.0 * amount
				for direction in [Vector2.RIGHT, Vector2.LEFT, Vector2.UP, Vector2.DOWN]:
					draw_line(middle + direction * gap, middle + direction * (gap + arm), edge, 4.5, true)
				for direction in [Vector2.RIGHT, Vector2.LEFT, Vector2.UP, Vector2.DOWN]:
					draw_line(middle + direction * gap, middle + direction * (gap + arm), color, 2.0, true)
			Shape.RING:
				var radius := 7.0 * amount
				draw_arc(middle, radius, 0.0, TAU, 32, edge, 4.0, true)
				draw_arc(middle, radius, 0.0, TAU, 32, color, 2.0, true)
				draw_circle(middle, 1.5, color)
