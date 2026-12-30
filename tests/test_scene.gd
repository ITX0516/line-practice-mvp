extends SceneTree
## Headless end-to-end test: loads the real main scene, drives the Car node around the
## oval with a tiny pure-pursuit steering helper (throttle + steer through the same
## set_controls() the touch buttons use) and checks that the rustyAC physics moved the
## node, kept it on the asphalt and updated the HUD.
## Usage: godot --headless --fixed-fps 60 --path . -s tests/test_scene.gd

const RX := 55.0
const RZ := 35.0

func _initialize() -> void:
	_run()

func _yaw_of(car) -> float:
	var f: Vector3 = -car.global_transform.basis.z
	return atan2(-f.x, -f.z)

func _run() -> void:
	var scene: PackedScene = load("res://scenes/main.tscn")
	if scene == null:
		print("SCENE_FAIL cannot load main.tscn")
		quit(1)
		return
	var main := scene.instantiate()
	root.add_child(main)
	var car = main.get_node_or_null("Car")
	if car == null:
		print("SCENE_FAIL no Car node")
		quit(1)
		return
	# The main scene loads the car behind a loading screen (staged, yields between steps).
	for i in 1200:
		await process_frame
		if car.is_loaded():
			break
	if not car.is_loaded():
		print("SCENE_FAIL car not loaded: ", car.get_hud_text())
		quit(1)
		return
	var start: Vector3 = car.global_position
	var travelled := 0.0
	var prev: Vector3 = start
	var off_track_ticks := 0
	for i in 600:
		var p: Vector3 = car.global_position
		var theta := atan2(p.z / RZ, p.x / RX)
		var local_r := sqrt(pow(RX * sin(theta), 2) + pow(RZ * cos(theta), 2))
		var ahead := theta + 14.0 / maxf(local_r, 1.0)
		var target := Vector3(cos(ahead) * RX, 0.0, sin(ahead) * RZ)
		var to: Vector3 = target - p
		var desired := atan2(-to.x, -to.z)
		var err := wrapf(desired - _yaw_of(car), -PI, PI)
		var steer := clampf(-err * 2.5, -1.0, 1.0)
		car.set_controls(steer, 0.45, 0.0)
		await physics_frame
		var now: Vector3 = car.global_position
		travelled += now.distance_to(prev)
		prev = now
		if car.get_hud_text().contains("草地"):
			off_track_ticks += 1
	var pos: Vector3 = car.global_position
	var speed: float = car.get_speed_kmh()
	print("SCENE start=%s pos=%s travelled=%.1f speed_kmh=%.1f off_track_ticks=%d" % [start, pos, travelled, speed, off_track_ticks])
	print("SCENE hud: ", car.get_hud_text().replace("\n", " | "))
	var ok: bool = travelled > 60.0 and speed > 35.0 and off_track_ticks < 60
	print("SCENE_OK" if ok else "SCENE_FAIL")
	var engine_audio: Node = main.get("_audio")
	engine_audio.shutdown()
	await process_frame
	main.queue_free()
	await process_frame
	# --fixed-fps advances simulation faster than the audio mixer thread. Allow one
	# real mixer buffer to retire the stopped Ogg playback before ending the process.
	var audio_deadline: int = Time.get_ticks_msec() + 150
	while Time.get_ticks_msec() < audio_deadline:
		OS.delay_usec(1000)
		await process_frame
	quit(0 if ok else 1)
