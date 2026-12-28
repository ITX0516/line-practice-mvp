extends RefCounted
## Input mapping: Assetto Corsa's default controls out of the box, fully rebindable.
## Saved to user://controls.cfg.
##
## AC defaults (cfg/controls.ini + its X360 device):
##   keyboard: arrows = steer / throttle / brake, Space = gear up, Ctrl = gear down
##   Xbox pad: left stick = steer, RT / LT = throttle / brake (linear triggers),
##             A = gear up, X = gear down, B = handbrake, Back = reset (our addition)
## Pad axes are linear: the triggers give a linear throttle and brake, the stick a linear
## steering angle (deadzone and gamma adjustable). Every key and pad button/axis can be
## rebound in the in-game panel; a key is digital (0 or 1).

signal changed

const PATH := "user://controls.cfg"
const ACTIONS := ["steer_left", "steer_right", "throttle", "brake", "handbrake", "gear_up", "gear_dn", "reset", "camera"]
const LABELS := {
	"steer_left": "左转", "steer_right": "右转", "throttle": "油门", "brake": "刹车",
	"handbrake": "手刹", "gear_up": "升档", "gear_dn": "降档", "reset": "重置车辆",
	"camera": "切换视角",
}
## AC's difficulty presets (main menu 难度): 娱乐玩家 / 中级车手 / 职业难度.
const DIFFICULTY_NAMES := ["娱乐玩家", "中级车手", "职业难度"]
const AXIS_NAMES := {
	JOY_AXIS_LEFT_X: "左摇杆X", JOY_AXIS_LEFT_Y: "左摇杆Y",
	JOY_AXIS_RIGHT_X: "右摇杆X", JOY_AXIS_RIGHT_Y: "右摇杆Y",
	JOY_AXIS_TRIGGER_LEFT: "LT/L2", JOY_AXIS_TRIGGER_RIGHT: "RT/R2",
}
const BUTTON_NAMES := {
	JOY_BUTTON_A: "A/✕", JOY_BUTTON_B: "B/○", JOY_BUTTON_X: "X/□", JOY_BUTTON_Y: "Y/△",
	JOY_BUTTON_BACK: "Back/Share", JOY_BUTTON_GUIDE: "Guide", JOY_BUTTON_START: "Start/Options",
	JOY_BUTTON_LEFT_STICK: "L3", JOY_BUTTON_RIGHT_STICK: "R3",
	JOY_BUTTON_LEFT_SHOULDER: "LB/L1", JOY_BUTTON_RIGHT_SHOULDER: "RB/R1",
	JOY_BUTTON_DPAD_UP: "十字键↑", JOY_BUTTON_DPAD_DOWN: "十字键↓",
	JOY_BUTTON_DPAD_LEFT: "十字键←", JOY_BUTTON_DPAD_RIGHT: "十字键→",
}

var keys := {}
var buttons := {}
var axes := {}
## Gamepad steering settings, AC's "转向和震动反馈设置" page: defaults are AC's own
## (sensitivity 31 %, speed 25 %, gamma 140 %, filter 35 %, deadzone 12 %, vibration 80 %).
var steer_deadzone := 0.12
var steer_gamma := 1.4
var steer_sensitivity := 0.31
var steer_speed := 0.25
var steer_filter := 0.35
var vibration := 0.8
var auto_gearbox := true
## Gamepad steering assist: speed-sensitive lock, understeer limit, auto countersteer.
var pad_assist := true
## 0 娱乐玩家 (all aids on), 1 中级车手 (factory aids), 2 职业难度 (no aids, manual).
var difficulty := 0
var _prev_reset := false
var _prev_camera := false
var _steer_ramped := 0.0
var _steer_filtered := 0.0

func _init() -> void:
	set_defaults()

func set_defaults() -> void:
	keys = {
		"steer_left": KEY_LEFT, "steer_right": KEY_RIGHT, "throttle": KEY_UP, "brake": KEY_DOWN,
		"handbrake": KEY_NONE, "gear_up": KEY_SPACE, "gear_dn": KEY_CTRL, "reset": KEY_R,
		"camera": KEY_C,
	}
	buttons = {
		"steer_left": -1, "steer_right": -1, "throttle": -1, "brake": -1,
		"handbrake": JOY_BUTTON_B, "gear_up": JOY_BUTTON_A, "gear_dn": JOY_BUTTON_X, "reset": JOY_BUTTON_BACK,
		"camera": JOY_BUTTON_Y,
	}
	axes = {"steer": JOY_AXIS_LEFT_X, "throttle": JOY_AXIS_TRIGGER_RIGHT, "brake": JOY_AXIS_TRIGGER_LEFT}
	steer_deadzone = 0.12
	steer_gamma = 1.4
	steer_sensitivity = 0.31
	steer_speed = 0.25
	steer_filter = 0.35
	vibration = 0.8
	auto_gearbox = true
	pad_assist = true
	difficulty = 0

