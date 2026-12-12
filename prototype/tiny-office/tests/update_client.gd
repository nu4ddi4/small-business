extends SceneTree

const Scene := preload("res://main.tscn")

var game: Node
var role: String
var key: String

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var args := OS.get_cmdline_user_args()
	key = args[1]
	role = args[2]
	game = Scene.instantiate()
	root.add_child(game)
	game.connect_room("127.0.0.1", int(args[0]), key)
	if role.begins_with("legacy-"):
		game.multiplayer.auth_callback = _legacy_auth
	match role:
		"legacy-current", "current":
			if not await _until(func(): return game.view.screen == "lobby", "join lobby"):
				return
		"legacy-1", "legacy-2", "legacy-3", "legacy-4", "legacy-5", "legacy-6", "legacy-7":
			if not await _until(func(): return game.view.screen == "connect", "legacy mismatch reply"):
				return
		"bad-key":
			if not await _until(func(): return game.view.screen == "connect", "reject bad key"):
				return
			if not game.update_offer.is_empty():
				_fail("An unauthenticated client got an update offer")
				return
		"newer":
			# A build ahead of the server is told the server has not caught up yet.
			if not await _until(func(): return game.view.screen == "connect" and _form_says("서버가 아직"), "the newer-build refusal"):
				return
			if game.multiplayer.multiplayer_peer != null:
				_fail("A newer build stayed connected")
				return
		"download", "bad-package", "required", "skip":
			if not await _until(func(): return game.view.screen == "update", "update offer"):
				return
			# Every other build must update: on one protocol the builds can still differ.
			if not game.update_required:
				_fail("An update for another build was offered as optional")
				return
			if role == "skip":
				game.skip_update()
				await create_timer(1.0).timeout
				if game.view.screen != "update" or game.playing:
					_fail("An older build skipped the required update")
					return
			else:
				game.download_update()
				if not await _until(func(): return game.update_request == null, "download completes"):
					return
				var directory: String = "user://updates/" + game.update_offer.version
				var files := DirAccess.get_files_at(directory)
				if role == "bad-package":
					if not files.is_empty():
						_fail("A bad package or partial download was retained")
						return
				elif files.size() != 1 or not game._valid_download(directory.path_join(files[0]), game.update_offer.asset):
					_fail("Could not find the verified installer")
					return
		_:
			_fail("Unknown test role")
			return
	print("UPDATE_TEST passed " + role)
	game.leave_room()
	game.queue_free()
	await process_frame
	quit()

func _legacy_auth(id: int, data: PackedByteArray) -> void:
	var protocol: String = game.PROTOCOL if role == "legacy-current" else "tiny-office-" + role.trim_prefix("legacy-")
	if data.size() == 32:
		var proof := Crypto.new().hmac_digest(HashingContext.HASH_SHA256, key.to_ascii_buffer(), protocol.to_ascii_buffer() + data)
		game.multiplayer.send_auth(id, proof)
	elif data == protocol.to_ascii_buffer():
		game.multiplayer.complete_auth(id)
	elif data.get_string_from_ascii() == game.PROTOCOL:
		game.leave_room.call_deferred()
	else:
		_fail("Server did not send an explicit compatibility response")

func _form_says(part: String) -> bool:
	for node in game.view.form.find_children("*", "Label", true, false):
		if node.text.contains(part):
			return true
	return false

func _until(predicate: Callable, label: String) -> bool:
	var deadline := Time.get_ticks_msec() + 8500
	while not predicate.call() and Time.get_ticks_msec() < deadline:
		await create_timer(0.02).timeout
	if predicate.call():
		return true
	_fail("Timed out waiting for " + label)
	return false

func _fail(message: String) -> void:
	printerr("UPDATE_TEST " + role + " failed: " + message)
	quit(1)
