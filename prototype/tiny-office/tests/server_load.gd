extends SceneTree

## Use independent ENet clients in one headless process. Keep the session's authentication,
## RPCs and network paths, without rendering 64 copies of the office.
class Worker extends "res://session.gd":
	var snapshots := 0
	var participants := 0

	func _ready() -> void:
		set_process(false)
		set_process_input(false)
		set_process_unhandled_input(false)
		room_key = OPEN_KEY
		multiplayer.auth_callback = _authorize_server

	func room_host(host: bool) -> void:
		is_host = host

	func room_status(generation: int, count: int, _flags, _own: int) -> void:
		participants = count
		expedition_id = generation

	func begin_expedition(id: int, assignment: int, _at: Vector3, _progress: Dictionary) -> void:
		expedition_id = id
		slot = assignment
		playing = true

	func state(id: int, bodies: Array, shared: Array) -> void:
		if id == expedition_id and shared[1].count(true) == 2:
			last_ack = bodies[slot][4]
			snapshots += 1

	func room_refused(reason: String, _retry := false) -> void:
		printerr("LOAD refused ", reason)
		get_tree().quit(1)

	func _physics_process(_delta: float) -> void:
		if playing and _connected():
			seq += 1
			var direction := 1 if seq % 40 < 20 else -1
			inputs.rpc_id(1, expedition_id, [[seq, Vector2(0, direction), seq / 180]])

var workers: Array[Worker] = []
var port: int

func _initialize() -> void:
	_run.call_deferred()

func _connect_worker(code: String) -> Worker:
	var branch := Node.new()
	root.add_child(branch)
	var api := SceneMultiplayer.new()
	set_multiplayer(api, branch.get_path())
	var worker := Worker.new()
	worker.name = "TinyOffice"
	branch.add_child(worker)
	workers.append(worker)
	var link := ENetMultiplayerPeer.new()
	if link.create_client("127.0.0.1", port, worker.CHANNELS) != OK:
		quit(1)
		return worker
	api.multiplayer_peer = link
	await api.connected_to_server
	worker.enter_room.rpc_id(1, code, "")
	while worker.participants == 0:
		await process_frame
	return worker

func _leave_all() -> void:
	for worker in workers:
		worker.playing = false
		worker.leave_room_request.rpc_id(1)
	for worker in workers:
		while worker._connected():
			await process_frame
		var branch := worker.get_parent()
		worker.multiplayer.multiplayer_peer = null
		set_multiplayer(null, branch.get_path())
		branch.queue_free()
	workers.clear()
	await process_frame

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	port = int(args[0])
	var count := int(args[1])
	var seconds := int(args[2])
	for i in count:
		# Production replenishes one room creation token every two seconds.
		if i > 0:
			await create_timer(2.05).timeout
		var host := await _connect_worker("")
		if seconds == 0:
			await _leave_all()
			continue
		var guest := await _connect_worker(host.room_code)
		host.request_expedition.rpc_id(1, 0)
		guest.request_expedition.rpc_id(1, 0)
		while host.last_ack == 0 or guest.last_ack == 0:
			await process_frame
	print("LOAD ready")
	var end := Time.get_ticks_msec() + seconds * 1000
	while Time.get_ticks_msec() < end:
		await create_timer(1.0).timeout
		for worker in workers:
			if not worker._connected() or worker.snapshots == 0 or worker.seq - worker.last_ack > 120:
				printerr("LOAD stalled")
				quit(1)
				return
			worker.snapshots = 0
	await _leave_all()
	print("LOAD finished")
	quit()
