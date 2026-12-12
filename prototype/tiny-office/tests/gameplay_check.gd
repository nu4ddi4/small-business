extends SceneTree

## Headless checks for puzzle rules, jump timing and seat assignment.
##   godot --headless --path prototype/tiny-office --script res://tests/gameplay_check.gd

const Office = preload("res://office.gd")
const Run = preload("res://run.gd")
const Runner = preload("res://runner.gd")
const Session = preload("res://session.gd")
const Room = preload("res://room.gd")

var checks := 0
var failures := 0

func _initialize() -> void:
	_run.call_deferred()

func _check(ok: bool, label: String, detail := "") -> void:
	checks += 1
	if not ok:
		failures += 1
	print("%s %s%s" % ["ok  " if ok else "FAIL", label, "" if detail.is_empty() else " — " + detail])

func _tick(runner, axis: Vector2, jump: bool, delta := 1.0 / 60.0) -> void:
	runner.move_input(axis, jump, delta)
	await physics_frame

func _run() -> void:
	_puzzle_rules()
	_cooperation()
	await _coyote_and_buffer()
	_seats()
	_room_admission()
	_server_operations()
	print("GAMEPLAY_CHECK checks=%d failures=%d" % [checks, failures])
	quit(1 if failures > 0 else 0)

func _puzzle_rules() -> void:
	var run := Run.new()
	var active := [true, false]
	var bodies := [Office.START, Office.START]
	_check(run.interact(0, Office.START, false) == Run.Action.NONE, "fixtures require proximity")
	_check(run.interact(0, Vector3(-0.71, 0.22, 0.0), false) == Run.Action.DRAWER, "drawer extends at its handle")
	_check(run.interact(0, Office.BOARD_HANDLE, false) == Run.Action.NONE, "board is unavailable before the checkpoint")
	bodies[0] = Office.CHECKPOINT + Vector3.UP * 0.06
	run.tick(0.016, bodies, active, [false, true])
	_check(not run.progress.checkpoint, "flying over the desk cannot unlock the team checkpoint")
	bodies[0] = Office.CHECKPOINT
	run.tick(0.016, bodies, active, [true, true])
	_check(run.progress.checkpoint, "entering the desk unlocks the shared checkpoint")
	var solo := Run.new()
	solo.progress.checkpoint = true
	_check(solo.interact(0, Office.BOARD_NOTCH, false) == Run.Action.NONE, "notch requires the board to be turned")
	solo.interact(0, Office.BOARD_HANDLE, false)
	_check(solo.interact(0, Office.BOARD_HANDLE, false) == Run.Action.NONE, "turn lever cannot also secure the board")
	_check(solo.interact(0, Office.BOARD_NOTCH, false) == Run.Action.FIX_BOARD, "solo can secure the board at the notch")
	run.interact(0, Office.CLIP, false)
	run.interact(0, Office.BOARD_HANDLE, false)
	_check(run.progress.fixed and run.progress.clip == Run.CLIP_USED, "clip can turn and fasten the board in one action")
	_check(run.progress.chase == Run.Chase.DORMANT, "fixing the board is quiet")

	run.interact(0, Office.TRAY_HANDLE, false)
	run.tick(5.1, bodies, active, [true, true])
	_check(run.progress.chase == Run.Chase.ARMED, "waiting before crossing does not spend the chase")
	bodies[0] = Vector3(0.55, Office.tray_height(0.55), Office.LOUD_Z)
	run.tick(0.016, bodies, active, [false, true])
	_check(run.progress.chase == Run.Chase.ARMED, "a player in the air has not stepped onto the tray")
	run.tick(0.016, bodies, active, [true, true])
	_check(run.progress.chase == Run.Chase.WARNING, "first grounded crossing starts a warning")
	run.tick(Run.WARNING_SECONDS, bodies, active, [true, true])
	_check(run.progress.chase == Run.Chase.PURSUING, "pursuit starts after the warning")
	# With a second worker still jumping on the noisy path, retreating alone cannot cancel pursuit.
	active[1] = true
	bodies[1] = Vector3(1.0, Office.tray_height(1.0), Office.LOUD_Z)
	run.tick(0.001, bodies, active, [true, true])
	bodies[1].y = 0.68
	bodies[0] = Vector3(Office.CHASE_START + 0.24, 0.44, Office.QUIET_Z)
	_check(not run.tick(0.24 / Run.CLEANER_SPEED, bodies, active, [true, false]), "the cleaner does not catch players on the quiet route")
	_check(run.progress.chase == Run.Chase.PURSUING, "teammate jumping on the metal path keeps pursuit active")
	bodies[0] = Vector3(0.33, 0.43, Office.LOUD_Z)
	_check(not run.tick(0.016, bodies, active, [true, false]), "waiting on the desk lip is safe during a partner's chase")
	bodies[0] = Vector3(0.39, Office.tray_height(0.39), Office.LOUD_Z)
	_check(run.tick(0.016, bodies, active, [true, true]), "the cleaner catches a player in the noisy lane")
	_check(run.progress.retries == 1 and run.progress.drawer and run.progress.checkpoint, "capture retains the drawer and checkpoint")
	_check(run.progress.fixed and not run.progress.tray and run.progress.clip == Run.CLIP_USED, "capture keeps the secured board and its clip")

	active[1] = false
	bodies[0] = Office.STOP_BUTTON
	_check(Run.all_on_shelf(bodies, active, [true, true]), "solo arrival is enough")
	active[1] = true
	_check(not Run.all_on_shelf(bodies, active, [true, true]), "co-op needs the second player")
	_check(run.interact(0, Office.STOP_BUTTON, false) == Run.Action.WAIT_TEAM, "an early button press waits")
	bodies[1] = Vector3(1.98, 0.87, Office.LOUD_Z)
	_check(Run.all_on_shelf(bodies, active, [true, true]), "both players standing on the shelf can finish")
	_check(not Run.all_on_shelf(bodies, active, [true, false]), "jumping over the shelf edge does not count as standing there")
	_check(run.interact(0, Office.STOP_BUTTON, true) == Run.Action.STOP, "button completes the expedition")

