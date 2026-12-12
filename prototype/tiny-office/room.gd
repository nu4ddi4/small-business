extends SubViewport

## One game on the server: its own office in its own physics world, up to two players, and the
## run they share. The server holds any number of these side by side; players never see another
## room's workers, pings or voice. Rooms are only built on the server and draw nothing.

const Office = preload("res://office.gd")
const Runner = preload("res://runner.gd")
const Run = preload("res://run.gd")

enum Phase { LOBBY, PLAYING, RESULT }

## The code players type to join, without the display hyphen.
var code := ""
## A public room can be found by quick join; rooms made with "방 만들기" are invite-only.
var public := false
## The session node: every RPC still goes through it, addressed to this room's peers.
var session: Node
var office: Node3D
var run
var runners: Array = []
var peer_ids: Array[int] = []
var peer_tickets: Dictionary = {}
var reservations: Dictionary = {}
## Who pressed ready: in the lobby before the first run, and on the result sheet for the next.
var replay_ready: Array[int] = []
var seats := [0, 0]
var phase := Phase.LOBBY
var elapsed := 0.0
var expedition_id := 0
var server_frame := 0
var incoming: Array = [{}, {}]
var input_age := [0.0, 0.0]
var longest_step_usec := 0
## A player alone in a run may pause it from the menu: the clock, the chase and every body stop.
var paused := false
var resume_left := 0.0
var record_eligible := true
var starting_players := 0
var finishers: Array[int] = []
var resync_times := {}

var away: Dictionary = {}

func can_match() -> bool:
	if not public or peer_ids.size() != 1 or full() or paused or not away.is_empty():
		return false
	return phase == Phase.LOBBY or (phase == Phase.PLAYING and run.progress.chase in [Run.Chase.DORMANT, Run.Chase.ARMED])

func _init() -> void:
	# A world of its own keeps this room's bodies, rays and floors apart from every other room.
	own_world_3d = true
	world_3d = World3D.new()
	disable_3d = false
	size = Vector2i(2, 2)
	render_target_update_mode = SubViewport.UPDATE_DISABLED
	audio_listener_enable_3d = false

func _ready() -> void:
	office = Office.new()
	add_child(office)
	office.build(false)

func full() -> bool:
	return peer_ids.size() + reservations.size() >= seats.size()

func open_seat() -> int:
	var reserved := reservations.values().map(func(entry): return entry.seat)
	for seat in seats.size():
		if seats[seat] == 0 and seat not in reserved:
			return seat
	return -1

func expire_reservations(now: int) -> void:
	for ticket in reservations.keys():
		if reservations[ticket].expires <= now:
			reservations.erase(ticket)

func add_peer(id: int, seat: int, ticket: String, direct := false) -> void:
	reservations.erase(ticket)
	peer_ids.append(id)
	peer_tickets[id] = ticket
	seats[seat] = id
	_send_hosts()
	if phase == Phase.PLAYING:
		record_eligible = false
		paused = false
		resume_left = 3.0 if direct else 0.0
		run.set_team(peer_ids.size() == 2)
		if direct:
			for i in seats.size():
				incoming[i].clear()
				runners[i].direction = Vector2.ZERO
	for other in away:
		if other != id:
			session.away_down.rpc_id(id, true)
	if phase == Phase.PLAYING:
		# Both new and returning workers enter at the last unlocked checkpoint.
		runners[seat].step_id = 0
		runners[seat].jumps = 0
		runners[seat].respawns = 0
		_return_to_checkpoint(seat)
		send_status_to(id)
		_send_paused()
	else:
		for peer in peer_ids:
			send_status_to(peer)

func remove_peer(id: int, reserve_until: int) -> void:
	peer_ids.erase(id)
	resync_times.erase(id)
	resume_left = 0.0
	paused = false
	if phase == Phase.PLAYING:
		session.counters.departures += 1
		record_eligible = false
		_send_paused()
	replay_ready.erase(id)
	if away.has(id):
		away.erase(id)
		for peer in peer_ids:
			session.away_down.rpc_id(peer, false)
	var seat := seats.find(id)
	var ticket: String = peer_tickets.get(id, "")
	peer_tickets.erase(id)
	if seat >= 0:
		seats[seat] = 0
		if reserve_until > 0 and not ticket.is_empty():
			reservations[ticket] = {"seat": seat, "expires": reserve_until}
		if run != null:
			incoming[seat].clear()
			input_age[seat] = 0.0
			runners[seat].direction = Vector2.ZERO
			runners[seat].jump_buffer = 0.0
			run.leave_path(seat)
			run.set_team(false)
			Run.apply_layout(office, run.progress)
	if not peer_ids.is_empty():
		_send_hosts()
		# Whoever is left may already be ready: then the run starts for them.
		_update_replay()

