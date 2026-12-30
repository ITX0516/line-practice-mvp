extends SceneTree
## Regression: importing the bundled 911 must keep drawable steering geometry and a
## proper rotation. No external AC install, window, or controller is needed.

func _initialize() -> void:
	var bridge: Node = ClassDB.instantiate("RustyACCar")
	root.add_child(bridge)
	var data: String = ProjectSettings.globalize_path("res://car_data/ks_porsche_911_gt3_r_2016/data")
	var error: String = str(bridge.load_car(data, 55.0, 35.0, 5.0))
	if not error.is_empty():
		push_error(error)
		quit(1)
		return
	var model: Node3D = Node3D.new()
	root.add_child(model)
	var tris: int = int(bridge.build_car_kn5_visual(model))
	var wheels: Array[Node] = []
	_find_steering(model, wheels)
	var ok: bool = tris > 250000 and not wheels.is_empty()
	for wheel: Node3D in wheels:
		var meshes: Array[MeshInstance3D] = []
		_collect_meshes(wheel, meshes)
		var determinant: float = wheel.transform.basis.determinant()
		print("STEERING name=%s meshes=%d determinant=%.3f" % [wheel.name, meshes.size(), determinant])
		ok = ok and not meshes.is_empty() and is_equal_approx(determinant, 1.0)
		for mesh: MeshInstance3D in meshes:
			ok = ok and mesh.mesh != null and mesh.material_override != null
	print("VISUAL_IMPORT_OK" if ok else "VISUAL_IMPORT_FAIL")
	quit(0 if ok else 1)

func _find_steering(node: Node, out: Array[Node]) -> void:
	for child: Node in node.get_children():
		if str(child.get_meta("ac_part", "")) == "steering" or str(child.name).to_lower().contains("steer"):
			out.append(child)
		else:
			_find_steering(child, out)

func _collect_meshes(node: Node, out: Array[MeshInstance3D]) -> void:
	if node is MeshInstance3D:
		out.append(node)
	for child: Node in node.get_children():
		_collect_meshes(child, out)
