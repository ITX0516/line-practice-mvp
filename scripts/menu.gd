extends Control
## Main menu: difficulty (娱乐玩家 / 中级车手 / 职业难度), car, track, start practice,
## open the key / steering settings, quit. Choices go to the "Game" autoload.

const Controls := preload("res://scripts/controls.gd")
const ControlsPanel := preload("res://scripts/controls_panel.gd")
const Gamepad := preload("res://scripts/gamepad.gd")
const CARS := [
	["ks_porsche_911_gt3_r_2016", "Porsche 911 GT3 R 2016"],
	["ks_toyota_gt86", "Toyota GT86"],
	["ks_mazda_mx5_nd", "Mazda MX-5 ND"],
	["bmw_z4", "BMW Z4"],
	["bmw_m3_e92", "BMW M3 E92"],
	["ferrari_458", "Ferrari 458"],
	["ks_porsche_718_cayman_s", "Porsche 718 Cayman S"],
	["abarth500", "Abarth 500"],
]

var _controls
var _pad
var _difficulty_opt: OptionButton
var _car_opt: OptionButton
var _track_opt: OptionButton
var _quality_opt: OptionButton
var _render_opt: OptionButton
var _start_btn: Button
var _status_label: Label
var _panel
var _log_panel: Control
var _log_text: TextEdit
var _log_path: Label
var _car_models: Array = []
var _ac_root := ""
var _loading := false

func _ready() -> void:
	var qcfg := ConfigFile.new()
	if qcfg.load("user://quality.cfg") == OK:
		Game.track_quality = str(qcfg.get_value("track", "quality", Game.track_quality))
		Game.render_quality = str(qcfg.get_value("render", "quality", Game.render_quality))
	_controls = Controls.new()
	_controls.load_file()
	_pad = Gamepad.new()
	_ac_root = _find_ac_root()
	_build_ui()
	_refresh_status()

func _find_ac_root() -> String:
	var env := OS.get_environment("AC_ROOT")
	if env != "":
		return env
	for sd in ["C:/Program Files (x86)/Steam", "C:/Program Files/Steam", "D:/Steam", "E:/Steam", "F:/Steam", "G:/Steam"]:
		var ac := String(sd).path_join("steamapps/common/assettocorsa")
		if DirAccess.dir_exists_absolute(ac.path_join("content/cars")):
			return ac
	return ""

func _car_available(model: String) -> bool:
	# Bundled with the app (personal build, mobile plug-and-play): res://car_data/<model>/data.acd
	if FileAccess.file_exists("res://car_data/%s/data.acd" % model):
		return true
	if _ac_root == "":
		return false
	var dir := _ac_root.path_join("content/cars").path_join(model)
	return FileAccess.file_exists(dir.path_join("data.acd")) or DirAccess.dir_exists_absolute(dir.path_join("data"))

func _spa_available() -> bool:
	# AC install's full Spa, or the Spa pack bundled in the app (phone): the APK ships it
	# unpacked (res://track_data/spa/...), source checkouts have the zip.
	if FileAccess.file_exists("res://track_data/spa/3.kn5") or FileAccess.file_exists("res://track_data/spa_pack.zip"):
		return true
	if DirAccess.dir_exists_absolute("res://track_data/spa"):
		return true
	return _ac_root != "" and DirAccess.dir_exists_absolute(_ac_root.path_join("content/tracks/spa"))

func _label(text: String, font_size: int, color: Color = Color(0.95, 0.95, 0.95)) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", font_size)
	l.add_theme_color_override("font_color", color)
	return l

