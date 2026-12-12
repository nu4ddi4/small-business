extends Node3D

const START := Vector3(-1.52, 0.005, 0.0)
const DESK_TOP := 0.43
const DESK_CENTER_X := -0.035
const DESK_LENGTH := 0.77
const DESK_WIDTH := 1.18
const DESK_START := DESK_CENTER_X - DESK_LENGTH / 2.0
const DESK_END := DESK_CENTER_X + DESK_LENGTH / 2.0
const CHECKPOINT := Vector3(-0.22, 0.435, 0.0)
const DRAWER_OPEN := Vector3(-0.52, 0.295, 0.0)
# Closed, the drawer front sits flush with the cabinet and desk edge: a closed drawer has no
# collision (it must not be a step), so it must not stick out where someone could walk into it.
const DRAWER_CLOSED := Vector3(-0.29, 0.295, 0.0)
const DRAWER_GRIP := Vector3(-0.135, 0.018, 0.0)
const DRAWER_HANDLE := DRAWER_CLOSED + DRAWER_GRIP
const BOARD_HANDLE := Vector3(-0.14, 0.43, -0.18)
const BOARD_NOTCH := Vector3(0.25, 0.43, -0.38)
const TRAY_HANDLE := Vector3(0.22, 0.43, 0.38)
const CLIP := Vector3(-0.20, 0.43, 0.38)
const STOP_BUTTON := Vector3(2.25, 0.87, 0.0)
const QUIET_Z := -0.38
const LOUD_Z := 0.38
const SHELF_START := 1.79
const TRAY_START := 0.32
const TRAY_END := 1.26
const TRAY_WIDTH := 0.33
const TRAY_RISE := 0.17
const CHASE_START := 0.12
const CHASE_END := SHELF_START + 0.04

const WOOD := Color("#bf895a")
const GREEN := Color("#89cabe")
const METAL := Color("#b1c2cc")
const RED := Color("#df4e46")

# Decoration only: the real office floor sits well below the respawn height, so a fall
# still reads as a drop off the furniture instead of a landing on something solid.
const FLOOR_Y := -0.5
const KRAFT := Color("#9c7a58")
const CABINET := Color("#9aa19a")
const STEEL := Color("#8e9aa1")
const INK := Color("#2a2f33")
const PAPER := Color("#f4eedf")

var drawer: StaticBody3D
var drawer_handle: MeshInstance3D
var tray_warning: MeshInstance3D
var assists: Array[StaticBody3D] = []
var bridge: StaticBody3D
var ramp: StaticBody3D
var board: MeshInstance3D
var tray: MeshInstance3D
var tray_block: StaticBody3D
var clip: MeshInstance3D
var cleaner: MeshInstance3D

# Shared materials and bevelled meshes, keyed by their parameters.
var _cache: Dictionary = {}
var _rng := RandomNumberGenerator.new()

func build(graphics: bool) -> void:
	_rng.seed = 2026
	# Start: the lid of a cardboard box, then two book stacks up to the cabinet drawer.
	var start_box := _platform(-1.45, 0.0, 0.0, 1.34, 1.12, KRAFT, graphics)
	_platform(-1.13, 0.105, 0.0, 0.27, 0.41, WOOD, graphics, false)
	_platform(-0.82, 0.22, 0.0, 0.32, 0.40, WOOD, graphics, false)
	var desk := _platform(DESK_CENTER_X, DESK_TOP, 0.0, DESK_LENGTH, DESK_WIDTH, WOOD, graphics)

	drawer = _solid(DRAWER_CLOSED, Vector3(0.27, 0.07, 0.36), CABINET, graphics)
	bridge = _platform(0.64, 0.43, QUIET_Z, 0.61, 0.29, GREEN, graphics)
	var angle := atan2(TRAY_RISE, TRAY_END - TRAY_START)
	var length := Vector2(TRAY_END - TRAY_START, TRAY_RISE).length()
	ramp = _solid(Vector3((TRAY_START + TRAY_END) / 2, 0.515, LOUD_Z), Vector3(length, 0.045, TRAY_WIDTH), METAL, graphics)
	ramp.rotation.z = angle
	ramp.position -= ramp.basis.y * 0.0225

	var quiet := [
		_platform(1.025, 0.43, QUIET_Z, 0.20, 0.31, GREEN, graphics),
		_platform(1.225, 0.54, QUIET_Z, 0.22, 0.31, GREEN, graphics),
		_platform(1.43, 0.65, QUIET_Z, 0.24, 0.31, GREEN, graphics),
		_platform(1.655, 0.76, QUIET_Z, 0.27, 0.31, GREEN, graphics),
	]
	var loud := [
		_platform(1.335, 0.60, LOUD_Z, 0.18, 0.34, METAL, graphics),
		_platform(1.46, 0.72, LOUD_Z, 0.24, 0.34, METAL, graphics),
		_platform(1.665, 0.82, LOUD_Z, 0.24, 0.34, METAL, graphics),
	]
	for lane in [QUIET_Z, LOUD_Z]:
		var step := _platform(1.736, 0.845 if lane == LOUD_Z else 0.815, lane, 0.108, 0.29, GREEN, graphics)
		step.visible = false
		step.collision_layer = 0
		assists.append(step)
	var shelf := _platform(2.105, 0.87, 0.0, 0.63, 1.20, WOOD, graphics)

	_build_solids()
	if not graphics:
		apply_layout(false, false, false, false, true, false, false, CHASE_START)
		return

	_dress_start(start_box)
	_dress_cabinet(desk)
	_dress_drawer()
	_dress_ruler(bridge, 0.61, 0.29, true)
	_dress_ramp(length)
	for step in quiet:
		_dress_box_stack(step)
	for step in loud:
		_dress_filing_cabinet(step)
	_dress_bookcase(shelf)

	drawer_handle = _box(drawer, DRAWER_GRIP, Vector3(0.025, 0.034, 0.18), METAL, _mat(METAL, 0.3, 0.8))
	# Ruler pivot and the two erasers that hold its far end.
	_cylinder(self, BOARD_HANDLE + Vector3.UP * 0.02, 0.034, 0.04, GREEN.darkened(0.15))
	_cylinder(self, BOARD_HANDLE + Vector3.UP * 0.045, 0.012, 0.012, METAL, _mat(METAL, 0.25, 0.9))
	_eraser(BOARD_NOTCH + Vector3(0, 0.0, -0.11))
	_eraser(BOARD_NOTCH + Vector3(0, 0.0, 0.11))

	# Warning lamp next to the tray lever.
	var lamp_at := TRAY_HANDLE + Vector3(0, 0.04, 0.10)
	_box(self, lamp_at - Vector3.UP * 0.014, Vector3(0.055, 0.030, 0.052), INK)
	tray_warning = _box(self, lamp_at, Vector3(0.045, 0.022, 0.045), Color("#ffad45"))
	var lamp_material: StandardMaterial3D = tray_warning.material_override
	lamp_material.emission_enabled = true
	lamp_material.emission = Color("#ff7733")
	lamp_material.emission_energy_multiplier = 1.6

	board = _box(self, Vector3(0.18, 0.437, -0.25), Vector3(0.06, 0.012, 0.61), GREEN, _mat(GREEN, 0.45))
	_ruler_ticks(board, Vector3(0.03, 0.0065, 0.0), 0.61, Vector3.BACK, Vector3.LEFT, 0.6)

	tray = _box(self, Vector3(0.25, 0.485, LOUD_Z), Vector3(0.080, 0.11, 0.33), METAL, _mat(METAL, 0.35, 0.75))
	_box(tray, Vector3(-0.036, 0.06, 0), Vector3(0.012, 0.012, 0.33), STEEL, _mat(STEEL, 0.3, 0.8))
	_box(tray, Vector3(0.0, 0.0, 0.0), Vector3(0.06, 0.09, 0.30), STEEL.darkened(0.3))

	clip = _binder_clip(CLIP)
	# Team checkpoint: a sticky note on the cabinet top.
	var note := _box(self, Vector3(-0.18, 0.4315, 0), Vector3(0.25, 0.003, 0.24), Color("#9edc92"), _mat(Color("#9edc92"), 0.95))
	note.rotation.y = deg_to_rad(4)
	_box(note, Vector3(0.11, 0.0005, 0), Vector3(0.03, 0.003, 0.24), Color("#86cc7a"), _mat(Color("#86cc7a"), 0.95))

	_build_stop_button()
	_build_cleaner()
	_build_room()
	_build_lighting()
	apply_layout(false, false, false, false, true, false, false, CHASE_START)

