extends Node3D
## Builds an extremely low-poly closed oval track and barriers at runtime.

@export var radius_x: float = 55.0
@export var radius_z: float = 35.0
@export var track_width: float = 10.0
@export var segments: int = 48

func _ready() -> void:
	_build_ground()
	_build_track_ring()
	_build_center_grass()
	_build_barriers()
	_build_start_line()

func _make_box(size: Vector3, color: Color, pos: Vector3, parent: Node3D = self) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = size
	mi.mesh = box
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mi.material_override = mat
	mi.position = pos
	parent.add_child(mi)
	return mi

func _build_ground() -> void:
	_make_box(Vector3(160, 0.2, 120), Color(0.18, 0.45, 0.18), Vector3(0, -0.15, 0))

func _build_center_grass() -> void:
	# Approximate inner oval as a flat green box (visual only)
	_make_box(Vector3(radius_x * 1.2, 0.05, radius_z * 1.2), Color(0.15, 0.4, 0.15), Vector3(0, 0.02, 0))

func _build_track_ring() -> void:
	# Place overlapping asphalt boxes along an ellipse to form a closed ring
	for i in range(segments):
		var t := TAU * float(i) / float(segments)
		var x := cos(t) * radius_x
		var z := sin(t) * radius_z
		var tx := -sin(t) * radius_x
		var tz := cos(t) * radius_z
		var yaw := atan2(tx, tz)
		var mi := _make_box(Vector3(track_width, 0.12, 8.5), Color(0.22, 0.22, 0.24), Vector3(x, 0.05, z))
		mi.rotation.y = yaw
		# Static body for walls later — track surface is visual; car stays on y plane

func _build_barriers() -> void:
	for i in range(segments):
		var t := TAU * float(i) / float(segments)
		var nx := cos(t)
		var nz := sin(t)
		# Outer barrier
		var ox := nx * (radius_x + track_width * 0.55)
		var oz := nz * (radius_z + track_width * 0.55)
		var yaw := atan2(-sin(t) * radius_x, cos(t) * radius_z)
		var outer := _make_box(Vector3(0.6, 1.2, 7.5), Color(0.75, 0.15, 0.12), Vector3(ox, 0.6, oz))
		outer.rotation.y = yaw
		_add_wall(outer)
		# Inner barrier
		var ix := nx * (radius_x - track_width * 0.55)
		var iz := nz * (radius_z - track_width * 0.55)
		var inner := _make_box(Vector3(0.6, 1.0, 7.0), Color(0.85, 0.85, 0.2), Vector3(ix, 0.5, iz))
		inner.rotation.y = yaw
		_add_wall(inner)

func _add_wall(mi: MeshInstance3D) -> void:
	var body := StaticBody3D.new()
	var col := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = (mi.mesh as BoxMesh).size
	col.shape = shape
	body.add_child(col)
	mi.add_child(body)

func _build_start_line() -> void:
	var mi := _make_box(Vector3(track_width, 0.14, 1.2), Color(0.95, 0.95, 0.95), Vector3(radius_x, 0.08, 0))
	mi.rotation.y = PI * 0.5