func _build_ui() -> void:
	var bg := ColorRect.new()
	bg.color = Color(0.07, 0.08, 0.10)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(bg)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 14)
	v.anchor_left = 0.5
	v.anchor_right = 0.5
	v.anchor_top = 0.5
	v.anchor_bottom = 0.5
	v.offset_left = -330.0
	v.offset_right = 330.0
	v.offset_top = -290.0
	v.offset_bottom = 290.0
	add_child(v)
	v.add_child(_label("Line Practice", 44))
	v.add_child(_label("走线练习 · rustyAC Vanilla 物理（Assetto Corsa 1:1 · 333 Hz）", 16, Color(0.75, 0.78, 0.82)))
	v.add_child(_spacer(8))
	# Difficulty
	var row1 := HBoxContainer.new()
	row1.add_child(_fixed(_label("难度", 20), 120))
	_difficulty_opt = OptionButton.new()
	_difficulty_opt.custom_minimum_size = Vector2(420, 44)
	_difficulty_opt.add_theme_font_size_override("font_size", 20)
	for n in _controls.DIFFICULTY_NAMES:
		_difficulty_opt.add_item(n)
	_difficulty_opt.selected = _controls.difficulty
	_difficulty_opt.item_selected.connect(_on_difficulty_selected)
	row1.add_child(_difficulty_opt)
	v.add_child(row1)
	v.add_child(_label("娱乐玩家：自动档 + 转向辅助 + ABS/TC/稳定控制全开　中级车手：车辆原厂辅助　职业难度：手动档、无辅助", 13, Color(0.65, 0.68, 0.72)))
	# Car
	var row2 := HBoxContainer.new()
	row2.add_child(_fixed(_label("车辆", 20), 120))
	_car_opt = OptionButton.new()
	_car_opt.custom_minimum_size = Vector2(420, 44)
	_car_opt.add_theme_font_size_override("font_size", 20)
	for entry in CARS:
		if _car_available(entry[0]) or _ac_root == "":
			_car_models.append(entry[0])
			_car_opt.add_item(entry[1])
			if entry[0] == Game.car_model:
				_car_opt.selected = _car_models.size() - 1
	_car_opt.item_selected.connect(_on_car_selected)
	row2.add_child(_car_opt)
	v.add_child(row2)
	# Track
	var row3 := HBoxContainer.new()
	row3.add_child(_fixed(_label("赛道", 20), 120))
	_track_opt = OptionButton.new()
	_track_opt.custom_minimum_size = Vector2(420, 44)
	_track_opt.add_theme_font_size_override("font_size", 20)
	_track_opt.add_item("Spa-Francorchamps (真实赛道, 6946 m)")
	_track_opt.add_item("椭圆练习场 (轻量)")
	if not _spa_available():
		_track_opt.set_item_disabled(0, true)
		Game.track_mode = "oval"
	_track_opt.selected = 0 if Game.track_mode == "spa" else 1
	_track_opt.item_selected.connect(_on_track_selected)
	row3.add_child(_track_opt)
	v.add_child(row3)
	# Track visual quality: lite (bundled), perf (bundled), full (imported separately).
	var row3b := HBoxContainer.new()
	row3b.add_child(_fixed(_label("画质", 20), 120))
	_quality_opt = OptionButton.new()
	_quality_opt.custom_minimum_size = Vector2(420, 44)
	_quality_opt.add_theme_font_size_override("font_size", 20)
	_quality_opt.add_item("精简版（赛道附近全精度，远处简化）")
	_quality_opt.add_item("性能版（完整模型，贴图降分辨率）")
	_quality_opt.add_item("完整版（完整模型+原版贴图，需自行导入）")
	if not _quality_available("full"):
		_quality_opt.set_item_disabled(2, true)
	var qnames := ["lite", "perf", "full"]
	_quality_opt.selected = maxi(qnames.find(Game.track_quality), 0)
	if not _quality_available(Game.track_quality):
		_quality_opt.selected = 0
		Game.track_quality = "lite"
		_quality_opt.item_selected.connect(_on_quality_selected)
		row3b.add_child(_quality_opt)
		v.add_child(row3b)
		# Render quality preset: low / med / high.
		var row3c := HBoxContainer.new()
		row3c.add_child(_fixed(_label("渲染画质", 20), 120))
		_render_opt = OptionButton.new()
		_render_opt.custom_minimum_size = Vector2(420, 44)
		_render_opt.add_theme_font_size_override("font_size", 20)
		_render_opt.add_item("低（关影子，无泛光）")
		_render_opt.add_item("中（影子 140 m，开泛光）")
		_render_opt.add_item("高（影子 240 m，增强泛光）")
		var rnames := ["low", "med", "high"]
		_render_opt.selected = maxi(rnames.find(Game.render_quality), 0)
		_render_opt.item_selected.connect(_on_render_selected)
		row3c.add_child(_render_opt)
		v.add_child(row3c)
		v.add_child(_label("精简版 69 万三角形 / 性能版 151 万三角形（贴图 256/512）/ 完整版同性能版但用原版贴图（约 250 MB，放 user://track_data/spa_visual_full）", 13, Color(0.65, 0.68, 0.72)))
	v.add_child(_spacer(10))
	_start_btn = Button.new()
	_start_btn.text = "开始练习"
	_start_btn.custom_minimum_size = Vector2(0, 60)
	_start_btn.add_theme_font_size_override("font_size", 26)
	_start_btn.pressed.connect(_on_start)
	v.add_child(_start_btn)
	var row4 := HBoxContainer.new()
	row4.add_theme_constant_override("separation", 12)
	var keys_btn := Button.new()
	keys_btn.text = "键位与转向设置"
	keys_btn.custom_minimum_size = Vector2(280, 44)
	keys_btn.add_theme_font_size_override("font_size", 18)
	keys_btn.pressed.connect(_toggle_panel)
	row4.add_child(keys_btn)
	var log_btn := Button.new()
	log_btn.text = "日志"
	log_btn.custom_minimum_size = Vector2(120, 44)
	log_btn.add_theme_font_size_override("font_size", 18)
	log_btn.pressed.connect(_toggle_log)
	row4.add_child(log_btn)
	var quit_btn := Button.new()
	quit_btn.text = "退出"
	quit_btn.custom_minimum_size = Vector2(140, 44)
	quit_btn.add_theme_font_size_override("font_size", 18)
	quit_btn.pressed.connect(func() -> void: get_tree().quit())
	row4.add_child(quit_btn)
	v.add_child(row4)
	_status_label = _label("", 15, Color(0.7, 0.74, 0.8))
	v.add_child(_status_label)
	# Settings panel overlay
	_panel = ControlsPanel.new()
	_panel.visible = false
	_panel.anchor_left = 0.5
	_panel.anchor_right = 0.5
	_panel.anchor_top = 0.5
	_panel.anchor_bottom = 0.5
	_panel.offset_left = -370.0
	_panel.offset_right = 370.0
	_panel.offset_top = -345.0
	_panel.offset_bottom = 345.0
	add_child(_panel)
	_panel.setup(_controls)

