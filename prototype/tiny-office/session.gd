extends Node3D

const Office = preload("res://office.gd")
const Runner = preload("res://runner.gd")
const Run = preload("res://run.gd")
const View = preload("res://view.gd")
const ConnectHistory = preload("res://connect_history.gd")
const Voice = preload("res://voice.gd")
const Room = preload("res://room.gd")
const PUBLIC_SERVER := "wss://tinyoffice.feentn.com/play"
const PROTOCOL = "tiny-office-8"
const Updates = preload("res://updates.gd")
const LEGACY_PROTOCOLS := ["tiny-office-7", "tiny-office-6", "tiny-office-5", "tiny-office-4", "tiny-office-3", "tiny-office-2", "tiny-office-1"]
const CLIENT_AUTH := "tiny-office-update-client-1"
const SERVER_AUTH := "tiny-office-update-server-1"
const DEFAULT_PORT = 30820
const INPUT_CHANNEL = 1
const STATE_CHANNEL = 2
## Voice has its own channel so a burst of speech never delays inputs or state.
const VOICE_CHANNEL = 3
const CHANNELS = 4
## Relay limits per talker: one 10 ms packet is about 30 bytes, the burst covers the lead-in.
const VOICE_MAX_BYTES = 200
const VOICE_PACKETS_PER_SECOND = 150.0
const VOICE_BURST = 30.0
## Pings and gestures: how far a ping reaches, and how often each player may send one.
const PING_REACH = 8.0
const PING_GAP = 0.35
const GESTURE_GAP = 0.9
const GESTURES = 4
## Quick callouts: short lines picked on a wheel, for players who do not talk.
const CALLOUT_GAP = 0.8
const CALLOUTS = 6
## The server's notice shown in every lobby, set as `notice` in server.cfg.
const NOTICE_LENGTH := 160
const MAX_BUFFER = 48
## A server without a room key of its own is open: every copy of the game proves itself with this
## shared one instead, and rooms are kept apart by their codes.
const OPEN_KEY := "tiny-office-open-server"
## Room codes: six letters and digits that cannot be mistaken for each other (no 0/O, 1/I/L).
const CODE_LETTERS := "ABCDEFGHJKMNPQRSTUVWXYZ23456789"
const CODE_LENGTH := 6
const DEFAULT_MAX_ROOMS := 32
## Wrong codes one connection may try before it is shown the door.
const CODE_TRIES := 8
const JOIN_BURST := 24.0
const JOIN_REFILL := 5.0
const CREATE_BURST := 8.0
const CREATE_REFILL := 0.5
const ADMISSION_TIMEOUT_MS := 10000
const MAX_AUTHENTICATING := 16
const TICKET_BYTES := 32
## After a dropped connection the client keeps trying the same room for this long. A server that
## has not noticed the drop yet still holds the old seat, so this outlasts its peer timeout.
const REJOIN_SECONDS := 45.0
const REJOIN_GAP := 2.0
const REJOIN_ATTEMPT := 6.0
## The seat to come back to is also kept on disk, so a crash or a closed window can still rejoin.
const REJOIN_PATH := "user://rejoin.cfg"
const REJOIN_SAVE_GAP := 5.0
## A player counts as away after this long without any input, or this long in another window.
const AWAY_SECONDS := 60.0
const AWAY_UNFOCUSED := 5.0
## The server reads server.cfg again this often, for a new notice or a maintenance time.
const CONFIG_CHECK := 5.0
## Before a maintenance stop no new room opens for this long, and the server waits this long for
## players to read why before it exits.
const MAINTENANCE_LOCK := 300
const MAINTENANCE_GRACE := 2.0
signal expedition_finished(seconds: int, retries: int)

var server_mode = false
var office: Node3D
var view: CanvasLayer
var runners: Array = []
var room_key = ""
## Server: code -> room, peer -> room, peer -> wrong codes tried, and how many rooms may run.
var rooms: Dictionary = {}
var peer_rooms: Dictionary = {}
var code_misses: Dictionary = {}
var admission_deadlines: Dictionary = {}
var join_budget := JOIN_BURST
var create_budget := CREATE_BURST
var budget_updated_ms := Time.get_ticks_msec()
var max_rooms := DEFAULT_MAX_ROOMS
var notice := ""
## server.cfg as last read, and the planned maintenance stop as a Unix time (0: none).
var config_path := ""
var config_failed := false
var closing_deadlines := {}
var counters := {
	"disconnects": 0, "rejoined": 0, "rejoin_failed": 0, "rejoin_wait": 0,
	"started": 0, "finished": 0, "departures": 0, "voice_sent": 0, "voice_limited": 0,
	"config_errors": 0, "planned": 0, "cancelled": 0, "shutdown": 0,
}
var tick_samples := PackedInt64Array()
var report_since := Time.get_ticks_msec()
var next_config_ms := 0
var maintenance_at := 0
var maintenance_started := false
var longest_step_usec := 0
var server_frame := 0
## Client: the room this client is in, whether quick join can find it, whether this client
## is its host (the longest-standing player, who may send a coworker away), and the server notice.
var room_code := ""
var room_public := false
var is_host := false
var server_notice := ""
## Seconds until the server's maintenance stop, counted down here; zero when none is planned.
var maintenance_left := 0.0
## A lone player's run held by the server while the menu is open.
var run_paused := false
## Whether this player and the coworker are away from the keyboard.
var away := false
var coworker_away := false
var _idle := 0.0
var _unfocused := -1.0
var _rejoin_save_wait := 0.0
var auth_nonces: Dictionary = {}
var update_base := ""
var update_assets: Dictionary = {}
var update_offer: Dictionary = {}
var release_offer: Dictionary = {}
var from_release := false
var release_redirected := false
var update_required := false
var skip_update_once := false
var auth_binding := PackedByteArray()
var update_request: HTTPRequest
var partial_path := ""
var crypto = Crypto.new()
var slot = -1
var expedition_id = 0
var playing = false
var received: Array = []
var latest_state: Array = []
var seen_respawns := 0
var history: Array = []
var seq = 0
var sync_pending := false
var ack_age := 0.0
var last_ack := 0
var jump_count = 0
var camera_yaw = -PI / 2.0
var camera_pitch = -0.12
var first_person = false
var remote_position = Vector3.ZERO
var remote_direction = Vector2.ZERO
var remote_visible := false
var remote_grounded := false
var suppress_input = false
var client_history
var pending_connect: Dictionary = {}
var voice
var voice_allowance: Dictionary = {}  # peer -> [packets left, last refill usec]
var signal_times: Dictionary = {}  # "ping<peer>" / "gesture<peer>" -> last accepted msec
var _last_ping_msec := -100000
## The room this client was last let into, for rejoining after a drop.
var _last_room: Dictionary = {}
## Seconds of rejoining left; zero when not rejoining.
var rejoin_left := 0.0
var rejoin_tries := 0
var _rejoin_wait := 0.0
var _rejoin_attempt := 0.0
## Input sequence -> send time, so the server's acknowledgement gives a round trip over WebSocket.
var _sent_msec: Dictionary = {}
var _ack_rtt := -1.0

func _ready() -> void:
	server_mode = OS.has_feature("dedicated_server") or "--server" in OS.get_cmdline_user_args()
	multiplayer.peer_connected.connect(_peer_joined)
	multiplayer.peer_disconnected.connect(_peer_left)
	if server_mode:
		Engine.max_fps = 60
		_open_server()
		return
	# Each server room builds its own office; the client has the one it plays in.
	office = Office.new()
	add_child(office)
	office.build(true)
	client_history = ConnectHistory.new()
	view = View.new()
	add_child(view)
	view.configure(self)
	voice = Voice.new()
	voice.settings = view.settings
	voice.send = func(packet: PackedByteArray) -> void:
		if multiplayer.multiplayer_peer != null and multiplayer.multiplayer_peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED:
			voice_up.rpc_id(1, packet)
	add_child(voice)
	if uses_public_server():
		_check_release()
	multiplayer.connected_to_server.connect(func():
		_keep_unreliable(1)
		if rejoin_left > 0.0:
			view.show_rejoin()
		elif not playing:
			view.show_wait("방 정보를 받는 중입니다.")
		if pending_connect.get("quick", false):
			quick_join.rpc_id(1)
		else:
			enter_room.rpc_id(1, pending_connect.get("code", ""), pending_connect.get("ticket", ""))
	)
	multiplayer.connection_failed.connect(func() -> void:
		if rejoin_left > 0.0:
			_retry_rejoin()
		else:
			_connection_lost("서버에 접속하지 못했습니다. 주소와 방 키를 확인해 주세요.")
	)
	multiplayer.server_disconnected.connect(_server_dropped)

func uses_public_server() -> bool:
	return not OS.has_feature("editor")

func _check_release() -> void:
	var target := Updates.platform()
	if target.is_empty():
		return
	var request := HTTPRequest.new()
	add_child(request)
	request.timeout = 8.0
	request.max_redirects = 0
	request.body_size_limit = 524288
	request.request_completed.connect(func(result, status, _headers, body):
		request.queue_free()
		if result == HTTPRequest.RESULT_SUCCESS and status == 200:
			release_offer = Updates.release_offer(JSON.parse_string(body.get_string_from_utf8()), target, _build_version())
			view.set_release_offer(str(release_offer.get("version", "")))
	, CONNECT_ONE_SHOT)
	if request.request(Updates.RELEASE_API, ["Accept: application/vnd.github+json"]) != OK:
		request.queue_free()

