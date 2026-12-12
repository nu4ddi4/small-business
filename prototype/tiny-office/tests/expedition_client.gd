extends SceneTree

const Session = preload("res://main.tscn")
const Office = preload("res://office.gd")
const Run = preload("res://run.gd")
# Stop within interaction reach while staying clear of the solid lever and folded tray.
const BOARD_APPROACH := Office.BOARD_HANDLE + Vector3(0, 0, 0.10)
const TRAY_APPROACH := Office.TRAY_HANDLE - Vector3(0.105, 0, 0)

var game: Node
var sequence := 0
var jumps := 0
var commands: Array = []
var axis := Vector2.ZERO
var results: Dictionary = {}
var snapshot: Array = []
var snapshot_expedition := -1
var role: String
var failed := false

func _initialize() -> void:
	_test.call_deferred()

func _test() -> void:
	var arguments := OS.get_cmdline_user_args()
	role = arguments[2]
	game = Session.instantiate()
	root.add_child(game)
	game.expedition_finished.connect(_record_result)
	# Drive the same input and interaction RPCs as PC clients, using snapshots for waypoints.
	game.set_physics_process(false)
	physics_frame.connect(_client_tick)
	# The primary or solo worker makes the room; the partner joins with the code passed on.
	game.connect_room(arguments[3], int(arguments[0]), arguments[1], false, arguments[4] if arguments.size() > 4 else "")
	if role != "partner":
		if not await _until(func(): return game.view.screen == "lobby", "lobby"):
			return
		game.request_expedition.rpc_id(1, game.expedition_id)
	if not await _until(func(): return game.playing and _ready_state(), "first expedition"):
		return

	if role == "partner":
		if game.slot != 1 or not _progress().checkpoint or not _progress().drawer or not _at_checkpoint():
			_fail("Late joiner did not spawn at the unlocked checkpoint")
			return
	else:
		if not await _climb_to_desk():
			return
		if role == "primary":
			print("EXPEDITION_TEST checkpoint ROOM_CODE=%s" % game.room_code)
			if not await _until(func(): return _shared()[1] == [true, true], "late partner seated"):
				return

	if role != "solo" and not await _clip_departure():
		return
	if not await _capture_and_retry():
		return
	if not await _quiet(false):
		return
	if not await _until(func(): return results.has(1), "quiet route result"):
		return
	if results[1] != [1, true]:
		_fail("Result did not report completion and one capture")
		return
	print("EXPEDITION_TEST quiet after capture " + role)

	if not await _ready_for_replay(2):
		return
	var fresh := Run.new()
	fresh.set_team(role != "solo")
	if _progress() != fresh.progress or game.slot != int(role == "partner"):
		_fail("Replay did not reset the course and keep seats")
		return
	if not await _climb_to_desk():
		return
	if not await _loud():
		return
	if not await _until(func(): return results.has(2), "loud route result"):
		return
	if results[2] != [0, true]:
		_fail("Clean run registered a capture")
		return
	if role == "solo":
		# Run 2 was the first replay. Finish another nine in the same room.
		for generation in range(3, 12):
			if not await _ready_for_replay(generation):
				return
			if _progress() != Run.new().progress:
				_fail("Stale puzzle state in replay %d" % generation)
				return
			if not await _climb_to_desk() or not await _quiet(false):
				return
			if not await _until(func(): return results.has(generation), "repeated solo completion"):
				return
			if results[generation] != [0, true]:
				_fail("Stale result in replay %d" % generation)
				return
	if role != "solo" and not await _swapped_roles_and_departure():
		return
	print("EXPEDITION_TEST passed both routes " + role)
	physics_frame.disconnect(_client_tick)
	game.leave_room()
	game.queue_free()
	await create_timer(0.15).timeout
	quit()

