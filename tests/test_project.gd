extends SceneTree
## Import/export can return success despite script errors; compile every owned script
## and both entry scenes explicitly, with autoloads available.

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var ok: bool = true
	for folder: String in ["res://scripts", "res://tools", "res://tests"]:
		var directory: DirAccess = DirAccess.open(folder)
		for file: String in directory.get_files():
			if file.ends_with(".gd"):
				var script: GDScript = load(folder.path_join(file))
				ok = script != null and script.can_instantiate() and ok
	for path: String in ["res://scenes/menu.tscn", "res://scenes/main.tscn"]:
		var scene: PackedScene = load(path)
		ok = scene != null and scene.can_instantiate() and ok
	print("PROJECT_OK" if ok else "PROJECT_FAIL")
	quit(0 if ok else 1)