## Pausing only holds while one player is in the run; going on is always allowed.
func set_paused(sender: int, generation: int, on: bool) -> void:
	if playing_seat(sender, generation) < 0:
		return
	var hold := on and peer_ids.size() == 1
	if hold != paused:
		paused = hold
		_send_paused()

func _send_paused() -> void:
	if phase != Phase.PLAYING:
		return
	for peer in peer_ids:
		session.pause_down.rpc_id(peer, expedition_id, paused or resume_left > 0.0, ceili(resume_left))

func set_away(sender: int, on: bool) -> void:
	if away.has(sender) == on:
		return
	if on:
		away[sender] = true
	else:
		away.erase(sender)
	for peer in peer_ids:
		if peer != sender:
			session.away_down.rpc_id(peer, on)

## The player who has been in the room longest is its host.
func _send_hosts() -> void:
	for peer in peer_ids:
		session.room_host.rpc_id(peer, peer == peer_ids[0])

func send_status_to(id: int) -> void:
	match phase:
		Phase.LOBBY:
			var ready := peer_ids.map(func(peer): return peer in replay_ready)
			session.room_status.rpc_id(id, expedition_id, peer_ids.size(), ready, peer_ids.find(id))
		Phase.PLAYING:
			var seat := seats.find(id)
			session.begin_expedition.rpc_id(id, expedition_id, seat, runners[seat].position, run.progress)
		Phase.RESULT:
			session.show_result.rpc_id(id, expedition_id, int(elapsed), run.progress.retries,
				replay_ready.size(), peer_ids.size(), id in replay_ready, run.summary(starting_players, record_eligible, id in finishers))

func request_expedition(sender: int, generation: int) -> void:
	if generation != expedition_id or phase == Phase.PLAYING:
		return
	# In the lobby and on the result sheet alike, the run starts once everyone is ready.
	if sender not in replay_ready:
		replay_ready.append(sender)
		_update_replay()

func cancel_ready(sender: int, generation: int) -> void:
	if generation != expedition_id or phase == Phase.PLAYING or sender not in replay_ready:
		return
	replay_ready.erase(sender)
	for peer in peer_ids:
		send_status_to(peer)

func _update_replay() -> void:
	if replay_ready.size() == peer_ids.size():
		_start_expedition()
	else:
		for peer in peer_ids:
			send_status_to(peer)

func _start_expedition() -> void:
	session.counters.started += 1
	expedition_id += 1
	replay_ready.clear()
	elapsed = 0.0
	starting_players = peer_ids.size()
	record_eligible = true
	resume_left = 0.0
	resync_times.clear()
	server_frame = 0
	longest_step_usec = 0
	paused = false
	phase = Phase.PLAYING
	seats = assign_seats()
	incoming = [{}, {}]
	input_age = [0.0, 0.0]
	run = Run.new()
	run.set_team(starting_players == 2)
	_spawn_runners()
	Run.apply_layout(office, run.progress)
	for peer in peer_ids:
		send_status_to(peer)

## Players who already had a seat keep it; newcomers fill the free ones in order.
func assign_seats() -> Array:
	var assigned := [0, 0]
	var reserved := reservations.values().map(func(entry): return entry.seat)
	for i in range(assigned.size()):
		if seats[i] != 0 and seats[i] in peer_ids:
			assigned[i] = seats[i]
	for peer in peer_ids:
		if peer in assigned:
			continue
		for seat in assigned.size():
			if assigned[seat] == 0 and seat not in reserved:
				assigned[seat] = peer
				break
	return assigned

func _spawn_runners() -> void:
	_clear_runners()
	for i in range(2):
		var runner = Runner.new()
		add_child(runner)
		runner.configure(i, false)
		runner.position = spawn_point(i)
		runners.append(runner)

func spawn_point(seat: int) -> Vector3:
	var origin: Vector3 = Office.CHECKPOINT if run != null and run.progress.checkpoint else Office.START
	return origin + Vector3(0, 0, -0.08 + seat * 0.16)

func _clear_runners() -> void:
	for runner in runners:
		remove_child(runner)
		runner.queue_free()
	runners.clear()

## The seat a peer may act from during the current run, or -1.
func playing_seat(sender: int, generation: int) -> int:
	if phase != Phase.PLAYING or generation != expedition_id:
		return -1
	return seats.find(sender)

func interact(sender: int, generation: int) -> void:
	var seat := playing_seat(sender, generation)
	if seat < 0 or paused or resume_left > 0.0:
		return
	var positions := runner_positions()
	var action: int = run.interact(seat, positions[seat], team_on_shelf(positions, active_seats()))
	if action == Run.Action.STOP:
		_finish_expedition()
	elif action != Run.Action.NONE and action != Run.Action.WAIT_TEAM:
		Run.apply_layout(office, run.progress)

