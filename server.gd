extends SceneTree
# SörchleRace Rennserver: verwaltet Räume mit 4-stelligem Code und leitet die Positionen weiter.
# Start: Doppelklick auf start_server.command (oder: godot --headless --script server.gd)

const PORT := 8910
const VERSION := 2
const MAX_PLAYERS := 6
const AUTO_WAIT := 15.0             # offene Räume: so viele Sekunden warten, sobald 2 Fahrer da sind
const RESULT_WAIT := 90.0           # so lange wird nach dem ersten Zieleinlauf auf die anderen gewartet
const TRACK_COUNT := 9              # Anzahl Strecken im Spiel
const OLD_TRACKS := 6               # so viele kennen ältere Apps, die ihre Anzahl noch nicht melden
const LUUS := 6                     # Nummer der Strecke «Luusmeitli – Luusbuebe»
const RESULT_SHOW := 10.0           # so lange steht die Rangliste, dann öffnet die Streckenwahl von selbst
const VOTE_TIME := 15.0             # Sekunden zum Abstimmen
const DRAW_SHOW := 4.5              # so lange zeigen die Geräte die Auslosung
const LOAD_MAX := 14.0              # spätestens so lange nach der Auslosung geht es los
const COUNTDOWN := 3.0              # wie im Spiel: Sekunden bis «LOS!»
const LAP_LENGTH := 5000.0          # Streckenlänge in Metern (alle Strecken)
const BASE_SPEED := 40.0            # Grundtempo wie im Spiel
const BOT_SEND := 1.0 / 15.0        # KI-Positionen so oft pro Sekunde verschicken wie die Spieler
const START_LANES := [-5.0, 5.0, -2.5, 2.5, 0.0, -7.0]   # Startaufstellung wie im Spiel
const CAR_NAMES := ["Sörchle Gugge", "Guggizunft", "Äntebüsi", "Chüeltormschränzer", "Müüs", "Schlosshüüler"]
const EXTRA_NAMES := ["Aare-Flitzer", "Born-Rakete", "Hauenstein-Blitz", "Trimbacher Turbo", "Dünnere-Düse", "Säli-Sprinter"]
# feste Hindernisse auf «Luusmeitli – Luusbuebe» [Meter, Lage], gleich wie L_OBSTACLES im Spiel: die KI weicht aus
const LUUS_OBST := [[560.0, -3.0], [1270.0, 3.0], [1400.0, -3.0], [1560.0, 3.0], [1640.0, -3.0], [1720.0, 3.0], [1800.0, -3.0], [1960.0, 0.0], [2050.0, 3.0], [2130.0, -3.0], [2210.0, 3.0], [2370.0, 0.0], [2460.0, -3.0], [2540.0, 3.0], [2620.0, -3.0], [3300.0, 3.0], [3400.0, -3.0], [3800.0, -3.0], [3900.0, 3.0], [4000.0, -3.0], [4100.0, 3.0]]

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
		if r["state"] == "race":
			_step_bots(code, delta)
		if r["state"] == "race" and r["first_finish"] >= 0.0 and clock - float(r["first_finish"]) > RESULT_WAIT:
			_send_results(code)
		elif r["state"] == "vote":
			_step_vote(code)
		elif r["state"] == "draw":
			_step_draw(code)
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
	for b in rooms[code].get("bots", []):
		list.append({"id": int(b["id"]), "name": b["name"], "car": b["car"], "bot": true})
	return list


func _room_tracks(code: String) -> int:
	# so viele Strecken kennen alle Apps in diesem Raum
	var n := TRACK_COUNT
	for m in rooms[code]["members"]:
		n = mini(n, int(peers[int(m)].get("tracks", OLD_TRACKS)))
	return n


func _fit_track(code: String) -> void:
	# kennt eine ältere App die gewählte Strecke nicht, wird eine genommen, die alle haben
	var n := _room_tracks(code)
	if int(rooms[code]["track"]) >= n:
		rooms[code]["track"] = randi() % n


