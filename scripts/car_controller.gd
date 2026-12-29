extends Node3D
## rustyAC Vanilla physics wrapper: Assetto Corsa's own car physics (1:1 port, 333.33 Hz).
##
## The physics runs in the Rust GDExtension node `Physics` (class RustyACCar, see
## addons/rustyac_physics and native/rustyac_bridge). Godot only renders, reads touch /
## keyboard / gamepad input, and keeps its default 60 Hz physics tick: every tick this
## script hands `delta` to the extension, which runs as many 3 ms AC steps as fit in an
## accumulator.
##
## Ground: if an Assetto Corsa track folder is found (auto: the AC install's
## `content/tracks/spa`, or RUSTYAC_TRACK / `track_folder`), the car drives on rustyAC's
## real `Track` (physics meshes, kerbs, grass, walls) and the track's meshes are shown in
## Godot; otherwise on the flat oval ground (same ellipse as `scripts/track_builder.gd`).
##
## Input: `scripts/controls.gd` (AC default keys + Xbox/PS4 pad, linear pad axes, all
## rebindable and saved to user://controls.cfg); the on-screen touch buttons still work.
##
## The car's AC data (car.ini, tyres.ini, drivetrain.ini, ...) is read from the user's own
## Assetto Corsa install, RUSTYAC_CAR_DATA, or the data.acd picked into user://car_data/.

## AC physics step, s.
const STEP_S := 0.003
## Files of the bundled Spa pack (res://track_data/spa/... in the APK, spa_pack.zip in the
## source tree). Used as a fallback when the PCK directory listing is unavailable.
const SPA_PACK_FILES: Array[String] = [
	"3.kn5", "ai/fast_lane.ai", "ai/pit_lane.ai", "models.ini", "spa_helpers.kn5",
	"data/Udown10m_soft.csv", "data/Udownleft10x10m_soft.csv", "data/ai_hints.ini",
	"data/audio_sources.ini", "data/camera_facing.ini", "data/cameras.ini", "data/cameras_1.ini",
	"data/cameras_2.ini", "data/cameras_start.ini", "data/crew.ini", "data/down1m_soft.csv",
	"data/down2_5m_soft.csv", "data/down5m_soft.csv", "data/down_up_down_10mx1m_mid.csv",
	"data/downleftstay10x5m_soft.csv", "data/drs_zones.ini", "data/groove.ini",
	"data/ideal_line.ai", "data/left10m_mid.csv", "data/left10m_soft.csv", "data/left5m_soft.csv",
	"data/lighting.ini", "data/map.ini", "data/min_follow.csv", "data/min_follow_curva.csv",
	"data/overlays.ini", "data/sections.ini", "data/startinglights.ini", "data/surfaces.ini",
	"data/up1m_soft.csv", "data/up2_5m_soft.csv", "data/up5m_soft.csv", "data/vill_follow.csv",
]
const Gamepad := preload("res://scripts/gamepad.gd")
const Controls := preload("res://scripts/controls.gd")

@export var car_model: String = "ks_porsche_911_gt3_r_2016"
## Flat-ground spawn (used when no AC track is loaded; the real track gives its own grid slot).
@export var spawn_position: Vector3 = Vector3(55.0, 0.0, 0.0)
@export var spawn_yaw: float = PI
## Track to load: "" = auto (RUSTYAC_TRACK, else the AC install's content/tracks/spa).
@export var track_folder: String = ""
@export var track_layout: String = ""
@export var use_track: bool = true
## Asphalt ring of the flat ground: keep in sync with scripts/track_builder.gd
## (ellipse radii and half of track_width). Off the ring the surface is grass.
@export var track_radius_x: float = 55.0
@export var track_radius_z: float = 35.0
@export var track_half_width: float = 5.0