func show_release_update() -> void:
	if release_offer.is_empty() or view.screen != "connect":
		return
	update_offer = release_offer.duplicate(true)
	update_required = false
	from_release = true
	view.show_update(update_offer.version, update_offer.asset.file, false, false, "", "", true)

func _open_server() -> void:
	var args = OS.get_cmdline_user_args()
	var path = "server.cfg"
	var flag = args.find("--config")
	if flag >= 0:
		if flag + 1 == args.size():
			_boot_error("--config needs a filesystem path")
			return
		path = args[flag + 1]
	var config = ConfigFile.new()
	if config.load(path) != OK:
		_boot_error("Cannot read " + path + ". Copy server.example.cfg and set a room key.")
		return
	room_key = str(config.get_value("server", "room_key", ""))
	if room_key.is_empty():
		room_key = OPEN_KEY
	max_rooms = clampi(int(config.get_value("server", "max_rooms", DEFAULT_MAX_ROOMS)), 1, 1000)
	notice = clean_notice(str(config.get_value("server", "notice", "")))
	var planned := parse_maintenance(str(config.get_value("server", "maintenance", "")))
	if planned < 0:
		_boot_error("Write server.maintenance as \"YYYY-MM-DD HH:MM +09:00\" or leave it empty.")
		return
	# A time already gone by is the stop that just happened: the restarted server ignores it.
	maintenance_at = planned if planned > int(Time.get_unix_time_from_system()) else 0
	counters.planned = int(maintenance_at > 0)
	config_path = path
	next_config_ms = Time.get_ticks_msec() + int(CONFIG_CHECK * 1000)
	var transport := str(config.get_value("server", "transport", "enet"))
	var port = int(config.get_value("server", "port", DEFAULT_PORT))
	var bind_address = str(config.get_value("server", "bind_address", "*"))
	if not valid_key(room_key) or port < 1 or port > 65535:
		_boot_error("Leave room_key empty for an open server or set 16–64 ASCII letters, digits, hyphens or underscores, and a valid UDP port.")
		return
	update_base = str(config.get_value("updates", "base_url", "")).rstrip("/")
	var manifest := str(config.get_value("updates", "manifest", ""))
	if not update_base.is_empty() or not manifest.is_empty():
		update_assets = Updates.read_manifest(manifest, _build_version())
		if not Updates.valid_base_url(update_base) or update_assets.is_empty():
			_boot_error("Set updates.base_url to a versioned HTTPS directory and updates.manifest to the matching client-updates.json.")
			return
	multiplayer.auth_callback = _authorize_client
	multiplayer.auth_timeout = 5.0
	multiplayer.server_relay = false
	var endpoint: MultiplayerPeer
	var err: Error
	var port_name := "udp"
	match transport:
		"enet":
			var enet := ENetMultiplayerPeer.new()
			enet.set_bind_ip(bind_address)
			err = enet.create_server(port, mini(max_rooms * 2 + 16, 4095), CHANNELS)
			endpoint = enet
		"websocket":
			if bind_address != "127.0.0.1" and bind_address != "::1":
				_boot_error("Bind the WebSocket origin to loopback and use a TLS reverse proxy.")
				return
			var websocket := WebSocketMultiplayerPeer.new()
			websocket.max_queued_packets = 128
			err = websocket.create_server(port, bind_address)
			endpoint = websocket
			port_name = "tcp"
		_:
			_boot_error("Unknown server transport.")
			return
	if err != OK:
		_boot_error("Could not open %s port %d: %s" % [port_name, port, error_string(err)])
		return
	multiplayer.multiplayer_peer = endpoint
	print("TINY_OFFICE_READY protocol=%s bind=%s %s=%d player_limit=2 rooms=%d open=%s physics_hz=%d" % [PROTOCOL, bind_address, port_name, port, max_rooms, room_key == OPEN_KEY, Engine.physics_ticks_per_second])
	if maintenance_at > 0:
		print("TINY_OFFICE_MAINTENANCE_PLANNED in=%d" % _maintenance_seconds())

