extends AudioStreamPlayer
## Procedural engine sound: an AudioStreamGenerator filled every frame from the engine's
## rpm and throttle (AC's own FMOD banks are not shipped, so the engine note is synthesised:
## firing frequency = rpm / 60 * cylinders / 2, a stack of harmonics that opens up with
## throttle, plus a little noise).

var cylinders: int = 6
var mix_rate: float = 22050.0
var master_gain: float = 0.55

var _playback: AudioStreamGeneratorPlayback
var _phase: float = 0.0
var _rpm_smooth: float = 900.0
var _load_smooth: float = 0.0
var _rpm: float = 900.0
var _load: float = 0.0

func _ready() -> void:
	var gen := AudioStreamGenerator.new()
	gen.mix_rate = mix_rate
	gen.buffer_length = 0.15
	stream = gen
	volume_db = -4.0
	play()
	_playback = get_stream_playback() as AudioStreamGeneratorPlayback

## Call every frame with the physics telemetry: rpm (revs) and gas (0..1).
func update_engine(delta: float, rpm: float, gas: float) -> void:
	_rpm = maxf(rpm, 600.0)
	_load = clampf(gas, 0.0, 1.0)
	# Smooth so the pitch and volume never zipper between physics steps.
	var k := 1.0 - exp(-delta * 12.0)
	_rpm_smooth += (_rpm - _rpm_smooth) * k
	_load_smooth += (_load - _load_smooth) * (1.0 - exp(-delta * 6.0))
	if _playback == null:
		return
	var frames := mini(_playback.get_frames_available(), 2048)
	if frames <= 0:
		return
	var f_fire := _rpm_smooth / 60.0 * (float(cylinders) * 0.5)
	var inc := f_fire / mix_rate
	var load := _load_smooth
	# Louder and brighter with throttle; always some idle rumble.
	var gain := (0.16 + 0.62 * load) * (0.45 + 0.55 * clampf(_rpm_smooth / 7000.0, 0.0, 1.0))
	gain *= master_gain
	for i in frames:
		_phase += inc
		if _phase >= 1.0:
			_phase -= 1.0
		var p := _phase * TAU
		var s := sin(p) * 0.55 + sin(0.5 * p) * 0.30
		s += sin(2.0 * p + 0.4) * 0.26 * (0.35 + 0.65 * load)
		s += sin(3.0 * p + 0.9) * 0.16 * (0.2 + 0.8 * load)
		s += sin(4.0 * p + 1.3) * 0.08 * load
		s += (randf() - 0.5) * 0.07 * (0.3 + load)
		_playback.push_frame(Vector2(s, s) * gain)
