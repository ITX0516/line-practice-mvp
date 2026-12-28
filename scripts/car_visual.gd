extends Node3D
## Extremely low-poly car visual (boxes only). Parent should be the CharacterBody3D.

func _ready() -> void:
	_box(Vector3(1.6, 0.45, 3.2), Color(0.85, 0.12, 0.18), Vector3(0, 0.35, 0)) # body
	_box(Vector3(1.4, 0.35, 1.2), Color(0.2, 0.35, 0.7), Vector3(0, 0.75, -0.2)) # cabin
	_wheel(Vector3(-0.85, 0.22, 1.05))
	_wheel(Vector3(0.85, 0.22, 1.05))
	_wheel(Vector3(-0.85, 0.22, -1.05))
	_wheel(Vector3(0.85, 0.22, -1.05))

func _box(size: Vector3, color: Color, pos: Vector3) -> void:
	var mi := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = size
	mi.mesh = box
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mi.material_override = mat
	mi.position = pos
	add_child(mi)

func _wheel(pos: Vector3) -> void:
	_box(Vector3(0.35, 0.45, 0.55), Color(0.08, 0.08, 0.08), pos)
