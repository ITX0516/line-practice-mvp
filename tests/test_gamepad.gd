extends SceneTree
## Headless unit test for scripts/gamepad.gd + scripts/controls.gd (no controller needed):
## trigger normalisation for both rest conventions, vendor/family detection for Xbox 360
## and PS4 pads, AC default bindings, stick shaping, and action polling with a fake pad.
## Usage: godot --headless --path . -s tests/test_gamepad.gd

class FakePad extends RefCounted:
	var a := {}
	var b := {}
	func has_pad() -> bool:
		return true
	func update() -> void:
		pass
	func axis(id: int) -> float:
		return float(a.get(id, 0.0))
	func pressed(id: int) -> bool:
		return bool(b.get(id, false))

func _initialize() -> void:
	var G = load("res://scripts/gamepad.gd")
	var C = load("res://scripts/controls.gd")
	var ok := true

	# Triggers: SDL desktop rests at -1, some Android pads rest at 0.
	ok = ok and is_equal_approx(G.trigger_value(-1.0, -1.0), 0.0)
	ok = ok and is_equal_approx(G.trigger_value(0.0, -1.0), 0.5)
	ok = ok and is_equal_approx(G.trigger_value(1.0, -1.0), 1.0)
	ok = ok and is_equal_approx(G.trigger_value(0.0, 0.0), 0.0)
	ok = ok and is_equal_approx(G.trigger_value(0.5, 0.0), 0.5)
	ok = ok and is_equal_approx(G.trigger_value(1.0, 0.0), 1.0)

	# Family: USB vendor id in the SDL guid (0x045e Microsoft, 0x054c Sony) or the name.
	ok = ok and G.family_of("Xbox 360 Controller", "030000005e0400008e02000014010000") == "xbox"
	ok = ok and G.family_of("XInput Gamepad", "") == "xbox"
	ok = ok and G.family_of("Wireless Controller", "030000004c050000cc09000011810000") == "ps"
	ok = ok and G.family_of("PS4 Controller", "") == "ps"
	ok = ok and G.family_of("DualSense Wireless Controller", "") == "ps"
	ok = ok and G.family_of("Some Generic Pad", "") == "pad"

	# No pad connected: neutral device, no errors (skipped when a real pad is plugged in).
	var pad = G.new()
	if Input.get_connected_joypads().is_empty():
		ok = ok and not pad.has_pad() and pad.axis(0) == 0.0 and not pad.pressed(0)
	else:
		ok = ok and pad.has_pad()

	# Controls: AC defaults (arrows, Space/Ctrl; pad left stick, RT/LT, A/X, B, Back).
	var c = C.new()
	ok = ok and int(c.keys["steer_left"]) == KEY_LEFT and int(c.keys["steer_right"]) == KEY_RIGHT
	ok = ok and int(c.keys["throttle"]) == KEY_UP and int(c.keys["brake"]) == KEY_DOWN
	ok = ok and int(c.keys["gear_up"]) == KEY_SPACE and int(c.keys["gear_dn"]) == KEY_CTRL
	ok = ok and int(c.axes["steer"]) == JOY_AXIS_LEFT_X
	ok = ok and int(c.axes["throttle"]) == JOY_AXIS_TRIGGER_RIGHT and int(c.axes["brake"]) == JOY_AXIS_TRIGGER_LEFT
	ok = ok and int(c.buttons["gear_up"]) == JOY_BUTTON_A and int(c.buttons["gear_dn"]) == JOY_BUTTON_X
	ok = ok and int(c.buttons["handbrake"]) == JOY_BUTTON_B and int(c.buttons["reset"]) == JOY_BUTTON_BACK
	ok = ok and c.auto_gearbox

	# Stick shaping: deadzone, linear at gamma 1, sign kept.
	ok = ok and C.shape(0.0, 0.05, 1.0) == 0.0 and C.shape(0.04, 0.05, 1.0) == 0.0
	ok = ok and is_equal_approx(C.shape(1.0, 0.05, 1.0), 1.0) and is_equal_approx(C.shape(-1.0, 0.05, 1.0), -1.0)
	ok = ok and is_equal_approx(C.shape(0.5, 0.0, 1.0), 0.5) and is_equal_approx(C.shape(0.5, 0.0, 2.0), 0.25)

	# Poll with a fake pad: linear triggers, linear stick, buttons, reset edge.
	# (steer speed 100 %, filter 0 so the stick response is direct in this check)
	c.steer_speed = 1.0
	c.steer_filter = 0.0
	var fp := FakePad.new()
	fp.a[JOY_AXIS_LEFT_X] = 1.0
	fp.a[JOY_AXIS_TRIGGER_RIGHT] = 0.5
	fp.a[JOY_AXIS_TRIGGER_LEFT] = 0.25
	fp.b[JOY_BUTTON_A] = true
	fp.b[JOY_BUTTON_B] = true
	# Steer speed 100 % (21 units/s = 0.35 per 1/60 s tick), filter 0: after 4 ticks full stick
	# has reached full steering.
	var p: Dictionary = {}
	for i in 4:
		p = c.poll(fp)
	ok = ok and is_equal_approx(float(p["steer"]), 1.0) and bool(p["analog"])
	ok = ok and is_equal_approx(float(p["throttle"]), 0.5) and is_equal_approx(float(p["brake"]), 0.25)
	ok = ok and is_equal_approx(float(p["handbrake"]), 1.0) and bool(p["gear_up"]) and not bool(p["gear_dn"])
	# Reset: rising edge only.
	fp.b[JOY_BUTTON_BACK] = true
	ok = ok and bool(c.poll(fp)["reset"]) and not bool(c.poll(fp)["reset"])
	fp.b[JOY_BUTTON_BACK] = false
	ok = ok and not bool(c.poll(fp)["reset"])
	# Release everything: neutral.
	fp.a.clear()
	fp.b.clear()
	var n: Dictionary = c.poll(fp)
	ok = ok and float(n["steer"]) == 0.0 and float(n["throttle"]) == 0.0 and float(n["brake"]) == 0.0 and not bool(n["analog"])

	print("PAD_TEST_OK" if ok else "PAD_TEST_FAIL")
	quit(0 if ok else 1)