var _physics
var _pad
var controls
var _loaded: bool = false
var _load_error: String = ""
var _data_path: String = ""
var _model: String = ""
var _track_loaded: bool = false
var _track_name: String = ""
var _track_length: float = 0.0
var _spawn_pos: Vector3 = Vector3.ZERO
var _spawn_yaw: float = 0.0
var _steer: float = 0.0
var _throttle: float = 0.0
var _brake: float = 0.0
var _steps_last_tick: int = 0
var _steps_total: int = 0
var _file_dialog: FileDialog
var _camera_edge: bool = false
var _model_visual: bool = false
## Touch layer (scripts/ios_controls.gd): raw wheel / pedal values + one-shot gear shifts.
var _has_touch_ui: bool = false
var _touch_steer: float = 0.0
var _touch_throttle: float = 0.0
var _touch_brake: float = 0.0
var _touch_handbrake: float = 0.0
var _touch_gear_up: bool = false
var _touch_gear_dn: bool = false

func _ready() -> void:
	_pad = Gamepad.new()
	controls = Controls.new()
	controls.load_file()
	controls.changed.connect(_apply_controls)
	# Choices from the main menu (autoload "Game"), when present.
	if Engine.has_singleton("Game") or get_node_or_null("/root/Game") != null:
		var game := get_node_or_null("/root/Game")
		if game.car_model != "":
			car_model = game.car_model
		if game.track_mode == "oval":
			use_track = false
		if game.difficulty >= 0 and game.difficulty != controls.difficulty:
			controls.apply_difficulty(game.difficulty)
	_spawn_pos = spawn_position
	_spawn_yaw = spawn_yaw
	_physics = get_node_or_null("Physics")
	if _physics == null:
		_load_error = "缺少 Physics 节点（RustyACCar 扩展未加载）"
		Log.info("physics node missing (RustyACCar extension not loaded)")
		push_error(_load_error)
		return
	# The heavy work (unpacking / loading the track, loading the car) is done by
	# `load_physics()`, called by main.gd behind its loading screen.

func _stage(on_stage: Callable, text: String, progress: float = -1.0) -> void:
	if on_stage.is_valid():
		on_stage.call(text, progress)

## Loads the track physics and the car (staged, yields between steps so the loading screen
## can draw). Called once by main.gd after the scene is in the tree.
func load_physics(on_stage: Callable = Callable()) -> void:
	if _physics == null:
		return
	var t_all := Time.get_ticks_msec()
	_apply_controls()
	if use_track and not _has_flag("--no-track"):
		await _load_track_staged(on_stage)
	_apply_controls()
	_model = _requested_model()
	_stage(on_stage, "读取车辆数据 %s…" % _model)
	await get_tree().process_frame
	var t_data := Time.get_ticks_msec()
	_data_path = _resolve_car_data(_model)
	if _data_path == "":
		_load_error = "找不到 Assetto Corsa 车辆数据：%s\n请把 AC 的 data.acd 拷到手机，点『选择 data.acd』；桌面上也可设置 RUSTYAC_CAR_DATA 或 AC_ROOT" % _model
		Log.info("car data missing for " + _model)
		push_warning(_load_error)
		return
	Log.info("car data: %s (resolved in %d ms)" % [_data_path, Time.get_ticks_msec() - t_data])
	_stage(on_stage, "载入车辆物理…")
	await get_tree().process_frame
	_loaded = _load_car()
	Log.info("load_physics done in %d ms (car loaded=%s, track=%s)" % [Time.get_ticks_msec() - t_all, str(_loaded), str(_track_loaded)])

func _apply_controls() -> void:
	if _physics != null and _physics.has_method("set_auto_gearbox"):
		_physics.set_auto_gearbox(controls.auto_gearbox)
	if _physics != null and _physics.has_method("set_steer_assist"):
		_physics.set_steer_assist(controls.pad_assist)
	if _physics != null and _physics.has_method("set_steer_sensitivity"):
		# AC's 转向灵敏度 31 % -> k = 0.031: full stick at speed v gives 1/(1 + v*k) of lock.
		_physics.set_steer_sensitivity(controls.steer_sensitivity * 0.10)
	if _physics != null and _physics.has_method("set_driving_assists"):
		var aids: Array = controls.driving_assists()
		_physics.set_driving_assists(int(aids[0]), int(aids[1]), float(aids[2]))