func _cooperation() -> void:
	var room := Room.new()
	room.public = true
	room.peer_ids.append(1)
	_check(room.can_match(), "public lobby is available")
	room.away[1] = true
	_check(not room.can_match(), "away host does not receive quick joins")
	room.away.clear()
	room.phase = Room.Phase.PLAYING
	room.run = Run.new()
	room.paused = true
	_check(not room.can_match(), "paused room cannot be matched")
	room.paused = false
	room.run.progress.chase = Run.Chase.WARNING
	_check(not room.can_match(), "active chase cannot be matched")
	room.phase = Room.Phase.RESULT
	_check(not room.can_match(), "results are excluded from quick join")
	room.free()
	var run := Run.new()
	run.set_team(true)
	run.interact(0, Vector3(-0.70, 0.22, 0), false)
	_check(not run.progress.drawer, "duo pull allows the teammate to help")
	run.interact(1, Vector3(-0.82, 0.22, 0), false)
	_check(run.progress.drawer and "서랍" in run.cooperation, "second worker unlocks the drawer immediately")
	run.progress.checkpoint = true
	run.interact(0, Office.CLIP, false)
	run.interact(0, Office.TRAY_HANDLE, false)
	var bodies := [Vector3(0.55, Office.tray_height(0.55), Office.LOUD_Z), Office.TRAY_HANDLE]
	var active := [true, true]
	var grounded := [true, true]
	run.tick(0.01, bodies, active, grounded)
	_check(is_equal_approx(run.warning_left, Run.WARNING_SECONDS + 1.5), "clip extends the warning")
	run.request_help(0, bodies[0])
	_check(not run.progress.help[0].is_empty(), "runner requests brake")
	run.interact(1, Office.TRAY_HANDLE, false)
	run.tick(1.5, bodies, active, grounded)
	_check(run.progress.help[0].is_empty() and run.warning_left > Run.WARNING_SECONDS, "brake holds countdown and clears request")
	_check(run.interact(1, Office.TRAY_HANDLE, false) == Run.Action.NONE, "only one brake per crossing")
	run.tick(3.0, bodies, active, grounded)
	run.progress.cleaner_x = 0.54
	bodies[0].y += 0.16
	_check(not run.tick(0.01, bodies, active, [false, true]), "jump clears cleaner")
	bodies[0].y -= 0.16
	bodies[1] = Office.STOP_BUTTON
	_check(run.tick(0.01, bodies, active, grounded) and run.caught == [0], "shelf worker keeps position")
	_check(run.progress.clip == Run.CLIP_AVAILABLE, "metal clip returns after reset")
	run.interact(1, Vector3(1.92, 0.87, 0), false)
	_check(run.progress.assist, "shelf worker can deploy steps")