func apply_layout(drawer_open: bool, board_turned: bool, board_fixed: bool, tray_down: bool, clip_available: bool, tray_armed: bool, chasing: bool, chase_x: float) -> void:
	drawer.position = DRAWER_OPEN if drawer_open else DRAWER_CLOSED
	drawer.collision_layer = int(drawer_open)
	bridge.collision_layer = int(board_fixed)
	ramp.collision_layer = int(tray_down)
	tray_block.collision_layer = int(not tray_down)
	if board == null:
		return
	bridge.visible = board_fixed
	ramp.visible = tray_down
	board.visible = not board_fixed
	board.rotation.y = PI / 2.0 if board_turned else 0.0
	board.position = Vector3(0.28, 0.442, QUIET_Z) if board_turned else Vector3(0.18, 0.437, -0.25)
	tray.visible = not tray_down
	tray_warning.visible = tray_armed
	clip.visible = clip_available
	cleaner.visible = chasing
	cleaner.position = Vector3(chase_x, cleaner_floor(chase_x) + 0.07, LOUD_Z)

static func cleaner_floor(chase_x: float) -> float:
	var height := tray_height(chase_x)
	if chase_x >= 1.36:
		height = 0.72 if chase_x < 1.56 else 0.82
	return height

static func tray_height(x: float) -> float:
	return 0.43 + TRAY_RISE * clampf((x - TRAY_START) / (TRAY_END - TRAY_START), 0.0, 1.0)

# Everything that looks solid and can be reached is solid. These bodies exist on the server too,
# so the shared simulation and what players see agree.
func _build_solids() -> void:
	# Book stacks down to the box lid, so nobody walks in under the top book.
	_block(Vector3(-1.13, 0.0175, 0.0), Vector3(0.27, 0.035, 0.41))
	_block(Vector3(-0.82, 0.075, 0.0), Vector3(0.32, 0.15, 0.40))
	# The cardboard box, side cabinet and bookcase below their walkable tops.
	_block(Vector3(-1.45, (FLOOR_Y - 0.07) / 2.0, 0.0), Vector3(1.32, -0.07 - FLOOR_Y, 1.10))
	_block(Vector3(-0.0375, (FLOOR_Y + DESK_TOP - 0.07) / 2.0, 0.0), Vector3(0.765, DESK_TOP - 0.07 - FLOOR_Y, 1.14))
	_block(Vector3(2.105, (FLOOR_Y + 0.80) / 2.0, 0.0), Vector3(0.63, 0.80 - FLOOR_Y, 1.20))
	# Archive boxes and filing cabinets under each step.
	for step in [[1.025, 0.43, 0.20], [1.225, 0.54, 0.22], [1.43, 0.65, 0.24], [1.655, 0.76, 0.27]]:
		_column(step[0], step[1], QUIET_Z, step[2], 0.31)
	for step in [[1.335, 0.60, 0.18], [1.46, 0.72, 0.24], [1.665, 0.82, 0.24]]:
		_column(step[0], step[1], LOUD_Z, step[2], 0.34)
	# Props on the cabinet top and the stop button housing.
	_block(BOARD_HANDLE + Vector3.UP * 0.02, Vector3(0.06, 0.04, 0.06))
	_block(BOARD_NOTCH + Vector3(0, 0.012, -0.11), Vector3(0.10, 0.024, 0.034))
	_block(BOARD_NOTCH + Vector3(0, 0.012, 0.11), Vector3(0.10, 0.024, 0.034))
	_block(Vector3(2.36, 0.995, 0), Vector3(0.084, 0.25, 0.34))
	# The folded tray blocks its corner until it is lowered into a ramp.
	tray_block = _block(Vector3(0.25, 0.485, LOUD_Z), Vector3(0.080, 0.11, 0.33))

func _column(x: float, top: float, z: float, length: float, width: float) -> void:
	var bottom := top - 0.07
	_block(Vector3(x, (FLOOR_Y + bottom) / 2.0, z), Vector3(length, bottom - FLOOR_Y, width))

func _block(at: Vector3, size: Vector3) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.position = at
	var collider := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = size
	collider.shape = shape
	body.add_child(collider)
	add_child(body)
	return body

func _platform(x: float, top: float, z: float, length: float, width: float, color: Color, graphics: bool, plain := true) -> StaticBody3D:
	var body := _solid(Vector3(x, top - 0.035, z), Vector3(length, 0.07, width), color, graphics and plain)
	if graphics and not plain:
		_dress_books(body, top, Vector3(length, 0.07, width))
	return body

func _solid(at: Vector3, size: Vector3, color: Color, graphics: bool) -> StaticBody3D:
	var body := _block(at, size)
	if graphics:
		_box(body, Vector3.ZERO, size, color)
	return body

func _box(parent: Node3D, at: Vector3, size: Vector3, color: Color, material: StandardMaterial3D = null) -> MeshInstance3D:
	var box := _bevelled(size)
	if material == null:
		# Each plain box gets its own material so callers may tweak it (the warning lamp does).
		material = StandardMaterial3D.new()
		material.albedo_color = color
		material.roughness = 0.75
	var visual := MeshInstance3D.new()
	visual.mesh = box
	visual.material_override = material
	visual.position = at
	# Millimetre-thin trim (ticks, labels, stripes) casts no shadow worth a shadow-pass draw.
	if minf(size.x, minf(size.y, size.z)) < 0.004:
		visual.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(visual)
	return visual

