extends SceneTree
## Exercise the actual pack loader with a cutout texture and explicit material modes.

const Cache := preload("res://scripts/bundled_cache.gd")

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var name: String = "material_regression_%d" % Time.get_ticks_usec()
	var folder: String = "user://track_data/" + name
	DirAccess.make_dir_recursive_absolute(folder)
	var mesh_file: FileAccess = FileAccess.open(folder.path_join("triangle.bin"), FileAccess.WRITE)
	mesh_file.store_buffer("LPM1".to_ascii_buffer())
	mesh_file.store_32(3)
	mesh_file.store_32(3)
	mesh_file.store_buffer(PackedFloat32Array([0, 0, 0, 1, 0, 0, 0, 1, 0]).to_byte_array())
	mesh_file.store_buffer(PackedFloat32Array([0, 0, 1, 0, 0, 1, 0, 0, 1]).to_byte_array())
	mesh_file.store_buffer(PackedFloat32Array([0, 0, 1, 0, 0, 1]).to_byte_array())
	mesh_file.store_buffer(PackedInt32Array([0, 1, 2]).to_byte_array())
	mesh_file.close()
	var image: Image = Image.create(2, 2, false, Image.FORMAT_RGBA8)
	image.fill(Color.WHITE)
	image.set_pixel(0, 0, Color(1, 1, 1, 0))
	image.save_png(folder.path_join("cutout.tex"))
	var bridge: Node = ClassDB.instantiate("RustyACCar")
	root.add_child(bridge)
	var controller_script: GDScript = load("res://scripts/car_controller.gd")
	var controller: Node3D = controller_script.new()
	controller._physics = bridge
	var ok: bool = true
	for mode: int in [BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR, BaseMaterial3D.TRANSPARENCY_DISABLED, BaseMaterial3D.TRANSPARENCY_ALPHA, -1]:
		var config: ConfigFile = ConfigFile.new()
		config.set_value("info", "count", 1)
		config.set_value("mesh_0", "file", "triangle.bin")
		config.set_value("mesh_0", "tex", "cutout.tex")
		config.set_value("mesh_0", "alpha_scissor_threshold", 0.37)
		if mode >= 0:
			config.set_value("mesh_0", "transparency", mode)
		config.save(folder.path_join("manifest.cfg"))
		var holder: Node3D = Node3D.new()
		root.add_child(holder)
		var tris: int = int(await controller.build_track_pack_visual(holder, name))
		var expected: int = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR if mode < 0 else mode
		if tris != 1 or holder.get_child_count() != 1:
			ok = false
		else:
			var material: BaseMaterial3D = (holder.get_child(0) as MeshInstance3D).material_override
			var passed: bool = material.transparency == expected
			if mode == BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR:
				passed = passed and is_equal_approx(material.alpha_scissor_threshold, 0.37)
			print("PACK_MODE requested=%d actual=%d expected=%d" % [mode, material.transparency, expected])
			ok = passed and ok
		holder.free()
	# A failed second mesh must not leave a partial pack over the fallback geometry.
	var broken: FileAccess = FileAccess.open(folder.path_join("broken.bin"), FileAccess.WRITE)
	broken.store_string("bad")
	broken.close()
	var invalid: ConfigFile = ConfigFile.new()
	invalid.set_value("info", "count", 2)
	invalid.set_value("mesh_0", "file", "triangle.bin")
	invalid.set_value("mesh_1", "file", "broken.bin")
	invalid.save(folder.path_join("manifest.cfg"))
	var partial: Node3D = Node3D.new()
	root.add_child(partial)
	var failed: int = int(await controller.build_track_pack_visual(partial, name))
	ok = failed == 0 and partial.get_child_count() == 0 and ok
	partial.free()
	controller.free()
	Cache._remove_owned_tree(folder)
	print("PACK_MATERIALS_OK" if ok else "PACK_MATERIALS_FAIL")
	quit(0 if ok else 1)
