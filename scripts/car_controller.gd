extends Node3D
## rustyAC Vanilla physics wrapper: Assetto Corsa's own car physics (1:1 port, 333.33 Hz).
##
## The physics runs in the Rust GDExtension node `Physics` (class RustyACCar, see
## addons/rustyac_physics and native/rustyac_bridge). Godot only renders, reads touch /
## keyboard input, and keeps its default 60 Hz physics tick: every tick this script hands
## `delta` to the extension, which runs as many 3 ms AC steps as fit in an accumulator.
##
## The car's AC data (car.ini, tyres.ini, drivetrain.ini, ...) is read from the user's own
## Assetto Corsa install (or a data folder given by RUSTYAC_CAR_DATA). It is never bundled
## with this project.

## AC physics step, s.
const STEP_S := 0.003

@export var car_model: String = "ks_toyota_gt86"
@export var spawn_position: Vector3 = Vector3(55.0, 0.0, 0.0)
@export var spawn_yaw: float = PI
## Asphalt ring of the flat ground: keep in sync with scripts/track_builder.gd
## (ellipse radii and half of track_width). Off the ring the surface is grass.
@export var track_radius_x: float = 55.0
@export var track_radius_z: float = 35.0
@export var track_half_width: float = 5.0

var _physics
var _loaded: bool = false
var _load_error: String = ""
var _data_path: String = ""
var _model: String = ""
var _steer: float = 0.0
var _throttle: float = 0.0
var _brake: float = 0.0
var _steps_last_tick: int = 0
var _steps_total: int = 0

func _ready() -> void:
	_physics = get_node_or_null("Physics")
	if _physics == null:
		_load_error = "缺少 Physics 节点（RustyACCar 扩展未加载）"
		push_error(_load_error)
		return
	_model = _requested_model()
	_data_path = _resolve_car_data(_model)
	if _data_path == "":
		_load_error = "找不到 Assetto Corsa 车辆数据：%s（设置 RUSTYAC_CAR_DATA 指向 data 文件夹，或 AC_ROOT 指向 AC 安装目录）" % _model
		push_warning(_load_error)
		return
	_loaded = _load_car()

func _load_car() -> bool:
	var err := str(_physics.load_car(_data_path, track_radius_x, track_radius_z, track_half_width))
	if err != "":
		_load_error = err
		push_error("rustyAC 加载失败：" + err)
		return false
	_physics.reset_car(spawn_position, spawn_yaw)
	_steps_total = int(_physics.get_step_count())
	_steps_last_tick = 0
	return true

func _physics_process(delta: float) -> void:
	# Keyboard fallback for desktop testing (arrow keys).
	var k_throttle: float = Input.get_action_strength("ui_up")
	var k_brake: float = Input.get_action_strength("ui_down")
	var k_steer: float = Input.get_axis("ui_left", "ui_right")
	var th: float = maxf(_throttle, k_throttle)
	var br: float = maxf(_brake, k_brake)
	var st: float = _steer
	if absf(k_steer) > 0.01:
		st = k_steer
	if not _loaded:
		return
	_physics.set_controls(st, th, br)
	_steps_last_tick = int(_physics.advance(delta))
	_steps_total += _steps_last_tick

func _process(_delta: float) -> void:
	if _loaded:
		# Pose interpolated between the last two 3 ms physics steps.
		global_transform = _physics.sample_transform()

## Touch controls (steer -1..1, throttle 0..1, brake 0..1).
func set_controls(steer: float, throttle: float, brake: float) -> void:
	_steer = clampf(steer, -1.0, 1.0)
	_throttle = clampf(throttle, 0.0, 1.0)
	_brake = clampf(brake, 0.0, 1.0)

func reset_car() -> void:
	if _loaded:
		_physics.reset_car(spawn_position, spawn_yaw)
		_steps_total = int(_physics.get_step_count())
		_steps_last_tick = 0

func is_loaded() -> bool:
	return _loaded

func get_speed_kmh() -> float:
	if not _loaded:
		return 0.0
	return float(_physics.get_state().get("speed_kmh", 0.0))

## Text for the HUD: physics status, step counts, gear and rpm.
func get_hud_text() -> String:
	if not _loaded:
		return "物理: rustyAC 未加载\n" + _load_error
	var s: Dictionary = _physics.get_state()
	var gear_raw := int(s.get("gear", 1))
	var gear_txt := "R" if gear_raw == 0 else ("N" if gear_raw == 1 else str(gear_raw - 1))
	var on_track: bool = bool(s.get("on_track", true))
	return "物理: rustyAC Vanilla (AC 1:1) · 333.33 Hz · 本帧 %d 步 · 累计 %d 步\n车辆 %s · 档位 %s · %d rpm%s" % [
		_steps_last_tick, _steps_total, _model, gear_txt, int(s.get("rpm", 0.0)),
		"" if on_track else " · 草地(低抓地)",
	]

func _requested_model() -> String:
	for arg in OS.get_cmdline_args():
		if arg.begins_with("--car="):
			return arg.substr(6)
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--car="):
			return arg.substr(6)
	var env_model := OS.get_environment("RUSTYAC_CAR")
	if env_model != "":
		return env_model
	return car_model

## A data folder holding car.ini (or a car folder with data.acd / data).
func _resolve_car_data(model: String) -> String:
	var direct := OS.get_environment("RUSTYAC_CAR_DATA")
	if direct != "":
		return direct
	# Optional local copy (git-ignored): res://car_data/<model>/data
	var local := ProjectSettings.globalize_path("res://car_data/%s/data" % model)
	if DirAccess.dir_exists_absolute(local):
		return local
	for root in _ac_roots():
		var car_dir := String(root).path_join("content/cars").path_join(model)
		var data_dir := car_dir.path_join("data")
		if DirAccess.dir_exists_absolute(data_dir) or FileAccess.file_exists(car_dir.path_join("data.acd")):
			return data_dir
	return ""

## Assetto Corsa install folders: AC_ROOT, then Steam libraries found in libraryfolders.vdf.
func _ac_roots() -> PackedStringArray:
	var roots := PackedStringArray()
	var env_root := OS.get_environment("AC_ROOT")
	if env_root != "":
		roots.append(env_root)
	var steam_dirs := [
		"C:/Program Files (x86)/Steam", "C:/Program Files/Steam",
		"D:/Steam", "E:/Steam", "F:/Steam", "G:/Steam",
	]
	var libs := PackedStringArray()
	for sd in steam_dirs:
		libs.append(sd)
		var vdf: String = String(sd).path_join("steamapps/libraryfolders.vdf")
		if FileAccess.file_exists(vdf):
			var text := FileAccess.get_file_as_string(vdf)
			var re := RegEx.new()
			re.compile("\"path\"\\s+\"([^\"]+)\"")
			for m in re.search_all(text):
				libs.append(m.get_string(1).replace("\\\\", "/"))
	for lib in libs:
		var ac := String(lib).path_join("steamapps/common/assettocorsa")
		if not roots.has(ac):
			roots.append(ac)
	return roots