## Applies a difficulty preset (does not save; call save_file() after).
func apply_difficulty(index: int) -> void:
	difficulty = clampi(index, 0, DIFFICULTY_NAMES.size() - 1)
	match difficulty:
		0:  # 娱乐玩家: automatic gearbox, full driving aids, gamepad assist
			auto_gearbox = true
			pad_assist = true
		1:  # 中级车手: automatic gearbox, the car's factory aids, gamepad assist
			auto_gearbox = true
			pad_assist = true
		_:  # 职业难度: manual gearbox, no aids, no gamepad assist
			auto_gearbox = false
			pad_assist = false

## AC's `assists.ini [ASSISTS]` values for the bridge: [abs, tc, stability_percent].
## abs / tc: 0 off, 1 factory, 2 on.
func driving_assists() -> Array:
	match difficulty:
		0:
			return [2, 2, 100.0]
		1:
			return [1, 1, 50.0]
		_:
			return [0, 0, 0.0]

func difficulty_name() -> String:
	return DIFFICULTY_NAMES[clampi(difficulty, 0, DIFFICULTY_NAMES.size() - 1)]

func load_file() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(PATH) != OK:
		return
	for a in ACTIONS:
		keys[a] = int(cfg.get_value("keys", a, keys[a]))
		buttons[a] = int(cfg.get_value("pad_buttons", a, buttons[a]))
	for k in axes.keys():
		axes[k] = int(cfg.get_value("pad_axes", k, axes[k]))
	steer_deadzone = clampf(float(cfg.get_value("pad_axes", "steer_deadzone", steer_deadzone)), 0.0, 0.5)
	steer_gamma = clampf(float(cfg.get_value("pad_axes", "steer_gamma", steer_gamma)), 0.3, 4.0)
	steer_sensitivity = clampf(float(cfg.get_value("pad_axes", "steer_sensitivity", steer_sensitivity)), 0.0, 1.0)
	steer_speed = clampf(float(cfg.get_value("pad_axes", "steer_speed", steer_speed)), 0.0, 1.0)
	steer_filter = clampf(float(cfg.get_value("pad_axes", "steer_filter", steer_filter)), 0.0, 1.0)
	vibration = clampf(float(cfg.get_value("pad_axes", "vibration", vibration)), 0.0, 1.0)
	auto_gearbox = bool(cfg.get_value("options", "auto_gearbox", auto_gearbox))
	pad_assist = bool(cfg.get_value("options", "pad_assist", pad_assist))
	difficulty = clampi(int(cfg.get_value("options", "difficulty", difficulty)), 0, DIFFICULTY_NAMES.size() - 1)

func save_file() -> void:
	var cfg := ConfigFile.new()
	for a in ACTIONS:
		cfg.set_value("keys", a, keys[a])
		cfg.set_value("pad_buttons", a, buttons[a])
	for k in axes.keys():
		cfg.set_value("pad_axes", k, axes[k])
	cfg.set_value("pad_axes", "steer_deadzone", steer_deadzone)
	cfg.set_value("pad_axes", "steer_gamma", steer_gamma)
	cfg.set_value("pad_axes", "steer_sensitivity", steer_sensitivity)
	cfg.set_value("pad_axes", "steer_speed", steer_speed)
	cfg.set_value("pad_axes", "steer_filter", steer_filter)
	cfg.set_value("pad_axes", "vibration", vibration)
	cfg.set_value("options", "auto_gearbox", auto_gearbox)
	cfg.set_value("options", "pad_assist", pad_assist)
	cfg.set_value("options", "difficulty", difficulty)
	cfg.save(PATH)
	changed.emit()

func set_key(action: String, code: int) -> void:
	keys[action] = code
	save_file()

func set_button(action: String, button: int) -> void:
	buttons[action] = button
	save_file()

## Binds a pad axis: steer_left/right -> steer axis, throttle -> throttle axis, brake -> brake axis.
func bind_axis(action: String, axis: int) -> bool:
	match action:
		"steer_left", "steer_right":
			axes["steer"] = axis
		"throttle":
			axes["throttle"] = axis
		"brake":
			axes["brake"] = axis
		_:
			return false
	save_file()
	return true

func key_text(code: int) -> String:
	if code == KEY_NONE or code < 0:
		return "—"
	return OS.get_keycode_string(code)

func axis_text(axis: int) -> String:
	return str(AXIS_NAMES.get(axis, "轴 %d" % axis))

func button_text(button: int) -> String:
	if button < 0:
		return "—"
	return str(BUTTON_NAMES.get(button, "键 %d" % button))

## "key / pad" text shown in the rebinding panel.
func binding_text(action: String) -> String:
	var pad := ""
	match action:
		"steer_left", "steer_right":
			pad = axis_text(int(axes["steer"]))
		"throttle":
			pad = axis_text(int(axes["throttle"]))
		"brake":
			pad = axis_text(int(axes["brake"]))
		_:
			pass
	if int(buttons.get(action, -1)) >= 0:
		pad = button_text(int(buttons[action])) if pad == "" else pad + " / " + button_text(int(buttons[action]))
	return "%s  |  手柄: %s" % [key_text(int(keys.get(action, KEY_NONE))), pad if pad != "" else "—"]

