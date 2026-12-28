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
var _start_btn: Button
var _status_label: Label
var _panel
var _car_models: Array = []
var _ac_root := ""
var _loading := false

func _ready() -> void:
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
	# AC install's full Spa, or the compact Spa pack bundled in the app (phone).
	if FileAccess.file_exists("res://track_data/spa_pack.zip"):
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
	var ac_txt := "未找到（手机端使用内置车辆数据，可直接开）" if _ac_root == "" else _ac_root
	_status_label.text = "手柄: %s\nAC 安装: %s" % [pad_txt, ac_txt]

func _on_difficulty_selected(index: int) -> void:
	_controls.apply_difficulty(index)
	_controls.save_file()
	Game.difficulty = index

func _on_car_selected(index: int) -> void:
	if index >= 0 and index < _car_models.size():
		Game.car_model = _car_models[index]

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
