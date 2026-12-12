extends RefCounted

const Office = preload("res://office.gd")
const DROP_HEIGHT := -0.22
const WARNING_SECONDS := 1.30
const CLEANER_SPEED := 0.72
const REACH := 0.18
const DRAWER_REACH := 0.33
const CLIP_AVAILABLE := -1
const CLIP_USED := -2

enum Chase { DORMANT, ARMED, WARNING, PURSUING, STOPPED }
enum Action { NONE, DRAWER, CLIP, TURN_BOARD, FIX_BOARD, TRAY, WAIT_TEAM, STOP, UNLOCK, BRAKE, ASSIST }

const PROMPTS := {
	Action.UNLOCK: "E  서랍 잠금 풀기",
	Action.BRAKE: "E  청소기 1.5초 정지",
	Action.ASSIST: "E  동료에게 보조 발판 내리기",
	Action.DRAWER: "E  서랍 당기기",
	Action.CLIP: "E  집게 챙기기 · 선택",
	Action.TURN_BOARD: "E  판자 돌리기",
	Action.FIX_BOARD: "E  판자를 홈에 고정하기",
	Action.TRAY: "E  금속 받침대 내리기 · 큰 소리",
	Action.WAIT_TEAM: "동료가 선반에 올라오면 버튼을 누를 수 있습니다.",
	Action.STOP: "E  비상 정지 버튼 누르기",
}

var progress := {
	"drawer": false,
	"checkpoint": false,
	"turned": false,
	"fixed": false,
	"tray": false,
	"clip": CLIP_AVAILABLE,
	"chase": Chase.DORMANT,
	"cleaner_x": Office.CHASE_START,
	"retries": 0,
	"puller": -1,
	"softened": false,
	"braked": false,
	"assist": false,
	"pair": false,
	"turner": -1,
	"help": ["", ""],
}
var warning_left := 0.0
var pull_left := 0.0
var brake_left := 0.0
var falls := [0, 0]
var routes: Array[String] = []
var last_path := ["", ""]
var cooperation: Array[String] = []
var chase_started := false
var crossing := [false, false]
var pending_wave := [false, false]
var caught: Array[int] = []
var help_left := [0.0, 0.0]
const BOARD_HELP := "판자 홈을 고정해 주세요"
const BRAKE_HELP := "청소기를 멈춰 주세요"
const STEP_HELP := "보조 발판을 내려 주세요"

func summary(players: int, eligible: bool, participated: bool) -> Dictionary:
	return {"players": players, "eligible": eligible and participated, "participated": participated,
		"falls": falls, "routes": routes, "cooperation": cooperation, "chase": chase_started}

func _cooperate(kind: String) -> void:
	if kind not in cooperation:
		cooperation.append(kind)

func set_team(pair: bool) -> void:
	progress.pair = pair
	if not pair:
		progress.help = ["", ""]
		progress.turner = -1
		if progress.puller >= 0:
			_open_drawer()

func _open_drawer() -> void:
	progress.drawer = true
	progress.puller = -1
	pull_left = 0.0

func request_help(seat: int, at: Vector3) -> void:
	var message := ""
	if not progress.fixed and at.distance_to(Office.BOARD_HANDLE) <= REACH:
		message = BOARD_HELP
	elif _in_metal_lane(at) and not progress.braked:
		message = BRAKE_HELP
	elif not progress.assist and (on_shelf(at) or at.x > Office.TRAY_END):
		message = STEP_HELP
	progress.help[seat] = message
	help_left[seat] = 5.0

func _update_help(delta: float) -> void:
	for seat in 2:
		var message: String = progress.help[seat]
		if message.is_empty():
			continue
		help_left[seat] -= delta
		var done := false
		match message:
			BOARD_HELP:
				done = progress.fixed
			BRAKE_HELP:
				done = progress.braked or not crossing[seat]
			STEP_HELP:
				done = progress.assist
		if done or help_left[seat] <= 0:
			progress.help[seat] = ""