func _lobby(code: String) -> void:
	var r: Dictionary = rooms[code]
	_fit_track(code)
	if r["public"]:
		# offene Räume: ab 2 Fahrern läuft der Start-Countdown, bei vollem Raum geht es sofort los
		if r["members"].size() >= MAX_PLAYERS:
			_start_race(code)
			return
		# Countdown erst ab 2 echten Fahrern; freie Plätze fahren beim Start Computer-Gegner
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
	_fit_track(code)
	r["state"] = "race"
	r["results"] = {}
	r["first_finish"] = -1.0
	r["auto_t"] = -1.0
	r["race_t0"] = clock + COUNTDOWN
	for m in r["members"]:
		peers[int(m)]["d"] = 0.0            # Stand aus dem letzten Rennen vergessen
	_add_bots(code)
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
		p["can_vote"] = bool(msg.get("vote", false))      # ältere Apps kennen die Streckenwahl noch nicht
		p["tracks"] = clampi(int(msg.get("tracks", OLD_TRACKS)), 1, TRACK_COUNT)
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
				var code := _new_room(id, true, clampi(int(msg.get("track", 0)), 0, TRACK_COUNT - 1))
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
		# privater Raum: Start ab 2 echten Fahrern, die freien Plätze fährt die KI
		if rooms.has(code) and rooms[code]["host"] == id and rooms[code]["members"].size() >= 2 and rooms[code]["state"] == "lobby" and not rooms[code]["public"]:
			rooms[code]["track"] = clampi(int(msg.get("track", 0)), 0, TRACK_COUNT - 1)
			_start_race(code)
	elif t == "state":
		var code: String = p["room"]
		p["d"] = float(msg.get("d", 0.0))          # für das Gummiband der KI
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
			if _humans_done(r):
				_send_results(code)
	elif t == "weiter" or t == "vote":
		# «WEITERFAHREN» gedrückt bzw. eine Strecke gewählt (umentscheiden ist erlaubt)
		var code: String = p["room"]
		if rooms.has(code) and rooms[code]["state"] == "vote":
			var r: Dictionary = rooms[code]
			r["ready"][id] = true
			if t == "vote":
				var tr := int(msg.get("track", -1))
				if tr >= 0 and tr < _room_tracks(code):
					r["votes"][id] = tr
			_send_vote(code)
	elif t == "loaded":
		# dieses Gerät ist bereit für das nächste Rennen
		var code: String = p["room"]
		if rooms.has(code) and rooms[code]["state"] == "draw":
			rooms[code]["loaded"][id] = true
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
	for b in r.get("bots", []):
		var bt := float(b["fin"])
		if bt < 0.0:
			# noch unterwegs: Zielzeit aus Reststrecke und Tempo schätzen, damit alle 6 gewertet werden
			bt = (clock - float(r["race_t0"])) + (LAP_LENGTH - float(b["d"])) / maxf(float(b["sp"]), 20.0)
		list.append({"id": int(b["id"]), "name": b["name"], "car": b["car"], "time": bt, "bot": true})
	list.sort_custom(func(a, b) -> bool:
		var ta: float = a["time"] if a["time"] >= 0.0 else 99999.0
		var tb: float = b["time"] if b["time"] >= 0.0 else 99999.0
		return ta < tb)
	_room_send(code, {"t": "results", "list": list, "vote_in": RESULT_SHOW})
	# im Raum bleiben und gemeinsam die nächste Strecke wählen
	r["state"] = "vote"
	r["bots"] = []
	r["votes"] = {}                     # id -> Strecke
	r["ready"] = {}                     # id -> true: hat «WEITERFAHREN» gedrückt
	r["vote_open"] = false
	r["vote_t"] = clock + RESULT_SHOW
	for m in r["members"].duplicate():
		if not peers[int(m)].get("can_vote", false):
			_leave(int(m))              # ältere App: sieht die Rangliste, kann aber nicht weiterfahren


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
	elif r["state"] == "race" and _humans_done(r):
		_send_results(code)
	elif r["state"] == "vote":
		r["votes"].erase(id)
		r["ready"].erase(id)
		_send_vote(code)