func _load_track_staged(on_stage: Callable) -> void:
	var folder: String = await _resolve_track_folder_staged(on_stage)
	if folder == "":
		Log.info("track: none found, using oval ground")
		return
	_stage(on_stage, "载入赛道物理…")
	await get_tree().process_frame
	var t0 := Time.get_ticks_msec()
	var err := str(_physics.load_track(folder, track_layout))
	Log.info("load_track('%s') err='%s' in %d ms" % [folder, err, Time.get_ticks_msec() - t0])
	if err != "":
		push_warning("rustyAC 赛道加载失败，改用椭圆地面：" + err)
		return
	var info: Dictionary = _physics.get_track_info()
	_track_loaded = bool(info.get("loaded", false))
	_track_name = str(info.get("name", ""))
	_track_length = float(info.get("length", 0.0))
	if bool(info.get("has_spawn", false)):
		_spawn_pos = info.get("spawn_position", spawn_position)
		_spawn_yaw = float(info.get("spawn_yaw", spawn_yaw))
	Log.info("track ready: name=%s length=%.0f m spawn=%s yaw=%.2f report=%s" % [
		_track_name, _track_length, str(_spawn_pos), _spawn_yaw, str(info.get("load_report", "")),
	])

func _resolve_track_folder_staged(on_stage: Callable) -> String:
	if track_folder != "":
		return track_folder
	for arg in OS.get_cmdline_args() + OS.get_cmdline_user_args():
		if arg.begins_with("--track="):
			return arg.substr(8)
	var env_track := OS.get_environment("RUSTYAC_TRACK")
	if env_track != "":
		return env_track
	# The bundled Spa pack first: the same data the phone uses (prebuilt AI grid, fast load),
	# so desktop and phone show and drive exactly the same track. `--kn5-visual` on desktop
	# wants the full AC visual kn5 files, which only the AC install has.
	var args: PackedStringArray = OS.get_cmdline_args() + OS.get_cmdline_user_args()
	var want_kn5: bool = ("--kn5-visual" in args) and not OS.has_feature("mobile")
	if not want_kn5:
		var bundled := await _prepare_bundled_track("spa", on_stage)
		if bundled != "":
			Log.info("track: bundled pack " + bundled)
			return bundled
	for root in _ac_roots():
		var folder := String(root).path_join("content/tracks/spa")
		if DirAccess.dir_exists_absolute(folder):
			Log.info("track: AC install " + folder)
			return folder
	if want_kn5:
		return await _prepare_bundled_track("spa", on_stage)
	return ""