static func on_shelf(at: Vector3) -> bool:
	return at.x >= Office.SHELF_START and at.x <= 2.42 and at.y >= 0.865 and absf(at.z) <= 0.60

static func all_on_shelf(bodies: Array, active: Array, grounded: Array) -> bool:
	for i in range(active.size()):
		if active[i] and not (grounded[i] and on_shelf(bodies[i])):
			return false
	return active.has(true)

static func action_at(at: Vector3, status: Dictionary, team_ready: bool, seat := -1) -> Action:
	if status.pair and status.puller >= 0 and status.puller != seat and at.distance_to(Vector3(-0.82, 0.22, 0)) <= REACH:
		return Action.UNLOCK
	if status.pair and not status.assist and not team_ready and on_shelf(at) and at.x <= 2.06:
		return Action.ASSIST
	if status.pair and not status.braked and status.chase in [Chase.WARNING, Chase.PURSUING] and at.x <= Office.DESK_END and at.distance_to(Office.TRAY_HANDLE) <= REACH:
		return Action.BRAKE
	if not status.drawer and status.puller < 0 and (at + Vector3.UP * 0.065).distance_to(Office.DRAWER_HANDLE) <= DRAWER_REACH:
		return Action.DRAWER
	if at.distance_to(Office.STOP_BUTTON) <= REACH and on_shelf(at):
		return Action.STOP if team_ready else Action.WAIT_TEAM
	if not status.checkpoint:
		return Action.NONE
	if status.clip == CLIP_AVAILABLE and not (status.turned and status.tray) and at.distance_to(Office.CLIP) <= REACH:
		return Action.CLIP
	if not status.fixed:
		if not status.turned and at.distance_to(Office.BOARD_HANDLE) <= REACH:
			return Action.TURN_BOARD
		if status.turned and at.distance_to(Office.BOARD_NOTCH) <= REACH:
			return Action.FIX_BOARD
	if not status.tray and at.distance_to(Office.TRAY_HANDLE) <= REACH:
		return Action.TRAY
	return Action.NONE

func interact(seat: int, at: Vector3, team_ready: bool) -> Action:
	var action := action_at(at, progress, team_ready, seat)
	match action:
		Action.DRAWER:
			if progress.pair:
				progress.puller = seat
				pull_left = 1.0
			else:
				_open_drawer()
		Action.UNLOCK:
			_open_drawer()
			_cooperate("서랍")
		Action.BRAKE:
			progress.braked = true
			brake_left = 1.5
			_cooperate("전원")
		Action.ASSIST:
			progress.assist = true
			_cooperate("발판")
		Action.CLIP:
			progress.clip = seat
		Action.TURN_BOARD:
			progress.turned = true
			progress.turner = seat
			if progress.clip == seat:
				progress.fixed = true
				progress.clip = CLIP_USED
		Action.FIX_BOARD:
			progress.fixed = true
			if progress.turner >= 0 and progress.turner != seat:
				_cooperate("판자")
		Action.TRAY:
			progress.tray = true
			if progress.clip == seat:
				progress.clip = CLIP_USED
				progress.softened = true
			progress.chase = Chase.ARMED
	return action