# A box whose edges and corners are cut at 45 degrees, so every edge catches a little light
# instead of meeting at a hard line. Meshes are shared between boxes of the same size.
func _bevelled(size: Vector3) -> Mesh:
	var key := "bevel/%.4f/%.4f/%.4f" % [size.x, size.y, size.z]
	if _cache.has(key):
		return _cache[key]
	var bevel := minf(0.008, minf(size.x, minf(size.y, size.z)) * 0.22)
	var mesh: Mesh
	if bevel < 0.0012:
		var plain := BoxMesh.new()
		plain.size = size
		mesh = plain
	else:
		mesh = _chamfer_box(size / 2.0, bevel)
	_cache[key] = mesh
	return mesh

func _chamfer_box(half: Vector3, b: float) -> ArrayMesh:
	var tool := SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	var inner := half - Vector3(b, b, b)
	var polygons: Array = []
	for axis in 3:
		for sign_value in [-1.0, 1.0]:
			# Face quad.
			var face: Array = []
			for u in [-1.0, 1.0]:
				for v in [-1.0, 1.0]:
					face.append(_axis_point(axis, sign_value * half[axis], u, v, inner))
			polygons.append([face[0], face[1], face[3], face[2]])
	for a in 3:
		var c := (a + 1) % 3
		var d := (a + 2) % 3
		for sa in [-1.0, 1.0]:
			for sc in [-1.0, 1.0]:
				# Bevel strip along axis d between the faces of axes a and c.
				var quad: Array = []
				for sd in [-1.0, 1.0]:
					var p1 := Vector3.ZERO
					p1[a] = sa * half[a]
					p1[c] = sc * inner[c]
					p1[d] = sd * inner[d]
					var p2 := Vector3.ZERO
					p2[a] = sa * inner[a]
					p2[c] = sc * half[c]
					p2[d] = sd * inner[d]
					quad.append(p1)
					quad.append(p2)
				polygons.append([quad[0], quad[1], quad[3], quad[2]])
	for sx in [-1.0, 1.0]:
		for sy in [-1.0, 1.0]:
			for sz in [-1.0, 1.0]:
				polygons.append([
					Vector3(sx * half.x, sy * inner.y, sz * inner.z),
					Vector3(sx * inner.x, sy * half.y, sz * inner.z),
					Vector3(sx * inner.x, sy * inner.y, sz * half.z),
				])
	for polygon in polygons:
		var center := Vector3.ZERO
		for point in polygon:
			center += point
		center /= polygon.size()
		var normal: Vector3 = (polygon[1] - polygon[0]).cross(polygon[2] - polygon[0]).normalized()
		# Godot draws clockwise triangles as front faces: wind each polygon so its cross product
		# points inward, and give it the outward normal.
		if normal.dot(center) > 0.0:
			polygon.reverse()
		else:
			normal = -normal
		for i in range(1, polygon.size() - 1):
			for point in [polygon[0], polygon[i], polygon[i + 1]]:
				tool.set_normal(normal)
				tool.add_vertex(point)
	return tool.commit()

func _axis_point(axis: int, value: float, u: float, v: float, inner: Vector3) -> Vector3:
	var point := Vector3.ZERO
	point[axis] = value
	point[(axis + 1) % 3] = u * inner[(axis + 1) % 3]
	point[(axis + 2) % 3] = v * inner[(axis + 2) % 3]
	return point

func _cylinder(parent: Node3D, at: Vector3, radius: float, height: float, color: Color, material: StandardMaterial3D = null, sides := 32) -> MeshInstance3D:
	var mesh := CylinderMesh.new()
	mesh.top_radius = radius
	mesh.bottom_radius = radius
	mesh.height = height
	mesh.radial_segments = sides
	mesh.rings = 1
	var visual := MeshInstance3D.new()
	visual.mesh = mesh
	visual.material_override = material if material != null else _mat(color)
	visual.position = at
	parent.add_child(visual)
	return visual

func _mat(color: Color, roughness := 0.8, metallic := 0.0) -> StandardMaterial3D:
	var key := "%s/%.2f/%.2f" % [color.to_html(), roughness, metallic]
	if not _cache.has(key):
		var material := StandardMaterial3D.new()
		material.albedo_color = color
		material.roughness = roughness
		material.metallic = metallic
		_cache[key] = material
	return _cache[key]

# --- Scanned assets (client only: the server builds without graphics and never loads these) --

const PROP_PATH := "res://assets/props/%s/%s.gltf"
const TEXTURE_PATH := "res://assets/textures/%s/%s_%s_1k.jpg"

# A Poly Haven PBR surface mapped in world space, so neighbouring pieces line up and the
# chamfered boxes (which carry no UVs) still get texture.
# With `surface_only` the scan's colour is dropped and only its relief and roughness are kept.
func _pbr(name: String, tiles_per_unit: float, tint := Color.WHITE, roughness := 1.0, surface_only := false) -> StandardMaterial3D:
	var key := "pbr/%s/%.3f/%s/%.2f/%s" % [name, tiles_per_unit, tint.to_html(), roughness, surface_only]
	if _cache.has(key):
		return _cache[key]
	var material := StandardMaterial3D.new()
	if not surface_only:
		material.albedo_texture = load(TEXTURE_PATH % [name, name, "diff"])
	material.albedo_color = tint
	material.normal_enabled = true
	material.normal_texture = load(TEXTURE_PATH % [name, name, "nor"])
	material.normal_scale = 0.7
	material.roughness_texture = load(TEXTURE_PATH % [name, name, "rough"])
	material.roughness = roughness
	material.uv1_triplanar = true
	material.uv1_world_triplanar = true
	material.uv1_scale = Vector3.ONE * tiles_per_unit
	material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	_cache[key] = material
	return material

# Places a model so its bounds fill `size` (in the model's own axes, before `yaw`), standing on
# `at`. With `uniform` the largest scale that still fits is used on all axes.
func _prop(parent: Node3D, name: String, at: Vector3, size: Vector3, yaw := 0.0, uniform := false) -> Node3D:
	var model := _load_prop(name)
	var holder := Node3D.new()
	holder.name = name
	holder.position = at
	holder.rotation.y = yaw
	parent.add_child(holder)
	model.transform = _fit(_model_bounds(model), size, uniform)
	holder.add_child(model)
	return holder

func _load_prop(name: String) -> Node3D:
	return (load(PROP_PATH % [name, name]) as PackedScene).instantiate()

# The model transform that scales `bounds` to `size` and stands it, centred, on the origin.
func _fit(bounds: AABB, size: Vector3, uniform: bool) -> Transform3D:
	var fit := size / bounds.size
	if uniform:
		var smallest := INF
		for axis in 3:
			if size[axis] > 0.0:
				smallest = minf(smallest, fit[axis])
		fit = Vector3.ONE * smallest
	var center := bounds.get_center()
	return Transform3D(Basis.from_scale(fit), -Vector3(center.x * fit.x, bounds.position.y * fit.y, center.z * fit.z))

func _model_bounds(model: Node3D) -> AABB:
	var bounds := AABB()
	var first := true
	for mesh in model.find_children("*", "MeshInstance3D", true, false):
		var box: AABB = _to_model(model, mesh) * (mesh as MeshInstance3D).get_aabb()
		bounds = box if first else bounds.merge(box)
		first = false
	return bounds