func _spacer(h: float) -> Control:
	var c := Control.new()
	c.custom_minimum_size = Vector2(0, h)
	return c

func _fixed(c: Control, width: float) -> Control:
	c.custom_minimum_size = Vector2(width, 0)
	return c

func _refresh_status() -> void:
	var pad_txt := "未连接（键盘 / 触屏可用）"
	if _pad != null and _pad.has_pad():
		pad_txt = _pad.pad_name
	var ac_txt := "未找到（使用内置车辆数据与赛道包）" if _ac_root == "" else _ac_root
	var log_txt: String = Log.get_public_path() if Log.get_public_path() != "" else Log.get_log_path()
	_status_label.text = "手柄: %s\nAC 安装: %s\n日志: %s" % [pad_txt, ac_txt, log_txt]

## In-game log viewer: shows the tail of this run's text log; copy it to the clipboard to
## send it (e.g. from the phone). The file itself lives in user://logs/ and, on Android,
## also in Android/data/com.linepractice.mvp/files/logs/.
func _toggle_log() -> void:
	if _log_panel == null:
		_build_log_panel()
	_log_panel.visible = not _log_panel.visible
	if _log_panel.visible:
		_refresh_log()

func _build_log_panel() -> void:
	_log_panel = Control.new()
	_log_panel.visible = false
	_log_panel.anchor_left = 0.5
	_log_panel.anchor_right = 0.5
	_log_panel.anchor_top = 0.5
	_log_panel.anchor_bottom = 0.5
	_log_panel.offset_left = -520.0
	_log_panel.offset_right = 520.0
	_log_panel.offset_top = -330.0
	_log_panel.offset_bottom = 330.0
	add_child(_log_panel)
	var shade := ColorRect.new()
	shade.color = Color(0.055, 0.065, 0.085, 0.98)
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_log_panel.add_child(shade)
	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", 18)
	margin.add_theme_constant_override("margin_right", 18)
	margin.add_theme_constant_override("margin_top", 14)
	margin.add_theme_constant_override("margin_bottom", 14)
	_log_panel.add_child(margin)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 8)
	margin.add_child(v)
	_log_path = _label("", 14, Color(0.72, 0.78, 0.86))
	_log_path.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(_log_path)
	_log_text = TextEdit.new()
	_log_text.editable = false
	_log_text.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_log_text.add_theme_font_size_override("font_size", 13)
	_log_text.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	var text_bg := StyleBoxFlat.new()
	text_bg.bg_color = Color(0.025, 0.03, 0.04, 1.0)
	text_bg.set_content_margin_all(8.0)
	_log_text.add_theme_stylebox_override("normal", text_bg)
	_log_text.add_theme_stylebox_override("read_only", text_bg)
	v.add_child(_log_text)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	var copy_btn := Button.new()
	copy_btn.text = "复制日志到剪贴板"
	copy_btn.custom_minimum_size = Vector2(220, 42)
	copy_btn.pressed.connect(_copy_log)
	row.add_child(copy_btn)
	var refresh_btn := Button.new()
	refresh_btn.text = "刷新"
	refresh_btn.custom_minimum_size = Vector2(110, 42)
	refresh_btn.pressed.connect(_refresh_log)
	row.add_child(refresh_btn)
	var close_btn := Button.new()
	close_btn.text = "关闭"
	close_btn.custom_minimum_size = Vector2(110, 42)
	close_btn.pressed.connect(func() -> void: _log_panel.visible = false)
	row.add_child(close_btn)
	v.add_child(row)

