extends SceneTree

## One player in the multi-room check. Two rooms run side by side on one open server: the host's
## room, which a guest joins by code, and a solo room. A stranger tries a code that does not
## exist. Nothing from one room may reach the other. Two more players use quick join: the first
## opens a public room, the second lands in it and is then sent away by the first.
## Then a player whose game ends without leaving comes back from the seat saved on disk, and a
## watcher sees a new notice and a maintenance stop arrive without a server restart.

const Session = preload("res://main.tscn")
const Office = preload("res://office.gd")
const Voice = preload("res://voice.gd")
const NOTICE := "오늘 밤 11시 점검"
const NEW_NOTICE := "곧 점검합니다"

var game: Node
var role: String

func _initialize() -> void:
	_test.call_deferred()

func _test() -> void:
	var arguments := OS.get_cmdline_user_args()
	role = arguments[1]
	game = Session.instantiate()
	root.add_child(game)
	game.view.settings.voice_mode = Voice.Mode.OFF
	# An open server: no key at all.
	if role.begins_with("quick"):
		game.connect_room("127.0.0.1", int(arguments[0]), "", false, "", "", true)
	elif role == "resume":
		pass
	else:
		game.connect_room("127.0.0.1", int(arguments[0]), "", false, arguments[2] if arguments.size() > 2 else "")
	match role:
		"quick_a":
			await _quick_host()
		"quick_b":
			await _quick_guest(arguments[2])
		"host":
			await _host()
		"solo":
			await _solo()
		"guest":
			await _guest()
		"stranger":
			await _stranger()
		"crash":
			await _crash()
		"resume":
			await _resume(arguments[2])
		"watch":
			await _watch()
		"late":
			await _late()

func _host() -> void:
	if not await _until(func(): return game.view.screen == "lobby" and not game.room_code.is_empty(), "the host's room"):
		return
	print("ROOMS_TEST host ready ROOM_CODE=%s" % game.room_code)
	var counts: Dictionary = game.view.audio.counts
	if not await _until(func(): return int(counts.get("join", 0)) > 0, "the guest", 20000):
		return
	# Ready on its own does not start a run for two.
	if not await _until(func(): return game.view._lobby_state[0] == 2, "two in the lobby"):
		return
	game.request_expedition.rpc_id(1, game.expedition_id)
	# One of two ready: the lobby shows it and waits for the guest.
	var own_ready := func() -> bool:
		var state: Array = game.view._lobby_state
		return state[2] >= 0 and state[2] < state[1].size() and state[1][state[2]]
	if not await _until(own_ready, "the host's ready stamp"):
		return
	if game.playing:
		_fail("The run started with only one of two ready")
		return
	if game.view._lobby_button.text != "준비 취소":
		_fail("The ready stamp did not turn into a cancel: %s" % game.view._lobby_button.text)
		return
	if not await _until(func(): return game.playing and not game.latest_state.is_empty() and game.latest_state[1] == [true, true], "both seats filled"):
		return
	if not await _until(func(): return int(counts.get("ping", 0)) > 0, "the guest's ping"):
		return
	if not await _until(func(): return game.view.callouts_shown > 0 and game.view.slip.text.ends_with("기다려!"), "the guest's callout"):
		return
	if game.server_notice != NOTICE or game.view._notice_text.text != NOTICE:
		_fail("The server notice did not arrive: %s" % game.server_notice)
		return
	if not game.is_host or game.room_public:
		_fail("The room maker should host a private room")
		return
	if not await _until(func(): return game.coworker_away and game.view._nametag.text.contains("자리 비움"), "the guest going away"):
		return
	# With a coworker in the run, the menu does not hold it.
	game.set_paused(true)
	await create_timer(1.0).timeout
	if game.run_paused:
		_fail("A shared run was paused")
		return
	game.set_paused(false)
	_pass("host shares a run with the guest, hears its ping and reads its callout")