func _to_model(model: Node3D, part: Node3D) -> Transform3D:
	var result := Transform3D()
	var node: Node = part
	while node != model:
		result = (node as Node3D).transform * result
		node = node.get_parent()
	return result

# Many copies of one model, drawn as one MultiMesh per part: a draw call per part, not per copy.
# `placements` are the model's transforms in this node's space.
func _prop_copies(model: Node3D, placements: Array[Transform3D]) -> void:
	for part in model.find_children("*", "MeshInstance3D", true, false):
		var to_model := _to_model(model, part)
		var copies := MultiMesh.new()
		copies.transform_format = MultiMesh.TRANSFORM_3D
		copies.mesh = (part as MeshInstance3D).mesh
		copies.instance_count = placements.size()
		for i in placements.size():
			copies.set_instance_transform(i, placements[i] * to_model)
		var instance := MultiMeshInstance3D.new()
		instance.multimesh = copies
		add_child(instance)

func _forward_plus() -> bool:
	return RenderingServer.get_current_rendering_method() != "gl_compatibility"

func _no_shadow(node: GeometryInstance3D) -> GeometryInstance3D:
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return node

# --- Level pieces -------------------------------------------------------------

func _dress_start(lid: StaticBody3D) -> void:
	# A scanned shipping box fills the start platform from the floor to the lid.
	(lid.get_child(1) as MeshInstance3D).visible = false
	_prop(self, "cardboard_box_01", Vector3(lid.position.x, FLOOR_Y, lid.position.z), Vector3(1.12, 0.0 - FLOOR_Y, 1.34), PI / 2.0)

func _dress_books(slab: StaticBody3D, top: float, size: Vector3) -> void:
	# Books stacked from the box lid (y = 0) up to the step's top; the top book matches the collider.
	var colors := [Color("#6e3430"), Color("#2b4058"), Color("#38563f"), Color("#9c7c3c"), Color("#463e5c")]
	var bottom := 0.0
	var count := maxi(1, int(round(top / 0.055)))
	var each := top / count
	for i in count:
		var is_top := i == count - 1
		# Lower books stay inside the stack's collision so nothing pokes out that you could walk into.
		var book_size := size if is_top else Vector3(size.x - _rng.randf_range(0.0, 0.025), each, size.z - _rng.randf_range(0.0, 0.025))
		book_size.y = each
		var center := Vector3(0, bottom + each / 2.0 - slab.position.y, 0)
		if not is_top:
			center += Vector3(_rng.randf_range(-0.004, 0.004), 0, _rng.randf_range(-0.004, 0.004))
		var book := _book(slab, center, book_size, colors[(i + int(slab.position.x * 10)) % colors.size()])
		if not is_top:
			book.rotation.y = _rng.randf_range(-0.025, 0.025)
		bottom += each

func _book(parent: Node3D, at: Vector3, size: Vector3, color: Color) -> MeshInstance3D:
	var cover := _box(parent, at, size, color, _pbr("fabric_leather_02", 3.0, color, 0.9, true))
	_box(cover, Vector3(0.004, 0, 0), Vector3(size.x - 0.012, size.y * 0.6, size.z + 0.004), Color("#d8cdb2"), _mat(Color("#d8cdb2"), 0.95))
	_box(cover, Vector3(-size.x / 2.0 + 0.004, 0, 0), Vector3(0.010, size.y + 0.002, size.z * 0.8), color.lightened(0.25), _mat(color.lightened(0.25), 0.5))
	return cover

func _dress_cabinet(top: StaticBody3D) -> void:
	# A side cabinet carries the desk top all the way down to the floor.
	var height := DESK_TOP - 0.07 - FLOOR_Y
	var center_y := -0.035 - height / 2.0
	_box(top, Vector3(-0.0025, center_y, 0), Vector3(0.765, height, 1.14), CABINET, _mat(CABINET, 0.7))
	_box(top, Vector3(0.0, -0.035 - height + 0.025, 0), Vector3(0.735, 0.05, 1.10), INK, _mat(INK.lightened(0.1)))
	var face := -DESK_LENGTH / 2.0
	# Dark slot the real drawer slides out of.
	_box(top, Vector3(face - 0.001, DRAWER_CLOSED.y - top.position.y, 0), Vector3(0.004, 0.085, 0.38), INK, _mat(INK))
	# Two fixed drawers below it, with recessed pulls.
	for band in [[0.03, 0.22], [-0.44, 0.0]]:
		var low: float = band[0]
		var high: float = band[1]
		var y := (low + high) / 2.0 - top.position.y
		var front := _box(top, Vector3(face - 0.006, y, 0), Vector3(0.012, high - low - 0.018, 1.08), CABINET.lightened(0.04), _mat(CABINET.lightened(0.04), 0.6))
		_box(front, Vector3(-0.008, (high - low) * 0.32, 0), Vector3(0.008, 0.022, 0.22), METAL, _mat(METAL, 0.3, 0.8))
	# Wood grain on the top surface.
	var surface: MeshInstance3D = top.get_child(1)
	surface.material_override = _pbr("oak_veneer_01", 0.9)

func _dress_drawer() -> void:
	var front: MeshInstance3D = drawer.get_child(1)
	front.material_override = _mat(CABINET.lightened(0.04), 0.6)
	# Open the top of the drawer so it reads as a drawer when it slides out.
	_box(drawer, Vector3(0.01, 0.0355, 0), Vector3(0.24, 0.002, 0.32), CABINET.darkened(0.35), _mat(CABINET.darkened(0.35)))
	for i in 3:
		_box(drawer, Vector3(-0.02 + i * 0.07, 0.03, -0.06 + i * 0.05), Vector3(0.05, 0.01, 0.07), PAPER.darkened(0.04 * i), _mat(PAPER.darkened(0.04 * i), 0.9))

func _dress_ruler(body: StaticBody3D, length: float, width: float, along_x: bool) -> void:
	var surface: MeshInstance3D = body.get_child(1)
	surface.material_override = _mat(GREEN, 0.45)
	var edge := Vector3(0, 0.0355, width / 2.0 - 0.02)
	_ruler_ticks(body, edge, length, Vector3.RIGHT if along_x else Vector3.BACK, Vector3.FORWARD)

# Tick marks along one edge; every fourth is long. `reach` scales how far they run inward.
func _ruler_ticks(parent: Node3D, edge: Vector3, length: float, along: Vector3, inward: Vector3, reach := 1.0) -> void:
	var material := _mat(INK.lightened(0.1), 0.6)
	var count := int(length / 0.025)
	for i in count + 1:
		var t := -length / 2.0 + 0.012 + i * 0.025
		if t > length / 2.0 - 0.01:
			break
		var long := (0.05 if i % 4 == 0 else 0.025) * reach
		var size := along.abs() * 0.003 + inward.abs() * long + Vector3(0, 0.002, 0)
		_box(parent, edge + along * t + inward * (long / 2.0), size, INK, material)

