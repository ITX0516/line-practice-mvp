extends PanelContainer
## Rebinding + steering settings panel (built in code).
## Top: one row per action showing its keyboard key and pad binding; press a row, then
## press the new key / pad button, or move a stick / pull a trigger to bind that axis.
## Bottom: AC's "转向和震动反馈设置" — sensitivity, speed, gamma, filter, deadzone, vibration.
## Esc cancels a capture. Everything is saved to user://controls.cfg immediately.

var _controls
var _capture := ""
var _rows := {}
var _gear_check: CheckBox
var _assist_check: CheckBox
var _sliders := {}
var _slider_values := {}
var _title: Label

func setup(controls) -> void:
	_controls = controls
	_build()

func _build() -> void:
	for c in get_children():
		c.queue_free()
	_rows.clear()
	_sliders.clear()
	_slider_values.clear()
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 3)
	add_child(v)
	_title = Label.new()
	_title.text = "键位设置：点一行后按新的键盘键 / 手柄按键；转向、油门、刹车也可拨摇杆或按扳机绑定手柄轴（Esc 取消）"
	_title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_title.custom_minimum_size = Vector2(700, 0)
	v.add_child(_title)
	for a in _controls.ACTIONS:
		var row := HBoxContainer.new()
		var lbl := Label.new()
		lbl.text = _controls.LABELS[a]
		lbl.custom_minimum_size = Vector2(96, 0)
		row.add_child(lbl)
		var btn := Button.new()
		btn.custom_minimum_size = Vector2(580, 0)
		btn.focus_mode = Control.FOCUS_NONE
		btn.pressed.connect(_on_row_pressed.bind(a))
		row.add_child(btn)
		v.add_child(row)
		_rows[a] = btn
	_gear_check = CheckBox.new()
	_gear_check.text = "自动变速箱（关闭后用 升档/降档 键手动换档）"
	_gear_check.focus_mode = Control.FOCUS_NONE
	_gear_check.toggled.connect(_on_gear_toggled)
	v.add_child(_gear_check)
	_assist_check = CheckBox.new()
	_assist_check.text = "手柄转向辅助（随速度收转向 + 防推头 + 甩尾自动反打）"
	_assist_check.focus_mode = Control.FOCUS_NONE
	_assist_check.toggled.connect(_on_assist_toggled)
	v.add_child(_assist_check)
	var sep := Label.new()
	sep.text = "转向和震动反馈设置（手柄；默认值为 AC 默认）"
	v.add_child(sep)
	_add_slider(v, "steer_sensitivity", "转向灵敏度", 0.0, 1.0, 0.01, 100.0, "%")
	_add_slider(v, "steer_speed", "转向速度", 0.0, 1.0, 0.01, 100.0, "%")
	_add_slider(v, "steer_gamma", "转向 Gamma", 0.5, 3.0, 0.05, 100.0, "%")
	_add_slider(v, "steer_filter", "转向过滤", 0.0, 1.0, 0.01, 100.0, "%")
	_add_slider(v, "steer_deadzone", "转向死区", 0.0, 0.30, 0.01, 100.0, "%")
	_add_slider(v, "vibration", "振动效果", 0.0, 1.0, 0.01, 100.0, "%")
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 12)
	var reset_btn := Button.new()
	reset_btn.text = "恢复神力科莎默认"
	reset_btn.focus_mode = Control.FOCUS_NONE
	reset_btn.pressed.connect(_on_reset_defaults)
	h.add_child(reset_btn)
	var close_btn := Button.new()
	close_btn.text = "关闭"
	close_btn.focus_mode = Control.FOCUS_NONE
	close_btn.pressed.connect(func() -> void:
		visible = false
		cancel_capture())
	h.add_child(close_btn)
	v.add_child(h)
	_refresh()

## One slider row: label | HSlider (internal range min..max) | value text (shown * scale + unit).
func _add_slider(parent: VBoxContainer, prop: String, label: String, min_v: float, max_v: float, step: float, show: float, unit: String) -> void:
	var row := HBoxContainer.new()
	var lbl := Label.new()
	lbl.text = label
	lbl.custom_minimum_size = Vector2(120, 0)
	row.add_child(lbl)
	var sl := HSlider.new()
	sl.min_value = min_v
	sl.max_value = max_v
	sl.step = step
	sl.custom_minimum_size = Vector2(420, 20)
	sl.focus_mode = Control.FOCUS_NONE
	row.add_child(sl)
	var val := Label.new()
	val.custom_minimum_size = Vector2(70, 0)
	row.add_child(val)
	parent.add_child(row)
	_sliders[prop] = [sl, show, unit]
	_slider_values[prop] = val
	sl.value_changed.connect(_on_slider_changed.bind(prop))

func _on_slider_changed(value: float, prop: String) -> void:
	_controls.set(prop, value)
	_update_slider_text(prop)
	_controls.save_file()

func _update_slider_text(prop: String) -> void:
	var info: Array = _sliders[prop]
	var val: Label = _slider_values[prop]
	val.text = "%d%s" % [int(round(float(_controls.get(prop)) * float(info[1]))), str(info[2])]

func _refresh() -> void:
	for a in _rows.keys():
		var btn: Button = _rows[a]
		if _capture == a:
			btn.text = "请按键 / 按手柄 / 拨摇杆或扳机…（Esc 取消）"
		else:
			btn.text = _controls.binding_text(a)
	if _gear_check:
		_gear_check.set_pressed_no_signal(_controls.auto_gearbox)
	if _assist_check:
		_assist_check.set_pressed_no_signal(_controls.pad_assist)
	for prop in _sliders.keys():
		var info: Array = _sliders[prop]
		var sl: HSlider = info[0]
		sl.set_value_no_signal(float(_controls.get(prop)))
		_update_slider_text(prop)

func _on_row_pressed(action: String) -> void:
	_capture = action
	_refresh()

func _on_gear_toggled(on: bool) -> void:
	_controls.auto_gearbox = on
	_controls.save_file()
	_refresh()

func _on_assist_toggled(on: bool) -> void:
	_controls.pad_assist = on
	_controls.save_file()
	_refresh()

func _on_reset_defaults() -> void:
	_controls.set_defaults()
	_controls.save_file()
	_capture = ""
	_refresh()

## Leaves capture mode (called when the panel is hidden).
func cancel_capture() -> void:
	if _capture != "":
		_capture = ""
		_refresh()

func _input(event: InputEvent) -> void:
	if _capture == "" or not visible:
		return
	if event is InputEventKey and event.pressed and not event.echo:
		if event.physical_keycode == KEY_ESCAPE:
			_capture = ""
			_refresh()
			get_viewport().set_input_as_handled()
			return
		_controls.set_key(_capture, event.physical_keycode)
		_capture = ""
		_refresh()
		get_viewport().set_input_as_handled()
	elif event is InputEventJoypadButton and event.pressed:
		_controls.set_button(_capture, event.button_index)
		_capture = ""
		_refresh()
		get_viewport().set_input_as_handled()
	elif event is InputEventJoypadMotion and absf(event.axis_value) > 0.6:
		if _controls.bind_axis(_capture, event.axis):
			_capture = ""
			_refresh()
			get_viewport().set_input_as_handled()
