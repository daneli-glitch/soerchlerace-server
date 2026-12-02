extends SceneTree
# SörchleRace Rennserver: verwaltet Räume mit 4-stelligem Code und leitet die Positionen weiter.
# Start: Doppelklick auf start_server.command (oder: godot --headless --script server.gd)

const PORT := 8910
const VERSION := 2
const MAX_PLAYERS := 6
const AUTO_WAIT := 15.0             # offene Räume: so viele Sekunden warten, sobald 2 Fahrer da sind
const RESULT_WAIT := 90.0           # so lange wird nach dem ersten Zieleinlauf auf die anderen gewartet

var tcp := TCPServer.new()
var peers := {}                     # id -> {ws, room, name, car, alive}
var rooms := {}                     # code -> {host, members, state, track, results, first_finish}
var next_id := 1
var clock := 0.0


func _initialize() -> void:
	# Ohne Bildschirm nicht schneller als nötig rechnen (wichtig auf kleinen Gratis-Servern)
	Engine.max_fps = 60
	# Auf Render.com: GAME_PORT ist gesetzt, der Vermittler (proxy.py) reicht die Verbindungen
	# von aussen an diesen internen Port weiter. Zu Hause im WLAN bleibt alles wie bisher (8910).
	var port := PORT
	var bind := "*"
	var env_port := OS.get_environment("GAME_PORT")
	if env_port != "":
		port = int(env_port)
		bind = "127.0.0.1"
	var err := tcp.listen(port, bind)
	if err != OK:
		print("Server konnte Port %d nicht öffnen (Fehler %d)" % [port, err])
		quit(1)
		return
	print("SörchleRace-Server läuft auf Port %d. Beenden mit Ctrl+C." % port)


func _process(delta: float) -> bool:
	clock += delta
	while tcp.is_connection_available():
		var ws := WebSocketPeer.new()
		ws.accept_stream(tcp.take_connection())
		peers[next_id] = {"ws": ws, "room": "", "name": "", "car": 0}
		next_id += 1
	for id in peers.keys():
		var p: Dictionary = peers[id]
		var ws: WebSocketPeer = p["ws"]
		ws.poll()
		var st := ws.get_ready_state()
		if st == WebSocketPeer.STATE_OPEN:
			while ws.get_available_packet_count() > 0:
				var msg = JSON.parse_string(ws.get_packet().get_string_from_utf8())
				if msg is Dictionary:
					_handle(id, msg)
		elif st == WebSocketPeer.STATE_CLOSED:
			_leave(id)
			peers.erase(id)
	for code in rooms.keys():
		var r: Dictionary = rooms[code]
		if r["state"] == "lobby" and r["public"] and r["auto_t"] >= 0.0 and clock >= float(r["auto_t"]):
			_start_race(code)
			continue
		if r["state"] == "race" and r["first_finish"] >= 0.0 and clock - float(r["first_finish"]) > RESULT_WAIT:
			_send_results(code)
	return false


func _send(id: int, msg: Dictionary) -> void:
	if peers.has(id):
		var ws: WebSocketPeer = peers[id]["ws"]
		if ws.get_ready_state() == WebSocketPeer.STATE_OPEN:
			ws.send_text(JSON.stringify(msg))


func _room_send(code: String, msg: Dictionary, except_id := -1) -> void:
	if not rooms.has(code):
		return
	for m in rooms[code]["members"]:
		if int(m) != except_id:
			_send(int(m), msg)


func _player_list(code: String) -> Array:
	var list := []
	for m in rooms[code]["members"]:
		var p: Dictionary = peers[int(m)]
		list.append({"id": int(m), "name": p["name"], "car": p["car"]})
	return list


func _lobby(code: String) -> void:
	var r: Dictionary = rooms[code]
	if r["public"]:
		# offene Räume: ab 2 Fahrern läuft der Start-Countdown, bei vollem Raum geht es sofort los
		if r["members"].size() >= MAX_PLAYERS:
			_start_race(code)
			return
		if r["members"].size() >= 2 and r["auto_t"] < 0.0:
			r["auto_t"] = clock + AUTO_WAIT
		elif r["members"].size() < 2:
			r["auto_t"] = -1.0
	var auto_in := -1.0
	if r["auto_t"] >= 0.0:
		auto_in = maxf(0.0, float(r["auto_t"]) - clock)
	for m in r["members"]:
		_send(int(m), {"t": "lobby", "code": code, "host": r["host"], "you": int(m), "players": _player_list(code), "public": r["public"], "track": r["track"], "auto_in": auto_in})


func _start_race(code: String) -> void:
	var r: Dictionary = rooms[code]
	r["state"] = "race"
	r["results"] = {}
	r["first_finish"] = -1.0
	r["auto_t"] = -1.0
	_room_send(code, {"t": "start", "track": r["track"], "players": _player_list(code)})