func _dress_ramp(length: float) -> void:
	var surface: MeshInstance3D = ramp.get_child(1)
	surface.material_override = _mat(METAL, 0.3, 0.8)
	for side in [-1, 1]:
		_box(ramp, Vector3(0, 0.03, side * (TRAY_WIDTH / 2.0 - 0.006)), Vector3(length, 0.02, 0.012), STEEL, _mat(STEEL, 0.3, 0.8))
	# Anti-slip ridges across the tray.
	for i in 9:
		_box(ramp, Vector3(-length / 2.0 + 0.08 + i * 0.1, 0.0235, 0), Vector3(0.012, 0.002, TRAY_WIDTH - 0.04), STEEL.darkened(0.2), _mat(STEEL.darkened(0.2), 0.4, 0.6))

func _dress_box_stack(step: StaticBody3D) -> void:
	# Archive boxes stacked up to the step; the green lid is the walkable top.
	var surface: MeshInstance3D = step.get_child(1)
	surface.material_override = _mat(GREEN, 0.6)
	var size: Vector3 = (step.get_child(0) as CollisionShape3D).shape.size
	var bottom := FLOOR_Y
	var top := step.position.y - 0.035
	var boxes := maxi(1, int(round((top - bottom) / 0.26)))
	var each := (top - bottom) / boxes
	for i in boxes:
		var at := step.position + Vector3(_rng.randf_range(-0.006, 0.006), bottom + each * i - step.position.y, 0)
		var crate := _prop(self, "cardboard_box_01", at, Vector3(size.x - 0.012, each - 0.003, size.z - 0.012), _rng.randf_range(-0.03, 0.03))
		# A filing label on the side facing the route.
		_box(crate, Vector3(0, each * 0.6, size.z / 2.0 - 0.004), Vector3(size.x * 0.45, each * 0.25, 0.002), PAPER, _mat(PAPER, 0.95))
		_box(crate, Vector3(0, each * 0.6, size.z / 2.0 - 0.003), Vector3(size.x * 0.3, 0.006, 0.002), GREEN.darkened(0.3), _mat(GREEN.darkened(0.3)))

func _dress_filing_cabinet(step: StaticBody3D) -> void:
	var surface: MeshInstance3D = step.get_child(1)
	surface.material_override = _mat(METAL, 0.3, 0.8)
	var size: Vector3 = (step.get_child(0) as CollisionShape3D).shape.size
	var top := step.position.y - 0.035
	var height := top - FLOOR_Y
	var body := _box(step, Vector3(0, -0.035 - height / 2.0, 0), Vector3(size.x - 0.006, height, size.z - 0.01), STEEL, _mat(STEEL, 0.4, 0.6))
	var drawers := maxi(2, int(round(height / 0.3)))
	for i in drawers:
		var y := -height / 2.0 + height * (i + 0.5) / drawers
		_box(body, Vector3(0, y + height / drawers / 2.0 - 0.003, size.z / 2.0 - 0.004), Vector3(size.x - 0.01, 0.004, 0.004), INK, _mat(INK))
		_box(body, Vector3(0, y + height / drawers * 0.22, size.z / 2.0 - 0.001), Vector3(size.x * 0.45, 0.018, 0.012), METAL, _mat(METAL, 0.25, 0.9))
		_box(body, Vector3(0, y + height / drawers * 0.36, size.z / 2.0 - 0.003), Vector3(size.x * 0.28, 0.03, 0.003), PAPER, _mat(PAPER, 0.95))

func _dress_bookcase(slab: StaticBody3D) -> void:
	var front := SHELF_START
	var back := 2.42
	var depth := back - front
	var center_x := (front + back) / 2.0
	var top := 0.87 - 0.07
	# The walkable top of the bookcase is a walnut slab.
	(slab.get_child(1) as MeshInstance3D).material_override = _pbr("walnut_veneer", 0.9)
	# A scanned bookshelf fills the collision volume under the slab, open side toward the route.
	var height := top - FLOOR_Y
	_prop(self, "wooden_bookshelf_worn", Vector3(center_x, FLOOR_Y, 0), Vector3(1.20, height, depth), -PI / 2.0)
	# Its shelf boards sit at these heights in the model (out of 2.063), so the sets stand on them.
	var scale := height / 2.063
	var books := _load_prop("book_encyclopedia_set_01")
	var bounds := _model_bounds(books)
	var placements: Array[Transform3D] = []
	for board_y in [0.06, 0.35, 0.63, 0.92, 1.23, 1.62]:
		var y: float = FLOOR_Y + board_y * scale
		var z := -0.5
		while z < 0.42:
			var wide := _rng.randf_range(0.26, 0.36)
			if z + wide > 0.52:
				break
			if _rng.randf() < 0.85:
				var squash := minf(1.0, 0.16 / (0.237 * wide / 0.551))
				var spot := Transform3D(Basis(Vector3.UP, -PI / 2.0) * Basis.from_scale(Vector3(1.0, squash, 1.0)), Vector3(front + depth * 0.45, y, z + wide / 2.0))
				placements.append(spot * _fit(bounds, Vector3(wide, 0.0, 0.0), true))
			z += wide + _rng.randf_range(0.01, 0.05)
	_prop_copies(books, placements)
	books.free()

func _eraser(at: Vector3) -> void:
	var block := _box(self, at + Vector3.UP * 0.012, Vector3(0.10, 0.024, 0.034), Color("#f2b8b0"), _mat(Color("#f2b8b0"), 0.95))
	_box(block, Vector3(0.025, 0.0, 0), Vector3(0.05, 0.0255, 0.0355), Color("#4f74b8"), _mat(Color("#4f74b8"), 0.7))

func _binder_clip(at: Vector3) -> MeshInstance3D:
	var body := _box(self, at + Vector3.UP * 0.017, Vector3(0.046, 0.034, 0.06), Color("#e6c15c"), _mat(Color("#e6c15c"), 0.3, 0.6))
	for side in [-1, 1]:
		var arm := _box(body, Vector3(0, 0.03, side * 0.012), Vector3(0.004, 0.04, 0.004), METAL, _mat(METAL, 0.2, 0.9))
		arm.rotation.x = side * 0.35
	_box(body, Vector3(0, 0.05, 0), Vector3(0.004, 0.004, 0.034), METAL, _mat(METAL, 0.2, 0.9))
	return body

func _build_stop_button() -> void:
	var housing := _box(self, Vector3(2.36, 0.995, 0), Vector3(0.084, 0.25, 0.34), Color("#f0c33c"), _mat(Color("#f0c33c"), 0.5))
	# Hazard stripes around the face.
	for i in 6:
		var stripe := _box(housing, Vector3(-0.043, 0.0, -0.15 + i * 0.06), Vector3(0.002, 0.27, 0.022), INK, _mat(INK))
		stripe.rotation.x = 0.6
	_box(housing, Vector3(-0.044, 0.0, 0), Vector3(0.004, 0.20, 0.26), Color("#f0c33c"), _mat(Color("#f0c33c"), 0.5))
	var collar := _cylinder(housing, Vector3(-0.055, 0.045, 0), 0.07, 0.024, INK.lightened(0.2))
	collar.rotation.z = PI / 2.0
	var cap := _cylinder(housing, Vector3(-0.08, 0.045, 0), 0.085, 0.04, RED)
	cap.rotation.z = PI / 2.0
	var glow := StandardMaterial3D.new()
	glow.albedo_color = RED
	glow.roughness = 0.25
	glow.emission_enabled = true
	glow.emission = RED
	glow.emission_energy_multiplier = 0.45
	cap.material_override = glow
	var label := Label3D.new()
	label.text = "STOP"
	label.font_size = 48
	label.pixel_size = 0.0009
	label.outline_size = 0
	label.modulate = INK
	label.position = Vector3(-0.047, -0.075, 0)
	label.rotation.y = -PI / 2.0
	housing.add_child(label)
	var light := OmniLight3D.new()
	light.light_color = Color("#ff6a55")
	light.light_energy = 0.6
	light.omni_range = 0.7
	light.position = Vector3(-0.2, 0.05, 0)
	housing.add_child(light)