func _platform(world: Node3D) -> void:
	var body = StaticBody3D.new()
	var collider = CollisionShape3D.new()
	var box = BoxShape3D.new()
	box.size = Vector3(0.6, 0.06, 0.4)
	collider.shape = box
	body.add_child(collider)
	body.position = Vector3(0, -0.03, 0)
	world.add_child(body)

func _settled_runner(world: Node3D) -> Object:
	var runner = Runner.new()
	world.add_child(runner)
	runner.configure(0, false)
	runner.position = Vector3(0, 0.02, 0)
	for tick in 60:
		await _tick(runner, Vector2.ZERO, false)
		if runner.grounded:
			break
	return runner

func _coyote_and_buffer() -> void:
	var world = Node3D.new()
	root.add_child(world)
	_platform(world)
	var runner = await _settled_runner(world)
	_check(runner.grounded, "runner settles on the platform")

	# Walk off the edge (platform half width 0.30) and jump two ticks later.
	var left_floor := false
	for tick in 60:
		await _tick(runner, Vector2(1, 0), false)
		if not runner.grounded:
			left_floor = true
			break
	_check(left_floor, "runner walks off the platform edge")
	_check(runner.position.x > 0.25, "runner is past the edge when airborne", "x=%.3f" % runner.position.x)
	await _tick(runner, Vector2(1, 0), false)
	await _tick(runner, Vector2(1, 0), true)
	_check(runner.velocity.y > 1.0, "coyote jump fires two ticks after leaving the edge",
		"velocity.y=%.2f" % runner.velocity.y)

	# The same late press must be refused well after the edge (no free air jump).
	var late = await _settled_runner(world)
	var off := false
	for tick in 60:
		await _tick(late, Vector2(1, 0), false)
		if not late.grounded:
			off = true
			break
	_check(off, "second runner walks off the platform edge")
	for tick in 10:
		await _tick(late, Vector2(1, 0), false)
	await _tick(late, Vector2(1, 0), true)
	_check(late.velocity.y < 0.0, "a press well after the edge is not a coyote jump",
		"velocity.y=%.2f" % late.velocity.y)

	# Jump buffer: press while still falling, several ticks before touchdown.
	var falling = Runner.new()
	world.add_child(falling)
	falling.configure(0, false)
	falling.position = Vector3(0, 0.16, 0)
	var pressed := false
	var landed := false
	var peak := 0.0
	var fired := false
	for tick in 60:
		var early: bool = falling.position.y < 0.05 and not falling.grounded and not pressed
		await _tick(falling, Vector2.ZERO, early)
		pressed = pressed or early
		landed = landed or falling.grounded
		if landed:
			peak = maxf(peak, falling.position.y)
		if falling.velocity.y > 0.5:
			fired = true
	_check(pressed, "jump pressed while the runner was still falling")
	_check(fired, "buffered jump fires after landing")
	_check(peak > 0.12, "buffered jump reaches a full height", "peak=%.3f" % peak)

	# A press on the ground still jumps on the same tick.
	var standing = await _settled_runner(world)
	await _tick(standing, Vector2.ZERO, true)
	_check(standing.velocity.y > 1.0, "grounded jump fires immediately", "velocity.y=%.2f" % standing.velocity.y)
	world.queue_free()
	await process_frame

func _seats() -> void:
	var room = Room.new()
	var cases := [
		[[0, 0], [11], [11, 0], "a lone player takes seat zero"],
		[[11, 0], [11, 22], [11, 22], "a newcomer takes the free seat"],
		[[0, 22], [22], [0, 22], "seat one keeps its seat after seat zero left"],
		[[11, 0], [11], [11, 0], "seat zero keeps its seat after seat one left"],
		[[11, 22], [11], [11, 0], "a stale seat entry for a left player is ignored"],
		[[11, 22], [11, 22], [11, 22], "both players keep their seats"],
	]
	for entry in cases:
		room.seats = entry[0]
		room.peer_ids.assign(entry[1])
		var got: Array = room.assign_seats()
		_check(got == entry[2], "seats: " + entry[3], "got=%s expected=%s" % [got, entry[2]])
	room.free()

