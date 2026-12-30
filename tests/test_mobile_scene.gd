extends SceneTree
## Bundled 911 + Spa through the real loading screen, visual packs, mobile UI, audio
## resources, and six cameras. Does not substitute for an Android hardware playtest.

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var game: Node = root.get_node("Game")
	game.car_model = "ks_porsche_911_gt3_r_2016"
	game.track_mode = "spa"
	var capture_path: String = ""
	for argument: String in OS.get_cmdline_user_args():
		if argument.begins_with("--capture="):
			capture_path = argument.substr(10)
		elif argument.begins_with("--quality="):
			game.track_quality = argument.substr(10)
	var scene: PackedScene = load("res://scenes/main.tscn")
	var main: Node3D = scene.instantiate()
	root.add_child(main)
	var car: Node3D = main.get_node("Car")
	var loaded: bool = false
	for frame: int in 6000:
		await process_frame
		if car.is_loaded() and main.get("_loading_layer") == null:
			loaded = true
			break
	if not loaded:
		push_error("Mobile scenario did not complete loading")
		quit(1)
		return
	var ok: bool = car.has_track() and car.has_model_visual() and main.get("_car_model_visual")
	var track_meshes: Array[MeshInstance3D] = []
	_collect(main.get_node("Track"), track_meshes)
	var cutouts: int = 0
	for mesh: MeshInstance3D in track_meshes:
		var material: BaseMaterial3D = mesh.material_override
		if material != null and material.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR:
			cutouts += 1
	ok = track_meshes.size() > 50 and cutouts > 0 and ok
	var steering: Array = main.get("_steering_parts")
	ok = not steering.is_empty() and ok
	for pivot: Node3D in steering:
		ok = pivot.get_child_count() > 0 and is_equal_approx(pivot.transform.basis.determinant(), 1.0) and ok
		var rest: Transform3D = pivot.transform
		main._update_interior({"steer_angle_rad": 0.25})
		ok = not pivot.transform.basis.is_equal_approx(rest.basis) and pivot.transform.origin.is_equal_approx(rest.origin) and ok
		main._update_interior(car.get_state())
	for index: int in 6:
		main._next_camera()
		await process_frame
		var camera: Camera3D = main.get_node("Camera3D")
		ok = camera.global_position.is_finite() and camera.fov > 10.0 and camera.fov < 150.0 and ok
		if int(main.get("_cam_index")) == 5 and not capture_path.is_empty():
			ok = await _capture(capture_path.get_basename() + "-cockpit.png") and ok
	var audio: Node = main.get("_audio")
	for player: AudioStreamPlayer in audio.get("_on_players") + audio.get("_off_players"):
		ok = player.stream != null and ok
	var touch: Node = main.get("_ios_ui")
	if "--touch-ui" in OS.get_cmdline_user_args():
		ok = touch != null and ok
	print("MOBILE_SCENE track_meshes=%d cutouts=%d steering_pivots=%d touch=%s" % [track_meshes.size(), cutouts, steering.size(), str(touch != null)])
	# Capture the game viewport directly; never count a desktop screenshot of another app.
	if not capture_path.is_empty():
		ok = await _capture(capture_path) and ok
	print("MOBILE_SCENE_OK" if ok else "MOBILE_SCENE_FAIL")
	audio.shutdown()
	await process_frame
	main.queue_free()
	await process_frame
	# Audio retirement uses real mixer time, even under accelerated --fixed-fps.
	var audio_deadline: int = Time.get_ticks_msec() + 150
	while Time.get_ticks_msec() < audio_deadline:
		OS.delay_usec(1000)
		await process_frame
	quit(0 if ok else 1)

func _capture(path: String) -> bool:
	await RenderingServer.frame_post_draw
	var image: Image = root.get_texture().get_image()
	return not image.is_empty() and image.save_png(path) == OK

func _collect(node: Node, out: Array[MeshInstance3D]) -> void:
	if node is MeshInstance3D:
		out.append(node)
	for child: Node in node.get_children():
		_collect(child, out)
