extends SceneTree

var game
var failed := false

func _initialize() -> void:
	call_deferred("_run")

func verify(value: bool, label: String) -> void:
	if not value:
		failed = true
		push_error("FAIL: " + label)
	else: print("PASS: " + label)

func wait_for(predicate: Callable, seconds: float = 3.0) -> bool:
	var deadline := Time.get_ticks_msec() + int(seconds * 1000)
	while Time.get_ticks_msec() < deadline:
		if predicate.call(): return true
		await process_frame
	return false

func _run() -> void:
	game = load("res://scripts/main.gd").new()
	game.score_path = "res://.tools/test-state/bridge-scores.json"
	game.settings_path = "res://.tools/test-state/bridge-settings.cfg"
	root.add_child(game)
	game._show_calibration()
	verify(await wait_for(func() -> bool: return game.camera_texture != null), "camera preview reaches calibration menu")
	var initial_preview: ImageTexture = game.camera_texture
	await create_timer(0.2).timeout
	verify(game.camera_texture == initial_preview, "camera preview texture updates in place")
	var preview_button: Button
	for item in game.buttons:
		if item.node.text == "TEST CALIBRATION":
			preview_button = item.node
			break
	verify(preview_button != null, "calibration test is available")
	if preview_button == null:
		game.free()
		quit(1)
		return
	preview_button.pressed.emit()
	verify(game.show_detection_preview and not game.ui.visible, "calibration test hides camera and controls")
	verify(await wait_for(func() -> bool: return not game.test_detection_error.is_empty()), "uncalibrated test reports an error")
	verify(not game.test_detection_found and game.camera_texture == initial_preview, "uncalibrated test does not display a detection or camera image")
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	click.position = game.PREVIEW.get_center()
	game._unhandled_input(click)
	verify(not game.show_detection_preview and game.ui.visible and game.calibration_points.is_empty(), "click exits preview without selecting a corner")
	preview_button.pressed.emit()
	var escape := InputEventKey.new()
	escape.keycode = KEY_ESCAPE
	escape.pressed = true
	game._unhandled_input(escape)
	verify(game.state == "calibration" and not game.show_detection_preview and game.ui.visible, "escape returns to calibration")
	var calibration_camera_points := [
		Vector2(0.08, 0.12), Vector2(0.91, 0.08), Vector2(0.94, 0.88), Vector2(0.06, 0.93),
		Vector2(0.4968447, 0.09991109), Vector2(0.924563, 0.46834671), Vector2(0.50207376, 0.9048822),
		Vector2(0.07029401, 0.5130926), Vector2(0.49938273, 0.4906173),
	]
	for point in calibration_camera_points:
		var corner_click := InputEventMouseButton.new()
		corner_click.button_index = MOUSE_BUTTON_LEFT
		corner_click.pressed = true
		corner_click.position = game.PREVIEW.position + point * game.PREVIEW.size
		game._unhandled_input(corner_click)
	verify(game.calibration_points.size() == 9, "nine preview clicks record calibration points")
	game._save_calibration()
	verify(await wait_for(func() -> bool: return game.calibration_saved), "HTTP calibration save is acknowledged")
	preview_button.pressed.emit()
	await create_timer(0.5).timeout
	verify(game.test_detection_error.is_empty() and not game.test_detection_found, "calibrated test stays clear without a laser")
	game.command_udp.put_packet(JSON.stringify({"type": "simulate", "x": 0.36, "y": 0.61}).to_utf8_buffer())
	verify(await wait_for(func() -> bool: return game.test_detection_found), "calibration test detects the mock laser")
	verify(game.test_detection_point.distance_to(Vector2(0.36, 0.61) * game.SIZE) < 4.0, "blue indicator uses mapped screen coordinates")
	verify(await wait_for(func() -> bool: return not game.test_detection_found, 2.0), "calibration indicator clears after the laser disappears")
	game._unhandled_input(escape)
	verify(not game.show_detection_preview and game.ui.visible, "escape restores calibration controls after detection")
	game._show_accuracy_test()
	verify(game.state == "calibration_test", "accuracy test opens with a saved calibration")
	var test_camera_points := calibration_camera_points.slice(0, 4)
	test_camera_points.append(calibration_camera_points[8])
	test_camera_points.append_array([
		Vector2(0.28713414, 0.3030488), Vector2(0.7081076, 0.28189245),
		Vector2(0.7169375, 0.682875), Vector2(0.28347272, 0.7065273),
	])
	for index in range(test_camera_points.size()):
		var test_click := InputEventMouseButton.new()
		test_click.button_index = MOUSE_BUTTON_LEFT
		test_click.pressed = true
		test_click.position = game.PREVIEW.position + test_camera_points[index] * game.PREVIEW.size
		game._unhandled_input(test_click)
		verify(await wait_for(func() -> bool: return game.measurement_errors.size() == index + 1), "accuracy measurement received")
	verify(game.measurement_errors.size() == 9 and game.measurement_errors.max() < 0.1, "independent accuracy points map to their targets")
	verify(game.four_point_errors.size() == 9 and game.four_point_errors.max() < 0.1, "accuracy test compares the four-corner mapping")
	game.saved_points.clear()
	game._show_calibration()
	verify(await wait_for(func() -> bool: return game.saved_points.size() == 9), "saved nine-point calibration reloads")

	game.input_mode = "Lightgun"
	game._show_menu()
	# F8-equivalent trigger aimed at the Start Game button, through camera detector.
	game.command_udp.put_packet(JSON.stringify({"type":"simulate", "x":.5, "y":.375}).to_utf8_buffer())
	verify(await wait_for(func() -> bool: return game.state == "playing"), "laser operates Start Game menu button")
	game.spawn_timer = 1000.0
	game.actors.clear()
	game.actors.append({"slot":0,"civilian":false,"born":game.elapsed,
		"next_shot":game.elapsed+2.3,"reaction":2.3,"expires":game.elapsed+4,"flash_until":0.0})
	game.stage_bandits_spawned = 1
	var point: Vector2 = game.slots[0] + Vector2(0, -35)
	await create_timer(.55).timeout # Let previous laser extinguish and refill baseline.
	game.command_udp.put_packet(JSON.stringify({"type":"simulate", "x":point.x/640.0, "y":point.y/360.0}).to_utf8_buffer())
	verify(await wait_for(func() -> bool: return game.score > 0), "mock laser -> OpenCV -> UDP -> Godot target hit")
	verify(game.score >= 175 and game.actors.is_empty(), "headshot awarded and bandit removed")
	var before: int = game.score
	var sender := PacketPeerUDP.new()
	sender.set_dest_address("127.0.0.1",4242)
	var duplicate := {"type":"shot","found":true,"x":point.x/640.0,"y":point.y/360.0,
		"id":game.seen_shots[-1],"fired_at":Time.get_unix_time_from_system()}
	game.actors.append({"slot":0,"civilian":false,"born":game.elapsed,
		"next_shot":game.elapsed+2.3,"reaction":2.3,"expires":game.elapsed+4,"flash_until":0.0})
	sender.put_packet(JSON.stringify(duplicate).to_utf8_buffer())
	await create_timer(.05).timeout
	verify(game.score == before and game.actors.size() == 1, "duplicate trigger rejected by game")
	duplicate.id = "stale"
	duplicate.fired_at = Time.get_unix_time_from_system() - 2
	sender.put_packet(JSON.stringify(duplicate).to_utf8_buffer())
	await create_timer(.05).timeout
	verify(game.score == before, "expired trigger rejected by game")
	# Complete stage one using a real mock-camera shot, then aim at a generated
	# position in stage two. The bridge's normalized coordinate contract stays fixed.
	game.actors.clear()
	game.stage_bandits_spawned = game.stage_bandits_total - 1
	game.stage_bandits_defeated = game.stage_bandits_total - 1
	game._spawn_actor(true)
	point = game.slots[game.actors[0].slot] + Vector2(0, -35)
	await create_timer(.55).timeout
	game.command_udp.put_packet(JSON.stringify({"type":"simulate", "x":point.x/640.0, "y":point.y/360.0}).to_utf8_buffer())
	verify(await wait_for(func() -> bool: return game.state == "transition"), "lightgun defeat of final bandit clears the stage")
	var old_seed: int = game.town.seed
	game._process(game.STAGE_CLEAR_HOLD + game.STAGE_SCROLL_DURATION)
	verify(game.state == "playing" and game.stage == 2 and game.town.seed != old_seed, "lightgun game arrives in a different generated block")
	game.spawn_timer = 1000.0
	game._spawn_actor(true)
	point = game.slots[game.actors[0].slot] + Vector2(0, -35)
	before = game.score
	var boundary_shot := {"type":"shot", "id":"before-current-stage", "found":true,
		"x":point.x/640.0, "y":point.y/360.0, "fired_at":game.combat_started_at - .01}
	sender.put_packet(JSON.stringify(boundary_shot).to_utf8_buffer())
	await create_timer(.05).timeout
	verify(game.score == before and game.actors.size() == 1, "late packet from before stage arrival cannot hit the new block")
	await create_timer(.55).timeout
	game.command_udp.put_packet(JSON.stringify({"type":"simulate", "x":point.x/640.0, "y":point.y/360.0}).to_utf8_buffer())
	verify(await wait_for(func() -> bool: return game.score > before), "lightgun hits a target at its new procedural position")
	verify(game.stage_bandits_defeated == 1 and game.actors.is_empty(), "new stage tracks the camera hit against its own quota")
	sender.close()
	await process_frame
	game.free()
	await process_frame
	quit(1 if failed else 0)