func _room_admission() -> void:
	var room := Room.new()
	room.seats = [0, 22]
	room.peer_ids.append(22)
	room.reservations["returning-worker"] = {"seat": 0, "expires": 25}
	_check(room.full() and room.open_seat() == -1, "a reserved seat counts toward capacity")
	room.expire_reservations(24)
	_check(room.full(), "reservation lasts until its deadline")
	room.expire_reservations(25)
	_check(not room.full() and room.open_seat() == 0, "expiry opens the original seat")
	room.free()

	var server := Session.new()
	var now := server.budget_updated_ms
	for attempt in int(server.CREATE_BURST):
		server._take_admission_budget(true, now)
	_check(not server._take_admission_budget(true, now), "room creation budget caps a burst")
	_check(server._take_admission_budget(false, now), "room creation and joining have separate budgets")
	_check(server._take_admission_budget(true, now + 2000), "creation budget refills over time")
	for attempt in int(server.JOIN_BURST):
		server._take_admission_budget(false, now + 2000)
	_check(not server._take_admission_budget(false, now + 2000), "room join budget caps a burst")
	_check(server._take_admission_budget(false, now + 2200), "join budget refills over time")
	server.free()

func _server_operations() -> void:
	for value in ["2027-02-29 00:00", "2028-04-31 12:00", "2028-02-01 -1:00",
			"2028-01-01 01:-1", "2028-01-01 12:00 +14:01", "2028-01-01 12:00 +01:60"]:
		_check(Session.parse_maintenance(value) == -1, "reject invalid schedule " + value)
	var leap := Session.parse_maintenance("2028-02-29 12:00 +09:00")
	_check(leap > 0 and leap == Session.parse_maintenance("2028-02-29 03:00 UTC"), "leap day and UTC offset")
	var server := Session.new()
	server.config_path = "user://operations-test.cfg"
	var cfg := ConfigFile.new()
	cfg.set_value("server", "notice", "new")
	cfg.set_value("server", "maintenance", "invalid")
	server.notice = "old"
	server.maintenance_at = int(Time.get_unix_time_from_system()) + 120
	cfg.save(server.config_path)
	server._reload_config()
	_check(server.config_failed and server.notice == "old" and server._maintenance_near() and not server._maintenance_due(), "invalid reload keeps entire schedule and notice")
	cfg.set_value("server", "maintenance", "")
	cfg.save(server.config_path)
	server._reload_config()
	_check(not server.config_failed and server.notice == "new" and not server._maintenance_near(), "same-second retry accepts corrected settings")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(server.config_path))
	server._reload_config()
	_check(server.config_failed and server.notice == "new", "missing file keeps last settings")
	server.maintenance_at = int(Time.get_unix_time_from_system())
	_check(server._maintenance_due(), "admission closes before the next physics tick")
	server.maintenance_started = true
	server.maintenance_at = 0
	_check(server._maintenance_due(), "admission stays closed through shutdown")
	server.free()
	var room := Room.new()
	room.session = Session.new()
	room.phase = Room.Phase.PLAYING
	room.peer_ids.append(42)
	room.seats[0] = 42
	room.peer_tickets[42] = "test-ticket"
	room.run = Run.new()
	root.add_child(room)
	room._spawn_runners()
	room.incoming[0][12] = [Vector2.RIGHT, 1]
	room.runners[0].jump_buffer = 0.1
	room.runners[0].direction = Vector2.RIGHT
	room.resume_left = 2.0
	room.remove_peer(42, 5000)
	_check(room.incoming[0].is_empty() and room.runners[0].direction == Vector2.ZERO and room.runners[0].jump_buffer == 0.0, "departure clears movement and buffered jump")
	_check(room.resume_left == 0.0 and room.reservations["test-ticket"].seat == 0, "departure clears countdown and reserves original seat")
	_check(room.session.counters.departures == 1, "departure counted once")
	room.session.free()
	room.free()
