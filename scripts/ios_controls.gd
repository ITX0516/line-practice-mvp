extends Control
## Touch driving layer ported from the rustyAC iOS port (native-Asseto-Corsa-ipa):
##  - `ios/GameViewController.m`: ACWheelControl (relative-drag analogue wheel, rotor turns
##    with the value, auto-centre), ACPedalControl (large analogue GAS / BRAKE pedals with a
##    fill from the bottom), ACButton (GEAR - / GEAR +, HANDBRAKE hold, AUTO gearbox,
##    CAMERA, MENU), top-centre HUD panel (speed / rpm / gear) and the timing panel
##    (current / best / last / laps), ACButton/ACPanel colours;
##  - `core/ac_pal_bridge.c`: ac_map_touch curves (deadzone 0.02, expo 0.25 steering /
##    0.10 pedals) — applied in car_controller.gd;
##  - `ios/ACSettings.m`: steer sensitivity 1.0, deadzone 0.02, button scale 1.0,
##    pedal layout, HUD on, auto gearbox on.
## Layout is in iOS points (reference height 390) scaled by the viewport height, with the
## display safe area respected. Multi-touch: every widget tracks its own touch indices.

signal camera_pressed
signal menu_pressed
signal reset_pressed
signal auto_toggled(on: bool)

const CFG_PATH := "user://touch_ui.cfg"
## iOS layout reference height in points (iPhone landscape).
const REF_H := 390.0
## Rotor rotation at full lock, rad (ACWheelControl: value * 2.6).
const WHEEL_TURN := 2.6

# ---- outputs, polled by main.gd -> car_controller.set_touch_controls ----
var steer := 0.0
var throttle := 0.0
var brake := 0.0
var handbrake := false
var auto_gearbox := true
var enabled := true
## Touch controls (wheel, pedals, buttons). Hidden while a gamepad is being used; the HUD
## stays. A touch on the screen brings them back.
var controls_visible := true

# ---- settings (ACSettings defaults) ----
var steer_sensitivity := 1.0
var steer_deadzone := 0.02
var button_scale := 1.0
var pedal_layout := 0
var hud_visible := true

var _state: Dictionary = {}
var _font: Font
var _bold: Font
var _styles: Dictionary = {}
var _u := 1.0
var _safe := Vector4.ZERO
var _r_wheel := Rect2()
var _r_gas := Rect2()
var _r_brake := Rect2()
var _r_gear_dn := Rect2()
var _r_gear_up := Rect2()
var _r_handbrake := Rect2()
var _r_auto := Rect2()
var _r_reset := Rect2()
var _r_camera := Rect2()
var _r_menu := Rect2()
var _r_hud := Rect2()
var _r_timing := Rect2()
var _touch_widget: Dictionary = {}
var _touch_pos: Dictionary = {}
var _pressed_btn: Dictionary = {}
var _wheel_index := -1
var _wheel_start_x := 0.0
var _wheel_start_value := 0.0
var _wheel_value := 0.0
var _gas_value := 0.0
var _brake_value := 0.0
var _handbrake_down := false
var _gear_up_edge := false
var _gear_dn_edge := false
## Timestamp of the last real ScreenTouch event: on phones a touch also arrives as an
## emulated mouse event (emulate_mouse_from_touch); those are ignored so a button is not
## handled twice (CAMERA would toggle twice and appear dead).
var _last_touch_ms := -100000

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_font = ThemeDB.fallback_font
	var b := FontVariation.new()
	b.base_font = ThemeDB.fallback_font
	b.variation_embolden = 0.8
	_bold = b
	load_cfg()
	set_process(true)

func _process(_delta: float) -> void:
	# The viewport size can change (rotation, window resize): keep the layout current.
	if size.x > 10.0 and size.y > 10.0:
		var before := [_r_wheel, _r_gas, _r_brake]
		_layout()
		if before[0] != _r_wheel or before[1] != _r_gas or before[2] != _r_brake:
			queue_redraw()

