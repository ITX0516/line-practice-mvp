extends CanvasLayer

signal controls_changed(steer: float, throttle: float, brake: float)

var _steer: float = 0.0
var _throttle: float = 0.0
var _brake: float = 0.0

@onready var speed_label: Label = $Root/SpeedLabel
@onready var hint_label: Label = $Root/HintLabel

func _ready() -> void:
	$Root/LeftBtn.button_down.connect(func(): _set_steer(-1.0))
	$Root/LeftBtn.button_up.connect(func(): _set_steer(0.0))
	$Root/RightBtn.button_down.connect(func(): _set_steer(1.0))
	$Root/RightBtn.button_up.connect(func(): _set_steer(0.0))
	$Root/ThrottleBtn.button_down.connect(func(): _set_throttle(1.0))
	$Root/ThrottleBtn.button_up.connect(func(): _set_throttle(0.0))
	$Root/BrakeBtn.button_down.connect(func(): _set_brake(1.0))
	$Root/BrakeBtn.button_up.connect(func(): _set_brake(0.0))

func _set_steer(v: float) -> void:
	_steer = v
	_emit()

func _set_throttle(v: float) -> void:
	_throttle = v
	_emit()

func _set_brake(v: float) -> void:
	_brake = v
	_emit()

func _emit() -> void:
	controls_changed.emit(_steer, _throttle, _brake)

func set_speed_kmh(kmh: float) -> void:
	if speed_label:
		speed_label.text = "%d km/h" % int(round(kmh))
