extends SceneTree
## Headless smoke test for the rustyAC bridge GDExtension (desktop).
## Usage:
##   godot --headless --path . -s tests/test_rustyac.gd -- --car=ks_toyota_gt86
## Needs Assetto Corsa car data: RUSTYAC_CAR_DATA (a data folder), or AC_ROOT / a Steam
## install with content/cars/<model>/data.acd.

const TICK := 1.0 / 60.0

func _initialize() -> void:
	quit(_run())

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
	var car = ClassDB.instantiate("RustyACCar")
	root.add_child(car)

	var err := str(car.load_car(data))
	if err != "":
		print("TEST_FAIL load_car: ", err)
		return 1
	car.reset_car(Vector3(55.0, 0.0, 0.0), PI)
	var steps0 := int(car.get_step_count())
	print("LOADED model=%s data=%s steps_after_spawn=%d" % [model, data, steps0])

	# 1) One second of 60 Hz ticks, no input: 333 (or 334) AC steps of 3 ms each.
	for i in 60:
		car.set_controls(0.0, 0.0, 0.0)
		car.advance(TICK)
	var steps1 := int(car.get_step_count()) - steps0
	print("ONE_SECOND_STEPS ", steps1)
	var ok := steps1 == 333 or steps1 == 334

	# 2) Full throttle for 6 seconds: the car must accelerate and drive forward (+Z here).
	var t0 := Time.get_ticks_usec()
	for i in 360:
		car.set_controls(0.0, 1.0, 0.0)
		car.advance(TICK)
	var us := Time.get_ticks_usec() - t0
	var steps2 := int(car.get_step_count()) - steps0 - steps1
	var st: Dictionary = car.get_state()
	var pos: Vector3 = st.get("position", Vector3.ZERO)
	var speed := float(st.get("speed_kmh", 0.0))
	print("ACCEL speed_kmh=%.1f pos=(%.2f, %.2f, %.2f) gear=%d rpm=%d steps=%d" % [speed, pos.x, pos.y, pos.z, int(st.get("gear", 0)), int(st.get("rpm", 0)), steps2])
	print("PERF steps=%d wall_us=%d us_per_step=%.2f" % [steps2, us, float(us) / float(maxi(steps2, 1))])
	ok = ok and speed > 50.0 and pos.z > 40.0

	# 3) Brake to a stop: speed must come back down.
	for i in 300:
		car.set_controls(0.0, 0.0, 1.0)
		car.advance(TICK)
	var stopped := float(car.get_state().get("speed_kmh", 0.0))
	print("BRAKE speed_kmh=%.2f" % stopped)
	ok = ok and stopped < 5.0

	print("TEST_OK" if ok else "TEST_FAIL")
	return 0 if ok else 1

func _find_data(model: String) -> String:
	var direct := OS.get_environment("RUSTYAC_CAR_DATA")
	if direct != "":
		return direct
	var local := ProjectSettings.globalize_path("res://car_data/%s/data" % model)
	if DirAccess.dir_exists_absolute(local):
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
