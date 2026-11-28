extends Node2D

const StreetGenerator := preload("res://scripts/street_generator.gd")
const BanditAppearance := preload("res://scripts/bandit_appearance.gd")
const CivilianAppearance := preload("res://scripts/civilian_appearance.gd")
const SIZE := Vector2(640, 360)
const PREVIEW := Rect2(18, 74, 320, 240)
const CALIBRATION_MARKER_SIZE := 14.0
const CALIBRATION_TARGETS := [
	Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1),
	Vector2(0.5, 0), Vector2(1, 0.5), Vector2(0.5, 1), Vector2(0, 0.5), Vector2(0.5, 0.5),
]
const CALIBRATION_NAMES := ["TOP LEFT", "TOP RIGHT", "BOTTOM RIGHT", "BOTTOM LEFT", "TOP", "RIGHT", "BOTTOM", "LEFT", "CENTER"]
const ACCURACY_TARGETS := [
	Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1), Vector2(0.5, 0.5),
	Vector2(0.25, 0.25), Vector2(0.75, 0.25), Vector2(0.75, 0.75), Vector2(0.25, 0.75),
]
var score_path := "user://highscores.json"
var settings_path := "user://settings.cfg"
const DIFFICULTIES := ["Easy", "Medium", "Hard"]
const BANDIT_RESPAWN_DELAY := 1.5
const LONG_PAUSE_CHANCE := 0.20
const BANDIT_PAIR_CHANCE := 0.18
const BANDIT_PAIR_GAP := Vector2(0.15, 0.35)
const STAGE_CLEAR_HOLD := 0.8
const STAGE_SCROLL_DURATION := 1.8
const BRIDGE_TIMEOUT := 3.0
const BOSS_DRAW_DELAY := Vector2(2.0, 7.0)
const BOSS_MOUSE_DUEL_SECONDS := 2.0
const BOSS_LIGHTGUN_DUEL_SECONDS := 5.0
const BOSS_STAGE_INTERVAL := 5
const REACTION_REDUCTION_PER_STAGE := 0.03
const MINIMUM_REACTION_MULTIPLIER := 0.6
const BOSS_POSITION := Vector2(320, 270)
const BOSS_VARIANT_COUNT := 3
const BOTTLE_COUNT := Vector2i(2, 4)
const BOSS_NAMES := [
	"BLACKJACK VANCE", "IRON EYE CROW", "SUNDOWN SLADE", "RATTLESNAKE REED",
	"DEADWOOD DRAKE", "BLOODMOON BLAKE", "CINDER JACK", "GHOSTHAND GRIMM",
]
const RULES := [
	{"max": 2, "reaction": 7.2, "wait": Vector2(2.0, 4.0), "long_wait": Vector2(4.5, 7.5)},
	{"max": 2, "reaction": 5.2, "wait": Vector2(1.5, 3.2), "long_wait": Vector2(3.5, 6.5)},
	{"max": 3, "reaction": 4.3, "wait": Vector2(1.0, 2.5), "long_wait": Vector2(3.0, 5.0)},
]
var slots: Array[Vector2] = []
var town: Dictionary = {}
var next_town: Dictionary = {}
var stage := 1
var stage_bandits_total := 0
var stage_bandits_spawned := 0
var stage_bandits_defeated := 0
var transition_elapsed := 0.0
var paused_state := "playing"
var combat_started_at := 0.0
var boss_time_left := 0.0
var boss_draw_delay_left := 0.0
var boss_draw_called := false
var boss_name := ""
var boss_variant := -1
var bottles: Array[Dictionary] = []
var bottle_fragments: Array[Dictionary] = []

var state := "menu"
var input_mode := "Mouse"
var mode := "Endless"
var difficulty := 1
var magazine := false
var lives := 3
var ammo := 6
var score := 0
var elapsed := 0.0
var spawn_timer := 0.0
var burst_timer := -1.0
var reload_left := 0.0
var damage_flash := 0.0
var muzzle_flash := 0.0
var message := ""
var message_left := 0.0
var actors: Array[Dictionary] = []
var shots: Array[Dictionary] = []
var highscores: Dictionary = {}
var ui: Control
var marker_overlay: Node2D
var buttons: Array[Dictionary] = []
var font: Font
var udp := PacketPeerUDP.new()
var command_udp := PacketPeerUDP.new()
var camera_request := HTTPRequest.new()
var config_request := HTTPRequest.new()
var camera_texture: ImageTexture
var preview_timer := 0.0
var preview_busy := false
var preview_error := "Start the camera bridge to see a preview."
var preview_request_is_test := false
var test_detection_found := false
var test_detection_point := Vector2.ZERO
var test_detection_ttl := 0.0
var test_detection_error := ""
var calibration_points: Array[Vector2] = []
var saved_points: Array[Vector2] = []
var calibration_saved := false
var calibration_post_pending := false
var measurement_pending := false
var measurement_errors: Array[float] = []
var four_point_errors: Array[float] = []
var measurement_delta := Vector2.ZERO
var detector_load_pending := false
var bridge_status := "Camera bridge offline"
var bridge_last_seen := -100.0
var bridge_connected := false
var bridge_disconnect_dialog: AcceptDialog
var quit_dialog: ConfirmationDialog
var name_edit: LineEdit
var audio_players: Dictionary = {}
var rng := RandomNumberGenerator.new()
var saved_run := false
var seen_shots: Array[String] = []
var seen_triggers: Array[String] = []

# Detector settings for calibration
var detector_settings: Dictionary = {"min_red": 210, "min_red_excess": 55}
var detector_settings_pending := false
var show_detection_preview := false
var camera_exposure_us := 5000
var camera_exposure_pending := false

# Black screen laser detection (synchronous handshake with bridge)
var black_screen_active := false
var black_screen_duration := 0.03  # 30ms flash (imperceptible)
var black_screen_elapsed := 0.0
var current_shot_id := ""

func _ready() -> void:
	Engine.max_fps = 60
	font = ThemeDB.fallback_font
	rng.randomize()
	town = StreetGenerator.generate(rng.randi())
	slots.assign(town.slots)
	ui = Control.new()
	ui.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	ui.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(ui)
	marker_overlay = Node2D.new()
	marker_overlay.z_index = 10
	marker_overlay.draw.connect(_draw_calibration_markers)
	add_child(marker_overlay)
	bridge_disconnect_dialog = AcceptDialog.new()
	bridge_disconnect_dialog.title = "Bridge disconnected"
	bridge_disconnect_dialog.dialog_text = "Connection to the camera bridge was lost. Check that the bridge is running."
	add_child(bridge_disconnect_dialog)
	quit_dialog = ConfirmationDialog.new()
	quit_dialog.title = "Quit Gunslinger?"
	quit_dialog.dialog_text = "Are you sure you want to quit?"
	quit_dialog.ok_button_text = "QUIT"
	quit_dialog.cancel_button_text = "CANCEL"
	quit_dialog.confirmed.connect(func() -> void: get_tree().quit())
	add_child(quit_dialog)
	add_child(camera_request)
	add_child(config_request)
	camera_request.timeout = 1.0
	config_request.timeout = 2.0
	camera_request.request_completed.connect(_camera_received)
	config_request.request_completed.connect(_config_received)
	var result := udp.bind(4242, "127.0.0.1")
	if result != OK:
		bridge_status = "Input port 4242 unavailable"
	command_udp.set_dest_address("127.0.0.1", 4243)
	_load_settings()
	_load_scores()
	if DisplayServer.get_name() != "headless":
		var sound_files := {
			"shot": "shot.wav",
			"shot-with-reload": "shot-with-reload.wav",
			"reload": "reload.wav",
			"enemy": "enemy.wav",
			"draw": "draw.wav",
			"dont_shoot": "dont-shoot.wav",
			"death1": "death1.wav",
			"death2": "death2.wav",
			"death3": "death3.wav",
			"glass": "glass.wav",
			"western": "western.mp3",
		}
		for sound in sound_files:
			var player := AudioStreamPlayer.new()
			var sound_path: String = "res://assets/audio/" + str(sound_files[sound])
			if not ResourceLoader.exists(sound_path):
				push_error("Missing audio resource: " + sound_path)
				player.free()
				continue
			var stream := load(sound_path)
			if not stream is AudioStream:
				push_error("Invalid audio resource: " + sound_path)
				player.free()
				continue
			player.stream = stream
			player.volume_db = -10.0 if sound != "western" else -16.0
			if sound == "western" and stream is AudioStreamMP3:
				stream.loop = true
			add_child(player)
			audio_players[sound] = player
	_show_menu()

func _exit_tree() -> void:
	for player in audio_players.values():
		if is_instance_valid(player):
			player.stop()
			player.stream = null
	udp.close()
	command_udp.close()

func _load_settings() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(settings_path) == OK:
		input_mode = str(cfg.get_value("game", "input", "Mouse"))
		if input_mode not in ["Mouse", "Lightgun"]:
			input_mode = "Mouse"
		mode = str(cfg.get_value("game", "mode", "Endless"))
		if mode not in ["Endless", "Timed"]:
			mode = "Endless"
		difficulty = clampi(int(cfg.get_value("game", "difficulty", 1)), 0, 2)
		magazine = bool(cfg.get_value("game", "magazine", false)) and input_mode == "Mouse"

