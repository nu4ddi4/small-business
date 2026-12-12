extends SceneTree

func _initialize() -> void:
	probe.call_deferred()

func probe() -> void:
	var game = load("res://main.tscn").instantiate()
	root.add_child(game)
	game.connect_room("127.0.0.1", int(OS.get_cmdline_user_args()[0]), "")
	while game.view.screen != "lobby":
		await process_frame
	game.request_expedition.rpc_id(1, game.expedition_id)
	while game.last_ack < 15:
		await process_frame
	var peer = game.multiplayer.get_unique_id()
	var generation = game.expedition_id
	var original = game.room_code
	for seconds in [1, 3, 5, 8]:
		print("DROP ", seconds)
		await create_timer(seconds + 0.2).timeout
		var before = game.seq
		var end = Time.get_ticks_msec() + 9000
		while game.last_ack <= before and Time.get_ticks_msec() < end:
			await process_frame
		if not game.playing or game.multiplayer.get_unique_id() != peer or game.last_ack <= before or game.expedition_id != generation:
			print("FAILED ", seconds)
			quit(1)
			return
		game.set_physics_process(false)
		var origin = game.runners[game.slot].position
		var peak = 0.0
		var moved = 0.0
		game.jump_count += 1
		for step in 42:
			game.seq += 1
			var axis = Vector2(0, 1 if seconds in [1, 5] else -1) if step < 9 else Vector2.ZERO
			game.inputs.rpc_id(1, game.expedition_id, [[game.seq, axis, game.jump_count]])
			await physics_frame
			if not game.received.is_empty():
				var at = game.received[0][game.slot][0]
				peak = maxf(peak, at.y - origin.y)
				moved = maxf(moved, absf(at.z - origin.z))
		game.set_physics_process(true)
		print("RECOVERED ", seconds," peak=",peak," moved=",moved)
		if peak < 0.10 or moved < 0.045:
			quit(1)
			return
		await create_timer(1.0).timeout
	# Outlast ENet's timeout, then recover the original seat through the saved ticket.
	print("DROP 23")
	await create_timer(23.1).timeout
	while not game.playing or game.last_ack < 15 or game.multiplayer.get_unique_id() == peer:
		await process_frame
	if game.room_code != original or game.expedition_id != generation or game.slot != 0:
		quit(1)
		return
	print("RECOVERED 23")
	game.leave_room()
	game.queue_free()
	await process_frame
	quit()