func _clip_departure() -> bool:
	if role == "partner":
		if not await _move(Office.CLIP):
			return false
		_interact()
		if not await _until(func(): return _progress().clip == game.slot, "partner carries clip"):
			return false
		await create_timer(0.35).timeout
		var ticket: String = game._last_room.ticket
		# Drop the transport without asking to leave. The normal reconnect UI retries.
		game._close_connection()
		game._server_dropped()
		snapshot.clear()
		snapshot_expedition = -1
		return await _until(func(): return _ready_state() and _at_checkpoint() and game.slot == 1 \
			and game.expedition_id == 1 and game._last_room.ticket == ticket, "clip holder reclaims the reserved seat")
	if not await _until(func(): return _progress().clip == 1, "clip was collected"):
		return false
	if not await _until(func(): return _progress().clip == Run.CLIP_AVAILABLE and not _shared()[1][1], "departed worker releases clip"):
		return false
	return await _until(func(): return _shared()[1][1], "partner returns")

func _ready_for_replay(next: int) -> bool:
	if role != "partner":
		game.request_expedition.rpc_id(1, game.expedition_id)
	if role != "solo":
		if role == "primary":
			game.request_expedition.rpc_id(1, game.expedition_id)
		if not await _until(func(): return game.view.screen == "result" and game.view.replay_status.text == "다시 탐험 1/2", "first replay vote visible"):
			return false
		if role == "partner":
			await create_timer(0.4).timeout
			if game.view.screen != "result" or game.view.replay_button.disabled:
				_fail("Other worker's vote changed the second worker's readiness")
				return false
			game.request_expedition.rpc_id(1, game.expedition_id)
	return await _until(func(): return game.playing and game.expedition_id == next and _ready_state(), "replay starts")

func _swapped_roles_and_departure() -> bool:
	if not await _ready_for_replay(3):
		return false
	if not await _climb_to_desk():
		return false
	if not await _quiet(true):
		return false
	if not await _until(func(): return results.has(3) and results[3] == [0, true], "swapped roles complete the quiet route"):
		return false
	if role == "partner":
		return await _until(func(): return game.view.screen == "result" and game.view.replay_status.text == "다시 탐험 1/2", "ready before coworker leaves")
	game.request_expedition.rpc_id(1, game.expedition_id)
	return await _until(func(): return game.playing and game.expedition_id == 4 and _ready_state() and _shared()[1] == [true, false], "remaining ready player starts when coworker leaves")

func _climb_to_desk() -> bool:
	if not await _move(Vector3(-1.34, 0.0, 0.0)):
		return false
	if not await _move(Vector3(-1.10, 0.105, 0.0), true):
		return false
	if not await _move(Vector3(-0.8, 0.22, 0.0), true):
		return false
	if not await _move(Vector3(-0.704, 0.22, 0.0)):
		return false
	if role != "partner" and not _progress().drawer:
		if not await _until(func(): return game.view.current_help.text.contains("서랍 당기기"), "drawer prompt"):
			return false
		_interact()
	if not await _until(func(): return _progress().drawer, "drawer opens"):
		return false
	if not await _move(Vector3(-0.53, 0.33, 0.0), true):
		return false
	if not await _move(Office.CHECKPOINT, true):
		return false
	return await _until(func(): return _progress().checkpoint, "checkpoint unlocks")

func _capture_and_retry() -> bool:
	if role != "partner":
		if not await _move(TRAY_APPROACH):
			return false
		_interact()
		if not await _until(func(): return _progress().chase == Run.Chase.ARMED, "tray armed"):
			return false
		if not await _move(Vector3(0.58, Office.tray_height(0.58), Office.LOUD_Z)):
			return false
		if not await _until(func(): return _progress().chase == Run.Chase.WARNING, "first step starts warning"):
			return false
		if not await _move(TRAY_APPROACH):
			return false
		await create_timer(4.0).timeout
		if _progress().chase != Run.Chase.ARMED or _progress().retries != 0:
			_fail("Retreating to the desk spent the chase or punished the team")
			return false
		if not await _move(Vector3(0.58, Office.tray_height(0.58), Office.LOUD_Z)):
			return false
		if not await _until(func(): return _progress().chase == Run.Chase.WARNING, "stepping back on restarts the warning"):
			return false
	if not await _until(func(): return _progress().retries == 1 and _at_checkpoint(), "capture returns everyone to desk"):
		return false
	var progress := _progress()
	if not progress.drawer or not progress.checkpoint or progress.fixed or progress.tray or progress.chase != Run.Chase.DORMANT:
		_fail("Capture did not retain the drawer and reset both routes")
		return false
	return true