# ---------- Gemeinsame Streckenwahl nach dem Rennen ----------
func _send_vote(code: String) -> void:
	# Zwischenstand an alle: wer hat welche Strecke gewählt (-1 = noch keine)
	var r: Dictionary = rooms[code]
	var list := []
	for m in r["members"]:
		list.append({"id": int(m), "name": peers[int(m)]["name"], "track": int(r["votes"].get(int(m), -1))})
	_room_send(code, {"t": "vote", "open": r["vote_open"], "in": maxf(0.0, float(r["vote_t"]) - clock), "votes": list, "tracks": _room_tracks(code)})


func _step_vote(code: String) -> void:
	var r: Dictionary = rooms[code]
	var n: int = r["members"].size()
	if not r["vote_open"]:
		# Rangliste steht noch; los geht es, sobald alle weiterfahren wollen oder die Zeit um ist
		if r["ready"].size() < n and clock < float(r["vote_t"]):
			return
		r["vote_open"] = true
		r["vote_t"] = clock + VOTE_TIME
		if n >= 2:
			_send_vote(code)
	if n < 2:
		_back_to_lobby(code)
	elif r["votes"].size() >= n or clock >= float(r["vote_t"]):
		_draw_track(code)


func _draw_track(code: String) -> void:
	# jede Stimme ist ein Los: 2 von 3 Stimmen = 2/3 Chance. Ohne Stimmen zählen alle Strecken gleich.
	var r: Dictionary = rooms[code]
	var pot: Array = r["votes"].values()
	if pot.is_empty():
		pot = range(_room_tracks(code))
	r["track"] = int(pot.pick_random())
	r["state"] = "draw"
	r["loaded"] = {}
	r["draw_t"] = clock
	_room_send(code, {"t": "draw", "track": r["track"], "pot": pot, "show": DRAW_SHOW})


func _step_draw(code: String) -> void:
	# Start, sobald alle Geräte bereit sind, damit niemand (auch keine KI) zu früh losfährt
	var r: Dictionary = rooms[code]
	if r["members"].size() < 2:
		_back_to_lobby(code)
		return
	var all_loaded := true
	for m in r["members"]:
		if not r["loaded"].has(int(m)):
			all_loaded = false
	var since := clock - float(r["draw_t"])
	if (all_loaded and since >= DRAW_SHOW) or since >= LOAD_MAX:
		_start_race(code)


func _back_to_lobby(code: String) -> void:
	# nur noch 1 echter Spieler: wieder auf einen zweiten warten
	var r: Dictionary = rooms[code]
	r["state"] = "lobby"
	r["bots"] = []
	r["auto_t"] = -1.0
	_lobby(code)


# ---------- Computer-Gegner (KI) im Online-Rennen ----------
func _humans_done(r: Dictionary) -> bool:
	for m in r["members"]:
		if not r["results"].has(int(m)):
			return false
	return true


func _add_bots(code: String) -> void:
	# freie Plätze bis 6 mit KI-Karts füllen: zuerst Autos, die kein Mensch fährt; Namen nie doppelt
	var r: Dictionary = rooms[code]
	var humans: Array = r["members"]
	var used_cars := []
	var used_names := []
	for m in humans:
		used_cars.append(int(peers[int(m)]["car"]))
		used_names.append(str(peers[int(m)]["name"]).to_lower())
	var cars := []
	for c in CAR_NAMES.size():
		if not used_cars.has(c):
			cars.append(c)
	for c in CAR_NAMES.size():
		if used_cars.has(c):
			cars.append(c)                  # nur falls mehr KI als freie Autos nötig sind
	var bots := []
	for i in MAX_PLAYERS - humans.size():
		var car: int = cars[i % cars.size()]
		var bot_name: String = CAR_NAMES[car]
		if used_names.has(bot_name.to_lower()):
			for extra in EXTRA_NAMES:
				if not used_names.has(extra.to_lower()):
					bot_name = extra
					break
		used_names.append(bot_name.to_lower())
		var lane: float = START_LANES[(humans.size() + i) % START_LANES.size()]
		bots.append({"id": next_id, "name": bot_name, "car": car, "d": 0.0, "sp": 0.0,
			"x": lane, "lane": lane, "lane_t": randf_range(3.0, 8.0), "skill": randf_range(0.97, 1.10),
			"wob_f": randf_range(0.3, 0.7), "wob_p": randf_range(0.0, 6.28), "fin": -1.0, "send_t": 0.0})
		next_id += 1
	r["bots"] = bots