## Stick shaping: deadzone, then x^gamma (gamma 1 = linear).
static func shape(x: float, deadzone: float, gamma: float) -> float:
	var ax := absf(x)
	if ax <= deadzone:
		return 0.0
	var n := (ax - deadzone) / (1.0 - deadzone)
	return signf(x) * pow(n, maxf(gamma, 0.01))

## Current input from keyboard (digital) and pad (linear axes + buttons).
## Returns steer (-1..1, right +), throttle, brake, handbrake, gear_up, gear_dn,
## reset (rising edge only), camera (rising edge), analog (true when the pad steers).
## Pad steering goes through AC's pad settings: deadzone + gamma (stick shaping), steer
## speed (how fast the steering follows the stick) and steer filter (low-pass smoothing).
func poll(pad, dt: float = 1.0 / 60.0) -> Dictionary:
	var steer := 0.0
	var throttle := 0.0
	var brake := 0.0
	var analog := false
	# Keyboard: physical keys, so the layout works on any keyboard.
	if _key("steer_left"):
		steer -= 1.0
	if _key("steer_right"):
		steer += 1.0
	if _key("throttle"):
		throttle = 1.0
	if _key("brake"):
		brake = 1.0
	var handbrake := 1.0 if _key("handbrake") else 0.0
	var gear_up := _key("gear_up")
	var gear_dn := _key("gear_dn")
	var reset := _key("reset")
	var camera := _key("camera")
	# Pad.
	if pad != null and pad.has_pad():
		pad.update()
		var s := shape(pad.axis(int(axes["steer"])), steer_deadzone, steer_gamma)
		if absf(s) > 0.001:
			steer = s
			analog = true
		var th: float = pad.axis(int(axes["throttle"]))
		if th > 0.001:
			throttle = th
		var br: float = pad.axis(int(axes["brake"]))
		if br > 0.001:
			brake = br
		for a in ACTIONS:
			var b := int(buttons.get(a, -1))
			if b < 0 or not pad.pressed(b):
				continue
			match a:
				"steer_left":
					steer = -1.0
					analog = true
				"steer_right":
					steer = 1.0
					analog = true
				"throttle":
					throttle = 1.0
				"brake":
					brake = 1.0
				"handbrake":
					handbrake = 1.0
				"gear_up":
					gear_up = true
				"gear_dn":
					gear_dn = true
				"reset":
					reset = true
				"camera":
					camera = true
	var out_steer := clampf(steer, -1.0, 1.0)
	if analog:
		# Steer speed: how fast the steering follows the stick (100 % = 21 units/s).
		var rate := 1.0 + steer_speed * 20.0
		_steer_ramped = move_toward(_steer_ramped, steer, rate * dt)
		# Steer filter: exponential low-pass, 100 % = 150 ms time constant.
		var tau := steer_filter * 0.15
		if tau > 0.001:
			_steer_filtered += (_steer_ramped - _steer_filtered) * (1.0 - exp(-dt / tau))
		else:
			_steer_filtered = _steer_ramped
		out_steer = clampf(_steer_filtered, -1.0, 1.0)
	else:
		_steer_ramped = 0.0
		_steer_filtered = 0.0
	var reset_edge := reset and not _prev_reset
	_prev_reset = reset
	var camera_edge := camera and not _prev_camera
	_prev_camera = camera
	return {
		"steer": out_steer, "throttle": clampf(throttle, 0.0, 1.0), "brake": clampf(brake, 0.0, 1.0),
		"handbrake": handbrake, "gear_up": gear_up, "gear_dn": gear_dn, "reset": reset_edge, "analog": analog,
		"camera": camera_edge,
	}

func _key(action: String) -> bool:
	var code := int(keys.get(action, KEY_NONE))
	return code > 0 and Input.is_physical_key_pressed(code)

## HUD hint for the connected pad, else touch/keyboard.
func hint_text(pad) -> String:
	if pad != null and pad.has_pad():
		var gear_txt := "自动档" if auto_gearbox else "手动档：升档 %s / 降档 %s" % [button_text(int(buttons.get("gear_up", -1))), button_text(int(buttons.get("gear_dn", -1)))]
		var assist_txt := "辅助开" if pad_assist else "辅助关"
		if pad.family == "ps":
			return "手柄 %s · 左摇杆转向 · R2 油门 · L2 刹车 · ○ 手刹 · %s · %s · △ 视角" % [pad.pad_name, gear_txt, assist_txt]
		return "手柄 %s · 左摇杆转向 · RT 油门 · LT 刹车 · B 手刹 · %s · %s · Y 视角" % [pad.pad_name, gear_txt, assist_txt]
	return "方向键 转向/油门/刹车 · 空格/Ctrl 换档 · R 重置 · C 视角 · 支持 Xbox 360 / PS4 手柄（键位可自定义）"