func _build_cleaner() -> void:
	# A robot vacuum: the node itself is an invisible anchor so apply_layout can move it.
	cleaner = MeshInstance3D.new()
	add_child(cleaner)
	var shell := _cylinder(cleaner, Vector3(0, -0.042, 0), 0.115, 0.055, INK, _mat(INK, 0.35))
	_cylinder(shell, Vector3(0, 0.029, 0), 0.098, 0.006, RED, _mat(RED, 0.3))
	_cylinder(shell, Vector3(-0.02, 0.034, 0), 0.03, 0.006, INK.lightened(0.25), _mat(INK.lightened(0.25), 0.3))
	_cylinder(shell, Vector3(0.006, -0.004, 0), 0.118, 0.03, STEEL, _mat(STEEL, 0.3, 0.6))
	var eye := _box(shell, Vector3(0.108, 0.012, 0), Vector3(0.016, 0.012, 0.06), Color("#ffc47a"))
	var eye_material: StandardMaterial3D = eye.material_override
	eye_material.emission_enabled = true
	eye_material.emission = Color("#ffb052")
	eye_material.emission_energy_multiplier = 2.0
	for side in [-1, 1]:
		var brush := _box(shell, Vector3(0.09, -0.026, side * 0.07), Vector3(0.06, 0.003, 0.006), INK.lightened(0.4), _mat(INK.lightened(0.4)))
		brush.rotation.y = side * 0.6

# --- Room ---------------------------------------------------------------------

func _build_room() -> void:
	var room := Node3D.new()
	room.name = "Room"
	add_child(room)
	var floor := _box(room, Vector3(0.4, FLOOR_Y - 0.02, -0.6), Vector3(16, 0.04, 12), Color.WHITE, _pbr("laminate_floor_02", 0.32, Color("#d9cfc4")))
	floor.name = "Floor"
	# Back wall with a baseboard, socket and a cable running to a power strip.
	var wall_material := _pbr("painted_plaster_wall", 0.8, Color("#e6e0d0"), 1.0, true)
	_box(room, Vector3(0.4, FLOOR_Y + 3.0, -2.2), Vector3(16, 6.0, 0.1), Color.WHITE, wall_material)
	_box(room, Vector3(0.4, FLOOR_Y + 0.06, -2.14), Vector3(16, 0.12, 0.03), WOOD.darkened(0.4), _mat(WOOD.darkened(0.4), 0.5))
	_box(room, Vector3(3.6, FLOOR_Y + 3.0, 2.0), Vector3(0.1, 6.0, 12), Color.WHITE, wall_material)
	_box(room, Vector3(3.54, FLOOR_Y + 0.06, 2.0), Vector3(0.03, 0.12, 12), WOOD.darkened(0.4), _mat(WOOD.darkened(0.4), 0.5))
	# Front and left walls close the room for cameras that look back toward the start.
	_no_shadow(_box(room, Vector3(0.4, FLOOR_Y + 3.0, 3.0), Vector3(16, 6.0, 0.1), Color.WHITE, wall_material))
	_no_shadow(_box(room, Vector3(-3.8, FLOOR_Y + 3.0, 0.4), Vector3(0.1, 6.0, 12), Color.WHITE, wall_material))
	_box(room, Vector3(0.4, FLOOR_Y + 0.06, 2.94), Vector3(16, 0.12, 0.03), WOOD.darkened(0.4), _mat(WOOD.darkened(0.4), 0.5))
	_box(room, Vector3(-3.74, FLOOR_Y + 0.06, 0.4), Vector3(0.03, 0.12, 12), WOOD.darkened(0.4), _mat(WOOD.darkened(0.4), 0.5))
	var socket := _box(room, Vector3(0.9, FLOOR_Y + 0.42, -2.14), Vector3(0.22, 0.22, 0.02), PAPER, _mat(PAPER, 0.4))
	for side in [-1, 1]:
		_box(socket, Vector3(side * 0.035, 0, 0.011), Vector3(0.018, 0.05, 0.002), INK, _mat(INK))
	_cable(room, [Vector3(0.9, FLOOR_Y + 0.42, -2.12), Vector3(0.9, FLOOR_Y + 0.012, -1.98), Vector3(0.4, FLOOR_Y + 0.012, -1.5), Vector3(-0.4, FLOOR_Y + 0.012, -1.35)])
	var strip := _box(room, Vector3(-0.75, FLOOR_Y + 0.03, -1.3), Vector3(0.7, 0.06, 0.16), PAPER, _mat(PAPER, 0.5))
	strip.rotation.y = 0.15
	for i in 4:
		_box(strip, Vector3(-0.22 + i * 0.13, 0.031, 0), Vector3(0.07, 0.002, 0.07), PAPER.darkened(0.1), _mat(PAPER.darkened(0.1)))
	var led := _box(strip, Vector3(0.31, 0.031, 0.04), Vector3(0.02, 0.004, 0.02), Color("#ff4a3a"))
	var led_material: StandardMaterial3D = led.material_override
	led_material.emission_enabled = true
	led_material.emission = Color("#ff4a3a")
	led_material.emission_energy_multiplier = 3.0
	# A window on the side wall: daylight sky and a far skyline, unshaded so they read as outside.
	var sky_material := StandardMaterial3D.new()
	sky_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	sky_material.albedo_color = Color("#c6dbe6")
	var window := _box(room, Vector3(3.545, FLOOR_Y + 2.4, -0.6), Vector3(0.02, 1.5, 2.2), Color.WHITE, sky_material)
	_no_shadow(window)
	var city := StandardMaterial3D.new()
	city.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	city.albedo_color = Color("#9fb4c1")
	var near_city := StandardMaterial3D.new()
	near_city.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	near_city.albedo_color = Color("#8aa1af")
	var skyline := -1.68
	while skyline < 0.46:
		var wide := _rng.randf_range(0.12, 0.26)
		var tall := _rng.randf_range(0.18, 0.7)
		var material := city if _rng.randf() < 0.5 else near_city
		_no_shadow(_box(room, Vector3(3.533, FLOOR_Y + 1.65 + tall / 2.0, skyline + wide / 2.0), Vector3(0.004, tall, wide), Color.WHITE, material))
		skyline += wide + _rng.randf_range(0.0, 0.05)
	var frame := _mat(PAPER.darkened(0.08), 0.5)
	for z in [-1.1, -0.6, -0.1]:
		_box(room, Vector3(3.53, FLOOR_Y + 2.4, z), Vector3(0.04, 1.58, 0.05 if z == -0.6 else 0.08), PAPER, frame)
	for y in [-0.75, 0.0, 0.75]:
		_box(room, Vector3(3.53, FLOOR_Y + 2.4 + y, -0.6), Vector3(0.04 if y == 0.0 else 0.06, 0.05 if y == 0.0 else 0.08, 2.28), PAPER, frame)
	# Forward+ has SSAO and SDFGI; the compatibility renderer gets fake floor shadows instead.
	if not _forward_plus():
		for footprint in [
			[Vector2(-1.45, 0.0), Vector2(1.34, 1.12)],
			[Vector2(-0.02, 0.0), Vector2(0.73, 1.14)],
			[Vector2(1.357, QUIET_Z), Vector2(0.865, 0.31)],
			[Vector2(1.515, LOUD_Z), Vector2(0.54, 0.34)],
			[Vector2(2.105, 0.0), Vector2(0.63, 1.2)],
			[Vector2(2.75, -1.55), Vector2(0.8, 0.8)],
			[Vector2(-2.35, 0.95), Vector2(0.34, 0.34)],
			[Vector2(-1.0, -1.35), Vector2(0.36, 0.3)],
		]:
			_contact_shadow(room, footprint[0], footprint[1])
	_build_chair_caster(room, Vector3(-1.0, FLOOR_Y, -1.35))
	_build_bin(room, Vector3(2.75, FLOOR_Y, -1.55))
	_build_pencil(room, Vector3(0.55, FLOOR_Y + 0.03, 1.0), 0.3)
	_paper_ball(room, Vector3(-0.35, FLOOR_Y + 0.08, 1.1), 0.08)
	_paper_ball(room, Vector3(2.35, FLOOR_Y + 0.07, -0.95), 0.07)
	_build_mug(room, Vector3(-2.35, FLOOR_Y, 0.95))
	var clock := _prop(room, "wall_clock", Vector3(-0.9, FLOOR_Y + 1.74, -2.11), Vector3(0.52, 0.52, 0.0), 0.0, true)
	# The scan's cover glass reads as a grey disc at this size; keep only a faint glint.
	var glass := StandardMaterial3D.new()
	glass.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	glass.albedo_color = Color(1, 1, 1, 0.05)
	glass.roughness = 0.05
	for mesh in clock.find_children("wall_clock", "MeshInstance3D", true, false):
		(mesh as MeshInstance3D).set_surface_override_material(1, glass)
	# Real-world desk clutter, life sized next to the tiny workers.
	_prop(room, "potted_plant_01", Vector3(3.0, FLOOR_Y, -1.6), Vector3(0.0, 1.9, 0.0), 0.4, true)
	_prop(room, "alarm_clock_01", Vector3(-2.55, FLOOR_Y, 0.45), Vector3(0.0, 0.45, 0.0), 0.5, true)
	_prop(room, "vintage_stapler", Vector3(-2.45, FLOOR_Y, -0.75), Vector3(0.55, 0.0, 0.0), 0.9, true)
	_prop(room, "measuring_tape_01", Vector3(0.9, FLOOR_Y, 1.05), Vector3(0.0, 0.2, 0.0), -0.7, true)
	_prop(room, "binder_notebook", Vector3(1.05, FLOOR_Y, -1.1), Vector3(1.4, 0.0, 0.0), 0.25, true)
	var picture := _box(room, Vector3(-2.3, FLOOR_Y + 1.75, -2.145), Vector3(0.9, 0.65, 0.02), INK, _mat(INK.lightened(0.1), 0.5))
	_box(picture, Vector3(0, 0, 0.011), Vector3(0.82, 0.57, 0.002), PAPER, _mat(PAPER, 0.9))
	_box(picture, Vector3(-0.1, -0.05, 0.0125), Vector3(0.5, 0.3, 0.002), Color("#6f9a8d"), _mat(Color("#6f9a8d"), 0.9))
	_box(picture, Vector3(0.16, 0.1, 0.013), Vector3(0.12, 0.12, 0.002), Color("#e0b252"), _mat(Color("#e0b252"), 0.9))
	# Sticky notes left on the wall.
	var note_colors := [Color("#f7e27a"), Color("#f4a7b9"), Color("#9fd8e8")]
	for i in 3:
		var note := _box(room, Vector3(1.6 + i * 0.34, FLOOR_Y + 1.25 + (i % 2) * 0.22, -2.148), Vector3(0.28, 0.28, 0.004), note_colors[i], _mat(note_colors[i], 0.95))
		note.rotation.z = _rng.randf_range(-0.12, 0.12)

