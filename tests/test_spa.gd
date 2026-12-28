extends SceneTree
## Headless Spa test: loads the real AC track `spa` (physics meshes, surfaces, walls),
## puts the car on its grid slot, drives 6 s and builds the track's Godot visual meshes.
## Usage: godot --headless --path . -s tests/test_spa.gd -- [--track=<dir>] [--data=<dir>]

const TICK := 1.0 / 60.0

func _initialize() -> void:
	quit(_run())

func _run() -> int:
	var track_dir := "D:/steam/steamapps/common/assettocorsa/content/tracks/spa"
	var car_data := "D:/steam/steamapps/common/assettocorsa/content/cars/ks_toyota_gt86/data"
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--track="):
			track_dir = a.substr(8)
		if a.begins_with("--data="):
			car_data = a.substr(7)
	var car = ClassDB.instantiate("RustyACCar")
	root.add_child(car)
	var t0 := Time.get_ticks_msec()
	var err := str(car.load_track(track_dir, ""))
	print("TRACK_LOAD ms=%d err='%s'" % [Time.get_ticks_msec() - t0, err])
	if err != "":
		return 1
	var info: Dictionary = car.get_track_info()
	print("TRACK loaded=%s name=%s length=%.0fm spawn=%s yaw=%.2f" % [str(info.get("loaded", false)), str(info.get("name", "")), float(info.get("length", 0.0)), str(info.get("spawn_position", Vector3.ZERO)), float(info.get("spawn_yaw", 0.0))])
	err = str(car.load_car(car_data, 55.0, 35.0, 5.0))
	print("CAR_LOAD err='%s' total_ms=%d" % [err, Time.get_ticks_msec() - t0])
	if err != "":
		return 1
	car.reset_car(info.get("spawn_position", Vector3.ZERO), float(info.get("spawn_yaw", 0.0)))
	var t1 := Time.get_ticks_usec()
	for i in 60:
		car.set_controls(0.0, 0.0, 0.0)
		car.advance(TICK)
	var s0: Dictionary = car.get_state()
	print("START pos=%s speed=%.1f" % [str(s0.get("position", Vector3.ZERO)), float(s0.get("speed_kmh", 0.0))])
	for i in 360:
		car.set_controls(0.0, 0.7, 0.0)
		car.advance(TICK)
	var us := Time.get_ticks_usec() - t1
	var s1: Dictionary = car.get_state()
	var speed := float(s1.get("speed_kmh", 0.0))
	print("DRIVE pos=%s speed=%.1f gear=%d rpm=%d steps=%d" % [str(s1.get("position", Vector3.ZERO)), speed, int(s1.get("gear", 0)), int(s1.get("rpm", 0)), int(s1.get("steps", 0))])
	print("PERF us_per_step=%.1f" % (float(us) / 2220.0))
	var holder := Node3D.new()
	root.add_child(holder)
	var tv := Time.get_ticks_msec()
	var tris := int(car.build_track_visual(holder))
	print("VISUAL tris=%d surfaces=%d ms=%d" % [tris, holder.get_child_count(), Time.get_ticks_msec() - tv])
	var ok: bool = speed > 30.0 and tris > 100000
	print("SPA_OK" if ok else "SPA_FAIL")
	return 0 if ok else 1