## The track pack bundled in the APK / PCK. Two forms:
##  * `res://track_data/<name>/...` unpacked files (the APK build; copied sequentially, fast);
##  * `res://track_data/<name>_pack.zip` (source checkout / desktop; extracted with ZIPReader).
## Either way the files are copied to user://track_data/<name>/ once (the PCK is not a real
## file system for rustyAC) and a `.ready` marker skips the copy on later launches.
func _prepare_bundled_track(track_name: String, on_stage: Callable = Callable()) -> String:
	var dir := "user://track_data/%s" % track_name
	var marker := dir.path_join(".ready")
	if FileAccess.file_exists(marker):
		return ProjectSettings.globalize_path(dir)
	var t0 := Time.get_ticks_msec()
	var res_dir := "res://track_data/%s" % track_name
	if DirAccess.dir_exists_absolute(res_dir) or FileAccess.file_exists(res_dir.path_join("3.kn5")):
		DirAccess.make_dir_recursive_absolute(dir)
		var files: Array[String] = []
		_collect_files(res_dir, "", files)
		if files.is_empty() and FileAccess.file_exists(res_dir.path_join("3.kn5")):
			# The PCK directory listing can be unavailable on Android: use the known list.
			for rel in SPA_PACK_FILES:
				if track_name == "spa":
					files.append(rel)
		if files.is_empty():
			push_warning("track pack: no files found in " + res_dir)
			return ""
		var total_bytes := 0
		for rel in files:
			var probe := FileAccess.open(res_dir.path_join(rel), FileAccess.READ)
			if probe != null:
				total_bytes += probe.get_length()
				probe.close()
		var done_bytes := 0
		var done := 0
		var last_yield := Time.get_ticks_msec()
		_stage(on_stage, "解压赛道 0%…", 0.0)
		for rel in files:
			var src_path := res_dir.path_join(rel)
			var dst_path := dir.path_join(rel)
			DirAccess.make_dir_recursive_absolute(dst_path.get_base_dir())
			var src := FileAccess.open(src_path, FileAccess.READ)
			if src == null:
				push_warning("track pack: cannot read " + src_path)
				return ""
			var bytes := src.get_buffer(src.get_length())
			src.close()
			var out := FileAccess.open(dst_path, FileAccess.WRITE)
			if out == null:
				push_warning("track pack: cannot write " + dst_path)
				return ""
			out.store_buffer(bytes)
			out.close()
			done_bytes += bytes.size()
			done += 1
			if Time.get_ticks_msec() - last_yield > 80:
				var frac := float(done_bytes) / maxf(float(total_bytes), 1.0)
				_stage(on_stage, "解压赛道 %d%%…" % int(frac * 100.0), frac)
				await get_tree().process_frame
				last_yield = Time.get_ticks_msec()
		_mark_ready(marker)
		Log.info("track pack: copied %d files, %.1f MB in %d ms -> %s" % [
			files.size(), float(total_bytes) / 1048576.0, Time.get_ticks_msec() - t0, ProjectSettings.globalize_path(dir),
		])
		return ProjectSettings.globalize_path(dir)
	var pack := "res://track_data/%s_pack.zip" % track_name
	if not FileAccess.file_exists(pack):
		return ""
	var zip := ZIPReader.new()
	# ZIPReader reads through FileAccess, so a pack inside the PCK (res://) works.
	if zip.open(pack) != OK:
		push_warning("track pack: cannot open " + pack)
		return ""
	var entries := zip.get_files()
	var total := 0
	for entry in entries:
		if not entry.ends_with("/"):
			total += 1
	var n := 0
	_stage(on_stage, "解压赛道 0%…", 0.0)
	for entry in entries:
		if entry.ends_with("/"):
			continue
		var dst_path := dir.path_join(entry)
		DirAccess.make_dir_recursive_absolute(dst_path.get_base_dir())
		var data := zip.read_file(entry)
		var out := FileAccess.open(dst_path, FileAccess.WRITE)
		if out == null:
			push_warning("track pack: cannot write " + dst_path)
			return ""
		out.store_buffer(data)
		out.close()
		n += 1
		var frac := float(n) / maxf(float(total), 1.0)
		_stage(on_stage, "解压赛道 %d%%…" % int(frac * 100.0), frac)
		await get_tree().process_frame
	zip.close()
	_mark_ready(marker)
	Log.info("track pack: extracted zip (%d files) in %d ms -> %s" % [n, Time.get_ticks_msec() - t0, ProjectSettings.globalize_path(dir)])
	return ProjectSettings.globalize_path(dir)

func _mark_ready(marker: String) -> void:
	var m := FileAccess.open(marker, FileAccess.WRITE)
	if m != null:
		m.store_string("ok")
		m.close()

func _collect_files(root: String, rel: String, out: Array[String]) -> void:
	var dir_path := root if rel == "" else root.path_join(rel)
	var d := DirAccess.open(dir_path)
	if d == null:
		return
	for f in d.get_files():
		out.append(f if rel == "" else rel.path_join(f))
	for sub in d.get_directories():
		_collect_files(root, sub if rel == "" else rel.path_join(sub), out)

func _load_car() -> bool:
	var t0 := Time.get_ticks_msec()
	var err := str(_physics.load_car(_data_path, track_radius_x, track_radius_z, track_half_width))
	if err != "":
		_load_error = err
		Log.info("load_car failed: " + err)
		push_error("rustyAC 加载失败：" + err)
		return false
	_physics.reset_car(_spawn_pos, _spawn_yaw)
	_steps_total = int(_physics.get_step_count())
	_steps_last_tick = 0
	Log.info("load_car ok: model=%s spawn=%s yaw=%.2f in %d ms" % [_model, str(_spawn_pos), _spawn_yaw, Time.get_ticks_msec() - t0])
	return true