func _save_settings() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("game", "input", input_mode)
	cfg.set_value("game", "mode", mode)
	cfg.set_value("game", "difficulty", difficulty)
	cfg.set_value("game", "magazine", magazine)
	if cfg.save(settings_path) != OK:
		_notice("Could not save settings")

func _load_scores() -> void:
	if not FileAccess.file_exists(score_path):
		return
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(score_path))
	if parsed is Dictionary:
		for key in parsed:
			if not parsed[key] is Array:
				continue
			var valid: Array = []
			for entry in parsed[key]:
				if entry is Dictionary and entry.get("name") is String and entry.get("score") is int:
					valid.append({"name": _clean_name(entry.name), "score": maxi(0, entry.score)})
			valid.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.score > b.score)
			highscores[str(key)] = valid.slice(0, 10)

func _clean_name(value: String) -> String:
	var cleaned := ""
	for character in value.to_upper():
		if character in "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789":
			cleaned += character
		if cleaned.length() == 8:
			break
	return cleaned if not cleaned.is_empty() else "AAA"

func _score_key() -> String:
	return "%s/%s/%s/%s" % [mode, DIFFICULTIES[difficulty], input_mode, "Six" if magazine else "Infinite"]

func _save_score() -> void:
	if saved_run:
		return
	var key := _score_key()
	var rows: Array = highscores.get(key, []).duplicate(true)
	rows.append({"name": _clean_name(name_edit.text), "score": score})
	rows.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.score > b.score)
	highscores[key] = rows.slice(0, 10)
	var file := FileAccess.open(score_path + ".tmp", FileAccess.WRITE)
	if file == null:
		_notice("Could not save highscore")
		return
	file.store_string(JSON.stringify(highscores, "\t"))
	file.close()
	var err := DirAccess.rename_absolute(ProjectSettings.globalize_path(score_path + ".tmp"), ProjectSettings.globalize_path(score_path))
	if err != OK:
		_notice("Could not save highscore")
		return
	saved_run = true
	_show_scores()

func _clear_ui() -> void:
	for child in ui.get_children():
		ui.remove_child(child)
		child.queue_free()
	buttons.clear()

func _button(text_value: String, rect: Rect2, action: Callable) -> Button:
	var button := Button.new()
	button.text = text_value
	button.position = rect.position
	button.size = rect.size
	button.add_theme_font_size_override("font_size", 12)
	button.add_theme_color_override("font_color", Color("f7e5c3"))
	button.add_theme_color_override("font_hover_color", Color("fff2d8"))
	button.add_theme_color_override("font_disabled_color", Color("837969"))
	for appearance in ["normal", "hover", "pressed", "disabled", "focus"]:
		var style := StyleBoxFlat.new()
		style.bg_color = Color("3b3227")
		if appearance == "hover": style.bg_color = Color("65523a")
		elif appearance == "pressed": style.bg_color = Color("92724c")
		elif appearance == "disabled": style.bg_color = Color("26231f")
		style.border_color = Color("806b46")
		style.set_border_width_all(1)
		style.set_corner_radius_all(2)
		button.add_theme_stylebox_override(appearance, style)
	button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	button.pressed.connect(action)
	ui.add_child(button)
	buttons.append({"node": button, "action": action})
	return button

func _notice(value: String) -> void:
	message = value
	message_left = 2.5

func _show_menu() -> void:
	state = "menu"
	actors.clear()
	next_town = {}
	burst_timer = -1.0
	_clear_ui()
	_button("START GAME", Rect2(222, 119, 196, 31), _start_game)
	_button("INPUT: " + input_mode, Rect2(222, 156, 196, 26), func() -> void:
		input_mode = "Lightgun" if input_mode == "Mouse" else "Mouse"
		if input_mode == "Lightgun": magazine = false
		_save_settings()
		_show_menu())
	_button("MODE: " + mode, Rect2(222, 188, 196, 26), func() -> void:
		mode = "Timed" if mode == "Endless" else "Endless"
		_save_settings()
		_show_menu())
	_button("DIFFICULTY: " + DIFFICULTIES[difficulty], Rect2(222, 220, 196, 26), func() -> void:
		difficulty = (difficulty + 1) % 3
		_save_settings()
		_show_menu())
	var ammo_button := _button("AMMO: " + ("6 SHOTS" if magazine else "INFINITE"), Rect2(222, 252, 196, 26), func() -> void:
		magazine = not magazine
		_save_settings()
		_show_menu())
	ammo_button.disabled = input_mode == "Lightgun"
	_button("CALIBRATION", Rect2(122, 294, 124, 26), _show_calibration)
	_button("HIGHSCORES", Rect2(258, 294, 124, 26), _show_scores)
	_button("QUIT", Rect2(394, 294, 124, 26), _confirm_quit)
	_play_background_music()

func _confirm_quit() -> void:
	quit_dialog.popup_centered()

func _start_game() -> void:
	_clear_ui()
	_stop_background_music()
	state = "playing"
	actors.clear()
	shots.clear()
	lives = 3
	ammo = 6
	score = 0
	elapsed = 0.0
	stage = 1
	reload_left = 0.0
	damage_flash = 0.0
	saved_run = false
	magazine = magazine and input_mode == "Mouse"
	_begin_stage(StreetGenerator.generate(rng.randi()))
	_sound("draw")

func _begin_stage(layout: Dictionary) -> void:
	town = layout
	slots.assign(town.slots)
	next_town = {}
	stage_bandits_total = rng.randi_range(8, 12)
	stage_bandits_spawned = 0
	stage_bandits_defeated = 0
	actors.clear()
	shots.clear()
	bottle_fragments.clear()
	bottles = _place_bottles(layout)
	spawn_timer = _next_spawn_delay()
	burst_timer = -1.0
	transition_elapsed = 0.0
	combat_started_at = Time.get_unix_time_from_system()
	state = "playing"

func _place_bottles(layout: Dictionary) -> Array[Dictionary]:
	var random := RandomNumberGenerator.new()
	random.seed = int(layout.seed) ^ 0xB0771E
	var candidates: Array[Dictionary] = []
	for index in range(12):
		candidates.append({"position": Vector2(random.randi_range(28, 612), random.randi_range(274, 326)), "surface": "ground"})
	for building in layout.buildings:
		var rect: Rect2 = building.rect
		candidates.append({"position": Vector2(random.randi_range(int(rect.position.x + 14), int(rect.end.x - 14)), rect.position.y), "surface": "roof"})
	for obstacle in layout.obstacles:
		if obstacle.kind == 1:
			var offset := -9 if random.randf() < 0.5 else 9
			candidates.append({"position": obstacle.position + Vector2(offset, 0), "surface": "barrel"})
	var result: Array[Dictionary] = []
	var desired := random.randi_range(BOTTLE_COUNT.x, BOTTLE_COUNT.y)
	for attempt in range(64):
		if result.size() == desired:
			break
		if candidates.is_empty():
			break
		var candidate: Dictionary = candidates.pop_at(random.randi_range(0, candidates.size() - 1))
		var position: Vector2 = candidate.position
		var clear := true
		if candidate.surface != "barrel":
			for slot in layout.slots:
				if position.distance_to(slot) < 30.0:
					clear = false
					break
		for bottle in result:
			if position.distance_to(bottle.position) < 24.0:
				clear = false
				break
		if clear:
			result.append(candidate)
	return result

func _check_stage_clear() -> void:
	if state != "playing" or stage_bandits_spawned < stage_bandits_total or stage_bandits_defeated < stage_bandits_total: return
	for actor in actors:
		if not actor.civilian: return
	if stage % BOSS_STAGE_INTERVAL == 0:
		_start_boss_duel()
		return
	_start_transition()

func _start_transition() -> void:
	state = "transition"
	actors.clear()
	shots.clear()
	burst_timer = -1.0
	transition_elapsed = 0.0
	message_left = 0.0
	next_town = StreetGenerator.generate(rng.randi())

func _start_boss_duel() -> void:
	state = "boss"
	actors.clear()
	shots.clear()
	burst_timer = -1.0
	boss_draw_called = false
	boss_draw_delay_left = rng.randf_range(BOSS_DRAW_DELAY.x, BOSS_DRAW_DELAY.y)
	boss_time_left = 0.0
	var names := BOSS_NAMES.filter(func(name: String) -> bool: return name != boss_name)
	boss_name = names[rng.randi_range(0, names.size() - 1)]
	var variants: Array[int] = []
	for variant in range(BOSS_VARIANT_COUNT):
		if variant != boss_variant:
			variants.append(variant)
	boss_variant = variants[rng.randi_range(0, variants.size() - 1)]
	_notice("Wait for the draw...")

func _boss_duel_seconds() -> float:
	return BOSS_LIGHTGUN_DUEL_SECONDS if input_mode == "Lightgun" else BOSS_MOUSE_DUEL_SECONDS

func _win_boss_duel() -> void:
	lives += 1
	_notice(boss_name + " defeated! Extra life!")
	_start_transition()

func _lose_boss_duel() -> void:
	_notice(boss_name + " wins! One life lost")
	_damage()
	if state != "gameover":
		_start_transition()

func _tick_transition(delta: float) -> void:
	transition_elapsed += delta
	if transition_elapsed >= STAGE_CLEAR_HOLD + STAGE_SCROLL_DURATION:
		stage += 1
		_begin_stage(next_town)

