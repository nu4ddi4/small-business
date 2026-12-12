extends SceneTree

const Session = preload("res://main.tscn")
const Office = preload("res://office.gd")
const Run = preload("res://run.gd")

var errors := 0

func _check_releases() -> void:
	var Updates = preload("res://updates.gd")
	var checksum := "sha256:" + "a".repeat(64)
	var releases := [{
		"draft": false,
		"tag_name": "SmallBusiness-v0.3.4",
		"assets": [
			{"name": "TinyOffice-Linux.tar.gz", "size": 100, "digest": checksum, "state": "uploaded"},
			{"name": "tiny-office_0.3.4_amd64.deb", "size": 110, "digest": checksum, "state": "uploaded"},
			{"name": "TinyOffice-Windows.zip", "size": 120, "digest": checksum, "state": "uploaded"},
		],
	}]
	var windows: Dictionary = Updates.release_offer(releases, "windows", "0.3.3")
	var linux: Dictionary = Updates.release_offer(releases, "linux", "0.3.3")
	_check(windows.get("asset", {}).get("file") == "TinyOffice-Windows.zip", "Windows gets the release ZIP")
	_check(linux.get("asset", {}).get("file") == "tiny-office_0.3.4_amd64.deb", "Linux prefers the release DEB")
	_check(Updates.release_offer(releases, "linux", "0.3.4").is_empty(), "installed releases are skipped")
	_check(Updates.release_redirect(["Location: https://other.example/file"]).is_empty(), "untrusted download redirects are rejected")

func _initialize() -> void:
	_test.call_deferred()