## Called by main.gd every frame with the iOS-style touch layer's values. Steering and the
## pedals are applied directly (no ramp, no pad assist); the touch curves from the iOS
## port's core/ac_pal_bridge.c (ac_map_touch: deadzone 0.02, expo 0.25 steering / 0.10
## pedals) are applied here.
func set_touch_controls(steer: float, throttle: float, brake: float, handbrake: float, gear_up: bool, gear_dn: bool) -> void:
	_has_touch_ui = true
	_touch_steer = steer
	_touch_throttle = throttle
	_touch_brake = brake
	_touch_handbrake = handbrake
	_touch_gear_up = _touch_gear_up or gear_up
	_touch_gear_dn = _touch_gear_dn or gear_dn

## AC's touch input curve (ac_pal_bridge.c ac_apply_expo(ac_apply_deadzone(v, dz), expo)).
static func touch_curve(v: float, dz: float, expo: float) -> float:
	v = clampf(v, -1.0, 1.0)
	if absf(v) <= dz:
		return 0.0
	v = (v - signf(v) * dz) / (1.0 - dz)
	return v * (1.0 - expo + expo * v * v)

## AUTO / MANUAL button of the touch layer.
func set_auto_gearbox(on: bool) -> void:
	if controls == null:
		return
	controls.auto_gearbox = on
	controls.save_file()
	_apply_controls()

func _physics_process(delta: float) -> void:
	var c: Dictionary = controls.poll(_pad, delta)
	_camera_edge = bool(c.get("camera", false))
	var steer: float = float(c.get("steer", 0.0))
	var throttle: float = float(c.get("throttle", 0.0))
	var brake: float = float(c.get("brake", 0.0))
	var analog: bool = bool(c.get("analog", false))
	# On-screen touch buttons (steer ramps in Rust; throttle/brake 0 or 1).
	if absf(steer) < 0.001 and absf(_steer) > 0.001:
		steer = _steer
	throttle = maxf(throttle, _throttle)
	brake = maxf(brake, _brake)
	if not _loaded:
		return
	if bool(c.get("reset", false)):
		reset_car()
	var hb: float = maxf(float(c.get("handbrake", 0.0)), _touch_handbrake)
	if _physics.has_method("set_handbrake"):
		_physics.set_handbrake(hb)
	var shift_up: bool = bool(c.get("gear_up", false)) or _touch_gear_up
	var shift_dn: bool = bool(c.get("gear_dn", false)) or _touch_gear_dn
	_touch_gear_up = false
	_touch_gear_dn = false
	if _physics.has_method("set_shift"):
		_physics.set_shift(shift_up, shift_dn)
	var pad_active: bool = analog or absf(steer) > 0.001 or throttle > 0.001 or brake > 0.001
	var touch_active: bool = absf(_touch_steer) > 0.001 or _touch_throttle > 0.001 or _touch_brake > 0.001
	if _has_touch_ui and not pad_active:
		var ts: float = touch_curve(_touch_steer, 0.02, 0.25)
		var tt: float = maxf(0.0, touch_curve(_touch_throttle, 0.02, 0.10))
		var tb: float = maxf(0.0, touch_curve(_touch_brake, 0.02, 0.10))
		if _physics.has_method("set_controls_direct"):
			_physics.set_controls_direct(ts, tt, tb)
		else:
			_physics.set_controls_analog(ts, tt, tb)
	elif analog:
		# Pad stick position is applied as given (no touch/keyboard steering ramp).
		_physics.set_controls_analog(steer, throttle, brake)
	else:
		_physics.set_controls(steer, throttle, brake)
	_steps_last_tick = int(_physics.advance(delta))
	_steps_total += _steps_last_tick
	_update_vibration()