func _solo() -> void:
	if not await _until(func(): return game.view.screen == "lobby" and not game.room_code.is_empty(), "the solo room"):
		return
	game.request_expedition.rpc_id(1, game.expedition_id)
	if not await _until(func(): return game.playing and not game.latest_state.is_empty(), "the solo run"):
		return
	print("ROOMS_TEST solo ready ROOM_CODE=%s" % game.room_code)
	# The other room's workers stand on the same spot in their own world; this one is never pushed.
	await create_timer(8.0).timeout
	var counts: Dictionary = game.view.audio.counts
	if game.latest_state[1] != [true, false]:
		_fail("The solo room shows other seats: %s" % str(game.latest_state[1]))
		return
	if int(counts.get("ping", 0)) != 0 or int(counts.get("join", 0)) != 0:
		_fail("Another room's ping or join reached the solo room: %s" % str(counts))
		return
	var start: Vector3 = Office.START + Vector3(0, 0, -0.08)
	var own: Vector3 = game.runners[game.slot].position
	if Vector2(own.x - start.x, own.z - start.z).length() > 0.02:
		_fail("The solo worker was pushed from %s to %s" % [start, own])
		return
	var generation: int = game.expedition_id
	game._close_connection()
	game._server_dropped()
	if not await _until(func(): return game.playing and game.expedition_id == generation and game.slot == 0, "the solo run resumes"):
		return
	# Alone, the menu holds the run: the clock does not move while it is open.
	if not await _until(func(): return not game.latest_state.is_empty(), "state after rejoining"):
		return
	game.set_paused(true)
	if not await _until(func(): return game.run_paused, "the held run"):
		return
	var held: int = game.latest_state[2]
	await create_timer(3.0).timeout
	game.set_paused(false)
	if not await _until(func(): return not game.run_paused and game.latest_state[2] != held, "the run going on"):
		return
	if game.latest_state[2] - held > 1:
		_fail("The clock ran while the run was held: %d -> %d" % [held, game.latest_state[2]])
		return
	# Simulate dropped input batches without closing the transport. The 1 s gap fits
	# the normal input window, larger gaps must recover via the reliable RPC.
	for seconds in [1, 3, 5, 8]:
		game.seq += seconds * Engine.physics_ticks_per_second
		game.history.clear()
		var skipped: int = game.seq
		if not await _until(func(): return game.last_ack > skipped and not game.sync_pending, "input recovery after %ds" % seconds):
			return
		if game.expedition_id != generation or not game.playing:
			_fail("Input recovery restarted the expedition")
			return
	_pass("solo room stays apart, the same run resumes and the menu holds it")

func _guest() -> void:
	if not await _until(func(): return game.view.screen == "lobby" and game.view._lobby_state[0] == 2 and true in game.view._lobby_state[1], "the host's ready", 20000):
		return
	# The host is ready; the guest's press starts the run. The pause lets the host check first
	# that one ready press alone did not start it.
	await create_timer(1.5).timeout
	game.request_expedition.rpc_id(1, game.expedition_id)
	if not await _until(func(): return game.playing and game.slot == 1, "the host's run", 20000):
		return
	for i in 3:
		await create_timer(0.5).timeout
		game.ping_up.rpc_id(1, game.expedition_id, Office.START + Vector3(0.1 * i, 0, 0), Vector3.UP)
	game.send_callout(1)
	if game.is_host:
		_fail("The guest was told it hosts the room")
		return
	# After the host has read the callout, the guest steps away from the keyboard.
	await create_timer(1.5).timeout
	game.set_away(true)
	await create_timer(3.0).timeout
	_pass("guest joined by code as seat 1")

func _stranger() -> void:
	if not await _until(func(): return game.view.screen == "connect" and game.multiplayer.multiplayer_peer == null, "the refusal"):
		return
	if game.playing or not game.room_code.is_empty():
		_fail("A wrong code got into a room")
		return
	_pass("a wrong code is refused")

func _quick_host() -> void:
	if not await _until(func(): return game.view.screen == "lobby" and not game.room_code.is_empty(), "a public room"):
		return
	if not game.room_public or not game.is_host:
		_fail("Quick join with no open seat should open a public room to host")
		return
	var first: String = game.room_code
	print("ROOMS_TEST quick_a ready ROOM_CODE=%s" % first)
	if not await _until(func(): return game.view._lobby_state[0] == 2, "the quick guest", 20000):
		return
	var kick = game.view.form.find_child("KickCoworker", true, false)
	if kick == null:
		_fail("The host has no way to send the coworker away")
		return
	# Two presses: the first only asks.
	kick.pressed.emit()
	await create_timer(0.3).timeout
	if game.view._lobby_state[0] != 2:
		_fail("One press already sent the coworker away")
		return
	kick.pressed.emit()
	if not await _until(func(): return game.view._lobby_state[0] == 1 and game.room_code != first and not game.room_public, "the kick and the new code"):
		return
	if game.view.form.find_child("KickCoworker", true, false) != null:
		_fail("The kick link stayed with nobody to send away")
		return
	# The sent-away player must not come back on its rejoin ticket.
	await create_timer(4.0).timeout
	if game.view._lobby_state[0] != 1:
		_fail("The sent-away coworker came back")
		return
	_pass("quick join opened a public room; the host sent the coworker away and got a new code")

