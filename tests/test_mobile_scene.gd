extends SceneTree
## Bundled 911 + Spa through the real loading screen, visual packs, mobile UI, audio
## resources, and six cameras. Does not substitute for an Android hardware playtest.

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	if "--seed-damaged-cache" in OS.get_cmdline_user_args():
		if not OS.get_user_data_dir().contains("LinePracticeApkVerify-"):
			push_error("Damaged-cache scenario requires an isolated APK verification profile")
			quit(1)
			return
		for path: String in ["user://car_data/ks_porsche_911_gt3_r_2016/data.acd", "user://car_data/ks_porsche_911_gt3_r_2016/porsche_911_gt3_r.kn5", "user://bundled_car_data/ks_porsche_911_gt3_r_2016/porsche_911_gt3_r.kn5", "user://track_data/spa/3.kn5"]:
			DirAccess.make_dir_recursive_absolute(path.get_base_dir())
			var damaged: FileAccess = FileAccess.open(path, FileAccess.WRITE)
			if damaged == null:
				push_error("Could not seed damaged-cache scenario")
				quit(1)
				return
			damaged.store_8(0)
			damaged.close()
		print("MOBILE_SCENE_UPGRADE damaged legacy and bundled caches seeded")
	# Exercise the real menu/start path without replacing its product choices.
	if change_scene_to_file("res://scenes/menu.tscn") != OK:
		push_error("Mobile menu did not load")
		quit(1)
		return
	await process_frame
	await process_frame
	var game: Node = root.get_node("Game")
	var menu: Node = current_scene
	var choices_ok: bool = game.car_model == "ks_porsche_911_gt3_r_2016" and game.track_mode == "spa" and menu._spa_available()
	var capture_path: String = ""
	for argument: String in OS.get_cmdline_user_args():
		if argument.begins_with("--capture="):
			capture_path = argument.substr(10)
		elif argument.begins_with("--quality="):
			game.track_quality = argument.substr(10)
	menu._on_start()
	var main: Node3D
	var car: Node3D
	var loaded: bool = false
	for frame: int in 6000:
		await process_frame
		if current_scene == null or not current_scene.has_node("Car"):
			continue
		main = current_scene
		car = main.get_node("Car")
		if not str(main.get("_load_failure")).is_empty():
			break
		if car.is_loaded() and main.get("_loading_layer") == null:
			loaded = true
			break
	if not loaded:
		push_error("Mobile scenario did not complete loading: " + (str(main.get("_load_failure")) if main else "no driving scene"))
		quit(1)
		return
	var expected_car: String = ProjectSettings.globalize_path("user://bundled_car_data/ks_porsche_911_gt3_r_2016/data")
	var expected_track: String = ProjectSettings.globalize_path("user://track_data/spa")
	var ok: bool = choices_ok and car.has_track() and car.has_model_visual() and main.get("_car_model_visual")
	ok = str(car.get("_data_path")) == expected_car and str(car.get("_track_source")) == expected_track and ok
	ok = str(main.get("_track_visual_source")).begins_with("pack:") and ok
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
		if int(main.get("_cam_index")) == 5:
			main._update_camera(0.0)
			ok = _cockpit_track_clear(camera, track_meshes) and ok
			if not capture_path.is_empty():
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
	unload_current_scene()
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

## Authoring marker cubes around spawn points must not become rendered asphalt.
## An opaque track triangle within 1 m ahead of the driver reproduces the blocked view.
func _cockpit_track_clear(camera: Camera3D, meshes: Array[MeshInstance3D]) -> bool:
	var start: Vector3 = camera.global_position
	var end: Vector3 = start - camera.global_basis.z.normalized()
	for mesh: MeshInstance3D in meshes:
		var material: BaseMaterial3D = mesh.material_override
		if material == null or material.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED:
			continue
		var local_start: Vector3 = mesh.to_local(start)
		var local_end: Vector3 = mesh.to_local(end)
		if mesh.get_aabb().intersects_segment(local_start, local_end) == null:
			continue
		var faces: PackedVector3Array = mesh.mesh.get_faces()
		for triangle: int in range(0, faces.size(), 3):
			var hit: Variant = Geometry3D.segment_intersects_triangle(local_start, local_end, faces[triangle], faces[triangle + 1], faces[triangle + 2])
			if hit != null:
				print("COCKPIT_CLEARANCE_FAIL mesh=%s distance=%.3f" % [mesh.name, local_start.distance_to(hit)])
				return false
	print("COCKPIT_CLEARANCE_OK")
	return true