## Pad rumble (AC's 振动效果): tyre slip past the grip peak and running off the track.
func _update_vibration() -> void:
	if _pad == null or not _pad.has_pad():
		return
	var strength: float = controls.vibration
	if strength <= 0.01:
		Input.stop_joy_vibration(_pad.device)
		return
	var s: Dictionary = _physics.get_state()
	var rumble := clampf((float(s.get("slip", 0.0)) - 1.05) * 0.8, 0.0, 1.0)
	if not bool(s.get("on_track", true)):
		rumble = maxf(rumble, 0.35)
	if rumble > 0.02:
		Input.start_joy_vibration(_pad.device, 0.0, rumble * strength, 0.08)
	else:
		Input.stop_joy_vibration(_pad.device)

## Raw telemetry for the engine sound and other readouts.
func get_state() -> Dictionary:
	if not _loaded:
		return {}
	return _physics.get_state()

## AC's native camera definitions of the loaded car (see the bridge's get_camera_info).
func get_camera_info() -> Dictionary:
	if _physics != null and _physics.has_method("get_camera_info"):
		return _physics.get_camera_info()
	return {}

## Called by main.gd at the start of its _process, BEFORE the camera reads the car's
## transform: pose interpolated between the last two 3 ms physics steps. (Updating the
## car after the camera had read it left the camera one frame behind the car: jitter.)
func update_visual() -> void:
	if _loaded:
		global_transform = _physics.sample_transform()

## Touch controls (steer -1..1, throttle 0..1, brake 0..1).
func set_controls(steer: float, throttle: float, brake: float) -> void:
	_steer = clampf(steer, -1.0, 1.0)
	_throttle = clampf(throttle, 0.0, 1.0)
	_brake = clampf(brake, 0.0, 1.0)

func reset_car() -> void:
	if _loaded:
		_physics.reset_car(_spawn_pos, _spawn_yaw)
		_steps_total = int(_physics.get_step_count())
		_steps_last_tick = 0

## Puts the car back on the track at a given pose (last on-track position / yaw), repairing
## it like a reset does.
func reset_to(pos: Vector3, yaw: float) -> void:
	if _loaded:
		_physics.reset_car(pos, yaw)
		_steps_total = int(_physics.get_step_count())
		_steps_last_tick = 0

func is_loaded() -> bool:
	return _loaded

func has_track() -> bool:
	return _track_loaded

## Builds the loaded track's Godot meshes under `node` (one MeshInstance3D per surface).
func build_track_visual(node: Node) -> int:
	if not _track_loaded:
		return 0
	return int(_physics.build_track_visual(node))

## The compact real track visual pack (track_data/spa_visual: AC Spa's kn5 models simplified
## with meshopt to ~25 % triangles, textures downscaled to 256 px). Copied to user:// once
## (rustyAC reads real files) and built with the bridge. Returns triangles, 0 without a pack.
func build_track_pack_visual(node: Node, pack_name: String = "spa_visual") -> int:
	var res_dir := "res://track_data/" + pack_name
	var dir := "user://track_data/" + pack_name
	var has_res := FileAccess.file_exists(res_dir.path_join("manifest.cfg"))
	var has_user := FileAccess.file_exists(dir.path_join("manifest.cfg"))
	if not has_res and not has_user:
		return 0
	var marker := dir.path_join(".ready")
	if has_res and not FileAccess.file_exists(marker):
		var t0 := Time.get_ticks_msec()
		var files: Array[String] = []
		_collect_files(res_dir, "", files)
		if files.is_empty():
			Log.info("track visual pack: no files found in " + res_dir)
			return 0
		DirAccess.make_dir_recursive_absolute(dir)
		for rel in files:
			var src := FileAccess.open(res_dir.path_join(rel), FileAccess.READ)
			if src == null:
				Log.info("track visual pack: cannot read " + rel)
				return 0
			var bytes := src.get_buffer(src.get_length())
			src.close()
			var dst := dir.path_join(rel)
			DirAccess.make_dir_recursive_absolute(dst.get_base_dir())
			var out := FileAccess.open(dst, FileAccess.WRITE)
			if out == null:
				return 0
			out.store_buffer(bytes)
			out.close()
		_mark_ready(marker)
		Log.info("track visual pack: copied %d files in %d ms" % [files.size(), Time.get_ticks_msec() - t0])
	var base := ProjectSettings.globalize_path(dir)
	var cfg := ConfigFile.new()
	if cfg.load(base.path_join("manifest.cfg")) != OK:
		Log.info("track visual pack: manifest unreadable in " + base)
		return 0
	var count := int(cfg.get_value("info", "count", 0))
	var t1 := Time.get_ticks_msec()
	var tris := 0
	for i in count:
		var sec := "mesh_%d" % i
		var mfile := base.path_join(str(cfg.get_value(sec, "file", "")))
		var tex_rel := str(cfg.get_value(sec, "tex", ""))
		var tfile := base.path_join(tex_rel) if tex_rel != "" else ""
		tris += int(_physics.add_pack_mesh(node, mfile, tfile,
			cfg.get_value(sec, "color", Color.WHITE), float(cfg.get_value(sec, "alpha", 1.0)), bool(cfg.get_value(sec, "unshaded", false))))
	Log.info("track visual pack: %d meshes, %d tris built in %d ms" % [count, tris, Time.get_ticks_msec() - t1])
	return tris