func _quick_guest(expected: String) -> void:
	if not await _until(func(): return game.view.screen == "lobby" and not game.room_code.is_empty(), "the public room"):
		return
	if game.room_code != expected or game.is_host:
		_fail("Quick join did not find the waiting public room: %s" % game.room_code)
		return
	if not await _until(func(): return game.view.screen == "connect" and game.multiplayer.multiplayer_peer == null, "being sent away", 20000):
		return
	if not _form_says("내보냈"):
		var said := []
		for node in game.view.form.find_children("*", "Label", true, false):
			said.append(node.text)
		_fail("The connect screen does not say why the room was left: %s" % str(said))
		return
	await create_timer(3.0).timeout
	if game.view.screen != "connect" or game.rejoin_left > 0.0:
		_fail("A sent-away player tried to rejoin")
		return
	# The old invite no longer opens the room.
	game.connect_room("127.0.0.1", int(OS.get_cmdline_user_args()[0]), "", false, expected)
	await create_timer(0.5).timeout
	if not await _until(func(): return game.view.screen == "connect" and game.multiplayer.multiplayer_peer == null, "the old code's refusal"):
		return
	if not game.room_code.is_empty():
		_fail("The old code still opened the room")
		return
	_pass("quick join found the public room; after the kick the old code is refused")

## Makes a room, then ends the game without leaving, as a crash or a closed window would.
func _crash() -> void:
	if not await _until(func(): return game.view.screen == "lobby" and not game.room_code.is_empty() and FileAccess.file_exists(game.REJOIN_PATH), "the saved seat"):
		return
	print("ROOMS_TEST crash ready ROOM_CODE=%s" % game.room_code)
	print("ROOMS_TEST passed crash: the seat is on disk")
	quit()

## Starts again with the same user folder and takes the saved seat back.
func _resume(expected: String) -> void:
	await process_frame
	var note = game.view.overlay.find_child("ResumeRoom", true, false)
	if note == null or not game.view.screen == "connect":
		_fail("The connect screen does not offer the saved seat")
		return
	note.pressed.emit()
	if not await _until(func(): return game.view.screen == "lobby" and game.room_code == expected, "the saved room", 30000):
		return
	_pass("a restarted game went back to its saved seat")

## Sits in a lobby while the server's notice changes and a maintenance stop comes and happens.
func _watch() -> void:
	if not await _until(func(): return game.view.screen == "lobby" and game.server_notice == NOTICE, "the watcher's room"):
		return
	print("ROOMS_TEST watch ready ROOM_CODE=%s" % game.room_code)
	if not await _until(func(): return game.server_notice == NEW_NOTICE and game.view._notice_text.text == NEW_NOTICE, "the new notice", 20000):
		return
	if not await _until(func(): return game.maintenance_left > 0.0 and game.view.maintenance_note.visible, "the maintenance countdown", 20000):
		return
	print("ROOMS_TEST watch countdown")
	if not await _until(func(): return game.view.screen == "connect" and _form_says("점검"), "the maintenance stop", 40000):
		return
	print("ROOMS_TEST passed watch: the notice changed live and maintenance closed the room")
	game.queue_free()
	await process_frame
	quit()

## Asks for a new room during the last minutes before maintenance.
func _late() -> void:
	if not await _until(func(): return game.view.screen == "connect" and _form_says("새 방을 만들 수 없습니다"), "the maintenance refusal"):
		return
	_pass("no new room opens just before maintenance")

func _form_says(part: String) -> bool:
	for node in game.view.form.find_children("*", "Label", true, false):
		if node.text.contains(part):
			return true
	return false

func _pass(text: String) -> void:
	print("ROOMS_TEST passed %s: %s" % [role, text])
	game.leave_room()
	game.queue_free()
	await process_frame
	quit()

func _until(predicate: Callable, label: String, limit := 12000) -> bool:
	var deadline := Time.get_ticks_msec() + limit
	while not predicate.call() and Time.get_ticks_msec() < deadline:
		await create_timer(0.02).timeout
	if predicate.call():
		return true
	_fail("Timed out waiting for " + label)
	return false

func _fail(message: String) -> void:
	var said := []
	if game != null and is_instance_valid(game):
		for node in game.view.form.find_children("*", "Label", true, false):
			said.append(node.text)
	print("ROOMS_TEST failed %s: %s (screen %s: %s)" % [role, message, game.view.screen if game != null and is_instance_valid(game) else "-", str(said)])
	quit(1)
