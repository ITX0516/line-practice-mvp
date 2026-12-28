extends SceneTree
## Headless end-to-end test: loads the real main scene, drives the Car node with full
## throttle and checks that the rustyAC physics moved it through Godot's node transform.
## Usage: godot --headless --fixed-fps 60 --path . -s tests/test_scene.gd

func _initialize() -> void:
	_run()

func _run() -> void:
	var scene: PackedScene = load("res://scenes/main.tscn")
	if scene == null:
		print("SCENE_FAIL cannot load main.tscn")
		quit(1)
		return
	var main := scene.instantiate()
	root.add_child(main)
	await process_frame
	await process_frame
	var car = main.get_node_or_null("Car")
	if car == null:
		print("SCENE_FAIL no Car node")
		quit(1)
		return
	if not car.is_loaded():
		print("SCENE_FAIL car not loaded: ", car.get_hud_text())
		quit(1)
		return
	var start: Vector3 = car.global_position
	car.set_controls(0.0, 1.0, 0.0)
	for i in 240:
		await physics_frame
	var pos: Vector3 = car.global_position
	var speed: float = car.get_speed_kmh()
	print("SCENE start=%s pos=%s speed_kmh=%.1f" % [start, pos, speed])
	print("SCENE hud: ", car.get_hud_text().replace("\n", " | "))
	var ok: bool = speed > 30.0 and pos.z > 15.0
	print("SCENE_OK" if ok else "SCENE_FAIL")
	quit(0 if ok else 1)