## Real track look: the track's kn5 models (models.ini) with their textures under `node`.
func build_track_kn5_visual(node: Node) -> int:
	if not _track_loaded:
		return 0
	return int(_physics.build_track_kn5_visual(node))

## Real car look: the car's kn5 model with its textures under `node`.
func build_car_kn5_visual(node: Node) -> int:
	if not _loaded:
		return 0
	var tris := int(_physics.build_car_kn5_visual(node))
	_model_visual = tris > 0
	return tris

## True when the car shows its real kn5 model (not the box stand-in).
func has_model_visual() -> bool:
	return _model_visual

## True once on the rising edge of the "切换视角" key / pad button.
func consume_camera_toggle() -> bool:
	var e := _camera_edge
	_camera_edge = false
	return e

## True while the car has no AC data yet (HUD shows the "pick data.acd" button).
func needs_car_data() -> bool:
	return not _loaded

## Opens the system file picker to install the car's `data.acd` into user://car_data/<model>/.
## On Android this is how the player supplies the Kunos data (it is never shipped in the APK);
## on desktop it also works (same native dialog).
func pick_car_data() -> void:
	if _file_dialog != null:
		return
	_file_dialog = FileDialog.new()
	_file_dialog.use_native_dialog = true
	_file_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	_file_dialog.access = FileDialog.ACCESS_FILESYSTEM
	_file_dialog.title = "选择 Assetto Corsa 车辆的 data.acd"
	_file_dialog.add_filter("*.acd", "Assetto Corsa data.acd")
	_file_dialog.file_selected.connect(_on_data_file_selected)
	_file_dialog.canceled.connect(_on_data_file_canceled)
	add_child(_file_dialog)
	_file_dialog.popup_centered(Vector2i(900, 600))

func _on_data_file_canceled() -> void:
	_close_file_dialog()

func _on_data_file_selected(path: String) -> void:
	var err := _install_data_file(path)
	_close_file_dialog()
	if err != "":
		_load_error = err
		push_error(err)
		return
	_data_path = ProjectSettings.globalize_path("user://car_data/%s/data" % _model)
	_load_error = ""
	_loaded = _load_car()

func _close_file_dialog() -> void:
	if _file_dialog != null:
		_file_dialog.queue_free()
		_file_dialog = null

## Copies the picked data.acd into user://car_data/<model>/data.acd.
func _install_data_file(src: String) -> String:
	var dir := "user://car_data/%s" % _model
	var mk := DirAccess.make_dir_recursive_absolute(dir)
	if mk != OK and mk != ERR_ALREADY_EXISTS:
		return "无法创建目录 %s (%d)" % [dir, mk]
	if DirAccess.copy_absolute(src, dir.path_join("data.acd")) != OK:
		return "复制 data.acd 失败：%s" % src
	return ""

func get_speed_kmh() -> float:
	if not _loaded:
		return 0.0
	return float(_physics.get_state().get("speed_kmh", 0.0))

## HUD hint: the connected pad's controls (per current bindings), else touch/keyboard.
func get_hint_text() -> String:
	if controls == null:
		return ""
	return controls.hint_text(_pad)

