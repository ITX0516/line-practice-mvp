extends SceneTree
## Headless smoke test for the rustyAC bridge GDExtension (desktop).
## Usage:
##   godot --headless --path . -s tests/test_rustyac.gd -- --car=ks_toyota_gt86
## Needs Assetto Corsa car data: RUSTYAC_CAR_DATA (a data folder), or AC_ROOT / a Steam
## install with content/cars/<model>/data.acd.

const TICK := 1.0 / 60.0

func _initialize() -> void:
	quit(_run())

func _spawn(model: String, data: String, rx: float, rz: float, half: float, pos: Vector3, yaw: float):
	var car = ClassDB.instantiate("RustyACCar")
	root.add_child(car)
	var err := str(car.load_car(data, rx, rz, half))
	if err != "":
		print("TEST_FAIL load_car: ", err)
		return null
	car.reset_car(pos, yaw)
	return car

func _run() -> int:
	var model := "ks_toyota_gt86"
	for arg in OS.get_cmdline_user_args() + OS.get_cmdline_args():
		if arg.begins_with("--car="):
			model = arg.substr(6)
	var data := _find_data(model)
	if data == "":
		print("TEST_FAIL no AC car data for ", model)
		return 1
	if not ClassDB.class_exists("RustyACCar"):
		print("TEST_FAIL RustyACCar class not registered (GDExtension not loaded)")
		return 1

	# --- 1) Asphalt everywhere (huge ring): step clock, acceleration, braking. ---
	var car = _spawn(model, data, 55.0, 400.0, 5.0, Vector3(55.0, 0.0, 0.0), PI)
	if car == null:
		return 1
	var steps0 := int(car.get_step_count())
	print("LOADED model=%s data=%s steps_after_spawn=%d" % [model, data, steps0])
	var ok := steps0 == 940

	# One second of 60 Hz ticks, no input: 333 (or 334) AC steps of 3 ms each.
	for i in 60:
		car.set_controls(0.0, 0.0, 0.0)
		car.advance(TICK)
	var steps1 := int(car.get_step_count()) - steps0
	print("ONE_SECOND_STEPS ", steps1)
	ok = ok and (steps1 == 333 or steps1 == 334)

	# Full throttle for 6 seconds: the car must accelerate and drive forward (+Z here).
	var t0 := Time.get_ticks_usec()
	for i in 360:
		car.set_controls(0.0, 1.0, 0.0)
		car.advance(TICK)
	var us := Time.get_ticks_usec() - t0
	var steps2 := int(car.get_step_count()) - steps0 - steps1
	var st: Dictionary = car.get_state()
	var pos: Vector3 = st.get("position", Vector3.ZERO)
	var asphalt_kmh := float(st.get("speed_kmh", 0.0))
	print("ASPHALT speed_kmh=%.1f pos=(%.2f, %.2f, %.2f) gear=%d rpm=%d on_track=%s" % [asphalt_kmh, pos.x, pos.y, pos.z, int(st.get("gear", 0)), int(st.get("rpm", 0)), str(st.get("on_track", false))])
	print("PERF steps=%d wall_us=%d us_per_step=%.2f" % [steps2, us, float(us) / float(maxi(steps2, 1))])
	ok = ok and asphalt_kmh > 50.0 and pos.z > 40.0 and bool(st.get("on_track", false))

	# Gamepad steering assist at speed: full stick is eased by the speed-sensitive lock.
	car.set_steer_assist(true)
	for i in 3:
		car.set_controls_analog(1.0, 0.3, 0.0)
		car.advance(TICK)
	var assisted: Dictionary = car.get_state()
	car.set_steer_assist(false)
	for i in 3:
		car.set_controls_analog(1.0, 0.3, 0.0)
		car.advance(TICK)
	var unassisted: Dictionary = car.get_state()
	car.set_steer_assist(true)
	print("ASSIST speed=%.1f assisted_steer=%.3f unassisted_steer=%.3f" % [asphalt_kmh, float(assisted.get("steer", 0.0)), float(unassisted.get("steer", 0.0))])
	ok = ok and bool(assisted.get("assist", false)) and float(assisted.get("steer", 1.0)) < 0.85 and absf(float(unassisted.get("steer", 0.0)) - 1.0) < 0.01

	# Brake to a stop: speed must come back down.
	for i in 300:
		car.set_controls(0.0, 0.0, 1.0)
		car.advance(TICK)
	var stopped := float(car.get_state().get("speed_kmh", 0.0))
	print("BRAKE speed_kmh=%.2f" % stopped)
	ok = ok and stopped < 5.0

	# Analog pad steering (set_controls_analog): full right from rest must turn the car right
	# (facing +Z, right is -X) and accelerate.
	var before: Vector3 = car.get_state().get("position", Vector3.ZERO)
	for i in 90:
		car.set_controls_analog(1.0, 0.6, 0.0)
		car.advance(TICK)
	var after: Vector3 = car.get_state().get("position", Vector3.ZERO)
	var analog_kmh := float(car.get_state().get("speed_kmh", 0.0))
	print("ANALOG speed_kmh=%.1f dx=%.2f" % [analog_kmh, after.x - before.x])
	ok = ok and analog_kmh > 5.0 and after.x < before.x - 0.3
	car.queue_free()

	# --- 2) The real oval: start on the grass inside the ring, same throttle. ---
	var grass = _spawn(model, data, 55.0, 35.0, 5.0, Vector3(0.0, 0.0, 0.0), 0.0)
	if grass == null:
		return 1
	for i in 360:
		grass.set_controls(0.0, 1.0, 0.0)
		grass.advance(TICK)
	var gs: Dictionary = grass.get_state()
	var grass_kmh := float(gs.get("speed_kmh", 0.0))
	print("GRASS speed_kmh=%.1f on_track=%s" % [grass_kmh, str(gs.get("on_track", true))])
	# AC's [GRASS] surface (grip 0.6) must actually be read by the tyres: slower launch.
	ok = ok and not bool(gs.get("on_track", true)) and grass_kmh < asphalt_kmh * 0.92
	grass.queue_free()

	print("TEST_OK" if ok else "TEST_FAIL")
	return 0 if ok else 1

func _find_data(model: String) -> String:
	var direct := OS.get_environment("RUSTYAC_CAR_DATA")
	if direct != "":
		return direct
	var local := ProjectSettings.globalize_path("res://car_data/%s/data" % model)
	if DirAccess.dir_exists_absolute(local) or FileAccess.file_exists(local.get_base_dir().path_join("data.acd")):
		return local
	var roots := PackedStringArray()
	var env_root := OS.get_environment("AC_ROOT")
	if env_root != "":
		roots.append(env_root)
	for sd in ["C:/Program Files (x86)/Steam", "C:/Program Files/Steam", "D:/Steam", "E:/Steam", "F:/Steam", "G:/Steam"]:
		var vdf := String(sd).path_join("steamapps/libraryfolders.vdf")
		if FileAccess.file_exists(vdf):
			var re := RegEx.new()
			re.compile("\"path\"\\s+\"([^\"]+)\"")
			for m in re.search_all(FileAccess.get_file_as_string(vdf)):
				roots.append(String(m.get_string(1).replace("\\\\", "/")).path_join("steamapps/common/assettocorsa"))
		roots.append(String(sd).path_join("steamapps/common/assettocorsa"))
	for root in roots:
		var car_dir := String(root).path_join("content/cars").path_join(model)
		if DirAccess.dir_exists_absolute(car_dir.path_join("data")) or FileAccess.file_exists(car_dir.path_join("data.acd")):
			return car_dir.path_join("data")
	return ""