func load_cfg() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(CFG_PATH) != OK:
		return
	steer_sensitivity = clampf(float(cfg.get_value("touch", "sensitivity", steer_sensitivity)), 0.5, 2.0)
	steer_deadzone = clampf(float(cfg.get_value("touch", "deadzone", steer_deadzone)), 0.0, 0.3)
	button_scale = clampf(float(cfg.get_value("touch", "button_scale", button_scale)), 0.85, 1.3)
	pedal_layout = clampi(int(cfg.get_value("touch", "pedal_layout", pedal_layout)), 0, 1)
	hud_visible = bool(cfg.get_value("touch", "hud", hud_visible))

func save_cfg() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("touch", "sensitivity", steer_sensitivity)
	cfg.set_value("touch", "deadzone", steer_deadzone)
	cfg.set_value("touch", "button_scale", button_scale)
	cfg.set_value("touch", "pedal_layout", pedal_layout)
	cfg.set_value("touch", "hud", hud_visible)
	cfg.save(CFG_PATH)

## Main calls this when the settings panel opens/closes: releases every touch so no pedal
## or the wheel can stay held behind the panel.
func set_enabled(on: bool) -> void:
	enabled = on
	if not on:
		_release_all()

## A gamepad button / stick was used: hide the touch controls (the HUD stays). Any touch on
## the screen shows them again.
func set_pad_active(active: bool) -> void:
	if active and controls_visible:
		controls_visible = false
		_release_all()
		queue_redraw()

func _release_all() -> void:
	_touch_widget.clear()
	_touch_pos.clear()
	_pressed_btn.clear()
	_wheel_index = -1
	_wheel_value = 0.0
	_gas_value = 0.0
	_brake_value = 0.0
	_handbrake_down = false
	steer = 0.0
	throttle = 0.0
	brake = 0.0
	handbrake = false
	queue_redraw()

func set_state(s: Dictionary) -> void:
	_state = s
	queue_redraw()

func consume_gear_up() -> bool:
	var v := _gear_up_edge
	_gear_up_edge = false
	return v

func consume_gear_down() -> bool:
	var v := _gear_dn_edge
	_gear_dn_edge = false
	return v

# ---------------------------------------------------------------------------------------
# Layout (iOS points * u; safe area in logical pixels)
# ---------------------------------------------------------------------------------------

func _safe_margins() -> Vector4:
	var win := DisplayServer.window_get_size()
	var sa := DisplayServer.get_display_safe_area()
	if win.x <= 0 or win.y <= 0 or sa.size.x <= 0 or sa.size.y <= 0:
		return Vector4.ZERO
	var sx := size.x / float(win.x)
	var sy := size.y / float(win.y)
	var l := maxf(0.0, float(sa.position.x)) * sx
	var t := maxf(0.0, float(sa.position.y)) * sy
	var r := maxf(0.0, float(win.x - sa.end.x)) * sx
	var b := maxf(0.0, float(win.y - sa.end.y)) * sy
	if l + r > size.x * 0.4 or t + b > size.y * 0.4:
		return Vector4.ZERO
	return Vector4(l, t, r, b)