func resync(sender: int, generation: int, sequence: int, jumps: int) -> void:
	var seat := playing_seat(sender, generation)
	if paused or resume_left > 0.0 or seat < 0 or sequence < runners[seat].step_id or sequence > 2147483647 or jumps < runners[seat].jumps or jumps > sequence:
		return
	var now := Time.get_ticks_msec()
	if now - int(resync_times.get(sender, -1000)) < 500:
		return
	resync_times[sender] = now
	var actor = runners[seat]
	incoming[seat].clear()
	actor.step_id = sequence
	actor.jumps = jumps
	actor.jump_buffer = 0.0
	actor.direction = Vector2.ZERO
	session.input_restored.rpc_id(sender, generation, sequence, actor.position, actor.velocity, actor.grounded)

func inputs(sender: int, generation: int, commands: Array, max_buffer: int) -> void:
	var who := playing_seat(sender, generation)
	if paused or resume_left > 0.0 or who < 0 or commands.size() > 4:
		return
	var ack: int = runners[who].step_id
	for command in commands:
		if typeof(command) != TYPE_ARRAY or command.size() != 3:
			continue
		if typeof(command[0]) != TYPE_INT or typeof(command[1]) != TYPE_VECTOR2 or typeof(command[2]) != TYPE_INT:
			continue
		if command[0] <= ack or command[0] > ack + 180 or not command[1].is_finite():
			continue
		if command[2] < 0 or command[2] > command[0] or incoming[who].size() >= max_buffer:
			continue
		incoming[who][command[0]] = [command[0], command[1].limit_length(), command[2]]

func runner_positions() -> Array:
	return runners.map(func(actor): return actor.position)

func active_seats() -> Array:
	return seats.map(func(id): return id != 0)

func team_on_shelf(positions: Array, active: Array) -> bool:
	return Run.all_on_shelf(positions, active, grounded_seats())

func grounded_seats() -> Array:
	return runners.map(func(actor): return actor.grounded)

func _return_to_checkpoint(seat: int) -> void:
	var actor = runners[seat]
	actor.place_at(spawn_point(seat))
	incoming[seat].clear()
	input_age[seat] = 0.0

## One server tick of this room's run: inputs, movement, the run's rules, then state out.
func step(delta: float) -> void:
	if phase != Phase.PLAYING or peer_ids.is_empty() or paused:
		return
	if resume_left > 0.0:
		var previous := ceili(resume_left)
		resume_left = maxf(0.0, resume_left - delta)
		if ceili(resume_left) != previous:
			_send_paused()
		return
	var started_usec = Time.get_ticks_usec()
	elapsed += delta
	for i in range(seats.size()):
		if seats[i] == 0:
			continue
		var actor = runners[i]
		var jump_now := false
		var queued: Dictionary = incoming[i]
		if not queued.is_empty():
			# Each packet repeats recent commands. Use the newest input for this tick;
			# cumulative jump counts still carry a press from a superseded command.
			var sequence: int = queued.keys().max()
			var command: Array = queued[sequence]
			queued.clear()
			actor.step_id = sequence
			actor.direction = command[1]
			jump_now = command[2] > actor.jumps
			actor.jumps = maxi(actor.jumps, command[2])
			input_age[i] = 0.0
		else:
			input_age[i] += delta
			if input_age[i] > 0.15:
				actor.direction = Vector2.ZERO
		actor.move_input(actor.direction, jump_now, delta)
		if actor.position.y < Run.DROP_HEIGHT:
			run.falls[i] += 1
			run.leave_path(i)
			_return_to_checkpoint(i)
			actor.respawns += 1
	var active := active_seats()
	var previous_drawer: bool = run.progress.drawer
	var previous_chase: int = run.progress.chase
	if run.tick(delta, runner_positions(), active, grounded_seats()):
		for i in run.caught:
			_return_to_checkpoint(i)
			runners[i].respawns += 1
	if previous_drawer != run.progress.drawer or previous_chase != run.progress.chase:
		Run.apply_layout(office, run.progress)
	server_frame += 1
	if server_frame % 3 == 0:
		var bodies := []
		for actor in runners:
			bodies.append([actor.position, actor.velocity, actor.direction, actor.grounded, actor.step_id, actor.jumps, actor.respawns])
		var shared := [run.progress, active, int(elapsed), team_on_shelf(runner_positions(), active)]
		for id in seats:
			if id != 0:
				session.state.rpc_id(id, expedition_id, bodies, shared)
	longest_step_usec = maxi(longest_step_usec, Time.get_ticks_usec() - started_usec)

func _finish_expedition() -> void:
	session.counters.finished += 1
	phase = Phase.RESULT
	finishers = peer_ids.duplicate()
	paused = false
	print("TINY_OFFICE_EXPEDITION seconds=%d retries=%d" % [int(elapsed), run.progress.retries])
	for peer in peer_ids:
		send_status_to(peer)