func _test() -> void:
	_check_releases()
	var game := Session.instantiate()
	root.add_child(game)
	game.set_physics_process(false)
	var run := Run.new()
	game.begin_expedition(1, 0, Office.START, run.progress)
	var view = game.view
	_check(view.screen == "play" and view.hud.visible, "game HUD appears on start")
	_check(view.objective.text.contains("비상 정지 버튼"), "HUD names the visible goal")
	_check(view.current_help.text == "책상 위로 올라가세요.", "initial hint gives only the goal")
	for seconds in [15, 30, 45]:
		view.hint_age = seconds
		view.update_expedition(run.progress, Office.START, seconds, "", "", false)
		_check(view.current_help.text.contains({15: "가구", 30: "손잡이", 45: "책 더미"}[seconds]), "progressive drawer hint at %d" % seconds)
	_check(view.audio.counts.get("start") == 1, "expedition has a start cue")

	var frame := [run.progress.duplicate(), [true, true], 4, false]
	game.received = [
		[[Office.CHECKPOINT, Vector3.ZERO, Vector2.ZERO, true, 0, 0, 0],
		[Office.START, Vector3.ZERO, Vector2.ZERO, true, 0, 0, 0]],
		frame,
	]
	game._apply_state(1.0 / 60.0)
	run.progress.checkpoint = true
	run.interact(0, Office.TRAY_HANDLE, false)
	frame = [run.progress.duplicate(), [true, true], 5, false]
	game.received = [
		[[Office.TRAY_HANDLE, Vector3.ZERO, Vector2.ZERO, true, 0, 0, 0],
		[Office.START, Vector3.ZERO, Vector2.ZERO, true, 0, 0, 0]],
		frame,
	]
	# The arrival and tray deployment are normally separate snapshots.
	game.latest_state[0].checkpoint = true
	game._apply_state(1.0 / 60.0)
	game._process(0.016)
	_check(view.stage_label.text.contains("금속판에 오르면"), "arming tells players what starts the chase")
	_check(view.audio.counts.get("metal") == 1, "tray deployment plays the metal cue")
	_check(game.office.tray_warning.visible, "arming lights the warning lamp")
	run.progress.chase = Run.Chase.WARNING
	var bodies: Array = [
		[Office.TRAY_HANDLE, Vector3.ZERO, Vector2.ZERO, true, 0, 0, 0],
		[Office.START, Vector3.ZERO, Vector2.ZERO, true, 0, 0, 0],
	]
	game.received = [bodies, [run.progress.duplicate(), [true, true], 6, false]]
	game._apply_state(1.0 / 60.0)
	game._process(0.016)
	_check(view.stage_label.text.contains("청소기가 켜집니다"), "first crossing warns the runners")
	_check(view.audio.counts.get("warning") == 1, "first crossing plays a cue")
	_check(game.office.drawer_handle.position == Office.DRAWER_GRIP, "grip is attached to drawer")
	_check(game.office.drawer_handle.global_position.is_equal_approx(Office.DRAWER_HANDLE), "closed grip matches interaction point")
	run.progress.drawer = true
	Run.apply_layout(game.office, run.progress)
	_check(game.office.drawer_handle.global_position.is_equal_approx(Office.DRAWER_OPEN + Office.DRAWER_GRIP), "open grip follows drawer")
	_check(view.coworker_label.visible, "co-op HUD shows the teammate")
	# A coworker on the desk must not change the instructions of the runner still below.
	bodies[0][0] = Office.START
	bodies[1][0] = Office.CHECKPOINT
	game.received = [bodies, [run.progress.duplicate(), [true, true], 7, false]]
	game._apply_state(1.0 / 60.0)
	game._process(0.016)
	_check(view.current_help.text.contains("열린 서랍"), "lower worker is guided up the open drawer during a teammate's chase")
	_check(view.stage_label.text == "책상 아래", "lower worker sees their own stage")

	bodies[0][0] = Vector3(0.0, 0.43, 0.0)
	bodies[1][0] = Vector3(0.55, Office.tray_height(0.55), Office.LOUD_Z)
	game.received = [bodies, [run.progress.duplicate(), [true, true], 8, false]]
	game._apply_state(1.0 / 60.0)
	game._process(0.016)
	_check(view.current_help.text.contains("책상 위는 안전"), "worker waiting on the desk is not told to sprint")

	run.progress.turned = true
	run.progress.fixed = true
	bodies[0][0] = Vector3(1.025, 0.43, Office.QUIET_Z)
	game.received = [bodies, [run.progress.duplicate(), [true, true], 9, false]]
	game._apply_state(1.0 / 60.0)
	game._process(0.016)
	_check(view.current_help.text.contains("초록 발판"), "quiet path keeps its own guidance during a metal chase")
	view.show_pause(true)
	_check(view.overlay.visible and not view.hud.visible, "pause hides the HUD")
	_check(view._pause_note.text.contains("계속 진행"), "a shared run says it goes on while paused")
	game.pause_down(game.expedition_id, true)
	_check(game.run_paused and view._pause_note.text.contains("멈췄"), "a held run says it stopped")
	game.pause_down(game.expedition_id, false)
	view.show_pause(false)
	_check(not view.overlay.visible and view.hud.visible, "closing pause restores gameplay")
	# The coworker's away badge and the maintenance countdown.
	game.away_down(true)
	_check(view._nametag.text.contains("자리 비움"), "an away coworker's badge says so")
	game.maintenance_down(125)
	game._process(0.016)
	_check(view.maintenance_note.visible and view._maintenance_text.text == "서버 점검까지 2:05", "maintenance countdown shows during a run")
	game.maintenance_down(0)
	game._process(0.016)
	_check(not view.maintenance_note.visible, "a cancelled maintenance hides the countdown")
	# Brightness and render scale reach the environment and the viewport.
	view.settings.brightness = 1.2
	view.settings.render_scale = 0.5
	view.apply_quality()
	var lit: Environment = game.office.find_children("*", "WorldEnvironment", true, false)[0].environment
	_check(is_equal_approx(lit.adjustment_brightness, 1.2) and lit.adjustment_enabled, "brightness reaches the environment")
	var base := 0.75 if view.settings.quality == 0 else 1.0
	_check(is_equal_approx(view.get_viewport().scaling_3d_scale, base * 0.5), "render scale reaches the viewport")
	view.settings.brightness = 1.0
	view.settings.render_scale = 1.0
	view.apply_quality()

	var report := run.summary(2, true, true)
	game.show_result(1, 12, 1, 0, 2, false, report)
	_check(view.settings.best_by_size == [0, 0, 12], "duo time is saved separately")
	view.settings.record(8, 0, run.summary(1, false, true))
	_check(view.settings.best_by_size[1] == 0, "changing seats disqualifies the time")
	view.settings.record(10, 0, run.summary(1, true, true))
	_check("기록 단축" in view.settings.record(9, 0, run.summary(1, true, true)), "improvement earns the record challenge")
	_check(view.screen == "result" and not view.hud.visible, "completion opens the result screen")
	_check(view.audio.counts.get("finish") == 1, "result plays a cue")
	_check(view.form.get_children().any(func(child): return child is Label and child.text.contains("00:12")), "result shows elapsed time")
	game.show_result(1, 12, 1, 1, 2, true)
	_check(view.replay_status.text.begins_with("다시 탐험 1/2") and view.replay_button.disabled, "ready worker sees the replay count and waits")
	_check(view.audio.counts.get("finish") == 1, "ready updates keep the current result screen")
	_check(view.replay_status.text == "다시 탐험 1/2 · 동료 자리 비움", "the result sheet says the coworker is away")
	game.away_down(false)
	_check(view.replay_status.text == "다시 탐험 1/2", "the away note goes when the coworker is back")
	game.queue_free()
	await process_frame
	if errors == 0:
		print("GAMEPLAY_UX_TEST passed")
	quit(1 if errors > 0 else 0)

func _check(ok: bool, label: String) -> void:
	if not ok:
		errors += 1
		printerr("GAMEPLAY_UX_TEST failed: " + label)