func _layout() -> void:
	var w := size.x
	var h := size.y
	if w < 10.0 or h < 10.0:
		return
	var u := h / REF_H
	_u = u
	var sc := clampf(button_scale, 0.85, 1.3)
	var safe := _safe_margins()
	_safe = safe
	var sl := safe.x
	var st := safe.y
	var sr := safe.z
	var sb := safe.w
	# iOS: wheelSize = MIN(158, h * 0.40) * scale, bottom-left.
	var wheel_size := minf(158.0, REF_H * 0.40) * sc * u
	_r_wheel = Rect2(sl + 14.0 * u, h - sb - 14.0 * u - wheel_size, wheel_size, wheel_size)
	# iOS: pedalW = 64 * scale, pedalH = MIN(126, h * 0.32) * scale; GAS rightmost, BRAKE left.
	var pedal_w := 64.0 * sc * u
	var pedal_h := minf(126.0, REF_H * 0.32) * sc * u
	var pedal_y := h - sb - 14.0 * u - pedal_h
	var gas_x := w - sr - 14.0 * u - pedal_w
	var brake_x := gas_x - pedal_w - 8.0 * u
	if pedal_layout == 1:
		var tmp := gas_x
		gas_x = brake_x
		brake_x = tmp
	_r_gas = Rect2(gas_x, pedal_y, pedal_w, pedal_h)
	_r_brake = Rect2(brake_x, pedal_y, pedal_w, pedal_h)
	_r_gear_dn = Rect2(brake_x, pedal_y - 42.0 * u, pedal_w, 34.0 * u)
	_r_gear_up = Rect2(gas_x, pedal_y - 42.0 * u, pedal_w, 34.0 * u)
	_r_handbrake = Rect2(_r_wheel.end.x + 14.0 * u, h - sb - 14.0 * u - 52.0 * sc * u, 104.0 * sc * u, 52.0 * sc * u)
	_r_auto = Rect2(_r_handbrake.position.x, _r_handbrake.position.y - 40.0 * u, 118.0 * u, 34.0 * u)
	_r_reset = Rect2(_r_handbrake.end.x + 8.0 * u, _r_handbrake.position.y, 92.0 * u, 52.0 * sc * u)
	_r_camera = Rect2(w - sr - 10.0 * u - 68.0 * u, st + 8.0 * u, 68.0 * u, 32.0 * u)
	_r_menu = Rect2(_r_camera.position.x - 8.0 * u - 62.0 * u, st + 8.0 * u, 62.0 * u, 32.0 * u)
	# HUD on the left edge (top centre blocked the road view); timing panel right below it.
	var hw := 190.0 * u
	_r_hud = Rect2(sl + 10.0 * u, st + 8.0 * u, hw, 48.0 * u)
	_r_timing = Rect2(sl + 10.0 * u, st + 62.0 * u, hw, 72.0 * u)

# ---------------------------------------------------------------------------------------
# Input: ScreenTouch / ScreenDrag (the project emulates touches from the mouse on desktop)
# ---------------------------------------------------------------------------------------

func _consume_event() -> void:
	var vp := get_viewport()
	if vp != null:
		vp.set_input_as_handled()

func _input(event: InputEvent) -> void:
	if not enabled or not visible:
		return
	if not controls_visible:
		# Gamepad mode: the first touch on the screen brings the touch controls back.
		if event is InputEventScreenTouch and event.pressed:
			controls_visible = true
			queue_redraw()
			_consume_event()
		elif event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
			if Time.get_ticks_msec() - _last_touch_ms >= 1000:
				controls_visible = true
				queue_redraw()
		return
	if event is InputEventScreenTouch:
		_last_touch_ms = Time.get_ticks_msec()
		if event.pressed:
			_on_press(event.index, event.position)
		else:
			_on_release(event.index)
	elif event is InputEventScreenDrag:
		_last_touch_ms = Time.get_ticks_msec()
		_on_drag(event.index, event.position)
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if Time.get_ticks_msec() - _last_touch_ms < 1000:
			return
		if event.pressed:
			_on_press(-1, event.position)
		else:
			_on_release(-1)
	elif event is InputEventMouseMotion and _touch_widget.has(-1):
		if Time.get_ticks_msec() - _last_touch_ms < 1000:
			return
		_on_drag(-1, event.position)

func _widget_at(pos: Vector2) -> String:
	if not controls_visible:
		return ""
	_layout()
	for item in [
		["menu", _r_menu], ["camera", _r_camera], ["auto", _r_auto],
		["handbrake", _r_handbrake], ["reset", _r_reset], ["gear_up", _r_gear_up], ["gear_dn", _r_gear_dn],
	]:
		if (item[1] as Rect2).has_point(pos):
			return item[0]
	var c := _r_wheel.get_center()
	if _r_wheel.has_point(pos) and pos.distance_to(c) <= _r_wheel.size.x * 0.5:
		return "wheel"
	if _r_gas.has_point(pos):
		return "gas"
	if _r_brake.has_point(pos):
		return "brake"
	return ""