# Soft darkening of the floor around something standing on it, standing in for ambient occlusion.
func _contact_shadow(parent: Node3D, center: Vector2, footprint: Vector2) -> void:
	if not _cache.has("contact"):
		var gradient := Gradient.new()
		gradient.set_color(0, Color(0.03, 0.03, 0.04, 0.55))
		gradient.set_color(1, Color(0.03, 0.03, 0.04, 0.0))
		gradient.add_point(0.45, Color(0.03, 0.03, 0.04, 0.42))
		var texture := GradientTexture2D.new()
		texture.gradient = gradient
		texture.fill = GradientTexture2D.FILL_SQUARE
		texture.fill_from = Vector2(0.5, 0.5)
		texture.fill_to = Vector2(1.0, 0.5)
		texture.width = 128
		texture.height = 128
		var material := StandardMaterial3D.new()
		material.albedo_texture = texture
		material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_cache["contact"] = material
	var plane := PlaneMesh.new()
	plane.size = footprint + Vector2(0.34, 0.34)
	var visual := MeshInstance3D.new()
	visual.mesh = plane
	visual.material_override = _cache["contact"]
	visual.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	visual.position = Vector3(center.x, FLOOR_Y + 0.001, center.y)
	parent.add_child(visual)

func _cable(parent: Node3D, points: Array) -> void:
	var material := _mat(INK.lightened(0.05), 0.45)
	for i in points.size() - 1:
		var from: Vector3 = points[i]
		var to: Vector3 = points[i + 1]
		var piece := _cylinder(parent, (from + to) / 2.0, 0.012, from.distance_to(to) + 0.012, INK, material, 10)
		piece.look_at_from_position(piece.position, to, Vector3.UP if absf((to - from).normalized().y) < 0.9 else Vector3.RIGHT)
		piece.rotate_object_local(Vector3.RIGHT, PI / 2.0)

func _build_chair_caster(parent: Node3D, at: Vector3) -> void:
	var dark := _mat(INK.lightened(0.08), 0.4)
	for side in [-1, 1]:
		var wheel := _cylinder(parent, at + Vector3(0, 0.18, side * 0.07), 0.18, 0.11, INK, dark)
		wheel.rotation.x = PI / 2.0
		_cylinder(wheel, Vector3(0, side * 0.056, 0), 0.07, 0.004, STEEL, _mat(STEEL, 0.3, 0.7))
	_box(parent, at + Vector3(0.0, 0.36, 0), Vector3(0.22, 0.06, 0.08), INK, dark)
	_cylinder(parent, at + Vector3(0.0, 0.48, 0), 0.03, 0.2, STEEL, _mat(STEEL, 0.3, 0.7))