func _quiet(swapped: bool) -> bool:
	var turns_board := (role == "partner") == swapped
	if turns_board:
		if not await _move(BOARD_APPROACH):
			return false
		if role != "solo" and not await _until(func(): return snapshot[0][1 - game.slot][0].distance_to(Office.BOARD_NOTCH) < 0.08, "coworker stands at the notch"):
			return false
		_interact()
		if not await _until(func(): return _progress().turned, "turn board without clip"):
			return false
	if role == "solo" or not turns_board:
		if not await _approach_notch():
			return false
		if not await _until(func(): return _progress().turned, "board ready at notch"):
			return false
		_interact()
	if not await _until(func(): return _progress().fixed, "fix board in notch"):
		return false
	if role == "partner" and not swapped:
		if not await _until(func(): return Run.on_shelf(snapshot[0][0][0]), "first worker on shelf"):
			return false
		await create_timer(0.8).timeout
		if not game.playing:
			_fail("The stop button finished before both players reached the shelf")
			return false
	if turns_board and role != "solo" and not await _approach_notch():
		return false

	if not await _move(Vector3(1.014, 0.43, Office.QUIET_Z)):
		return false
	for step in [
		Vector3(1.218, 0.54, Office.QUIET_Z),
		Vector3(1.422, 0.65, Office.QUIET_Z),
		Vector3(1.645, 0.76, Office.QUIET_Z),
		Vector3(1.91, 0.87, Office.QUIET_Z),
	]:
		if not await _move(step, true, role == "partner" and Run.on_shelf(step)):
			return false
	if _progress().chase != Run.Chase.DORMANT:
		_fail("The quiet route triggered a chase")
		return false
	return await _reach_button()

func _approach_notch() -> bool:
	if not await _move(Vector3(0.10, Office.DESK_TOP, -0.08)):
		return false
	if not await _move(Vector3(0.10, Office.DESK_TOP, Office.QUIET_Z)):
		return false
	return await _move(Office.BOARD_NOTCH)

func _loud() -> bool:
	if not await _move(TRAY_APPROACH):
		return false
	if role != "partner":
		if not await _until(func(): return role == "solo" or snapshot[0][1][0].distance_to(TRAY_APPROACH) < 0.07, "partner beside tray"):
			return false
		_interact()
	if not await _until(func(): return _progress().tray, "tray down for sprint"):
		return false
	if role == "partner":
		# Each runner exercises the chase; spacing them avoids racing the test bot
		# against another body on the narrow landing.
		if not await _until(func(): return Run.on_shelf(snapshot[0][0][0]) and _progress().chase == Run.Chase.ARMED, "first worker clears the tray"):
			return false
	else:
		await create_timer(5.15).timeout
		if _progress().chase != Run.Chase.ARMED:
			_fail("Waiting on the desk spent the chase")
			return false
	if not await _move(Vector3(1.23, 0.60, Office.LOUD_Z)):
		return false
	if _progress().chase not in [Run.Chase.WARNING, Run.Chase.PURSUING]:
		_fail("The noisy route did not start a chase on the tray")
		return false
	for step in [
		Vector3(1.45, 0.72, Office.LOUD_Z),
		Vector3(1.66, 0.82, Office.LOUD_Z),
		Vector3(1.94, 0.87, Office.LOUD_Z),
	]:
		if not await _move(step, true, role == "partner" and Run.on_shelf(step)):
			return false
	return await _reach_button()