func _on_press(index: int, pos: Vector2) -> void:
	if _touch_widget.has(index):
		return
	var w := _widget_at(pos)
	if w == "":
		return
	_touch_widget[index] = w
	_touch_pos[index] = pos
	match w:
		"wheel":
			if _wheel_index == -1:
				_wheel_index = index
				_wheel_start_x = pos.x
				_wheel_start_value = _wheel_value
			else:
				_touch_widget.erase(index)
				_touch_pos.erase(index)
		"gas", "brake":
			_update_pedal(w)
		"gear_up":
			_gear_up_edge = true
			_pressed_btn[index] = w
		"gear_dn":
			_gear_dn_edge = true
			_pressed_btn[index] = w
		"handbrake":
			_handbrake_down = true
			_pressed_btn[index] = w
		"auto":
			auto_gearbox = not auto_gearbox
			_pressed_btn[index] = w
			auto_toggled.emit(auto_gearbox)
		"camera":
			_pressed_btn[index] = w
			camera_pressed.emit()
		"menu":
			_pressed_btn[index] = w
			menu_pressed.emit()
		"reset":
			_pressed_btn[index] = w
			reset_pressed.emit()
	handbrake = _handbrake_down
	_consume_event()
	queue_redraw()

func _on_drag(index: int, pos: Vector2) -> void:
	if not _touch_widget.has(index):
		return
	_touch_pos[index] = pos
	var w: String = _touch_widget[index]
	if w == "wheel" and index == _wheel_index:
		_update_wheel(pos.x)
	elif w == "gas" or w == "brake":
		_update_pedal(w)
	_consume_event()
	queue_redraw()

func _on_release(index: int) -> void:
	if not _touch_widget.has(index):
		return
	var w: String = _touch_widget[index]
	_touch_widget.erase(index)
	_touch_pos.erase(index)
	_pressed_btn.erase(index)
	if w == "wheel" and index == _wheel_index:
		# ACWheelControl: autoCentre on touch end.
		_wheel_index = -1
		_wheel_value = 0.0
		steer = 0.0
	elif w == "gas" or w == "brake":
		_update_pedal(w)
	elif w == "handbrake":
		_handbrake_down = false
		for k in _touch_widget:
			if _touch_widget[k] == "handbrake":
				_handbrake_down = true
		handbrake = _handbrake_down
	_consume_event()
	queue_redraw()

func _update_wheel(x: float) -> void:
	# ACWheelControl: span = MAX(60, width * 0.62 / MAX(0.5, sensitivity)).
	var span := maxf(60.0 * _u, _r_wheel.size.x * 0.62 / maxf(0.5, steer_sensitivity))
	var v := clampf(_wheel_start_value + (x - _wheel_start_x) / span, -1.0, 1.0)
	if absf(v) < steer_deadzone:
		v = 0.0
	_wheel_value = v
	steer = v

func _update_pedal(widget: String) -> void:
	var rect := _r_gas if widget == "gas" else _r_brake
	var best := 0.0
	for k in _touch_widget:
		if _touch_widget[k] != widget:
			continue
		var pos: Vector2 = _touch_pos.get(k, Vector2.ZERO)
		best = maxf(best, clampf((rect.end.y - pos.y) / maxf(1.0, rect.size.y), 0.0, 1.0))
	if widget == "gas":
		_gas_value = best
		throttle = best
	else:
		_brake_value = best
		brake = best

# ---------------------------------------------------------------------------------------
# Drawing
# ---------------------------------------------------------------------------------------