func _end_game() -> void:
	if state != "playing": return
	state = "gameover"
	_clear_ui()
	name_edit = LineEdit.new()
	name_edit.position = Vector2(254, 152)
	name_edit.size = Vector2(132, 26)
	name_edit.max_length = 8
	name_edit.text = ""
	name_edit.placeholder_text = "Your initials"
	name_edit.add_theme_font_size_override("font_size", 14)
	ui.add_child(name_edit)
	for index in range(26):
		var letter := String.chr(65 + index)
		_button(letter, Rect2(168 + (index % 13) * 24, 190 + (index / 13) * 25, 22, 23), func() -> void:
			if name_edit.text.length() < 8: name_edit.text += letter)
	_button("DELETE", Rect2(206, 249, 100, 26), func() -> void: name_edit.text = name_edit.text.left(maxi(0, name_edit.text.length() - 1)))
	_button("SAVE SCORE", Rect2(316, 249, 118, 26), _save_score)
	_button("PLAY AGAIN", Rect2(206, 290, 100, 27), _start_game)
	_button("MENU", Rect2(316, 290, 118, 27), _show_menu)

func _show_scores() -> void:
	state = "scores"
	_clear_ui()
	_button("BACK", Rect2(260, 308, 120, 28), _show_menu)
	_play_background_music()

func _pause() -> void:
	if state not in ["playing", "transition"]: return
	paused_state = state
	state = "paused"
	_clear_ui()
	_button("RESUME", Rect2(232, 160, 176, 32), _resume_game)
	_button("MAIN MENU", Rect2(232, 204, 176, 32), _show_menu)

func _resume_game() -> void:
	_clear_ui()
	state = paused_state

func _show_calibration() -> void:
	_stop_background_music()
	if measurement_pending:
		config_request.cancel_request()
	state = "calibration"
	_clear_ui()
	calibration_points.clear()
	calibration_saved = false
	measurement_pending = false
	preview_timer = 0.0
	show_detection_preview = false
	ui.show()
	detector_settings_pending = false
	config_request.request("http://127.0.0.1:4244/calibration")
	_button("RESET", Rect2(360, 109, 92, 23), func() -> void:
		calibration_points.clear()
		calibration_saved = false)
	_button("SAVE", Rect2(463, 109, 92, 23), _save_calibration)
	_button("CHECK ACCURACY", Rect2(360, 134, 202, 20), _show_accuracy_test)
	_button("-", Rect2(500, 166, 28, 20), func() -> void:
		detector_settings["min_red"] = maxi(0, int(detector_settings.get("min_red", 210)) - 10)
		_save_detector_settings())
	_button("+", Rect2(534, 166, 28, 20), func() -> void:
		detector_settings["min_red"] = mini(255, int(detector_settings.get("min_red", 210)) + 10)
		_save_detector_settings())
	_button("-", Rect2(500, 192, 28, 20), func() -> void:
		detector_settings["min_red_excess"] = maxi(0, int(detector_settings.get("min_red_excess", 55)) - 5)
		_save_detector_settings())
	_button("+", Rect2(534, 192, 28, 20), func() -> void:
		detector_settings["min_red_excess"] = mini(255, int(detector_settings.get("min_red_excess", 55)) + 5)
		_save_detector_settings())
	_button("TEST CALIBRATION", Rect2(360, 224, 202, 23), func() -> void:
		_set_detection_preview(true))
	_button("-", Rect2(500, 260, 28, 20), func() -> void:
		camera_exposure_us = maxi(100, camera_exposure_us - 1000)
		_save_camera_exposure())
	_button("+", Rect2(534, 260, 28, 20), func() -> void:
		camera_exposure_us = mini(100000, camera_exposure_us + 1000)
		_save_camera_exposure())
	_button("BACK", Rect2(360, 306, 202, 26), _show_menu)

func _show_accuracy_test() -> void:
	if saved_points.is_empty():
		_notice("Save a calibration first")
		return
	state = "calibration_test"
	_clear_ui()
	measurement_errors.clear()
	four_point_errors.clear()
	measurement_delta = Vector2.ZERO
	measurement_pending = false
	preview_timer = 0.0
	_button("BACK", Rect2(360, 306, 202, 26), _show_calibration)

func _measure_calibration(point: Vector2) -> void:
	if measurement_pending or measurement_errors.size() >= ACCURACY_TARGETS.size():
		return
	measurement_pending = config_request.request(
		"http://127.0.0.1:4244/calibration/measure",
		PackedStringArray(["Content-Type: application/json"]),
		HTTPClient.METHOD_POST,
		JSON.stringify({"point": [point.x, point.y]})
	) == OK
	if not measurement_pending:
		_notice("Camera bridge unavailable")

func _set_detection_preview(enabled: bool) -> void:
	if preview_busy:
		camera_request.cancel_request()
		preview_busy = false
	show_detection_preview = enabled
	ui.visible = not enabled
	preview_timer = 0.35 if enabled else 0.0
	test_detection_found = false
	test_detection_ttl = 0.0
	test_detection_error = ""
	queue_redraw()

func _save_detector_settings() -> void:
	detector_settings_pending = config_request.request(
		"http://127.0.0.1:4244/detector/settings",
		PackedStringArray(["Content-Type: application/json"]),
		HTTPClient.METHOD_POST,
		JSON.stringify(detector_settings)
	) == OK

func _save_camera_exposure() -> void:
	camera_exposure_pending = config_request.request(
		"http://127.0.0.1:4244/camera/exposure",
		PackedStringArray(["Content-Type: application/json"]),
		HTTPClient.METHOD_POST,
		JSON.stringify({"exposure_us": camera_exposure_us})
	) == OK

func _save_calibration() -> void:
	if calibration_points.size() != CALIBRATION_TARGETS.size():
		_notice("Select all nine targets first")
		return
	var points: Array = []
	for point in calibration_points:
		points.append([point.x, point.y])
	calibration_post_pending = config_request.request(
		"http://127.0.0.1:4244/calibration",
		PackedStringArray(["Content-Type: application/json"]),
		HTTPClient.METHOD_POST,
		JSON.stringify({"corners": points})
	) == OK
	if not calibration_post_pending:
		_notice("Camera bridge unavailable")