func _reach_button() -> bool:
	if role == "partner":
		return true
	if not await _move(Office.STOP_BUTTON):
		return false
	if role == "primary" and game.expedition_id == 1:
		if not await _until(func(): return game.view.current_help.text.contains("동료가 선반"), "button waits for partner"):
			return false
		_interact()
		await create_timer(0.22).timeout
		if not game.playing:
			_fail("The server accepted the button before both players arrived")
			return false
	if not await _until(func(): return _shared()[3], "all active players on shelf"):
		return false
	_interact()
	return true

func _move(target: Vector3, jump := false, finish_on_shelf := false) -> bool:
	var deadline := Time.get_ticks_msec() + 5000
	var generation: int = game.expedition_id
	var last := Vector3.ZERO
	var peak := -1.0
	var ack: Array = []
	var stop_at := 0
	if jump:
		jumps += 1
	while Time.get_ticks_msec() < deadline and game.playing and game.expedition_id == generation:
		if _ready_state():
			var body: Array = snapshot[0][game.slot]
			last = body[0]
			peak = maxf(peak, last.y)
			ack = body.slice(3)
			var offset := Vector2(target.x - last.x, target.z - last.z)
			if offset.length() < 0.043:
				axis = Vector2.ZERO
				if stop_at > 0 and body[4] >= stop_at and absf(last.y - target.y) < 0.025 and body[3]:
					return true
				if stop_at == 0:
					stop_at = sequence + 1
			else:
				axis = (offset / (0.075 if jump else 0.16)).limit_length()
				stop_at = 0
		await physics_frame
	axis = Vector2.ZERO
	if finish_on_shelf and results.has(generation):
		return true
	_fail("Could not reach %s from %s (expedition %d, peak %.3f, input %d, jumps %d, server %s)" % [target, last, game.expedition_id, peak, sequence, jumps, str(ack)])
	return false

func _send_input() -> void:
	sequence += 1
	commands.append([sequence, axis, jumps])
	if commands.size() > 4:
		commands.pop_front()
	game.inputs.rpc_id(1, game.expedition_id, commands)

func _interact() -> void:
	game.interact.rpc_id(1, game.expedition_id)

func _record_result(_seconds: int, retries: int) -> void:
	# The other client can start a new expedition as soon as the result is shown.
	# Record receipt even if the next screen arrives before a polling timer resumes.
	var rendered := _has_label("비상 정지 완료") and _has_label("탐험 시간", "붙잡힌 횟수 %d" % retries)
	results[game.expedition_id] = [retries, rendered]

func _has_label(prefix: String, includes := "") -> bool:
	for child in game.view.form.get_children():
		if child is Label and child.text.begins_with(prefix) and (includes.is_empty() or child.text.contains(includes)):
			return true
	return false

func _at_checkpoint() -> bool:
	return snapshot[0][game.slot][0].distance_to(Office.CHECKPOINT) < 0.13

func _client_tick() -> void:
	if game.run_paused:
		return
	if not game.playing:
		return
	if snapshot_expedition != game.expedition_id:
		sequence = 0
		jumps = 0
		axis = Vector2.ZERO
		commands.clear()
		snapshot.clear()
		snapshot_expedition = game.expedition_id
	if not game.received.is_empty():
		snapshot = game.received.duplicate()
		game._apply_state(1.0 / Engine.physics_ticks_per_second)
	_send_input()

func _ready_state() -> bool:
	return snapshot_expedition == game.expedition_id and not snapshot.is_empty()

func _shared() -> Array:
	return snapshot[1]

func _progress() -> Dictionary:
	return _shared()[0]

func _until(condition: Callable, context: String, timeout_ms := 16000) -> bool:
	var deadline := Time.get_ticks_msec() + timeout_ms
	while not condition.call() and Time.get_ticks_msec() < deadline:
		await create_timer(0.02).timeout
	if condition.call():
		return true
	_fail("Timed out: " + context)
	return false

func _fail(message: String) -> void:
	if not failed:
		failed = true
		printerr("EXPEDITION_TEST " + role + ": " + message)
		quit(1)