func _style(color: Color, radius: float, border: Color, border_w: float) -> StyleBoxFlat:
	var key := "%s|%.1f|%s|%.1f" % [color.to_html(true), radius, border.to_html(true), border_w]
	if _styles.has(key):
		return _styles[key]
	var sb := StyleBoxFlat.new()
	sb.bg_color = color
	sb.anti_aliasing = true
	var r := int(round(radius))
	sb.corner_radius_top_left = r
	sb.corner_radius_top_right = r
	sb.corner_radius_bottom_left = r
	sb.corner_radius_bottom_right = r
	var bw := int(round(border_w))
	sb.border_width_left = bw
	sb.border_width_right = bw
	sb.border_width_top = bw
	sb.border_width_bottom = bw
	sb.border_color = border
	_styles[key] = sb
	return sb

func _round(rect: Rect2, color: Color, radius: float, border: Color = Color(0, 0, 0, 0), border_w: float = 0.0) -> void:
	draw_style_box(_style(color, radius, border, border_w), rect)

func _draw() -> void:
	if _bold == null or size.x < 10.0:
		return
	_layout()
	var u := _u
	if controls_visible:
		_draw_controls(u)
	# ---- HUD ----
	if hud_visible:
		_draw_hud(u)

func _draw_controls(u: float) -> void:
	# ---- steering wheel (bottom left) ----
	var c := _r_wheel.get_center()
	var r := _r_wheel.size.x * 0.5
	draw_circle(c, r, Color(0, 0, 0, 0.34))
	draw_arc(c, r - 1.5 * u, 0.0, TAU, 64, Color(0.78, 0.10, 0.10, 0.6), 1.5 * u, true)
	var rr := r - 14.0 * u
	draw_arc(c, rr, 0.0, TAU, 64, Color(0.92, 0.92, 0.92, 0.95), 9.0 * u, true)
	var rot := _wheel_value * WHEEL_TURN
	for i in 3:
		var a := float(i) * TAU / 3.0 - PI * 0.5 + rot
		var dir := Vector2(cos(a), sin(a))
		draw_line(c, c + dir * (rr * 0.86), Color(0.80, 0.80, 0.80, 0.92), 7.0 * u, true)
	draw_circle(c, rr * 0.22, Color(0.16, 0.16, 0.16))
	draw_string(_bold, Vector2(_r_wheel.position.x, _r_wheel.end.y - 6.0 * u), "STEER",
		HORIZONTAL_ALIGNMENT_CENTER, _r_wheel.size.x, int(10.0 * u), Color(0.85, 0.85, 0.85, 0.8))
	# ---- pedals (bottom right) ----
	_draw_pedal(_r_gas, _gas_value, "GAS", Color(0.25, 0.82, 0.35), u)
	_draw_pedal(_r_brake, _brake_value, "BRAKE", Color(0.94, 0.28, 0.24), u)
	# ---- buttons ----
	_draw_button(_r_gear_dn, "GEAR -", u, _btn_pressed("gear_dn"))
	_draw_button(_r_gear_up, "GEAR +", u, _btn_pressed("gear_up"))
	_draw_button(_r_handbrake, "HANDBRAKE", u, _handbrake_down)
	_draw_button(_r_auto, "AUTO" if auto_gearbox else "MANUAL", u, _btn_pressed("auto"))
	_draw_button(_r_reset, "RESET", u, _btn_pressed("reset"))
	_draw_button(_r_camera, "CAMERA", u, _btn_pressed("camera"))
	_draw_button(_r_menu, "MENU", u, _btn_pressed("menu"))

func _btn_pressed(name_: String) -> bool:
	for k in _pressed_btn:
		if _pressed_btn[k] == name_:
			return true
	return false

func _draw_pedal(rect: Rect2, value: float, title: String, color: Color, u: float) -> void:
	_round(rect, Color(0, 0, 0, 0.42), 8.0 * u, Color(color.r, color.g, color.b, 0.85), 1.5 * u)
	if value > 0.001:
		var fh := (rect.size.y - 4.0 * u) * value
		var fr := Rect2(rect.position.x + 2.0 * u, rect.end.y - 2.0 * u - fh, rect.size.x - 4.0 * u, fh)
		_round(fr, Color(color.r, color.g, color.b, 0.55), 6.0 * u)
	draw_string(_bold, Vector2(rect.position.x, rect.end.y - 8.0 * u), title,
		HORIZONTAL_ALIGNMENT_CENTER, rect.size.x, int(12.0 * u), Color.WHITE)

