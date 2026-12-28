extends RefCounted
## Gamepad device layer for Xbox 360 and PS4 (DualShock 4) pads — any pad Godot maps to
## SDL's standard game controller layout:
##   axes:    0/1 left stick, 2/3 right stick, 4 LT/L2, 5 RT/R2
##   buttons: 0 A/Cross, 1 B/Circle, 2 X/Square, 3 Y/Triangle, 4 Back/Share, 6 Start/Options,
##            9 LB/L1, 10 RB/R1, 11..14 D-pad up/down/left/right
## Triggers are normalised to 0..1 (released = 0) whatever their rest value is: -1 with
## SDL on Windows/Linux, 0 on some Android pads. The rest value is learned from the first
## few polls after the pad connects. Mapping to actions lives in scripts/controls.gd.

const CALIB_POLLS := 20
const TRIGGER_AXES := [JOY_AXIS_TRIGGER_LEFT, JOY_AXIS_TRIGGER_RIGHT]

var device: int = -1
var pad_name: String = ""
## "xbox", "ps" or "pad".
var family: String = "pad"

var _connected: bool = false
var _rest := {JOY_AXIS_TRIGGER_LEFT: -1.0, JOY_AXIS_TRIGGER_RIGHT: -1.0}
var _calib: int = 0

func _init() -> void:
	if not Input.joy_connection_changed.is_connected(_on_joy_connection_changed):
		Input.joy_connection_changed.connect(_on_joy_connection_changed)
	_pick_device()

func _on_joy_connection_changed(dev: int, connected: bool) -> void:
	if connected:
		if device < 0 or dev == device:
			_select(dev)
	elif dev == device:
		_connected = false
		device = -1
		pad_name = ""
		family = "pad"
		_pick_device()

func _pick_device() -> void:
	var pads: PackedInt32Array = Input.get_connected_joypads()
	if pads.size() > 0:
		_select(pads[0])

func _select(dev: int) -> void:
	device = dev
	pad_name = Input.get_joy_name(dev)
	family = family_of(pad_name, Input.get_joy_guid(dev))
	for a in TRIGGER_AXES:
		_rest[a] = Input.get_joy_axis(dev, a)
	_calib = CALIB_POLLS
	_connected = true

func has_pad() -> bool:
	return _connected and device >= 0

## Call once per physics tick: learns the released trigger value after (re)connecting.
func update() -> void:
	if not has_pad() or _calib <= 0:
		return
	_calib -= 1
	for a in TRIGGER_AXES:
		_rest[a] = minf(_rest[a], Input.get_joy_axis(device, a))

## Axis value: -1..1 for sticks, 0..1 for the triggers (released = 0).
func axis(a: int) -> float:
	if not has_pad():
		return 0.0
	var v := Input.get_joy_axis(device, a)
	if _rest.has(a):
		return trigger_value(v, _rest[a])
	return v

func pressed(button: int) -> bool:
	return has_pad() and button >= 0 and Input.is_joy_button_pressed(device, button)

## USB vendor id sits in bytes 4-5 of Godot's SDL guid (little endian): 0x045e Microsoft,
## 0x054c Sony; the name is a fallback.
static func family_of(name: String, guid: String) -> String:
	var vendor := 0
	if guid.length() >= 8:
		vendor = ("0x" + guid.substr(6, 2) + guid.substr(4, 2)).hex_to_int()
	var lower := name.to_lower()
	if vendor == 0x045e or lower.contains("xbox") or lower.contains("xinput"):
		return "xbox"
	if vendor == 0x054c or lower.contains("ps4") or lower.contains("dualshock") or lower.contains("dualsense") or lower.contains("wireless controller") or lower.contains("ps5"):
		return "ps"
	return "pad"

## Trigger axis value mapped from its rest value (rest..1) to 0..1.
static func trigger_value(v: float, rest: float) -> float:
	var span := 1.0 - rest
	if span <= 0.001:
		return 0.0
	return clampf((v - rest) / span, 0.0, 1.0)