## "2026-12-05 23:00 +09:00" as a Unix time. Without an offset the server's own time zone is
## meant. 0 for an empty value, -1 for anything else.
static func parse_maintenance(text: String) -> int:
	var value_text := text.strip_edges()
	if value_text.length() > 10 and value_text.substr(10, 1) == "T":
		value_text = value_text.left(10) + " " + value_text.substr(11)
	var parts := value_text.split(" ", false)
	if parts.is_empty():
		return 0
	if parts.size() < 2 or parts.size() > 3:
		return -1
	var day := parts[0].split("-")
	var clock := parts[1].split(":")
	if day.size() != 3 or clock.size() < 2 or clock.size() > 3:
		return -1
	for value in Array(day) + Array(clock):
		if value.length() > 4 or not value.is_valid_int() or value.begins_with("-") or value.begins_with("+"):
			return -1
	var when := {"year": int(day[0]), "month": int(day[1]), "day": int(day[2]), "hour": int(clock[0]), "minute": int(clock[1]), "second": int(clock[2]) if clock.size() == 3 else 0}
	if when.year < 2000 or when.year > 9999 or when.month < 1 or when.month > 12:
		return -1
	var leap: bool = when.year % 4 == 0 and (when.year % 100 != 0 or when.year % 400 == 0)
	var days := [31, 29 if leap else 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
	if when.day < 1 or when.day > days[when.month - 1] or when.hour > 23 or when.minute > 59 or when.second > 59:
		return -1
	var offset_minutes: int = Time.get_time_zone_from_system().bias
	if parts.size() == 3:
		var zone := parts[2]
		if zone == "Z" or zone == "UTC":
			offset_minutes = 0
		else:
			var hours := zone.substr(1).split(":")
			if not zone[0] in "+-" or hours.size() != 2:
				return -1
			for field in hours:
				if field.length() != 2 or not field.is_valid_int() or int(field) < 0 or field[0] in "+-":
					return -1
			if int(hours[1]) > 59 or int(hours[0]) * 60 + int(hours[1]) > 840:
				return -1
			offset_minutes = (int(hours[0]) * 60 + int(hours[1])) * (-1 if zone[0] == "-" else 1)
	return Time.get_unix_time_from_datetime_dict(when) - offset_minutes * 60

func _maintenance_seconds() -> int:
	return maxi(0, maintenance_at - int(Time.get_unix_time_from_system()))

## Picks up a changed notice or maintenance time from server.cfg while the server runs.
func _reload_config() -> void:
	# Read a fresh snapshot even after a failed read or a same-second replacement.
	var config := ConfigFile.new()
	var valid := config.load(config_path) == OK and config.has_section("server")
	var next_notice = config.get_value("server", "notice", "")
	var schedule = config.get_value("server", "maintenance", "")
	var planned := parse_maintenance(schedule) if schedule is String else -1
	if not valid or not next_notice is String or planned < 0:
		counters.config_errors += 1
		if not config_failed:
			printerr("TINY_OFFICE_CONFIG_ERROR keeping previous settings")
		config_failed = true
		return
	if config_failed:
		print("TINY_OFFICE_CONFIG_RECOVERED")
	config_failed = false
	next_notice = clean_notice(next_notice)
	if _maintenance_due():
		return
	if planned > 0 and planned <= int(Time.get_unix_time_from_system()):
		planned = 0
	if next_notice != notice:
		notice = next_notice
		for peer in peer_rooms:
			server_notice_down.rpc_id(peer, notice)
		print("TINY_OFFICE_NOTICE length=%d" % notice.length())
	if planned != maintenance_at and not maintenance_started:
		maintenance_at = planned
		counters["planned" if planned else "cancelled"] += 1
		for peer in peer_rooms:
			maintenance_down.rpc_id(peer, _maintenance_seconds() if maintenance_at > 0 else 0)
		if maintenance_at > 0:
			print("TINY_OFFICE_MAINTENANCE_PLANNED in=%d" % _maintenance_seconds())
		else:
			print("TINY_OFFICE_MAINTENANCE_CANCELLED")

## At the maintenance time every player is told why and the server exits on its own.
func _maintenance_due() -> bool:
	return maintenance_started or (maintenance_at > 0 and _maintenance_seconds() == 0)

func _refuse_maintenance(peer: int) -> void:
	admission_deadlines.erase(peer)
	room_refused.rpc_id(peer, "서버 점검을 시작했습니다. 점검이 끝나면 다시 접속해 주세요.")

func _start_maintenance() -> void:
	maintenance_started = true
	counters.shutdown += 1
	for peer in peer_rooms:
		_refuse_maintenance(peer)
	for peer in admission_deadlines.keys():
		_refuse_maintenance(peer)
	_report_stats(Time.get_ticks_msec())
	print("TINY_OFFICE_MAINTENANCE rooms=%d" % rooms.size())
	get_tree().create_timer(MAINTENANCE_GRACE).timeout.connect(func() -> void: get_tree().quit(0))

## ENet's packet throttle drops a fixed share of unreliable packets once the round trip has
## wobbled, and the connection handshake alone is enough to trigger it: voice then lost three
## packets in four. Voice, inputs and state are all unreliable and already sized for the link, so
## from the first moment of a connection the throttle may only open, never tighten. If loading
## already tightened it, it reopens on the next acknowledged ping after a short measuring window.
func _keep_unreliable(id: int, enet: ENetMultiplayerPeer = null) -> void:
	if enet == null:
		enet = multiplayer.multiplayer_peer as ENetMultiplayerPeer
	if enet == null:
		return
	var link := enet.get_peer(id)
	if link != null:
		link.throttle_configure(250, 32, 0)
		link.ping_interval(100)
		# Keep the peer through an 8 s outage plus retransmission time. A dead link
		# must still release its seat well within the 45 s rejoin window.
		link.set_timeout(32, 16000, 20000)

func _boot_error(message: String) -> void:
	printerr("TINY_OFFICE_SERVER: " + message)
	get_tree().quit(1)

func valid_key(value: String) -> bool:
	if value.length() < 16 or value.length() > 64:
		return false
	for character in value:
		if not character in "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_":
			return false
	return true

## Connects to a server and then makes a new room (empty code) or enters the room with `code`.
## `quick` instead takes a free seat in any public room, or opens a public room to wait in.
## An empty key is for an open server: every copy of the game shares that one.
func connect_room(address: String, port: int, key: String, skip_offer := false, code := "", ticket := "", quick := false) -> void:
	if uses_public_server():
		address = PUBLIC_SERVER
		port = 443
	if key.strip_edges().is_empty():
		key = OPEN_KEY
	code = code.strip_edges()
	if not code.is_empty() and clean_code(code).is_empty():
		view.show_connect("방 코드는 영문과 숫자 6자리입니다.")
		return
	var websocket := ConnectHistory.is_websocket(address)
	if address.is_empty() or (not websocket and (port < 1 or port > 65535)) or not valid_key(key):
		view.show_connect("서버 주소와 16~64자 방 키를 확인해 주세요.")
		return
	if address.contains("://") and not websocket:
		view.show_connect("웹 연결에는 wss:// 주소를 사용해 주세요.")
		return
	_close_connection()
	update_offer.clear()
	from_release = false
	update_required = false
	skip_update_once = skip_offer
	room_key = key
	multiplayer.auth_callback = _authorize_server
	multiplayer.auth_timeout = 5.0
	var endpoint: MultiplayerPeer
	var err: Error
	if websocket:
		var ws := WebSocketMultiplayerPeer.new()
		ws.max_queued_packets = 128
		err = ws.create_client(address)
		endpoint = ws
		port = 443
	else:
		var enet := ENetMultiplayerPeer.new()
		err = enet.create_client(address, port, CHANNELS)
		endpoint = enet
	if err != OK:
		view.show_connect("연결을 시작할 수 없습니다. " + error_string(err))
		return
	pending_connect = {"address": address, "port": port, "key": key, "code": clean_code(code), "ticket": ticket, "quick": quick}
	multiplayer.multiplayer_peer = endpoint
	view.show_wait("서버에 연결하는 중입니다.")

func _authorize_client(id: int, data: PackedByteArray) -> void:
	var nonce: PackedByteArray = auth_nonces.get(id, PackedByteArray())
	auth_nonces.erase(id)
	if nonce.is_empty():
		multiplayer.disconnect_peer(id)
		return
	if data.size() == 32:
		for protocol in [PROTOCOL] + LEGACY_PROTOCOLS:
			if crypto.constant_time_compare(_room_proof(nonce, protocol), data):
				# The old clients display their existing mismatch message on another protocol.
				multiplayer.send_auth(id, PROTOCOL.to_ascii_buffer())
				if protocol == PROTOCOL:
					multiplayer.complete_auth(id)
				return
		multiplayer.disconnect_peer(id)
		return
	var request := Updates.unpack(crypto, room_key, CLIENT_AUTH, nonce, data, 4)
	if request.is_empty() or not request[0] is String or not request[1] is String or not request[2] is String:
		multiplayer.disconnect_peer(id)
		return
	var version := _build_version()
	# Two builds on the same protocol can still differ in their calls, so only the server's own
	# build plays. Any other build gets the update when there is one, and a refusal otherwise.
	var same_build: bool = request[0] == PROTOCOL and request[1] == version
	var asset: Dictionary = {}
	if not same_build and Updates.newer(version, request[1]) and update_assets.has(request[2]):
		asset = update_assets[request[2]].duplicate()
		asset["base_url"] = update_base
	# Builds released before this check only refuse on a different protocol, so a different build
	# is told the protocol plus this build's version: they then require the update or say why not.
	var answer := PROTOCOL if same_build else "%s/%s" % [PROTOCOL, version]
	multiplayer.send_auth(id, Updates.pack(crypto, room_key, SERVER_AUTH, nonce + data, [answer, version, asset]))
	if same_build:
		multiplayer.complete_auth(id)

func _authorize_server(id: int, data: PackedByteArray) -> void:
	if id != 1:
		return
	if data.size() == 32 and auth_binding.is_empty():
		if data.slice(0, Updates.CHALLENGE_PREFIX.length()) != Updates.CHALLENGE_PREFIX.to_ascii_buffer():
			multiplayer.send_auth(id, _room_proof(data, PROTOCOL))
			return
		var request := Updates.pack(crypto, room_key, CLIENT_AUTH, data, [PROTOCOL, _build_version(), Updates.platform(), skip_update_once])
		auth_binding = data + request
		multiplayer.send_auth(id, request)
		return
	if auth_binding.is_empty() and data == PROTOCOL.to_ascii_buffer():
		multiplayer.complete_auth(id)
		return
	var response := Updates.unpack(crypto, room_key, SERVER_AUTH, auth_binding, data, 3)
	if not auth_binding.is_empty() and not response.is_empty() and response[0] is String and response[1] is String and response[2] is Dictionary:
		var asset: Dictionary = response[2]
		var own := _build_version()
		var same_build: bool = response[0] == PROTOCOL and response[1] == own
		if Updates.newer(response[1], own) and Updates.valid_asset(asset, Updates.platform(), response[1]) and Updates.valid_base_url(str(asset.get("base_url", ""))):
			# Only the server's own build can join, so the update is never optional.
			update_required = true
			_show_update.call_deferred(response[1], asset)
			return
		if asset.is_empty() and same_build:
			auth_binding.clear()
			multiplayer.complete_auth(id)
			return
		if asset.is_empty() and Updates.newer(response[1], own):
			_connection_lost.call_deferred("서버가 새 버전 %s입니다. 게임을 업데이트한 뒤 접속해 주세요." % response[1])
			return
		if asset.is_empty() and Updates.newer(own, response[1]):
			_connection_lost.call_deferred("서버가 아직 %s 버전입니다. 서버가 업데이트되면 다시 접속해 주세요." % response[1])
			return
	_connection_lost.call_deferred("서버와 게임 빌드가 다르거나 업데이트 응답이 올바르지 않습니다.")

func _build_version() -> String:
	return str(ProjectSettings.get_setting("application/config/version"))

func _room_proof(nonce: PackedByteArray, protocol: String) -> PackedByteArray:
	return crypto.hmac_digest(HashingContext.HASH_SHA256, room_key.to_ascii_buffer(), protocol.to_ascii_buffer() + nonce)

func _enter_tree() -> void:
	multiplayer.peer_authenticating.connect(_authenticating)
	multiplayer.peer_authentication_failed.connect(_auth_failed)

func _authenticating(id: int) -> void:
	var websocket := multiplayer.multiplayer_peer as WebSocketMultiplayerPeer
	if websocket != null:
		websocket.get_peer(id).heartbeat_interval = 20
	_keep_unreliable(id)
	if server_mode:
		var authenticating: int = multiplayer.get_authenticating_peers().size()
		if authenticating > MAX_AUTHENTICATING or multiplayer.get_peers().size() + authenticating > max_rooms * 2 + MAX_AUTHENTICATING:
			multiplayer.disconnect_peer.call_deferred(id)
			return
		var prefix := Updates.CHALLENGE_PREFIX.to_ascii_buffer()
		var nonce := prefix + crypto.generate_random_bytes(32 - prefix.size())
		auth_nonces[id] = nonce
		multiplayer.send_auth(id, nonce)

func _auth_failed(id: int) -> void:
	auth_nonces.erase(id)
	if not server_mode:
		_client_auth_failed.call_deferred()

func _client_auth_failed() -> void:
	if rejoin_left > 0.0:
		_retry_rejoin()
	elif view.screen == "wait":
		_connection_lost("접속을 승인받지 못했습니다. 방 키와 게임 빌드를 확인해 주세요.")

## A peer that passed the key check is not in any room yet: it asks to make one or names a code.
func _peer_joined(id: int) -> void:
	if not server_mode:
		return
	if _maintenance_due():
		_refuse_maintenance(id)
		return
	admission_deadlines[id] = Time.get_ticks_msec() + ADMISSION_TIMEOUT_MS
	print("TINY_OFFICE_JOIN players=%d" % multiplayer.get_peers().size())

func _peer_left(id: int) -> void:
	if not server_mode:
		return
	auth_nonces.erase(id)
	admission_deadlines.erase(id)
	counters.disconnects += 1
	closing_deadlines.erase(id)
	voice_allowance.erase(id)
	code_misses.erase(id)
	signal_times.erase("ping%d" % id)
	signal_times.erase("gesture%d" % id)
	signal_times.erase("callout%d" % id)
	signal_times.erase("away%d" % id)
	_remove_from_room(id, Time.get_ticks_msec() + int(REJOIN_SECONDS * 1000.0))
	print("TINY_OFFICE_LEAVE players=%d" % peer_rooms.size())

## An invite opens a free seat. Only the ticket from the original visit opens a reserved seat.
@rpc("any_peer", "call_remote", "reliable")
func enter_room(code, ticket) -> void:
	if not server_mode or not code is String or not ticket is String:
		return
	var sender := multiplayer.get_remote_sender_id()
	if not admission_deadlines.has(sender):
		return
	if _maintenance_due():
		_refuse_maintenance(sender)
		return
	var now := Time.get_ticks_msec()
	var room = rooms.get(clean_code(code))
	if not ticket.is_empty():
		if room != null and ticket.length() == TICKET_BYTES * 2:
			room.expire_reservations(now)
			if room.reservations.has(ticket):
				counters.rejoined += 1
				_admit(sender, room, room.reservations[ticket].seat, ticket)
				return
			if ticket in room.peer_tickets.values():
				counters.rejoin_wait += 1
				room_refused.rpc_id(sender, "이전 연결이 끝나기를 기다리는 중입니다.", true)
				return
		counters.rejoin_failed += 1
		room_refused.rpc_id(sender, "예약된 자리를 찾을 수 없습니다. 방 코드로 다시 참가해 주세요.")
		return

	if not _take_admission_budget(code.is_empty(), now):
		room_refused.rpc_id(sender, "서버에 접속 요청이 많습니다. 잠시 뒤 다시 시도해 주세요.")
		return
	if code.is_empty():
		if _maintenance_near():
			room_refused.rpc_id(sender, "곧 서버 점검이 시작되어 새 방을 만들 수 없습니다.")
			return
		if rooms.size() >= max_rooms:
			room_refused.rpc_id(sender, "서버의 방이 모두 찼습니다. 잠시 뒤 다시 시도해 주세요.")
			return
	elif room == null:
		var misses: int = code_misses.get(sender, 0) + 1
		code_misses[sender] = misses
		room_refused.rpc_id(sender, "방 코드를 찾을 수 없습니다. 코드를 다시 확인해 주세요.")
		if misses >= CODE_TRIES:
			multiplayer.disconnect_peer.call_deferred(sender)
		return
	else:
		room.expire_reservations(now)
		if room.peer_ids.is_empty() or room.full():
			room_refused.rpc_id(sender, "지금은 이 방에 빈자리가 없습니다.")
			return
	_seat_newcomer(sender, room, false)

## Any public room with one player and a free seat, the lobby first; otherwise a new public room
## for the next player who asks. Rooms made with a code never show up here.
@rpc("any_peer", "call_remote", "reliable")
func quick_join() -> void:
	if not server_mode:
		return
	var sender := multiplayer.get_remote_sender_id()
	if not admission_deadlines.has(sender):
		return
	if _maintenance_due():
		_refuse_maintenance(sender)
		return
	var now := Time.get_ticks_msec()
	var room = null
	for candidate in rooms.values():
		candidate.expire_reservations(now)
		if not candidate.can_match():
			continue
		if room == null or (candidate.phase == Room.Phase.LOBBY and room.phase != Room.Phase.LOBBY):
			room = candidate
	if not _take_admission_budget(room == null, now):
		room_refused.rpc_id(sender, "서버에 접속 요청이 많습니다. 잠시 뒤 다시 시도해 주세요.")
		return
	if room == null and _maintenance_near():
		room_refused.rpc_id(sender, "곧 서버 점검이 시작되어 새 방을 만들 수 없습니다.")
		return
	if room == null and rooms.size() >= max_rooms:
		room_refused.rpc_id(sender, "서버의 방이 모두 찼습니다. 잠시 뒤 다시 시도해 주세요.")
		return
	_seat_newcomer(sender, room, true)

func _maintenance_near() -> bool:
	return maintenance_started or (maintenance_at > 0 and _maintenance_seconds() <= MAINTENANCE_LOCK)

## A new player with a fresh rejoin ticket, in `room` or in a new one.
func _seat_newcomer(sender: int, room, public: bool) -> void:
	var new_ticket := crypto.generate_random_bytes(TICKET_BYTES)
	if new_ticket.size() != TICKET_BYTES:
		room_refused.rpc_id(sender, "방에 들어갈 수 없습니다. 잠시 뒤 다시 시도해 주세요.")
		return
	if room == null:
		room = _open_room()
		room.public = public
	_admit(sender, room, room.open_seat(), new_ticket.hex_encode(), not public)

## The tunnel origin shares one address. These budgets persist across transport connections.
func _take_admission_budget(creating: bool, now: int) -> bool:
	var elapsed := float(now - budget_updated_ms) / 1000.0
	budget_updated_ms = now
	join_budget = minf(JOIN_BURST, join_budget + elapsed * JOIN_REFILL)
	create_budget = minf(CREATE_BURST, create_budget + elapsed * CREATE_REFILL)
	if creating:
		if create_budget < 1.0:
			return false
		create_budget -= 1.0
	else:
		if join_budget < 1.0:
			return false
		join_budget -= 1.0
	return true

func _admit(sender: int, room, seat: int, ticket: String, direct := false) -> void:
	admission_deadlines.erase(sender)
	code_misses.erase(sender)
	peer_rooms[sender] = room
	room_entered.rpc_id(sender, room.code, ticket, room.public)
	if not notice.is_empty():
		server_notice_down.rpc_id(sender, notice)
	if maintenance_at > 0:
		maintenance_down.rpc_id(sender, _maintenance_seconds())
	room.add_peer(sender, seat, ticket, direct)
	print("TINY_OFFICE_ROOM players=%d rooms=%d" % [room.peer_ids.size(), rooms.size()])

## Uppercase, without the hyphen or spaces players may type.
static func clean_code(code: String) -> String:
	if code.length() > 32:
		return ""
	var result := ""
	for character in code.to_upper():
		if character in CODE_LETTERS:
			result += character
		elif character != "-" and character != " ":
			return ""
	return result if result.length() == CODE_LENGTH else ""

## The notice as one line of plain text, cut to NOTICE_LENGTH.
static func clean_notice(text: String) -> String:
	var line := " ".join(text.strip_edges().split("\n", false)).strip_edges()
	return line.substr(0, NOTICE_LENGTH)

## "K7P2QX" shown as "K7P-2QX".
static func show_code(code: String) -> String:
	return code if code.length() != CODE_LENGTH else code.substr(0, 3) + "-" + code.substr(3)

func _new_code() -> String:
	var code := ""
	while code.is_empty() or rooms.has(code):
		code = ""
		var bytes := crypto.generate_random_bytes(CODE_LENGTH)
		for value in bytes:
			code += CODE_LETTERS[value % CODE_LETTERS.length()]
	return code

func _open_room():
	var code := _new_code()
	var room = Room.new()
	room.code = code
	room.session = self
	add_child(room)
	rooms[code] = room
	return room

func _close_room(room) -> void:
	rooms.erase(room.code)
	print("TINY_OFFICE_ROOM_CLOSED rooms=%d" % rooms.size())
	room.queue_free()

@rpc("authority", "call_remote", "reliable")
func room_entered(code: String, ticket: String, public: bool) -> void:
	room_code = code
	room_public = public
	pending_connect["ticket"] = ticket
	# The server starts everyone present; a player still away says so again on the next frame.
	away = false
	coworker_away = false

## The room got a new code after a coworker was sent away; the old one no longer opens it.
@rpc("authority", "call_remote", "reliable")
func room_renamed(code: String, public: bool) -> void:
	room_code = code
	room_public = public
	if not _last_room.is_empty():
		_last_room["code"] = code
		_save_rejoin()
	view.show_room_code()

@rpc("authority", "call_remote", "reliable")
func room_host(host: bool) -> void:
	if is_host != host:
		is_host = host
		view.show_room_code()

@rpc("authority", "call_remote", "reliable")
func server_notice_down(text) -> void:
	if text is String:
		server_notice = clean_notice(text)
		view.show_notice(server_notice)

## Seconds until the server stops for maintenance, or 0 when the stop was called off.
@rpc("authority", "call_remote", "reliable")
func maintenance_down(seconds: int) -> void:
	maintenance_left = float(clampi(seconds, 0, 7 * 86400))
	view.show_maintenance(maintenance_left)

## The server held or let go of this lone player's run.
@rpc("authority", "call_remote", "reliable")
func pause_down(id: int, on: bool, countdown := 0) -> void:
	if id != expedition_id or not playing:
		return
	run_paused = on
	if countdown > 0:
		if suppress_input:
			suppress_input = false
			view.show_play()
		view.notify("동료 합류 · %d초 후 출발" % countdown)
	view.update_pause_note()

## Opens or closes the menu during a run. A player alone asks the server to hold the run.
func set_paused(on: bool) -> void:
	suppress_input = on
	if playing:
		pause_up.rpc_id(1, expedition_id, on)
	view.show_pause(on)

@rpc("any_peer", "call_remote", "reliable")
func pause_up(id: int, on: bool) -> void:
	if not server_mode:
		return
	var sender := multiplayer.get_remote_sender_id()
	var room = peer_rooms.get(sender)
	if room != null:
		room.set_paused(sender, id, on)

@rpc("any_peer", "call_remote", "reliable")
func away_up(on: bool) -> void:
	if not server_mode:
		return
	var sender := multiplayer.get_remote_sender_id()
	var room = peer_rooms.get(sender)
	var key := "away%d" % sender
	var now := Time.get_ticks_msec()
	if room == null or now - int(signal_times.get(key, -100000)) < 250:
		return
	signal_times[key] = now
	room.set_away(sender, on)

@rpc("authority", "call_remote", "reliable")
func away_down(on: bool) -> void:
	if coworker_away != on:
		coworker_away = on
		view.show_coworker_away(on)

## Marks this player away or back, and tells the room.
func set_away(on: bool) -> void:
	away = on
	if _connected() and not room_code.is_empty():
		away_up.rpc_id(1, on)

func _connected() -> bool:
	var connection := multiplayer.multiplayer_peer
	return connection != null and connection.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED

## Without input for a minute, or in another window for a few seconds, the player is away.
func _step_away(delta: float) -> void:
	if room_code.is_empty() or not _connected():
		return
	_idle += delta
	if _unfocused >= 0.0:
		_unfocused += delta
	# Headless test clients never get input; they set the state themselves.
	if DisplayServer.get_name() == "headless":
		return
	var now_away := _idle > AWAY_SECONDS or _unfocused > AWAY_UNFOCUSED
	if now_away != away:
		set_away(now_away)

func _input(event: InputEvent) -> void:
	if not server_mode and (event is InputEventKey or event is InputEventMouseButton or event is InputEventMouseMotion):
		_idle = 0.0

func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		_unfocused = 0.0
	elif what == NOTIFICATION_APPLICATION_FOCUS_IN:
		_unfocused = -1.0
		_idle = 0.0

## The seat to return to, kept on disk while connected so it outlives a crash.
func _save_rejoin() -> void:
	if server_mode or str(_last_room.get("ticket", "")).is_empty() or str(_last_room.get("code", "")).is_empty():
		return
	var file := ConfigFile.new()
	for key in ["address", "port", "key", "code", "ticket"]:
		file.set_value("rejoin", key, _last_room[key])
	file.set_value("rejoin", "seen", int(Time.get_unix_time_from_system()))
	file.save(REJOIN_PATH)

func _forget_rejoin() -> void:
	if FileAccess.file_exists(REJOIN_PATH):
		DirAccess.remove_absolute(REJOIN_PATH)

## The seat saved by a game that ended without leaving, while the server may still hold it.
func saved_rejoin() -> Dictionary:
	var file := ConfigFile.new()
	if server_mode or file.load(REJOIN_PATH) != OK:
		return {}
	var room := {}
	for key in ["address", "port", "key", "code", "ticket", "seen"]:
		room[key] = file.get_value("rejoin", key, null)
	var since := int(Time.get_unix_time_from_system()) - int(room.seen if room.seen is int else 0)
	if not room.address is String or not room.port is int or not room.key is String or not room.code is String \
			or not room.ticket is String or room.ticket.length() != TICKET_BYTES * 2 or since < -60 or since > REJOIN_SECONDS:
		_forget_rejoin()
		return {}
	room["left"] = REJOIN_SECONDS - maxi(0, since)
	return room

## Goes back to the saved seat, with the same retries as after a dropped connection.
func resume_saved_room() -> void:
	var room := saved_rejoin()
	if room.is_empty():
		view.show_connect("예약된 자리가 만료되었습니다. 방 코드로 다시 참가해 주세요.")
		return
	_last_room = {"address": room.address, "port": room.port, "key": room.key, "code": room.code, "ticket": room.ticket, "quick": false}
	# The server keeps the seat from when it noticed the drop, which may be a little later.
	rejoin_left = maxf(8.0, float(room.left) + 5.0)
	rejoin_tries = 0
	_rejoin_wait = 0.0
	_rejoin_attempt = 0.0
	view.show_rejoin()

## The host sends the coworker away. The room then gets a new code, so the old invite stops
## working, and it leaves quick join: a stranger who got in cannot simply come back.
@rpc("any_peer", "call_remote", "reliable")
func kick_coworker() -> void:
	if not server_mode:
		return
	var sender := multiplayer.get_remote_sender_id()
	var room = peer_rooms.get(sender)
	if room == null or room.peer_ids.size() < 2 or room.peer_ids[0] != sender:
		return
	var target: int = room.peer_ids[1]
	room_refused.rpc_id(target, "방장이 방에서 내보냈습니다.")
	var old_code: String = room.code
	room.code = _new_code()
	rooms.erase(old_code)
	room.public = false
	rooms[room.code] = room
	room_renamed.rpc_id(sender, room.code, false)
	peer_rooms.erase(target)
	room.remove_peer(target, 0)
	# The client hangs up itself once it has read why. A link dropped from here would be taken
	# for a lost connection, and the reason with it; a client that stays is let go in a moment.
	closing_deadlines[target] = Time.get_ticks_msec() + ADMISSION_TIMEOUT_MS
	print("TINY_OFFICE_KICK rooms=%d" % rooms.size())

@rpc("authority", "call_remote", "reliable")
func room_refused(reason: String, retry := false) -> void:
	if retry and rejoin_left > 0.0:
		_retry_rejoin.call_deferred()
	else:
		_connection_lost.call_deferred(reason)

func _remove_from_room(id: int, reserve_until: int) -> void:
	var room = peer_rooms.get(id)
	if room == null:
		return
	peer_rooms.erase(id)
	room.remove_peer(id, reserve_until)
	if room.peer_ids.is_empty() and room.reservations.is_empty():
		_close_room(room)

@rpc("any_peer", "call_remote", "reliable")
func leave_room_request() -> void:
	if server_mode:
		var sender := multiplayer.get_remote_sender_id()
		_remove_from_room(sender, 0)
		multiplayer.disconnect_peer.call_deferred(sender)

func leave_room() -> void:
	var connection = multiplayer.multiplayer_peer
	if not _last_room.is_empty() and pending_connect.is_empty() and connection != null and connection.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED:
		leave_room_request.rpc_id(1)
		if connection is ENetMultiplayerPeer:
			connection.host.flush()
		elif connection is WebSocketMultiplayerPeer:
			connection.get_peer(1).poll()
	_connection_lost("연결을 종료했습니다.")

## The server went quiet or closed the link. A client that was in a room tries to get back in:
## the server keeps a run going for a player who returns, in the seat they left.
func _server_dropped() -> void:
	if rejoin_left > 0.0:
		_retry_rejoin()
		return
	if str(_last_room.get("ticket", "")).is_empty():
		_connection_lost("서버 연결이 끝났습니다.")
		return
	_close_connection()
	playing = false
	suppress_input = false
	run_paused = false
	_clear_runners()
	rejoin_left = REJOIN_SECONDS
	rejoin_tries = 0
	_rejoin_wait = 0.5
	_rejoin_attempt = 0.0
	view.show_rejoin()

## Drops the attempt in flight and waits a little before the next one.
func _retry_rejoin() -> void:
	_close_connection()
	pending_connect.clear()
	_rejoin_wait = REJOIN_GAP
	_rejoin_attempt = 0.0
	view.show_rejoin()

func _step_rejoin(delta: float) -> void:
	rejoin_left -= delta
	if rejoin_left <= 0.0:
		rejoin_left = 0.0
		_connection_lost("서버에 다시 연결하지 못했습니다. 잠시 뒤 다시 접속해 주세요.")
		return
	if multiplayer.multiplayer_peer != null:
		_rejoin_attempt += delta
		if _rejoin_attempt > REJOIN_ATTEMPT:
			_retry_rejoin()
		return
	_rejoin_wait -= delta
	if _rejoin_wait > 0.0:
		return
	rejoin_tries += 1
	var room := _last_room
	connect_room(room.address, room.port, room.key, true, room.code, room.ticket)
	if rejoin_left > 0.0:
		view.show_rejoin()

## How the link to the server is doing: round trip in ms and lost share, or {} when unknown.
func link_quality() -> Dictionary:
	var connection := multiplayer.multiplayer_peer
	if connection == null or connection.get_connection_status() != MultiplayerPeer.CONNECTION_CONNECTED:
		return {}
	var enet := connection as ENetMultiplayerPeer
	if enet != null:
		var link := enet.get_peer(1)
		if link == null:
			return {}
		return {"rtt": link.get_statistic(ENetPacketPeer.PEER_ROUND_TRIP_TIME),
			"loss": link.get_statistic(ENetPacketPeer.PEER_PACKET_LOSS) / float(ENetPacketPeer.PACKET_LOSS_SCALE)}
	# WebSocket rides on TCP: nothing is lost, and the round trip comes from acknowledged inputs.
	return {"rtt": _ack_rtt, "loss": -1.0} if _ack_rtt >= 0.0 else {}

## A server only answers a connection it accepted, so that is when the room
## joins the recent list. Failed attempts are left out.
func _remember_connection() -> void:
	if voice != null:
		voice.join()
	if not server_mode and not pending_connect.is_empty():
		_last_room = pending_connect.duplicate()
	if not _last_room.is_empty() and not room_code.is_empty():
		_last_room["code"] = room_code
	if rejoin_left > 0.0 or _rejoin_save_wait <= 0.0:
		_rejoin_save_wait = REJOIN_SAVE_GAP
		_save_rejoin()
	rejoin_left = 0.0
	if server_mode or client_history == null or pending_connect.is_empty():
		return
	client_history.remember(str(pending_connect["address"]), int(pending_connect["port"]), str(pending_connect["key"]))
	pending_connect.clear()

func _close_connection() -> void:
	auth_binding.clear()
	if voice != null:
		voice.leave()
	var connection = multiplayer.multiplayer_peer
	if connection != null:
		connection.close()
		multiplayer.multiplayer_peer = null

func _connection_lost(message: String) -> void:
	rejoin_left = 0.0
	room_code = ""
	room_public = false
	is_host = false
	server_notice = ""
	view.show_notice("")
	maintenance_left = 0.0
	view.show_maintenance(0.0)
	run_paused = false
	away = false
	coworker_away = false
	_forget_rejoin()
	_last_room.clear()
	_ack_rtt = -1.0
	_close_connection()
	room_key = ""
	playing = false
	suppress_input = false
	pending_connect.clear()
	_clear_runners()
	view.show_connect(message)

func _show_update(version: String, asset: Dictionary) -> void:
	rejoin_left = 0.0
	var reconnect := pending_connect.duplicate()
	_close_connection()
	pending_connect.clear()
	room_key = ""
	update_offer = {"version": version, "asset": asset}
	view.show_update(version, asset.file, update_required, false, "")
	# A same-protocol client can join with its installed build when it chooses to skip.
	if not update_required:
		pending_connect = reconnect

func skip_update() -> void:
	if pending_connect.is_empty() or update_required:
		return
	var room := pending_connect.duplicate()
	connect_room(room.address, room.port, room.key, true, room.code, room.ticket)

func download_update() -> void:
	if update_offer.is_empty() or update_request != null:
		return
	var asset: Dictionary = update_offer.asset
	var directory: String = "user://updates/" + update_offer.version
	if DirAccess.make_dir_recursive_absolute(directory) != OK:
		_update_download_failed("다운로드 폴더를 만들 수 없습니다.")
		return
	var destination: String = directory.path_join(asset.file)
	if _valid_download(destination, asset):
		view.show_update(update_offer.version, asset.file, update_required, false, directory, "", from_release)
		return
	release_redirected = false
	partial_path = destination + "." + crypto.generate_random_bytes(8).hex_encode() + ".part"
	update_request = HTTPRequest.new()
	add_child(update_request)
	update_request.timeout = 120.0
	update_request.max_redirects = 0
	update_request.body_size_limit = int(asset.size)
	update_request.download_file = partial_path
	update_request.request_completed.connect(_download_finished.bind(destination, directory))
	view.show_update(update_offer.version, asset.file, update_required, true, "", "", from_release)
	var url: String = asset.url if from_release else asset.base_url.path_join(asset.file)
	if update_request.request(url) != OK:
		_update_download_failed("업데이트 서버에 연결할 수 없습니다.")

func _valid_download(path: String, asset: Dictionary) -> bool:
	var file := FileAccess.open(path, FileAccess.READ)
	return file != null and file.get_length() == int(asset.size) and FileAccess.get_sha256(path) == asset.sha256

func _download_finished(result: int, status: int, headers: PackedStringArray, _body: PackedByteArray, destination: String, directory: String) -> void:
	# Godot reports 301/302 as a redirect-limit result when redirects are disabled.
	var redirect_response := result in [HTTPRequest.RESULT_SUCCESS, HTTPRequest.RESULT_REDIRECT_LIMIT_REACHED]
	if from_release and not release_redirected and redirect_response and status in [301, 302, 303, 307, 308]:
		var redirect := Updates.release_redirect(headers)
		if not redirect.is_empty():
			release_redirected = true
			if update_request.request(redirect) == OK:
				return
	var asset: Dictionary = update_offer.asset
	if result != HTTPRequest.RESULT_SUCCESS or status != 200 or not _valid_download(partial_path, asset):
		_update_download_failed("다운로드에 실패했거나 파일 검증을 통과하지 못했습니다.")
		return
	if DirAccess.rename_absolute(partial_path, destination) != OK:
		_update_download_failed("검증한 파일을 저장할 수 없습니다.")
		return
	_clear_download()
	view.show_update(update_offer.version, asset.file, update_required, false, directory, "", from_release)

func _update_download_failed(message: String) -> void:
	_clear_download()
	view.show_update(update_offer.version, update_offer.asset.file, update_required, false, "", message, from_release)

func _clear_download() -> void:
	if update_request != null:
		update_request.cancel_request()
		update_request.queue_free()
		update_request = null
	if not partial_path.is_empty():
		if FileAccess.file_exists(partial_path):
			DirAccess.remove_absolute(partial_path)
		partial_path = ""

func dismiss_update() -> void:
	_clear_download()
	update_offer.clear()
	pending_connect.clear()
	view.show_connect("")

func _exit_tree() -> void:
	_clear_download()
	if server_mode and multiplayer.multiplayer_peer != null:
		multiplayer.multiplayer_peer.close()
		multiplayer.multiplayer_peer = null
		rooms.clear()
		peer_rooms.clear()
		auth_nonces.clear()
		admission_deadlines.clear()
		closing_deadlines.clear()
		voice_allowance.clear()
		code_misses.clear()
		signal_times.clear()

@rpc("any_peer", "call_remote", "reliable")
func request_expedition(generation: int) -> void:
	if not server_mode:
		return
	var sender := multiplayer.get_remote_sender_id()
	var room = peer_rooms.get(sender)
	if room != null:
		room.request_expedition(sender, generation)

func _spawn_runners() -> void:
	_clear_runners()
	for i in range(2):
		var runner = Runner.new()
		add_child(runner)
		runner.configure(i, true)
		runner.show_headset(voice != null and voice.available)
		runner.position = Office.START + Vector3(0, 0, -0.08 + i * 0.16)
		runners.append(runner)

func _clear_runners() -> void:
	for runner in runners:
		remove_child(runner)
		runner.queue_free()
	runners.clear()
	received.clear()
	latest_state.clear()
	history.clear()

## The lobby: how many are in, who is ready (in join order) and which of them is this client.
@rpc("authority", "call_remote", "reliable")
func room_status(generation: int, participants: int, ready, own: int) -> void:
	_remember_connection()
	expedition_id = generation
	playing = false
	run_paused = false
	if participants < 2:
		coworker_away = false
	_clear_runners()
	var flags: Array = []
	if ready is Array:
		for value in ready.slice(0, 2):
			flags.append(value == true)
	view.show_lobby(participants, flags, own)

## Takes back a ready press in the lobby or on the result sheet.
@rpc("any_peer", "call_remote", "reliable")
func cancel_ready(generation: int) -> void:
	if not server_mode:
		return
	var sender := multiplayer.get_remote_sender_id()
	var room = peer_rooms.get(sender)
	if room != null:
		room.cancel_ready(sender, generation)

@rpc("authority", "call_remote", "reliable")
func begin_expedition(id: int, assignment: int, at: Vector3, progress: Dictionary) -> void:
	_remember_connection()
	if playing and id == expedition_id:
		return
	expedition_id = id
	slot = assignment
	seq = 0
	last_ack = 0
	ack_age = 0.0
	sync_pending = false
	_sent_msec.clear()
	jump_count = 0
	seen_respawns = 0
	suppress_input = false
	run_paused = false
	camera_yaw = -PI / 2.0
	camera_pitch = 0.08
	_spawn_runners()
	runners[slot].position = at
	remote_position = at
	remote_direction = Vector2.ZERO
	remote_visible = false
	Run.apply_layout(office, progress)
	playing = true
	view.show_play()
	view.start_hints()
	view.update_expedition(progress, at, 0, "", "", first_person)
	view.reset_camera(at)
	view.play_sound("start")

@rpc("authority", "call_remote", "reliable")
func show_result(id: int, seconds: int, retries: int, ready: int, participants: int, own_ready: bool, report := {}) -> void:
	_remember_connection()
	if not playing and id == expedition_id and view.screen == "result":
		view.update_replay(ready, participants, own_ready)
		return
	expedition_id = id
	playing = false
	run_paused = false
	_clear_runners()
	view.show_result(seconds, retries, report)
	view.update_replay(ready, participants, own_ready)
	expedition_finished.emit(seconds, retries)

## Pings where the crosshair points: on the client right away, for the coworker via the server.
func _ping() -> void:
	var now := Time.get_ticks_msec()
	if now - _last_ping_msec < int(PING_GAP * 1000.0) or slot < 0:
		return
	var eye: Vector3 = view.camera.global_position
	var ray := PhysicsRayQueryParameters3D.create(eye, eye - view.camera.global_basis.z * PING_REACH, 1)
	var hit := get_world_3d().direct_space_state.intersect_ray(ray)
	if hit.is_empty():
		return
	_last_ping_msec = now
	view.show_ping(slot, hit.position, hit.normal)
	ping_up.rpc_id(1, expedition_id, hit.position, hit.normal)

## A gesture picked on the wheel: played on your own worker, then sent to the coworker.
func send_gesture(kind: int) -> void:
	if slot < 0 or slot >= runners.size() or not playing:
		return
	runners[slot].gesture(kind, camera_yaw, camera_pitch)
	view.show_gesture(slot, kind)
	gesture_up.rpc_id(1, expedition_id, kind, camera_yaw, camera_pitch)

## A callout picked on the wheel: a bubble over your own worker, and a line for the coworker.
func send_callout(kind: int) -> void:
	if slot < 0 or not playing or kind < 0 or kind >= CALLOUTS:
		return
	view.show_callout(slot, kind, false)
	callout_up.rpc_id(1, expedition_id, kind)

## Pings and gestures are only passed on: in the room, during a run, from a seated player, at a
## sane rate and with values that make sense. Nothing in the run depends on them.
func _signal_sender(id: int, kind: String, gap: float):
	if not server_mode:
		return null
	var sender := multiplayer.get_remote_sender_id()
	var room = peer_rooms.get(sender)
	if room == null or room.playing_seat(sender, id) < 0:
		return null
	var key := "%s%d" % [kind, sender]
	var now := Time.get_ticks_msec()
	if now - int(signal_times.get(key, -100000)) < int(gap * 1000.0):
		return null
	signal_times[key] = now
	return room

@rpc("any_peer", "call_remote", "reliable")
func ping_up(id: int, at, facing) -> void:
	if not at is Vector3 or not at.is_finite() or absf(at.x) > 20.0 or absf(at.y) > 20.0 or absf(at.z) > 20.0:
		return
	if not facing is Vector3 or not facing.is_finite() or facing.length_squared() < 0.25 or facing.length_squared() > 4.0:
		return
	var room = _signal_sender(id, "ping", PING_GAP * 0.8)
	if room == null:
		return
	var sender := multiplayer.get_remote_sender_id()
	var seat: int = room.seats.find(sender)
	for peer in room.peer_ids:
		if peer != sender:
			ping_down.rpc_id(peer, id, seat, at, facing.normalized())

## `facing` is the surface direction where the ping landed: up on a desk, sideways on a wall.
@rpc("authority", "call_remote", "reliable")
func ping_down(id: int, seat: int, at, facing) -> void:
	if playing and id == expedition_id and seat != slot and at is Vector3 and at.is_finite() and facing is Vector3 and facing.is_finite():
		view.show_ping(seat, at, facing)

@rpc("any_peer", "call_remote", "reliable")
func gesture_up(id: int, kind: int, yaw, pitch) -> void:
	if kind < 0 or kind >= GESTURES or not yaw is float or not pitch is float or not is_finite(yaw) or not is_finite(pitch):
		return
	var room = _signal_sender(id, "gesture", GESTURE_GAP)
	if room == null:
		return
	var sender := multiplayer.get_remote_sender_id()
	var seat: int = room.seats.find(sender)
	for peer in room.peer_ids:
		if peer != sender:
			gesture_down.rpc_id(peer, id, seat, kind, yaw, clampf(pitch, -1.5, 1.5))

@rpc("authority", "call_remote", "reliable")
func gesture_down(id: int, seat: int, kind: int, yaw, pitch) -> void:
	if not playing or id != expedition_id or seat == slot or seat < 0 or seat >= runners.size():
		return
	if kind < 0 or kind >= GESTURES or not yaw is float or not pitch is float:
		return
	runners[seat].gesture(kind, yaw, pitch)
	view.show_gesture(seat, kind)

@rpc("any_peer", "call_remote", "reliable")
func callout_up(id: int, kind: int) -> void:
	if kind < 0 or kind >= CALLOUTS:
		return
	var room = _signal_sender(id, "callout", CALLOUT_GAP)
	if room == null:
		return
	var sender := multiplayer.get_remote_sender_id()
	var seat: int = room.seats.find(sender)
	if kind == 4 and room.peer_ids.size() == 2:
		room.run.request_help(seat, room.runners[seat].position)
	for peer in room.peer_ids:
		if peer != sender:
			callout_down.rpc_id(peer, id, seat, kind)

@rpc("authority", "call_remote", "reliable")
func callout_down(id: int, seat: int, kind: int) -> void:
	if playing and id == expedition_id and seat != slot and seat >= 0 and seat < 2 and kind >= 0 and kind < CALLOUTS:
		view.show_callout(seat, kind, true)

@rpc("any_peer", "call_remote", "reliable")
func interact(id: int) -> void:
	if not server_mode:
		return
	var sender := multiplayer.get_remote_sender_id()
	var room = peer_rooms.get(sender)
	if room != null:
		room.interact(sender, id)

@rpc("any_peer", "call_remote", "unreliable_ordered", INPUT_CHANNEL)
func inputs(id: int, commands: Array) -> void:
	if not server_mode:
		return
	var sender := multiplayer.get_remote_sender_id()
	var room = peer_rooms.get(sender)
	if room != null:
		room.inputs(sender, id, commands, MAX_BUFFER)

@rpc("authority", "call_remote", "unreliable_ordered", STATE_CHANNEL)
func state(id: int, bodies: Array, shared: Array) -> void:
	if playing and id == expedition_id and _state_shape_ok(bodies, shared):
		received = [bodies, shared]

## Voice from one player, passed on untouched to the other. The server never decodes it; it only
## checks that the sender is in the room and keeps each talker to a sane size and rate.
@rpc("any_peer", "call_remote", "unreliable", VOICE_CHANNEL)
func voice_up(packet) -> void:
	if not server_mode or not packet is PackedByteArray:
		return
	var sender := multiplayer.get_remote_sender_id()
	var room = peer_rooms.get(sender)
	if room == null or packet.size() < 3 or packet.size() > VOICE_MAX_BYTES:
		return
	if not _voice_allowed(sender):
		counters.voice_limited += 1
		return
	for peer in room.peer_ids:
		if peer != sender:
			counters.voice_sent += 1
			voice_down.rpc_id(peer, packet)

func _voice_allowed(sender: int) -> bool:
	var now := Time.get_ticks_usec()
	var bucket: Array = voice_allowance.get(sender, [VOICE_BURST, now])
	var left: float = minf(VOICE_BURST, bucket[0] + (now - bucket[1]) / 1000000.0 * VOICE_PACKETS_PER_SECOND)
	var allowed := left >= 1.0
	voice_allowance[sender] = [left - 1.0 if allowed else left, now]
	return allowed

@rpc("authority", "call_remote", "unreliable", VOICE_CHANNEL)
func voice_down(packet) -> void:
	if voice != null and packet is PackedByteArray:
		voice.receive(packet)

func _state_shape_ok(bodies: Array, shared: Array) -> bool:
	if bodies.size() != 2 or shared.size() != 4:
		return false
	if not shared[0] is Dictionary or not shared[1] is Array or shared[1].size() != 2:
		return false
	for body in bodies:
		if not body is Array or body.size() != 7:
			return false
	return true

func _physics_process(delta: float) -> void:
	if server_mode:
		_server_step(delta)
	elif playing and not run_paused:
		_client_step(delta)

func _expire_connections(deadlines: Dictionary, now: int) -> void:
	if deadlines.is_empty():
		return
	for id in deadlines.keys():
		if deadlines[id] <= now:
			deadlines.erase(id)
			multiplayer.disconnect_peer(id)

## Every room's tick, then rooms that stayed empty past the grace period close.
func _server_step(delta: float) -> void:
	var started_usec := Time.get_ticks_usec()
	var now := Time.get_ticks_msec()
	if maintenance_started:
		return
	if _maintenance_due():
		_start_maintenance()
		return
	if now >= next_config_ms and not config_path.is_empty():
		next_config_ms = now + int(CONFIG_CHECK * 1000)
		_reload_config()
	_expire_connections(admission_deadlines, now)
	_expire_connections(closing_deadlines, now)
	for room in rooms.values():
		if not room.reservations.is_empty():
			room.expire_reservations(now)
		if room.peer_ids.is_empty():
			if room.reservations.is_empty():
				_close_room(room)
		elif room.phase == Room.Phase.PLAYING:
			room.step(delta)
	var cost := Time.get_ticks_usec() - started_usec
	tick_samples.append(cost)
	longest_step_usec = maxi(longest_step_usec, cost)
	if now - report_since >= 60000:
		_report_stats(now)
	server_frame += 1
	if server_frame % 600 == 0:
		print("TINY_OFFICE_TICK max_ms=%.2f budget_ms=16.67 rooms=%d" % [longest_step_usec / 1000.0, rooms.size()])
		longest_step_usec = 0

func _report_stats(now: int) -> void:
	var stats := counters.duplicate()
	for key in counters:
		counters[key] = 0
	stats.window_ms = now - report_since
	report_since = now
	stats.connected = multiplayer.get_peers().size()
	stats.players = peer_rooms.size()
	stats.rooms = rooms.size()
	stats.active = 0
	stats.reserved = 0
	for room in rooms.values():
		stats.reserved += room.reservations.size()
		if not room.peer_ids.is_empty() and room.phase == Room.Phase.PLAYING:
			stats.active += 1
	stats.memory_bytes = OS.get_static_memory_usage()
	stats.ticks = tick_samples.size()
	stats.over_budget = 0
	var total := 0
	for sample in tick_samples:
		total += sample
		if sample > 16667:
			stats.over_budget += 1
	if not tick_samples.is_empty():
		tick_samples.sort()
		stats.avg_us = total / float(tick_samples.size())
		stats.p95_us = tick_samples[ceili(tick_samples.size() * 0.95) - 1]
		stats.max_us = tick_samples[-1]
	tick_samples.clear()
	print("TINY_OFFICE_STATS ", JSON.stringify(stats))

@rpc("any_peer", "call_remote", "reliable")
func restore_inputs(id: int, sequence: int, jumps: int) -> void:
	var sender := multiplayer.get_remote_sender_id()
	if server_mode and peer_rooms.has(sender):
		peer_rooms[sender].resync(sender, id, sequence, jumps)

@rpc("authority", "call_remote", "reliable")
func input_restored(id: int, sequence: int, at: Vector3, motion: Vector3, grounded: bool) -> void:
	if not playing or id != expedition_id or not sync_pending or sequence != seq:
		return
	sync_pending = false
	last_ack = sequence
	ack_age = 0.0
	received.clear()
	_sent_msec.clear()
	var actor = runners[slot]
	actor.place_at(at)
	actor.velocity = motion
	actor.grounded = grounded
	actor.jumps = jump_count
	view.notify("조작이 복구되었습니다.")

func _client_step(delta: float) -> void:
	ack_age += delta
	if sync_pending or ack_age >= 1.0:
		if ack_age >= 1.0:
			if not sync_pending:
				view.notify("서버와 조작 상태를 맞추고 있습니다.")
			sync_pending = true
			history.clear()
			ack_age = 0.0
			restore_inputs.rpc_id(1, expedition_id, seq, jump_count)
		return
	if not received.is_empty():
		_apply_state(delta)
	seq += 1
	var axis := Vector2.ZERO
	if not suppress_input and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		var raw := Input.get_vector("left", "right", "forward", "back")
		var move := Basis(Vector3.UP, camera_yaw) * Vector3(raw.x, 0, raw.y)
		axis = Vector2(move.x, move.z)
		if Input.is_action_just_pressed("camera"):
			first_person = not first_person
		if Input.is_action_just_pressed("jump"):
			jump_count += 1
	var actor = runners[slot]
	actor.move_input(axis, jump_count > actor.jumps, delta)
	actor.jumps = jump_count
	actor.direction = axis
	history.append([seq, axis, jump_count])
	_sent_msec[seq] = Time.get_ticks_msec()
	if _sent_msec.size() > 240:
		_sent_msec.erase(seq - 240)
	if history.size() > MAX_BUFFER:
		history.pop_front()
	inputs.rpc_id(1, expedition_id, history.slice(maxi(0, history.size() - 4)))

func _apply_state(delta: float) -> void:
	var bodies: Array = received[0]
	var shared: Array = received[1]
	received.clear()
	var actor = runners[slot]
	var own: Array = bodies[slot]
	if own[4] < last_ack:
		return
	if own[4] > last_ack:
		last_ack = own[4]
		ack_age = 0.0
	var remote: Array = bodies[1 - slot]
	var progress: Dictionary = shared[0]
	var changed_position: bool = own[6] != seen_respawns
	if _sent_msec.has(own[4]):
		var sample := float(Time.get_ticks_msec() - int(_sent_msec[own[4]]))
		_ack_rtt = sample if _ack_rtt < 0.0 else lerpf(_ack_rtt, sample, 0.1)
	var previous: Dictionary = latest_state[0] if not latest_state.is_empty() else {}
	if changed_position:
		_show_respawn(actor, own[0], own[6], progress, previous)
		history.clear()
	else:
		while not history.is_empty() and history[0][0] <= own[4]:
			history.pop_front()
	_update_feedback(progress, previous, shared[1][1 - slot])
	latest_state = shared
	Run.apply_layout(office, progress)
	remote_position = remote[0]
	remote_direction = remote[2]
	remote_visible = shared[1][1 - slot]
	remote_grounded = remote[3]
	actor.position = own[0]
	actor.velocity = own[1]
	actor.grounded = own[3]
	actor.jumps = own[5]
	for command in history:
		actor.move_input(command[1], command[2] > actor.jumps, delta)
		actor.jumps = command[2]

func _show_respawn(actor, at: Vector3, count: int, progress: Dictionary, previous: Dictionary) -> void:
	seen_respawns = count
	actor.place_at(at)
	view.reset_camera(at)
	if progress.retries > previous.get("retries", 0):
		view.notify("청소기에 붙잡혔습니다. 책상에서 다시 출발합니다.")
	else:
		view.notify("떨어졌습니다. 마지막 발판에서 다시 출발합니다.")
	view.play_sound("fall")

func _update_feedback(progress: Dictionary, previous: Dictionary, coworker: bool) -> void:
	if previous.is_empty():
		return
	if progress.tray and not previous.tray:
		view.play_sound("metal")
	if progress.chase == Run.Chase.WARNING and previous.chase != Run.Chase.WARNING:
		view.play_sound("warning")
	if remote_visible != coworker:
		view.notify("동료가 합류했습니다." if coworker else "동료가 방을 나갔습니다.")
		view.play_sound("join" if coworker else "leave")
		# Left alone with the menu open: now the run can be held.
		if not coworker and suppress_input:
			pause_up.rpc_id(1, expedition_id, true)
	elif progress.checkpoint and not previous.checkpoint:
		view.notify("책상 체크포인트에 도착했습니다.")
		view.play_sound("deliver")
	elif progress.fixed and not previous.fixed:
		view.play_sound("deliver")
	elif progress.drawer != previous.drawer or progress.turned != previous.turned or progress.clip != previous.clip:
		view.play_sound("pickup")

func _process(delta: float) -> void:
	if server_mode:
		return
	view.tick(delta)
	if rejoin_left > 0.0:
		_step_rejoin(delta)
	_step_away(delta)
	if maintenance_left > 0.0:
		maintenance_left = maxf(0.0, maintenance_left - delta)
	if rejoin_left <= 0.0 and not _last_room.is_empty() and _connected():
		_rejoin_save_wait -= delta
		if _rejoin_save_wait <= 0.0:
			_rejoin_save_wait = REJOIN_SAVE_GAP
			_save_rejoin()
	if not playing:
		if voice != null:
			voice.place(view.camera.global_position)
		return
	var actor = runners[slot]
	var remote = runners[1 - slot]
	if remote.position.distance_to(remote_position) > 0.48:
		remote.position = remote_position
	else:
		remote.position = remote.position.lerp(remote_position, 1.0 - exp(-delta * 19.0))
	if voice != null:
		voice.place(remote.position + Vector3.UP * 0.1 if remote_visible else view.camera.global_position)
		actor.talk = voice.level if voice.talking else 0.0
		remote.talk = voice.remote_level if voice.remote_talking and not voice.coworker_muted else 0.0
	actor.animate_runner(actor.direction, delta, not first_person)
	remote.animate_runner(remote_direction, delta, remote_visible)
	view.follow(actor.position, camera_yaw, camera_pitch, first_person, delta)
	if latest_state.is_empty():
		return
	var progress: Dictionary = latest_state[0]
	var action := Run.action_at(actor.position, progress, latest_state[3], slot)
	var prompt: String = Run.PROMPTS.get(action, "")
	if action == Run.Action.TURN_BOARD and progress.clip == slot:
		prompt = "E  판자를 돌리고 집게로 고정하기"
	if action == Run.Action.TRAY and progress.clip == slot:
		prompt = "E  받침대 내리기 · 집게로 경고 1.5초 연장"
	var coworker := ""
	if remote_visible:
		coworker = "동료 · 선반 도착" if remote_grounded and Run.on_shelf(remote_position) else "동료 · 이동 중"
		if not progress.help[1 - slot].is_empty():
			coworker = "동료 · " + progress.help[1 - slot]
	view.update_expedition(progress, actor.position, latest_state[2], prompt, coworker, first_person)

func _unhandled_input(event: InputEvent) -> void:
	if server_mode or not playing:
		return
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_ESCAPE:
		set_paused(not suppress_input)
		return
	if suppress_input:
		return
	# A window that lost focus drops the captured mouse; without this the view could not be
	# turned again and no click would register.
	if Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
		if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
			view.show_play()
		return
	if event is InputEventMouseMotion:
		var turn: float = 0.003 * view.settings.sensitivity
		var tilt: float = -turn if view.settings.invert_y else turn
		camera_yaw -= event.relative.x * turn
		camera_pitch = clampf(camera_pitch - event.relative.y * tilt, -1.23, 0.95)
	elif event.is_action_pressed("ping"):
		_ping()
	elif event.is_action_pressed("interact"):
		interact.rpc_id(1, expedition_id)