func _refresh_log() -> void:
	var public_path: String = Log.get_public_path()
	var where := "日志文件: %s" % Log.get_log_path()
	if public_path != "":
		where += "\n可访问副本: %s" % public_path
	_log_path.text = where
	_log_text.text = Log.read_tail(400)
	_log_text.set_deferred("scroll_vertical", maxi(_log_text.get_line_count() - 1, 0))

func _copy_log() -> void:
	var public_path: String = Log.get_public_path()
	var text := Log.read_tail(400)
	if public_path != "":
		text = "# %s\n%s" % [public_path, text]
	DisplayServer.clipboard_set(text)
	_log_path.text = "已复制到剪贴板（%d 字符）" % text.length()

func _on_difficulty_selected(index: int) -> void:
	_controls.apply_difficulty(index)
	_controls.save_file()
	Game.difficulty = index

func _on_car_selected(index: int) -> void:
	if index >= 0 and index < _car_models.size():
		Game.car_model = _car_models[index]

func _quality_available(q: String) -> bool:
	var map := {"lite": "spa_visual", "perf": "spa_visual_perf", "full": "spa_visual_full"}
	var name_: String = map.get(q, "spa_visual")
	for root in ["res://track_data/", "user://track_data/"]:
		if FileAccess.file_exists(String(root).path_join(name_).path_join("manifest.cfg")):
			return true
	return false

func _on_quality_selected(index: int) -> void:
	Game.track_quality = ["lite", "perf", "full"][clampi(index, 0, 2)]
	var cfg := ConfigFile.new()
	cfg.load("user://quality.cfg")
	cfg.set_value("track", "quality", Game.track_quality)
	cfg.save("user://quality.cfg")

func _on_render_selected(index: int) -> void:
	Game.render_quality = ["low", "med", "high"][clampi(index, 0, 2)]
	var cfg := ConfigFile.new()
	cfg.load("user://quality.cfg")
	cfg.set_value("render", "quality", Game.render_quality)
	cfg.save("user://quality.cfg")

func _on_track_selected(index: int) -> void:
	if index == 0 and _spa_available():
		Game.track_mode = "spa"
	else:
		Game.track_mode = "oval"

func _toggle_panel() -> void:
	_panel.visible = not _panel.visible
	if not _panel.visible:
		_panel.cancel_capture()
		_controls.load_file()
		_difficulty_opt.selected = _controls.difficulty

func _on_start() -> void:
	if _loading:
		return
	_loading = true
	_start_btn.disabled = true
	_start_btn.text = "载入中…"
	# Let the label draw, then switch scenes (Spa loading blocks in the next scene's _ready).
	await get_tree().process_frame
	await get_tree().process_frame
	get_tree().change_scene_to_file("res://scenes/main.tscn")