func _step_bots(code: String, delta: float) -> void:
	var r: Dictionary = rooms[code]
	var t := clock - float(r["race_t0"])        # Rennzeit seit «LOS!»
	if t <= 0.0:
		return
	# Gummiband wie im Einzelspieler: weit vor allen Menschen etwas bremsen, weit dahinter aufholen
	var lead := -1e9
	var last := 1e9
	for m in r["members"]:
		var hd := float(peers[int(m)].get("d", 0.0))
		lead = maxf(lead, hd)
		last = minf(last, hd)
	for b in r["bots"]:
		if float(b["fin"]) >= 0.0 and float(b["d"]) > LAP_LENGTH + 60.0:
			continue                                # im Ziel und ausgerollt
		var target := BASE_SPEED * float(b["skill"]) + sin(t * float(b["wob_f"]) + float(b["wob_p"])) * 2.0
		target *= 0.95                              # Kurven kennt der Server nicht: im Schnitt etwas langsamer
		var d := float(b["d"])
		if d - lead > 90.0:
			target -= minf((d - lead - 90.0) * 0.10, 6.0)
		elif last - d > 30.0:
			target += minf((last - d - 30.0) * 0.20, 16.0)
		if float(b["fin"]) >= 0.0:
			target = 15.0                           # nach dem Ziel ausrollen
		b["sp"] = move_toward(float(b["sp"]), target, 20.0 * delta)
		b["d"] = d + float(b["sp"]) * delta
		b["lane_t"] = float(b["lane_t"]) - delta    # ab und zu die Spur wechseln
		if float(b["lane_t"]) <= 0.0:
			b["lane"] = [-4.0, 0.0, 4.0][randi() % 3]
			b["lane_t"] = randf_range(4.0, 9.0)
		if int(r["track"]) == LUUS:
			_bot_dodge(b)
		b["x"] = move_toward(float(b["x"]), float(b["lane"]), 3.0 * delta)
		if float(b["fin"]) < 0.0 and float(b["d"]) >= LAP_LENGTH:
			b["fin"] = t - (float(b["d"]) - LAP_LENGTH) / maxf(float(b["sp"]), 1.0)
			if r["first_finish"] < 0.0:
				r["first_finish"] = clock
			_room_send(code, {"t": "finished", "id": int(b["id"]), "time": float(b["fin"])})
		b["send_t"] = float(b["send_t"]) - delta
		if float(b["send_t"]) <= 0.0:
			b["send_t"] = BOT_SEND
			_room_send(code, {"t": "state", "id": int(b["id"]), "d": snappedf(float(b["d"]), 0.01), "x": snappedf(float(b["x"]), 0.01), "sp": snappedf(float(b["sp"]), 0.1)})


func _bot_dodge(b: Dictionary) -> void:
	# liegt in den nächsten 70 m etwas in der eigenen Spur, rechtzeitig auf die freie Spur wechseln
	var blocked := []
	for o in LUUS_OBST:
		var ahead := float(o[0]) - float(b["d"])
		if ahead > -3.0 and ahead < 70.0:
			blocked.append(float(o[1]))
	if blocked.is_empty():
		return
	var best := float(b["lane"])
	var best_clear := -1.0
	for lane in [float(b["lane"]), -4.0, 0.0, 4.0]:
		var clear := 99.0
		for x in blocked:
			clear = minf(clear, absf(x - float(lane)))
		if clear >= 2.9 and lane == float(b["lane"]):
			return
		if clear > best_clear:
			best_clear = clear
			best = lane
	b["lane"] = best
	b["lane_t"] = maxf(float(b["lane_t"]), 1.5)