func _build_bin(parent: Node3D, at: Vector3) -> void:
	var mesh := CylinderMesh.new()
	mesh.top_radius = 0.42
	mesh.bottom_radius = 0.34
	mesh.height = 0.95
	mesh.radial_segments = 40
	var bin := MeshInstance3D.new()
	bin.mesh = mesh
	bin.material_override = _mat(Color("#3e5a5c"), 0.5, 0.3)
	bin.position = at + Vector3.UP * 0.475
	parent.add_child(bin)
	_cylinder(bin, Vector3(0, 0.47, 0), 0.43, 0.02, STEEL, _mat(STEEL, 0.3, 0.6))
	_paper_ball(bin, Vector3(0.1, 0.52, 0.05), 0.1)
	_paper_ball(bin, Vector3(-0.12, 0.5, -0.1), 0.09)

func _build_pencil(parent: Node3D, at: Vector3, yaw: float) -> void:
	var pencil := Node3D.new()
	pencil.position = at
	pencil.rotation.y = yaw
	parent.add_child(pencil)
	var body := _cylinder(pencil, Vector3.ZERO, 0.03, 0.7, Color("#f2c02e"), _mat(Color("#f2c02e"), 0.5), 6)
	body.rotation.z = PI / 2.0
	var tip_mesh := CylinderMesh.new()
	tip_mesh.top_radius = 0.0
	tip_mesh.bottom_radius = 0.03
	tip_mesh.height = 0.09
	tip_mesh.radial_segments = 6
	var tip := MeshInstance3D.new()
	tip.mesh = tip_mesh
	tip.material_override = _mat(Color("#e3c08f"), 0.8)
	tip.position = Vector3(0.395, 0, 0)
	tip.rotation.z = -PI / 2.0
	pencil.add_child(tip)
	var band := _cylinder(pencil, Vector3(-0.37, 0, 0), 0.031, 0.04, METAL, _mat(METAL, 0.25, 0.9), 12)
	band.rotation.z = PI / 2.0
	var eraser := _cylinder(pencil, Vector3(-0.41, 0, 0), 0.029, 0.04, Color("#f2a0a0"), _mat(Color("#f2a0a0"), 0.9), 12)
	eraser.rotation.z = PI / 2.0

func _paper_ball(parent: Node3D, at: Vector3, radius: float) -> void:
	var mesh := SphereMesh.new()
	mesh.radius = radius
	mesh.height = radius * 1.8
	mesh.radial_segments = 9
	mesh.rings = 5
	var ball := MeshInstance3D.new()
	ball.mesh = mesh
	ball.material_override = _mat(PAPER, 1.0)
	ball.position = at
	ball.rotation = Vector3(_rng.randf() * TAU, _rng.randf() * TAU, 0)
	parent.add_child(ball)

func _build_mug(parent: Node3D, at: Vector3) -> void:
	var mug := _cylinder(parent, at + Vector3.UP * 0.22, 0.17, 0.44, Color("#e9e4da"), _mat(Color("#e9e4da"), 0.25))
	_cylinder(mug, Vector3(0, 0.205, 0), 0.15, 0.04, Color("#4a2e1d"), _mat(Color("#4a2e1d"), 0.15))
	_cylinder(mug, Vector3(0, -0.02, 0), 0.172, 0.08, Color("#22665d"), _mat(Color("#22665d"), 0.3))
	_box(mug, Vector3(0.2, 0.02, 0), Vector3(0.05, 0.22, 0.04), Color("#e9e4da"), _mat(Color("#e9e4da"), 0.25))

func _build_lighting() -> void:
	var forward := _forward_plus()
	var light := DirectionalLight3D.new()
	light.rotation_degrees = Vector3(-50, -62, 0)
	light.light_color = Color("#fff0da")
	light.light_energy = 1.25 if forward else 0.75
	# A sun-sized disc gives contact-hardening soft shadows on Forward+.
	light.light_angular_distance = 1.2 if forward else 0.0
	light.shadow_enabled = true
	light.shadow_blur = 1.0 if forward else 1.5
	light.shadow_bias = 0.02
	light.shadow_normal_bias = 0.6
	light.directional_shadow_max_distance = 5.0
	add_child(light)
	var fill := DirectionalLight3D.new()
	fill.rotation_degrees = Vector3(-25, 140, 0)
	fill.light_color = Color("#bcd2e8")
	fill.light_energy = 0.12 if forward else 0.15
	add_child(fill)
	var world := WorldEnvironment.new()
	var environment := Environment.new()
	environment.background_mode = Environment.BG_COLOR
	environment.background_color = Color("#30383a")
	environment.tonemap_exposure = 1.05
	environment.tonemap_white = 1.0
	environment.fog_enabled = true
	environment.fog_light_color = Color("#3a4446")
	environment.fog_density = 0.035
	environment.fog_sky_affect = 0.0
	if forward:
		# The level is generated in code, so there is nothing to bake lightmaps for. SDFGI builds
		# the bounce light at run time from the same geometry, and SSAO/SSIL add contact detail.
		var sky := Sky.new()
		var sky_material := ProceduralSkyMaterial.new()
		sky_material.sky_top_color = Color("#a9c3d6")
		sky_material.sky_horizon_color = Color("#d9d4c8")
		sky_material.ground_horizon_color = Color("#8a8276")
		sky_material.ground_bottom_color = Color("#4a443d")
		sky.sky_material = sky_material
		environment.sky = sky
		environment.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
		environment.ambient_light_energy = 0.35
		environment.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
		environment.tonemap_mode = Environment.TONE_MAPPER_AGX
		environment.sdfgi_enabled = true
		environment.sdfgi_use_occlusion = true
		environment.sdfgi_cascades = 4
		environment.sdfgi_min_cell_size = 0.04
		environment.sdfgi_energy = 1.0
		environment.sdfgi_bounce_feedback = 0.4
		environment.ssao_enabled = true
		environment.ssao_radius = 0.18
		environment.ssao_intensity = 1.6
		environment.ssao_power = 1.4
		environment.ssao_detail = 0.6
		environment.ssil_enabled = true
		environment.ssil_radius = 0.6
		environment.ssil_intensity = 0.8
		environment.glow_enabled = true
		environment.glow_intensity = 0.5
		environment.glow_bloom = 0.04
		environment.glow_hdr_threshold = 1.1
		environment.adjustment_enabled = true
		environment.adjustment_saturation = 1.08
		environment.adjustment_contrast = 1.04
	else:
		# Compatibility fallback: a faint, slightly cool ambient keeps shadows readable without
		# washing colours out (sky ambient is too strong on that renderer).
		environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
		environment.ambient_light_color = Color("#c4ccd4")
		environment.ambient_light_energy = 0.28
		environment.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED
		environment.tonemap_mode = Environment.TONE_MAPPER_ACES
	world.environment = environment
	add_child(world)