func _draw_button(rect: Rect2, label: String, u: float, pressed: bool) -> void:
	var bg := Color(0.22, 0.22, 0.22, 0.96) if pressed else Color(0.13, 0.13, 0.13, 0.94)
	_round(rect, bg, 4.0 * u, Color(1, 1, 1, 0.13), 1.0 * u)
	var fs := int(14.0 * u)
	draw_string(_bold, Vector2(rect.position.x, rect.position.y + rect.size.y * 0.5 + float(fs) * 0.36), label,
		HORIZONTAL_ALIGNMENT_CENTER, rect.size.x, fs, Color.WHITE)

func _fmt_time(ms: int) -> String:
	if ms <= 0:
		return "--:--.---"
	return "%d:%06.3f" % [int(ms / 60000), float(ms % 60000) / 1000.0]

func _gear_text(raw: int) -> String:
	if raw == 0:
		return "R"
	if raw == 1:
		return "N"
	return str(raw - 1)

func _draw_hud(u: float) -> void:
	var hr := _r_hud
	_round(hr, Color(0.075, 0.075, 0.075, 0.94), 6.0 * u, Color(1, 1, 1, 0.10), 1.0 * u)
	var speed := float(_state.get("speed_kmh", 0.0))
	draw_string(_bold, Vector2(hr.position.x + 8.0 * u, hr.position.y + 2.0 * u + 32.0 * u * 0.82),
		"%d" % int(round(speed)), HORIZONTAL_ALIGNMENT_LEFT, -1, int(32.0 * u), Color.WHITE)
	draw_string(_bold, Vector2(hr.position.x + 88.0 * u, hr.position.y + 3.0 * u + 12.0 * u * 0.82),
		"%d rpm" % int(_state.get("rpm", 0)), HORIZONTAL_ALIGNMENT_LEFT, -1, int(12.0 * u), Color(0.8, 0.8, 0.8))
	draw_string(_bold, Vector2(hr.position.x + 146.0 * u, hr.position.y + 3.0 * u + 20.0 * u * 0.82),
		_gear_text(int(_state.get("gear", 1))), HORIZONTAL_ALIGNMENT_CENTER, 38.0 * u, int(20.0 * u), Color(0.85, 0.12, 0.12))
	# timing panel
	var tr := _r_timing
	_round(tr, Color(0.075, 0.075, 0.075, 0.94), 6.0 * u, Color(1, 1, 1, 0.10), 1.0 * u)
	var cur := int(_state.get("lap_time_ms", 0))
	var best := int(_state.get("best_lap_ms", 0))
	var last := int(_state.get("last_lap_ms", 0))
	var laps := int(_state.get("lap_count", 0))
	var x := tr.position.x + 10.0 * u
	var w := tr.size.x - 20.0 * u
	draw_string(_bold, Vector2(x, tr.position.y + 4.0 * u + 17.0 * u * 0.82), _fmt_time(cur),
		HORIZONTAL_ALIGNMENT_LEFT, w, int(17.0 * u), Color.WHITE)
	draw_string(_font, Vector2(x, tr.position.y + 30.0 * u + 10.0 * u * 0.82), "BEST " + _fmt_time(best),
		HORIZONTAL_ALIGNMENT_LEFT, w, int(10.0 * u), Color(0.9, 0.35, 0.25))
	draw_string(_font, Vector2(x, tr.position.y + 46.0 * u + 10.0 * u * 0.82), "LAST " + _fmt_time(last),
		HORIZONTAL_ALIGNMENT_LEFT, w, int(10.0 * u), Color(0.75, 0.75, 0.75))
	draw_string(_font, Vector2(x, tr.position.y + 60.0 * u + 10.0 * u * 0.82), "LAPS %d" % laps,
		HORIZONTAL_ALIGNMENT_LEFT, w, int(10.0 * u), Color(0.75, 0.75, 0.75))