## Text for the HUD: physics status, track, step counts, gear and rpm.
func get_hud_text() -> String:
	if not _loaded:
		return "物理: rustyAC 未加载\n" + _load_error
	var s: Dictionary = _physics.get_state()
	var gear_raw := int(s.get("gear", 1))
	var gear_txt := "R" if gear_raw == 0 else ("N" if gear_raw == 1 else str(gear_raw - 1))
	var on_track: bool = bool(s.get("on_track", true))
	var track_txt := (" · 赛道 %s %.0fm" % [_track_name, _track_length]) if _track_loaded else ""
	return "物理: rustyAC Vanilla (AC 1:1) · 333.33 Hz%s · 本帧 %d 步 · 累计 %d 步\n车辆 %s · 档位 %s · %d rpm%s" % [
		track_txt, _steps_last_tick, _steps_total, _model, gear_txt, int(s.get("rpm", 0.0)),
		"" if on_track else " · 草地(低抓地)",
	]

func _has_flag(flag: String) -> bool:
	return flag in OS.get_cmdline_args() or flag in OS.get_cmdline_user_args()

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
	# 1) Data the player installed into user://car_data/<model>/ (data.acd or data/car.ini):
	#    on Android this is the only source; on desktop it overrides the AC install.
	var user_dir := "user://car_data/%s" % model
	if not _has_car_data(user_dir):
		# Bundled in the APK / PCK (personal build): res:// lives inside the PCK and rustyAC
		# reads real files, so the data.acd is copied to user:// once on first launch.
		var bundled := "res://car_data/%s/data.acd" % model
		if FileAccess.file_exists(bundled):
			DirAccess.make_dir_recursive_absolute(user_dir)
			var src := FileAccess.open(bundled, FileAccess.READ)
			if src != null:
				var bytes := src.get_buffer(src.get_length())
				src.close()
				var dst := FileAccess.open(user_dir.path_join("data.acd"), FileAccess.WRITE)
				if dst != null:
					dst.store_buffer(bytes)
					dst.close()
	# The car's visual model (kn5) bundled next to the data (the Porsche 911 GT3 R): copied
	# to user:// once so the phone shows the real car instead of the box stand-in.
	_copy_bundled_car_visual(model, user_dir)
	if _has_car_data(user_dir):
		return ProjectSettings.globalize_path(user_dir.path_join("data"))
	# 2) Optional copy next to the project (git-ignored): res://car_data/<model>/data
	var local := ProjectSettings.globalize_path("res://car_data/%s/data" % model)
	if DirAccess.dir_exists_absolute(local):
		return local
	# 3) The user's Assetto Corsa install (desktop).
	for root in _ac_roots():
		var car_dir := String(root).path_join("content/cars").path_join(model)
		var data_dir := car_dir.path_join("data")
		if DirAccess.dir_exists_absolute(data_dir) or FileAccess.file_exists(car_dir.path_join("data.acd")):
			return data_dir
	return ""

func _has_car_data(dir: String) -> bool:
	return FileAccess.file_exists(dir.path_join("data.acd")) or FileAccess.file_exists(dir.path_join("data/car.ini"))

## Copies the car's bundled kn5 visual model(s) from res://car_data/<model>/ to user:// once.
func _copy_bundled_car_visual(model: String, user_dir: String) -> void:
	var res_dir := "res://car_data/%s" % model
	var d := DirAccess.open(res_dir)
	if d == null:
		return
	var t0 := Time.get_ticks_msec()
	for f in d.get_files():
		if not f.to_lower().ends_with(".kn5"):
			continue
		var dst_path := user_dir.path_join(f)
		if FileAccess.file_exists(dst_path):
			continue
		var src := FileAccess.open(res_dir.path_join(f), FileAccess.READ)
		if src == null:
			continue
		var bytes := src.get_buffer(src.get_length())
		src.close()
		var out := FileAccess.open(dst_path, FileAccess.WRITE)
		if out != null:
			out.store_buffer(bytes)
			out.close()
			Log.info("car visual: copied %s (%.1f MB) to %s in %d ms" % [f, float(bytes.size()) / 1048576.0, dst_path, Time.get_ticks_msec() - t0])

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