func tick(delta: float, bodies: Array, active: Array, grounded: Array) -> bool:
	caught.clear()
	if progress.puller >= 0:
		pull_left -= delta
		if pull_left <= 0.0:
			_open_drawer()
	var entered_tray := false
	for i in range(active.size()):
		var at: Vector3 = bodies[i]
		if not active[i]:
			crossing[i] = false
			pending_wave[i] = false
			continue
		if grounded[i] and not _in_metal_lane(at):
			crossing[i] = false
			pending_wave[i] = false
		if grounded[i] and progress.tray and _on_tray(at) and not crossing[i]:
			crossing[i] = true
			entered_tray = true
			if progress.chase == Chase.PURSUING and at.x < progress.cleaner_x - 0.105:
				pending_wave[i] = true
		if grounded[i] and at.x > Office.DESK_END and at.x < Office.SHELF_START:
			last_path[i] = "초록" if at.z < 0 else "금속"
		if grounded[i] and on_shelf(at) and not last_path[i].is_empty() and last_path[i] not in routes:
			routes.append(last_path[i])
		if grounded[i] and at.x >= Office.DESK_START and at.x <= Office.DESK_END \
				and absf(at.z) <= Office.DESK_WIDTH / 2.0 and absf(at.y - Office.DESK_TOP) <= 0.012:
			progress.checkpoint = true

	_update_help(delta)
	if not crossing.has(true) and progress.tray:
		progress.chase = Chase.ARMED
		progress.cleaner_x = Office.CHASE_START
		progress.braked = false
		pending_wave = [false, false]
		brake_left = 0.0
	elif brake_left > 0:
		brake_left -= delta
	elif progress.chase in [Chase.ARMED, Chase.STOPPED] and (entered_tray or pending_wave.has(true)):
		_start_warning()
	elif progress.chase == Chase.WARNING:
		warning_left -= delta
		if warning_left <= 0.0:
			progress.chase = Chase.PURSUING
	elif progress.chase == Chase.PURSUING:
		var fraction := inverse_lerp(Office.CHASE_START, Office.CHASE_END, float(progress.cleaner_x))
		progress.cleaner_x += delta * lerpf(CLEANER_SPEED, 1.05, fraction)
		for i in active.size():
			var at: Vector3 = bodies[i]
			if not active[i] or not _in_metal_lane(at) or absf(at.x - progress.cleaner_x) > 0.105:
				continue
			var floor_y := Office.cleaner_floor(progress.cleaner_x)
			if at.y < floor_y + 0.14 and at.y + 0.12 > floor_y:
				for other in active.size():
					if active[other] and (crossing[other] or _in_metal_lane(bodies[other])):
						caught.append(other)
				_reset_route()
				return true
		if progress.cleaner_x >= Office.CHASE_END:
			progress.chase = Chase.STOPPED
	return false

func _start_warning() -> void:
	progress.chase = Chase.WARNING
	progress.cleaner_x = Office.CHASE_START
	warning_left = WARNING_SECONDS + (1.5 if progress.softened else 0.0)
	chase_started = true
	pending_wave = [false, false]

static func _in_metal_lane(at: Vector3) -> bool:
	return (at.x > Office.DESK_END and at.x < Office.SHELF_START
		and at.y >= 0.39 and absf(at.z - Office.LOUD_Z) <= 0.18)

static func _on_tray(at: Vector3) -> bool:
	return (at.x >= 0.37 and at.x <= Office.TRAY_END
		and absf(at.z - Office.LOUD_Z) <= Office.TRAY_WIDTH / 2.0
		and absf(at.y - Office.tray_height(at.x)) <= 0.025)

func _reset_route() -> void:
	crossing = [false, false]
	pending_wave = [false, false]
	brake_left = 0.0
	progress.braked = false
	for seat in caught:
		leave_path(seat)
	if progress.softened:
		progress.clip = CLIP_AVAILABLE
	progress.softened = false
	progress.tray = false
	progress.chase = Chase.DORMANT
	progress.cleaner_x = Office.CHASE_START
	progress.retries += 1

func leave_path(seat: int) -> void:
	crossing[seat] = false
	pending_wave[seat] = false
	last_path[seat] = ""
	progress.help[seat] = ""
	release_clip(seat)

func release_clip(seat: int) -> void:
	if progress.clip == seat:
		progress.clip = CLIP_AVAILABLE

static func apply_layout(office: Node3D, status: Dictionary) -> void:
	for step in office.assists:
		step.visible = status.assist
		step.collision_layer = int(status.assist)
	office.apply_layout(status.drawer, status.turned, status.fixed, status.tray,
		status.clip == CLIP_AVAILABLE and not (status.turned and status.tray), status.chase in [Chase.ARMED, Chase.WARNING, Chase.PURSUING],
		status.chase in [Chase.WARNING, Chase.PURSUING], status.cleaner_x)