func _clean_name(n) -> String:
	var s := str(n).strip_edges().left(14)
	return s if s != "" else "Fahrer"


func _handle(id: int, msg: Dictionary) -> void:
	var p: Dictionary = peers[id]
	var t := str(msg.get("t", ""))
	if t == "create" or t == "join" or t == "quick":
		if int(msg.get("v", 0)) != VERSION:
			_send(id, {"t": "error", "msg": "Bitte das Spiel aktualisieren (andere Version)."})
			return
		_leave(id)
		p["name"] = _clean_name(msg.get("name", ""))
		p["car"] = clampi(int(msg.get("car", 0)), 0, 5)
		if t == "quick":
			# freien offenen Raum suchen (der vollste zuerst), sonst einen neuen eröffnen
			var best := ""
			for code in rooms:
				var r: Dictionary = rooms[code]
				if r["public"] and r["state"] == "lobby" and r["members"].size() < MAX_PLAYERS:
					if best == "" or r["members"].size() > rooms[best]["members"].size():
						best = code
			if best != "":
				rooms[best]["members"].append(id)
				p["room"] = best
				_lobby(best)
			else:
				var code := _new_room(id, true, clampi(int(msg.get("track", 0)), 0, 9))
				p["room"] = code
				_lobby(code)
		elif t == "create":
			var code := _new_room(id, false, 0)
			p["room"] = code
			_lobby(code)
		else:
			var code := str(msg.get("code", "")).strip_edges()
			if not rooms.has(code):
				_send(id, {"t": "error", "msg": "Diesen Raumcode gibt es nicht."})
			elif rooms[code]["state"] != "lobby":
				_send(id, {"t": "error", "msg": "Das Rennen in diesem Raum läuft schon."})
			elif rooms[code]["members"].size() >= MAX_PLAYERS:
				_send(id, {"t": "error", "msg": "Der Raum ist voll (6 Fahrer)."})
			else:
				rooms[code]["members"].append(id)
				p["room"] = code
				_lobby(code)
	elif t == "start":
		var code: String = p["room"]
		if rooms.has(code) and rooms[code]["host"] == id and rooms[code]["members"].size() >= 2 and rooms[code]["state"] == "lobby" and not rooms[code]["public"]:
			rooms[code]["track"] = clampi(int(msg.get("track", 0)), 0, 9)
			_start_race(code)
	elif t == "state":
		var code: String = p["room"]
		if rooms.has(code):
			_room_send(code, {"t": "state", "id": id, "d": msg.get("d", 0.0), "x": msg.get("x", 0.0), "sp": msg.get("sp", 0.0)}, id)
	elif t == "finish":
		var code: String = p["room"]
		if rooms.has(code) and rooms[code]["state"] == "race":
			var r: Dictionary = rooms[code]
			r["results"][id] = float(msg.get("time", -1.0))
			if r["first_finish"] < 0.0:
				r["first_finish"] = clock
			_room_send(code, {"t": "finished", "id": id, "time": float(msg.get("time", -1.0))}, id)
			if r["results"].size() >= r["members"].size():
				_send_results(code)
	elif t == "leave":
		_leave(id)


func _new_room(host_id: int, public: bool, track: int) -> String:
	var code := ""
	while code == "" or rooms.has(code):
		code = "%04d" % (randi() % 9000 + 1000)
	rooms[code] = {"host": host_id, "members": [host_id], "state": "lobby", "track": track, "results": {}, "first_finish": -1.0, "public": public, "auto_t": -1.0}
	return code


func _send_results(code: String) -> void:
	var r: Dictionary = rooms[code]
	var list := []
	for m in r["members"]:
		var p: Dictionary = peers[int(m)]
		var time := float(r["results"].get(int(m), -1.0))
		list.append({"id": int(m), "name": p["name"], "car": p["car"], "time": time})
	list.sort_custom(func(a, b) -> bool:
		var ta: float = a["time"] if a["time"] >= 0.0 else 99999.0
		var tb: float = b["time"] if b["time"] >= 0.0 else 99999.0
		return ta < tb)
	_room_send(code, {"t": "results", "list": list})
	r["state"] = "done"


func _leave(id: int) -> void:
	if not peers.has(id):
		return
	var code: String = peers[id]["room"]
	peers[id]["room"] = ""
	if code == "" or not rooms.has(code):
		return
	var r: Dictionary = rooms[code]
	r["members"].erase(id)
	if r["members"].is_empty():
		rooms.erase(code)
		return
	_room_send(code, {"t": "left", "id": id})
	if r["host"] == id:
		r["host"] = int(r["members"][0])
	if r["state"] == "lobby":
		_lobby(code)
	elif r["state"] == "race" and r["results"].size() >= r["members"].size():
		_send_results(code)