func _config_received(_result: int, code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	var parsed: Variant = null
	if not body.is_empty():
		parsed = JSON.parse_string(body.get_string_from_utf8())
	var had_error := code != 200 or not parsed is Dictionary
	if had_error:
		var detail := "Camera bridge unavailable"
		if parsed is Dictionary:
			detail = str(parsed.get("error", detail))
		if camera_exposure_pending:
			_notice("Exposure control not supported: " + detail)
		elif detector_settings_pending or calibration_post_pending or measurement_pending:
			_notice(detail)
		detector_settings_pending = false
		calibration_post_pending = false
		camera_exposure_pending = false
		detector_load_pending = false
		measurement_pending = false
		return
	if parsed.has("screen_point") and measurement_pending:
		measurement_pending = false
		var values: Variant = parsed.screen_point
		var four_values: Variant = parsed.get("four_point_screen_point")
		if state != "calibration_test":
			return
		if not values is Array or values.size() != 2 or not four_values is Array or four_values.size() != 2 or measurement_errors.size() >= ACCURACY_TARGETS.size():
			_notice("Invalid measurement response")
			return
		var screen_point := Vector2(float(values[0]), float(values[1]))
		var four_point := Vector2(float(four_values[0]), float(four_values[1]))
		four_point_errors.append(((four_point - ACCURACY_TARGETS[measurement_errors.size()]) * SIZE).length())
		measurement_delta = (screen_point - ACCURACY_TARGETS[measurement_errors.size()]) * SIZE
		measurement_errors.append(measurement_delta.length())
		return
	if measurement_pending:
		measurement_pending = false
		_notice("Invalid measurement response")
		return
	if parsed.has("detector") and not parsed.has("corners"):
		detector_settings = parsed.detector
		detector_settings_pending = false
		detector_load_pending = false
		return
	if parsed.has("exposure_us"):
		camera_exposure_us = int(parsed.exposure_us)
		camera_exposure_pending = false
		return
	if parsed.has("corners"):
		saved_points.clear()
		var values: Variant = parsed.get("corners", [])
		if values is Array:
			for point in values:
				if point is Array and point.size() == 2:
					saved_points.append(Vector2(float(point[0]), float(point[1])))
		if calibration_post_pending:
			calibration_post_pending = false
			calibration_saved = true
			_notice("Calibration saved")
		elif state == "calibration" and not detector_load_pending:
			detector_load_pending = config_request.request("http://127.0.0.1:4244/detector/settings") == OK

func _camera_received(_result: int, code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	preview_busy = false
	if preview_request_is_test:
		if state != "calibration" or not show_detection_preview:
			return
		test_detection_found = false
		if code != 200:
			var error: Variant = JSON.parse_string(body.get_string_from_utf8())
			test_detection_error = str(error.get("error", "Camera bridge unavailable")) if error is Dictionary else "Camera bridge unavailable"
			return
		var result: Variant = JSON.parse_string(body.get_string_from_utf8())
		if not result is Dictionary or typeof(result.get("found")) != TYPE_BOOL:
			test_detection_error = "Invalid detection response"
			return
		if result.found:
			var x: Variant = result.get("x")
			var y: Variant = result.get("y")
			if typeof(x) not in [TYPE_INT, TYPE_FLOAT] or typeof(y) not in [TYPE_INT, TYPE_FLOAT]:
				test_detection_error = "Invalid detection coordinates"
				return
			var point := Vector2(float(x), float(y))
			if not point.is_finite() or point.x < 0.0 or point.x > 1.0 or point.y < 0.0 or point.y > 1.0:
				test_detection_error = "Invalid detection coordinates"
				return
			test_detection_point = point * SIZE
			test_detection_found = true
			test_detection_ttl = 0.4
		test_detection_error = ""
		return
	if state == "calibration" and show_detection_preview:
		return
	if code != 200:
		preview_error = "No camera preview. Check the bridge."
		return
	var image := Image.new()
	if image.load_jpg_from_buffer(body) != OK:
		preview_error = "Camera returned an invalid image."
		return
	if camera_texture and camera_texture.get_width() == image.get_width() and camera_texture.get_height() == image.get_height():
		camera_texture.update(image)
	else:
		camera_texture = ImageTexture.create_from_image(image)
	preview_error = ""

func _process(delta: float) -> void:
	_poll_input()
	var now := Time.get_ticks_msec() / 1000.0
	_check_bridge_connection(now)
	Input.mouse_mode = Input.MOUSE_MODE_HIDDEN if (state in ["playing", "boss", "transition"] and not bridge_disconnect_dialog.visible) or (state == "calibration" and show_detection_preview) else Input.MOUSE_MODE_VISIBLE
	message_left = maxf(0.0, message_left - delta)
	test_detection_ttl = maxf(0.0, test_detection_ttl - delta)
	if test_detection_ttl == 0.0:
		test_detection_found = false
	damage_flash = maxf(0.0, damage_flash - delta)
	muzzle_flash = maxf(0.0, muzzle_flash - delta)
	
	# Manage black screen for laser detection
	if black_screen_active:
		black_screen_elapsed += delta
		if black_screen_elapsed >= black_screen_duration:
			# Black screen duration complete, signal bridge to capture
			_signal_black_screen_ready()
			black_screen_active = false
			black_screen_elapsed = 0.0
	
	for shot in shots: shot.ttl -= delta
	shots = shots.filter(func(shot: Dictionary) -> bool: return shot.ttl > 0.0)
	if state in ["playing", "boss", "transition"]:
		_tick_bottle_fragments(delta)
	if state in ["calibration", "calibration_test"]:
		preview_timer -= delta
		if preview_timer <= 0.0 and not preview_busy:
			preview_timer = 0.15
			preview_request_is_test = state == "calibration" and show_detection_preview
			preview_busy = camera_request.request(
				"http://127.0.0.1:4244/calibration/detection"
				if preview_request_is_test else "http://127.0.0.1:4244/frame.jpg"
			) == OK
			if not preview_busy and preview_request_is_test:
				test_detection_found = false
				test_detection_error = "Camera bridge unavailable"
	if state == "playing":
		elapsed += delta
		if mode == "Timed" and elapsed >= 90.0:
			_end_game()
		else:
			_tick_game(delta)
	elif state == "boss":
		if not boss_draw_called:
			boss_draw_delay_left = maxf(0.0, boss_draw_delay_left - delta)
			if boss_draw_delay_left == 0.0:
				boss_draw_called = true
				boss_time_left = _boss_duel_seconds()
				_notice(boss_name + ": DRAW!")
				_sound("draw")
		else:
			boss_time_left = maxf(0.0, boss_time_left - delta)
			if boss_time_left == 0.0:
				_lose_boss_duel()
	elif state == "transition":
		_tick_transition(delta)
	queue_redraw()
	marker_overlay.queue_redraw()

func _tick_game(delta: float) -> void:
	if reload_left > 0.0:
		reload_left = maxf(0.0, reload_left - delta)
		if reload_left == 0.0: ammo = 6
	var reaction := _reaction_time()
	for actor in actors.duplicate():
		if actor.civilian:
			if elapsed >= actor.expires: actors.erase(actor)
		elif elapsed >= actor.next_shot:
			actor.next_shot = elapsed + reaction * 1.3
			actor.flash_until = elapsed + 0.16
			_sound("enemy")
			_damage()
			if state != "playing": return
	if stage_bandits_spawned >= stage_bandits_total:
		burst_timer = -1.0
		return
	spawn_timer -= delta
	if burst_timer >= 0.0:
		burst_timer -= delta
		if burst_timer <= 0.0:
			burst_timer = -1.0
			_spawn_actor(true)
			# Start a fresh wait after the pair, rather than adding a third target immediately.
			spawn_timer = _next_spawn_delay()
	elif spawn_timer <= 0.0:
		_spawn_encounter()

func _next_spawn_delay() -> float:
	var rule: Dictionary = RULES[difficulty]
	if rng.randf() < LONG_PAUSE_CHANCE:
		# Keep occasional long waits even late in a run, so the tension does not disappear.
		var long_wait: Vector2 = rule.long_wait
		return rng.randf_range(long_wait.x, long_wait.y)
	var wait: Vector2 = rule.wait
	return maxf(0.8, rng.randf_range(wait.x, wait.y) / (1.0 + elapsed / 120.0))

func _maximum_targets() -> int:
	return mini(7, int(RULES[difficulty].max) + int(elapsed / 40.0))

func _spawn_encounter() -> void:
	if state != "playing" or stage_bandits_spawned >= stage_bandits_total: return
	var pair := stage_bandits_total - stage_bandits_spawned >= 2 and _maximum_targets() - actors.size() >= 2 and rng.randf() < BANDIT_PAIR_CHANCE
	if _spawn_actor(pair) and pair:
		burst_timer = rng.randf_range(BANDIT_PAIR_GAP.x, BANDIT_PAIR_GAP.y)
		spawn_timer = 0.0
	else:
		spawn_timer = _next_spawn_delay()

func _reaction_time() -> float:
	var base: float = RULES[difficulty].reaction
	var multiplier := maxf(MINIMUM_REACTION_MULTIPLIER, 1.0 - (stage - 1) * REACTION_REDUCTION_PER_STAGE)
	return base * multiplier

func _spawn_actor(force_bandit: bool = false) -> bool:
	if state != "playing" or stage_bandits_spawned >= stage_bandits_total or actors.size() >= _maximum_targets(): return false
	var available: Array[int] = []
	for slot in range(slots.size()):
		var occupied := false
		for actor in actors:
			if actor.slot == slot: occupied = true
		if not occupied: available.append(slot)
	if available.is_empty(): return false
	var slot := available[rng.randi_range(0, available.size() - 1)]
	var reaction := _reaction_time()
	var civilian := not force_bandit and rng.randf() < 0.23
	if not civilian: stage_bandits_spawned += 1
	var appearance: Dictionary = {}
	if civilian:
		appearance = CivilianAppearance.generate(hash("%s:%s:%s:%s" % [town.seed, stage, slot, elapsed]))
	else:
		appearance = BanditAppearance.generate(hash("%s:%s:%s" % [town.seed, stage, stage_bandits_spawned]))
	actors.append({"slot": slot, "civilian": civilian, "born": elapsed,
		"next_shot": elapsed + reaction, "reaction": reaction, "expires": elapsed + 4.0,
		"flash_until": 0.0, "appearance": appearance})
	return true

func _damage() -> void:
	lives = maxi(0, lives - 1)
	damage_flash = 0.2
	if lives == 0: _end_game()

func _reload() -> void:
	if state == "playing" and magazine and ammo < 6 and reload_left == 0.0:
		reload_left = 0.85
		_sound("reload")

func _sound(key: String) -> void:
	if audio_players.has(key): audio_players[key].play()

func _play_background_music() -> void:
	if audio_players.has("western") and not audio_players.western.playing:
		audio_players.western.play()

func _stop_background_music() -> void:
	if audio_players.has("western"):
		audio_players.western.stop()

func _shot_sound() -> String:
	return "shot-with-reload" if input_mode == "Mouse" and magazine else "shot"

func _death_sound() -> String:
	return "death%d" % rng.randi_range(1, 3)

func _shoot(point: Vector2, found: bool = true) -> void:
	if state == "transition": return
	if state == "boss":
		if reload_left > 0.0: return
		if magazine and ammo == 0:
			_notice("Empty! Right click to reload")
			return
		if magazine: ammo -= 1
		_sound(_shot_sound())
		muzzle_flash = 0.07
		if not found:
			_notice("Miss: laser point not detected")
			return
		shots.append({"point": point, "ttl": 0.18})
		if boss_draw_called and _boss_hitbox().has_point(point):
			_win_boss_duel()
		elif not boss_draw_called:
			_notice("Too soon! Wait for DRAW.")
		return
	if state != "playing":
		if found: _activate_button(point)
		return
	if reload_left > 0.0: return
	if magazine and ammo == 0:
		_notice("Empty! Right click to reload")
		return
	if magazine: ammo -= 1
	_sound(_shot_sound())
	muzzle_flash = 0.07
	if not found:
		_notice("Miss: laser point not detected")
		return
	shots.append({"point": point, "ttl": 0.18})
	for index in range(actors.size() - 1, -1, -1):
		var actor: Dictionary = actors[index]
		var position: Vector2 = slots[actor.slot]
		var head := Rect2(position + Vector2(-8, -41), Vector2(16, 17))
		var body := Rect2(position + Vector2(-11, -24), Vector2(22, 24))
		if head.has_point(point) or body.has_point(point):
			actors.remove_at(index)
			if actor.civilian:
				_sound("dont_shoot")
				_notice("Civilian hit! One life lost")
				_damage()
			else:
				stage_bandits_defeated += 1
				# Give the player a breather even when the normal spawn timer is nearly due.
				spawn_timer = maxf(spawn_timer, BANDIT_RESPAWN_DELAY)
				if burst_timer >= 0.0:
					burst_timer = maxf(burst_timer, BANDIT_RESPAWN_DELAY)
				var bonus := roundi(100.0 * maxf(0.0, 1.0 - (elapsed - float(actor.born)) / float(actor.reaction)))
				var earned := 100 + bonus + (75 if head.has_point(point) else 0)
				score += earned
				_sound(_death_sound())
				_notice(("HEADSHOT " if head.has_point(point) else "HIT ") + "+%d" % earned)
				_check_stage_clear()
			return
	for index in range(bottles.size() - 1, -1, -1):
		var bottle: Dictionary = bottles[index]
		if _bottle_hitbox(bottle.position).has_point(point):
			_shatter_bottle(Vector2(bottle.position))
			bottles.remove_at(index)
			_sound("glass")
			return

func _activate_button(point: Vector2) -> void:
	for item in buttons.duplicate():
		var button: Button = item.node
		if is_instance_valid(button) and not button.disabled and button.get_global_rect().has_point(point):
			item.action.call()
			return

func _signal_black_screen_ready() -> void:
	"""Signal bridge that black screen is ready and laser detection can proceed."""
	if current_shot_id.is_empty():
		return
	var request := HTTPRequest.new()
	add_child(request)
	var body := JSON.stringify({"id": current_shot_id})
	var error := request.request("http://127.0.0.1:4244/shot/black-screen", ["Content-Type: application/json"], HTTPClient.METHOD_POST, body)
	if error != OK:
		push_error("Failed to signal bridge: ", error)
		request.queue_free()
	else:
		request.request_completed.connect(func(result: int, code: int, _headers: PackedStringArray, _body: PackedByteArray) -> void:
			if result != HTTPRequest.RESULT_SUCCESS or code != 200:
				push_error("Bridge black-screen capture failed: ", result, " HTTP ", code)
			request.queue_free())

func _check_bridge_connection(now: float) -> void:
	if now - bridge_last_seen <= BRIDGE_TIMEOUT:
		return
	bridge_status = "Camera bridge offline"
	if bridge_connected:
		bridge_connected = false
		bridge_disconnect_dialog.popup_centered()

func _bridge_status_received(status: String, now: float) -> void:
	bridge_last_seen = now
	bridge_status = status
	bridge_connected = true
	if bridge_disconnect_dialog.visible:
		bridge_disconnect_dialog.hide()

func _poll_input() -> void:
	while udp.get_available_packet_count() > 0:
		var data: Variant = JSON.parse_string(udp.get_packet().get_string_from_utf8())
		if not data is Dictionary: continue
		if data.get("type") == "status":
			_bridge_status_received(str(data.get("message", "Camera bridge connected")), Time.get_ticks_msec() / 1000.0)
		elif data.get("type") == "lightgun_trigger" and input_mode == "Lightgun" and state not in ["calibration", "calibration_test"]:
			# New black-screen protocol: bridge tells game to render black screen
			var trigger_id := str(data.get("id", ""))
			if trigger_id.is_empty() or trigger_id in seen_triggers:
				continue
			seen_triggers.append(trigger_id)
			if seen_triggers.size() > 128: seen_triggers.pop_front()
			if state == "playing" and float(data.get("fired_at", 0.0)) < combat_started_at:
				continue
			# Start black screen render and prepare to signal bridge
			current_shot_id = trigger_id
			black_screen_active = true
			black_screen_elapsed = 0.0
		elif data.get("type") == "shot" and input_mode == "Lightgun" and state not in ["calibration", "calibration_test"]:
			# Legacy: direct shot result (from old protocol or mouse input simulation)
			var identifier := str(data.get("id", ""))
			var age := Time.get_unix_time_from_system() - float(data.get("fired_at", 0.0))
			if identifier.is_empty() or identifier in seen_shots or age > 0.8 or age < -1.0: continue
			seen_shots.append(identifier)
			if seen_shots.size() > 128: seen_shots.pop_front()
			if state == "playing" and float(data.get("fired_at", 0.0)) < combat_started_at: continue
			var x := float(data.get("x", -1.0))
			var y := float(data.get("y", -1.0))
			var valid := bool(data.get("found", false)) and x >= 0.0 and x <= 1.0 and y >= 0.0 and y <= 1.0
			_shoot(Vector2(x, y) * SIZE, valid)

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_ESCAPE:
			if state == "calibration" and show_detection_preview:
				_set_detection_preview(false)
			elif state == "calibration_test":
				_show_calibration()
			elif state in ["playing", "boss", "transition"]: _pause()
			elif state == "paused":
				_resume_game()
			else: _show_menu()
		elif event.keycode == KEY_F11:
			var fullscreen := DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_FULLSCREEN
			DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED if fullscreen else DisplayServer.WINDOW_MODE_FULLSCREEN)
		elif event.keycode == KEY_F8:
			var position := get_global_mouse_position() / SIZE
			command_udp.put_packet(JSON.stringify({"type": "simulate", "x": position.x, "y": position.y}).to_utf8_buffer())
	if event is InputEventMouseButton and event.pressed:
		if state == "calibration" and show_detection_preview and event.button_index == MOUSE_BUTTON_LEFT:
			_set_detection_preview(false)
			return
		if state == "calibration" and event.button_index == MOUSE_BUTTON_LEFT and PREVIEW.has_point(event.position):
			if calibration_points.size() < CALIBRATION_TARGETS.size():
				calibration_points.append((event.position - PREVIEW.position) / PREVIEW.size)
			return
		if state == "calibration_test" and event.button_index == MOUSE_BUTTON_LEFT and PREVIEW.has_point(event.position):
			_measure_calibration((event.position - PREVIEW.position) / PREVIEW.size)
			return
		if input_mode == "Mouse" and event.button_index == MOUSE_BUTTON_LEFT and state in ["playing", "boss"]: _shoot(event.position)
		elif event.button_index == MOUSE_BUTTON_RIGHT: _reload()

func _text(value: String, position: Vector2, size: int = 12, color: Color = Color("f6e6bf")) -> void:
	draw_string(font, position, value, HORIZONTAL_ALIGNMENT_LEFT, -1, size, color)

func _center(value: String, y: float, size: int = 18, color: Color = Color("f6e6bf")) -> void:
	_text(value, Vector2((640 - font.get_string_size(value, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x) / 2.0, y), size, color)

func _draw() -> void:
	if state == "calibration" and show_detection_preview:
		draw_rect(Rect2(Vector2.ZERO, SIZE), Color.BLACK)
		if test_detection_found:
			draw_arc(test_detection_point, 16.0, 0.0, TAU, 48, Color.BLUE, 3.0)
		if not test_detection_error.is_empty():
			_center(test_detection_error, 30, 12, Color.WHITE)
		return
	_draw_backdrop()
	var scrolling := state == "transition" or (state == "paused" and paused_state == "transition")
	if scrolling:
		var progress := clampf((transition_elapsed - STAGE_CLEAR_HOLD) / STAGE_SCROLL_DURATION, 0.0, 1.0)
		var distance := SIZE.x * smoothstep(0.0, 1.0, progress)
		_draw_town(town, -distance)
		_draw_town(next_town, SIZE.x - distance)
	else:
		_draw_town(town)
		if state in ["playing", "boss", "paused", "gameover"]:
			for bottle in bottles:
				_draw_bottle(bottle.position)
			_draw_bottle_fragments()
		if state in ["playing", "boss", "paused", "gameover"]:
			for actor in actors: _draw_actor(actor)
			_draw_foreground(town)
	if state in ["playing", "boss", "transition", "paused", "gameover"]:
		_draw_hud()
	if state in ["playing", "boss"]:
		if state == "boss":
			_draw_boss()
		for shot in shots:
			var point: Vector2 = shot.point
			draw_line(point - Vector2(4, 4), point + Vector2(4, 4), Color("ffe8a0"), 2)
			draw_line(point + Vector2(-4, 4), point + Vector2(4, -4), Color("ffe8a0"), 2)
		if input_mode == "Mouse": _draw_crosshair(get_global_mouse_position())
		if muzzle_flash > 0.0: draw_rect(Rect2(0, 340, 640, 20), Color(1.0, 0.85, 0.5, 0.3))
	elif state == "transition":
		draw_rect(Rect2(145, 137, 350, 68), Color(0.07, 0.06, 0.05, 0.90))
		_center("STAGE %d CLEAR" % stage, 165, 25, Color("f2cc7a"))
		_center("MOVING TO STAGE %d" % (stage + 1), 189, 13)
	elif state == "calibration":
		_draw_calibration()
	elif state == "calibration_test":
		_draw_accuracy_test()
	else:
		draw_rect(Rect2(100, 38, 440, 302), Color(0.06, 0.055, 0.05, 0.93))
		match state:
			"menu":
				_center("GUNSLINGER", 81, 34, Color("f2cc7a"))
				_center("A WESTERN SHOOTOUT", 101, 11)
				_center(bridge_status, 344, 10, Color("cfb78f"))
			"paused":
				_center("PAUSED", 121, 26)
			"gameover":
				_center("TIME'S UP" if lives > 0 else "GAME OVER", 94, 27)
				_center("SCORE  %d" % score, 124, 22, Color("f2cc7a"))
			"scores":
				_center("HIGHSCORES", 78, 25)
				_center(_score_key().replace("/", "  /  "), 101, 10)
				var rows: Array = highscores.get(_score_key(), [])
				if rows.is_empty(): _center("No scores yet. Make your mark!", 183, 14)
				for index in range(rows.size()):
					_text("%2d.  %-8s" % [index + 1, rows[index].name], Vector2(190, 125 + index * 17), 12)
					_text(str(rows[index].score), Vector2(405, 125 + index * 17), 12, Color("f2cc7a"))
	if damage_flash > 0.0:
		draw_rect(Rect2(Vector2.ZERO, SIZE), Color(1.0, 0.6, 0.2, 0.25))
	if message_left > 0.0:
		draw_rect(Rect2(100, 5, 440, 23), Color(0.04, 0.04, 0.04, 0.92))
		_center(message, 21, 12, Color("ffe6a0"))
	if black_screen_active:
		draw_rect(Rect2(Vector2.ZERO, SIZE), Color.BLACK)

func _draw_crosshair(point: Vector2) -> void:
	draw_circle(point, 8, Color("fff3ce"), false, 1.0)
	for direction in [Vector2.LEFT, Vector2.RIGHT, Vector2.UP, Vector2.DOWN]:
		draw_line(point + direction * 4, point + direction * 12, Color("fff3ce"), 1.0)
	draw_rect(Rect2(point - Vector2.ONE, Vector2(2, 2)), Color("fff3ce"))

func _draw_hud() -> void:
	draw_rect(Rect2(0, 0, 640, 48), Color("241e1b"))
	_text("SCORE  %06d" % score, Vector2(12, 20), 14)
	_text("LIVES  " + "* ".repeat(lives), Vector2(200, 20), 14, Color("f2cc7a"))
	_text("RELOADING..." if reload_left > 0.0 else ("AMMO  %d/6" % ammo if magazine else "AMMO  INF"), Vector2(330, 20), 13)
	_text("%02d:%02d" % [int(maxf(0, 90 - elapsed)) / 60, int(maxf(0, 90 - elapsed)) % 60] if mode == "Timed" else "ENDLESS", Vector2(534, 20), 13)
	_text("STAGE %d    BANDITS %d / %d" % [stage, stage_bandits_defeated, stage_bandits_total], Vector2(12, 43), 11, Color("f2cc7a"))
	_text(str(town.get("name", "")), Vector2(390, 43), 11, Color("cfb78f"))
	if state == "boss":
		var bar := Rect2(BOSS_POSITION.x - 92.0, BOSS_POSITION.y - 96.0, 184, 6)
		draw_rect(bar, Color("3b261e"))
		if boss_draw_called:
			draw_rect(Rect2(bar.position, Vector2(bar.size.x * boss_time_left / _boss_duel_seconds(), bar.size.y)), Color("d45735"))
			_center(boss_name + " - DRAW!", 171, 12, Color("ffd080"))
		else:
			_center(boss_name + " - WAIT FOR DRAW", 171, 12, Color("ffd080"))
	_text("ESC pause   F11 fullscreen" + ("   Right click reload" if magazine else ""), Vector2(10, 352), 10, Color("dbc098"))

func _bottle_hitbox(position: Vector2) -> Rect2:
	return Rect2(position + Vector2(-4, -18), Vector2(8, 18))

func _draw_bottle(position: Vector2) -> void:
	var glass := Color("365e4e")
	var glass_light := Color("8fc59d")
	draw_rect(Rect2(position + Vector2(-4, -1), Vector2(8, 2)), Color("5b4938"))
	draw_rect(Rect2(position + Vector2(-4, -9), Vector2(8, 7)), glass)
	draw_rect(Rect2(position + Vector2(-3, -12), Vector2(6, 4)), glass)
	draw_rect(Rect2(position + Vector2(-2, -17), Vector2(4, 6)), glass)
	draw_rect(Rect2(position + Vector2(-3, -19), Vector2(6, 2)), Color("c2d7ac"))
	draw_rect(Rect2(position + Vector2(-3, -8), Vector2(1, 5)), glass_light)
	draw_rect(Rect2(position + Vector2(-1, -16), Vector2(1, 4)), glass_light)

func _shatter_bottle(position: Vector2) -> void:
	var random := RandomNumberGenerator.new()
	random.seed = hash(Vector3(position.x, position.y, elapsed))
	for index in range(10):
		var angle := random.randf_range(-PI + 0.2, -0.2)
		var speed := random.randf_range(35.0, 95.0)
		bottle_fragments.append({
			"position": position + Vector2(random.randf_range(-3.0, 3.0), random.randf_range(-14.0, -5.0)),
			"velocity": Vector2(cos(angle), sin(angle)) * speed,
			"rotation": random.randf_range(0.0, TAU),
			"spin": random.randf_range(-8.0, 8.0),
			"size": random.randf_range(2.0, 4.0),
			"life": random.randf_range(0.35, 0.65),
			"color": Color("8fc59d") if index % 3 == 0 else Color("365e4e"),
		})

func _tick_bottle_fragments(delta: float) -> void:
	for fragment in bottle_fragments:
		fragment.position += fragment.velocity * delta
		fragment.velocity.y += 150.0 * delta
		fragment.rotation += fragment.spin * delta
		fragment.life -= delta
	bottle_fragments = bottle_fragments.filter(func(fragment: Dictionary) -> bool: return fragment.life > 0.0)

func _draw_bottle_fragments() -> void:
	for fragment in bottle_fragments:
		var position: Vector2 = fragment.position
		var size: float = fragment.size
		var rotation: float = fragment.rotation
		var points := PackedVector2Array([
			position + Vector2(0, -size).rotated(rotation),
			position + Vector2(size, size).rotated(rotation),
			position + Vector2(-size, size * 0.5).rotated(rotation),
		])
		var color: Color = fragment.color
		color.a = clampf(float(fragment.life) * 2.5, 0.0, 1.0)
		draw_colored_polygon(points, color)

func _boss_hitbox() -> Rect2:
	return Rect2(BOSS_POSITION + Vector2(-24, -72), Vector2(48, 72))

func _draw_boss() -> void:
	var point := BOSS_POSITION
	var coat: Color = [Color("38252a"), Color("202b31"), Color("44252a")][boss_variant]
	var coat_light: Color = [Color("65404a"), Color("38515a"), Color("743c3f")][boss_variant]
	var accent: Color = [Color("b52825"), Color("829c96"), Color("c89a39")][boss_variant]
	var skin: Color = [Color("b97855"), Color("94644c"), Color("bd845c")][boss_variant]
	var skin_shadow: Color = [Color("744034"), Color("55372f"), Color("754537")][boss_variant]
	var hat: Color = [Color("24191e"), Color("172328"), Color("2b1b20")][boss_variant]
	var outline := Color("120f12")
	var leather := Color("493026")
	draw_rect(Rect2(point + Vector2(-31, -2), Vector2(62, 6)), Color("5f4936"))
	draw_rect(Rect2(point + Vector2(-24, -20), Vector2(18, 19)), outline)
	draw_rect(Rect2(point + Vector2(6, -20), Vector2(18, 19)), outline)
	draw_rect(Rect2(point + Vector2(-22, -21), Vector2(14, 18)), coat)
	draw_rect(Rect2(point + Vector2(8, -21), Vector2(14, 18)), coat)
	draw_rect(Rect2(point + Vector2(-22, -5), Vector2(15, 4)), leather)
	draw_rect(Rect2(point + Vector2(7, -5), Vector2(15, 4)), leather)
	draw_colored_polygon(PackedVector2Array([
		point + Vector2(-24, -18), point + Vector2(-17, -48), point + Vector2(-8, -56),
		point + Vector2(8, -56), point + Vector2(17, -48), point + Vector2(24, -18),
		point + Vector2(18, -2), point + Vector2(-18, -2),
	]), outline)
	draw_colored_polygon(PackedVector2Array([
		point + Vector2(-21, -19), point + Vector2(-15, -46), point + Vector2(-7, -53),
		point + Vector2(7, -53), point + Vector2(15, -46), point + Vector2(21, -19),
		point + Vector2(15, -4), point + Vector2(-15, -4),
	]), coat)
	draw_rect(Rect2(point + Vector2(-17, -43), Vector2(8, 37)), coat_light)
	draw_rect(Rect2(point + Vector2(10, -42), Vector2(7, 36)), coat.darkened(0.2))
	draw_rect(Rect2(point + Vector2(-4, -49), Vector2(8, 44)), Color("272124"))
	draw_rect(Rect2(point + Vector2(-1, -48), Vector2(2, 41)), accent)
	draw_rect(Rect2(point + Vector2(-13, -48), Vector2(26, 4)), leather)
	draw_rect(Rect2(point + Vector2(-12, -50), Vector2(24, 3)), accent)
	for button_y in [-34, -24, -14]:
		draw_rect(Rect2(point + Vector2(-2, button_y), Vector2(4, 2)), Color("b19a66"))
	draw_rect(Rect2(point + Vector2(-17, -62), Vector2(34, 19)), outline)
	draw_rect(Rect2(point + Vector2(-15, -64), Vector2(30, 22)), skin_shadow)
	draw_rect(Rect2(point + Vector2(-13, -65), Vector2(26, 20)), skin)
	draw_rect(Rect2(point + Vector2(-15, -58), Vector2(4, 10)), skin_shadow)
	draw_rect(Rect2(point + Vector2(11, -58), Vector2(4, 10)), skin_shadow)
	draw_colored_polygon(PackedVector2Array([
		point + Vector2(-12, -62), point + Vector2(-9, -54), point + Vector2(-2, -55), point + Vector2(0, -52),
	]), skin_shadow)
	draw_colored_polygon(PackedVector2Array([
		point + Vector2(12, -62), point + Vector2(9, -54), point + Vector2(2, -55), point + Vector2(0, -52),
	]), skin_shadow)
	draw_rect(Rect2(point + Vector2(-11, -59), Vector2(7, 3)), outline)
	draw_rect(Rect2(point + Vector2(4, -59), Vector2(7, 3)), outline)
	draw_rect(Rect2(point + Vector2(-8, -58), Vector2(3, 1)), Color("f0b44c"))
	draw_rect(Rect2(point + Vector2(5, -58), Vector2(3, 1)), Color("f0b44c"))
	draw_colored_polygon(PackedVector2Array([
		point + Vector2(-2, -57), point + Vector2(2, -57), point + Vector2(4, -48), point + Vector2(-3, -48),
	]), skin_shadow)
	draw_rect(Rect2(point + Vector2(-9, -46), Vector2(18, 3)), outline)
	draw_line(point + Vector2(-7, -45), point + Vector2(8, -47), Color("8f2b2a"), 2.0)
	draw_colored_polygon(PackedVector2Array([
		point + Vector2(-8, -47), point + Vector2(0, -43), point + Vector2(8, -47),
		point + Vector2(6, -39), point + Vector2(-6, -39),
	]), Color("1b1518"))
	draw_rect(Rect2(point + Vector2(-11, -51), Vector2(4, 2)), skin.darkened(0.2))
	draw_rect(Rect2(point + Vector2(7, -51), Vector2(4, 2)), skin.darkened(0.2))
	match boss_variant:
		0:
			draw_rect(Rect2(point + Vector2(-25, -67), Vector2(50, 5)), outline)
			draw_rect(Rect2(point + Vector2(-23, -68), Vector2(46, 5)), hat)
			draw_rect(Rect2(point + Vector2(-16, -80), Vector2(32, 13)), outline)
			draw_rect(Rect2(point + Vector2(-14, -81), Vector2(28, 15)), hat)
			draw_rect(Rect2(point + Vector2(-18, -68), Vector2(36, 3)), accent)
		1:
			draw_rect(Rect2(point + Vector2(-22, -67), Vector2(44, 5)), outline)
			draw_rect(Rect2(point + Vector2(-20, -68), Vector2(40, 5)), hat)
			draw_rect(Rect2(point + Vector2(-13, -84), Vector2(26, 18)), outline)
			draw_rect(Rect2(point + Vector2(-11, -86), Vector2(22, 20)), hat)
			draw_rect(Rect2(point + Vector2(-13, -69), Vector2(26, 3)), accent)
			draw_rect(Rect2(point + Vector2(-14, -64), Vector2(7, 7)), outline)
		2:
			draw_rect(Rect2(point + Vector2(-28, -67), Vector2(56, 5)), outline)
			draw_rect(Rect2(point + Vector2(-26, -68), Vector2(52, 5)), hat)
			draw_rect(Rect2(point + Vector2(-15, -80), Vector2(30, 14)), outline)
			draw_rect(Rect2(point + Vector2(-13, -82), Vector2(26, 16)), hat)
			draw_rect(Rect2(point + Vector2(-21, -69), Vector2(42, 3)), accent)
	draw_rect(Rect2(point + Vector2(-30, -39), Vector2(12, 9)), outline)
	draw_rect(Rect2(point + Vector2(18, -39), Vector2(12, 9)), outline)
	draw_rect(Rect2(point + Vector2(-28, -40), Vector2(10, 8)), skin)
	draw_rect(Rect2(point + Vector2(18, -40), Vector2(10, 8)), skin)
	draw_rect(Rect2(point + Vector2(-29, -31), Vector2(15, 5)), outline)
	draw_rect(Rect2(point + Vector2(14, -31), Vector2(15, 5)), outline)
	draw_rect(Rect2(point + Vector2(-34, -30), Vector2(18, 3)), Color("9da19b"))
	draw_rect(Rect2(point + Vector2(-33, -27), Vector2(5, 7)), Color("34383a"))
	draw_rect(Rect2(point + Vector2(-29, -36), Vector2(3, 9)), Color("34383a"))
	draw_rect(Rect2(point + Vector2(16, -30), Vector2(18, 3)), Color("9da19b"))
	draw_rect(Rect2(point + Vector2(28, -27), Vector2(5, 7)), Color("34383a"))
	draw_rect(Rect2(point + Vector2(26, -36), Vector2(3, 9)), Color("34383a"))
	_center(boss_name, 337, 16, Color("ffd080"))

func _draw_backdrop() -> void:
	draw_rect(Rect2(0, 0, 640, 360), Color("ddab72"))
	for index in range(12): draw_rect(Rect2(0, index * 10, 640, 10), Color("efc78d").lerp(Color("cb945f"), index / 12.0))
	draw_circle(Vector2(360, 55), 25, Color("f9df9e"))

func _draw_town(layout: Dictionary, offset_x: float = 0.0) -> void:
	if layout.is_empty(): return
	draw_set_transform(Vector2(roundf(offset_x), 0))
	draw_colored_polygon(layout.mountains, Color("9c7859"))
	for building in layout.buildings: _draw_building(building)
	draw_rect(Rect2(0, 254, 640, 106), Color("b28a5d"))
	for mark in layout.dirt: draw_rect(mark, Color("a17b52"))
	draw_rect(Rect2(16, 186, 5, 83), Color("64543c"))
	draw_rect(Rect2(9, 199, 19, 4), Color("64543c"))
	draw_rect(Rect2(606, 151, 5, 109), Color("64543c"))
	draw_rect(Rect2(597, 173, 20, 5), Color("64543c"))
	_draw_foreground(layout)
	draw_set_transform(Vector2.ZERO)

func _draw_building(building: Dictionary) -> void:
	var rect: Rect2 = building.rect
	var title: String = building.title
	var color: Color = building.color
	var door: Vector2 = building.door
	draw_rect(Rect2(rect.position + Vector2(7, 5), rect.size), Color("73583f"))
	draw_rect(rect, color)
	if building.vertical_planks:
		for x in range(int(rect.position.x) + 5, int(rect.end.x), 9):
			draw_line(Vector2(x, rect.position.y), Vector2(x, rect.end.y), color.darkened(0.12), 1)
	else:
		for y in range(int(rect.position.y) + 4, int(rect.end.y), 8):
			draw_line(Vector2(rect.position.x, y), Vector2(rect.end.x, y), color.darkened(0.12), 1)
	if building.roof == 1:
		draw_rect(Rect2(rect.position + Vector2(rect.size.x * 0.2, -12), Vector2(rect.size.x * 0.6, 12)), color)
	elif building.roof == 2:
		draw_colored_polygon(PackedVector2Array([rect.position, rect.position + Vector2(rect.size.x / 2, -12), rect.position + Vector2(rect.size.x, 0)]), color.lightened(0.12))
	draw_rect(Rect2(rect.position + Vector2(-4, -5), Vector2(rect.size.x + 8, 9)), Color("5e4936"))
	draw_rect(Rect2(rect.position + Vector2(8, 5), Vector2(rect.size.x - 16, 20)), Color("e3c590"))
	var sign_size := 14
	while sign_size > 8 and font.get_string_size(title, HORIZONTAL_ALIGNMENT_LEFT, -1, sign_size).x > rect.size.x - 22:
		sign_size -= 1
	var text_width := font.get_string_size(title, HORIZONTAL_ALIGNMENT_LEFT, -1, sign_size).x
	_text(title, Vector2(rect.position.x + (rect.size.x - text_width) / 2, rect.position.y + 20), sign_size, Color("42382b"))
	for position in building.windows:
		draw_rect(Rect2(position + Vector2(-21, -48), Vector2(42, 52)), Color("cfb17e"))
		draw_rect(Rect2(position + Vector2(-17, -44), Vector2(34, 44)), Color("292b28"))
		draw_rect(Rect2(position + Vector2(-25, 1), Vector2(50, 4)), Color("675038"))
	draw_rect(Rect2(door + Vector2(-21, -48), Vector2(42, 78)), Color("524332"))
	draw_rect(Rect2(door + Vector2(-16, -43), Vector2(32, 65)), Color("292b28"))
	if building.awning:
		draw_rect(Rect2(rect.position.x + 3, 179, rect.size.x - 6, 7), color.darkened(0.25))
		draw_rect(Rect2(rect.position.x + 8, 186, 4, 56), Color("675038"))
		draw_rect(Rect2(rect.end.x - 12, 186, 4, 56), Color("675038"))
	draw_rect(Rect2(rect.position.x - 9, rect.end.y - 13, rect.size.x + 18, 12), Color("756043"))

func _draw_foreground(layout: Dictionary) -> void:
	for obstacle in layout.obstacles:
		var position: Vector2 = obstacle.position
		match int(obstacle.kind):
			0:
				draw_rect(Rect2(position + Vector2(-25, 0), Vector2(50, 23)), Color("77583b"))
				draw_rect(Rect2(position + Vector2(-23, 2), Vector2(46, 4)), Color("bd9969"))
				draw_rect(Rect2(position + Vector2(-23, 14), Vector2(46, 3)), Color("bd9969"))
				draw_line(position + Vector2(-18, 21), position + Vector2(18, 4), Color("ab8658"), 3)
			1:
				draw_colored_polygon(PackedVector2Array([position + Vector2(-14, 0), position + Vector2(14, 0), position + Vector2(19, 5), position + Vector2(19, 24), position + Vector2(14, 29), position + Vector2(-14, 29), position + Vector2(-19, 24), position + Vector2(-19, 5)]), Color("927047"))
				for x in [-10, -2, 6]: draw_rect(Rect2(position + Vector2(x, 1), Vector2(2, 27)), Color("735538"))
				for y in [6, 21]: draw_rect(Rect2(position + Vector2(-19, y), Vector2(38, 3)), Color("49483e"))
				draw_rect(Rect2(position + Vector2(-14, 0), Vector2(28, 3)), Color("c0a16d"))
			2:
				draw_rect(Rect2(position + Vector2(-40, 0), Vector2(80, 20)), Color("785d40"))
				for y in [1, 8, 15]: draw_rect(Rect2(position + Vector2(-38, y), Vector2(76, 3)), Color("b09262"))
				for x in [-26, 26]:
					draw_circle(position + Vector2(x, 26), 9, Color("453e31"))
					draw_circle(position + Vector2(x, 26), 4, Color("b09262"))
				draw_line(position + Vector2(40, 12), position + Vector2(53, 4), Color("785d40"), 3)

func _draw_actor(actor: Dictionary) -> void:
	var point: Vector2 = slots[actor.slot]
	var civilian: bool = actor.civilian
	if civilian:
		if not actor.has("appearance") or actor.appearance.is_empty():
			actor.appearance = CivilianAppearance.generate(hash("%s:%s:%s" % [town.seed, actor.slot, actor.born]))
		CivilianAppearance.draw(self, point, actor.appearance)
		_text("SAFE", point + Vector2(-12, -46), 8, Color("a9e6d1"))
	else:
		if not actor.has("appearance") or actor.appearance.is_empty():
			# Cache a stable appearance for legacy/debug actors as well.
			actor.appearance = BanditAppearance.generate(hash("%s:%s:%s" % [town.seed, actor.slot, actor.born]))
		BanditAppearance.draw(self, point, actor.appearance)
		var remaining := clampf((float(actor.next_shot) - elapsed) / float(actor.reaction), 0, 1)
		draw_rect(Rect2(point + Vector2(-9, -44), Vector2(18, 3)), Color("342e2b"))
		draw_rect(Rect2(point + Vector2(-9, -44), Vector2(18 * remaining, 3)), Color("f2cc7a"))
		if elapsed < float(actor.flash_until):
			draw_colored_polygon(PackedVector2Array([point + Vector2(23, -15), point + Vector2(34, -11), point + Vector2(23, -7)]), Color("fff4b9"))

func _draw_calibration() -> void:
	draw_rect(Rect2(Vector2.ZERO, SIZE), Color("192d32"))
	_center("CAMERA CALIBRATION", 31, 18)
	_text("CAMERA PREVIEW", Vector2(18, 64), 11)
	draw_rect(PREVIEW, Color("101719"))
	if camera_texture:
		draw_texture_rect(camera_texture, PREVIEW, false)
	else:
		_text(preview_error, Vector2(34, 190), 10)
	var points := calibration_points if not calibration_points.is_empty() else saved_points
	for index in range(points.size()):
		var position: Vector2 = PREVIEW.position + points[index] * PREVIEW.size
		draw_circle(position, 4, Color("67e5d0"))
		_text(str(index + 1), position + Vector2(6, -5), 11, Color("67e5d0"))
		if index > 0 and index < 4:
			draw_line(PREVIEW.position + points[index - 1] * PREVIEW.size, position, Color("67e5d0"))
	if points.size() >= 4:
		draw_line(PREVIEW.position + points[3] * PREVIEW.size, PREVIEW.position + points[0] * PREVIEW.size, Color("67e5d0"))
	var center := PREVIEW.position + PREVIEW.size * 0.5
	draw_line(center + Vector2(-12, 0), center + Vector2(12, 0), Color("00ffff"))
	draw_line(center + Vector2(0, -12), center + Vector2(0, 12), Color("00ffff"))
	_text("1. CLICK YELLOW TARGET IN CAMERA VIEW", Vector2(360, 72), 10)
	var next_target: String = CALIBRATION_NAMES[calibration_points.size()] if calibration_points.size() < CALIBRATION_TARGETS.size() else "READY TO SAVE"
	_text("%d / 9  %s" % [calibration_points.size(), next_target], Vector2(360, 91), 11, Color("b9d8be"))
	_text("2. LASER DETECTION", Vector2(360, 158), 10)
	_text("Min red %d" % detector_settings.get("min_red", 210), Vector2(360, 179), 10)
	_text("Red excess %d" % detector_settings.get("min_red_excess", 55), Vector2(360, 205), 10)
	_text("3. CAMERA EXPOSURE  %d us" % camera_exposure_us, Vector2(360, 274), 10)
	_text("SAVED" if calibration_saved else "Not saved", Vector2(360, 347), 10, Color("67e58d") if calibration_saved else Color("b9d8be"))
	_text("Preview: Esc or click to return", Vector2(360, 292), 10)

func _draw_accuracy_test() -> void:
	draw_rect(Rect2(Vector2.ZERO, SIZE), Color("192d32"))
	_center("CALIBRATION ACCURACY", 31, 18)
	_text("CAMERA PREVIEW", Vector2(18, 64), 11)
	draw_rect(PREVIEW, Color("101719"))
	if camera_texture:
		draw_texture_rect(camera_texture, PREVIEW, false)
	else:
		_text(preview_error, Vector2(34, 190), 10)
	_text("CLICK THE YELLOW TARGET IN THE CAMERA", Vector2(360, 72), 10)
	_text("Use the outer edge for edge targets.", Vector2(360, 90), 10)
	_text("Test points: %d / %d" % [measurement_errors.size(), ACCURACY_TARGETS.size()], Vector2(360, 120), 12)
	if not measurement_errors.is_empty():
		var total := 0.0
		var four_total := 0.0
		var worst := 0.0
		var four_worst := 0.0
		for index in range(measurement_errors.size()):
			total += measurement_errors[index]
			four_total += four_point_errors[index]
			worst = maxf(worst, measurement_errors[index])
			four_worst = maxf(four_worst, four_point_errors[index])
		_text("Last: %.1f px  (x %+.1f, y %+.1f)" % [measurement_errors[-1], measurement_delta.x, measurement_delta.y], Vector2(360, 155), 10)
		_text("Saved map: mean %.1f, worst %.1f px" % [total / measurement_errors.size(), worst], Vector2(360, 178), 10)
		_text("Four corners: mean %.1f, worst %.1f px" % [four_total / measurement_errors.size(), four_worst], Vector2(360, 198), 10)
	if measurement_errors.size() == ACCURACY_TARGETS.size():
		_text("Test complete", Vector2(360, 231), 12, Color("67e58d"))
	elif measurement_pending:
		_text("Measuring...", Vector2(360, 231), 11)
	_text("Game pixels (640 x 360).", Vector2(360, 268), 10)

func _draw_calibration_markers() -> void:
	if state not in ["calibration", "calibration_test"] or show_detection_preview:
		return
	var active := Vector2(-1, -1)
	if state == "calibration" and calibration_points.size() < CALIBRATION_TARGETS.size():
		active = CALIBRATION_TARGETS[calibration_points.size()]
	elif state == "calibration_test" and measurement_errors.size() < ACCURACY_TARGETS.size():
		active = ACCURACY_TARGETS[measurement_errors.size()]
	for point in CALIBRATION_TARGETS.slice(0, 4):
		_draw_calibration_marker(point, Color("ffe58b") if point == active else Color.WHITE)
	if active.x >= 0 and active not in CALIBRATION_TARGETS.slice(0, 4):
		_draw_calibration_marker(active, Color("ffe58b"))

func _draw_calibration_marker(point: Vector2, color: Color) -> void:
	var position := point * SIZE - Vector2.ONE * CALIBRATION_MARKER_SIZE / 2.0
	position.x = clampf(position.x, 0, SIZE.x - CALIBRATION_MARKER_SIZE)
	position.y = clampf(position.y, 0, SIZE.y - CALIBRATION_MARKER_SIZE)
	marker_overlay.draw_rect(Rect2(position, Vector2.ONE * CALIBRATION_MARKER_SIZE), color)
