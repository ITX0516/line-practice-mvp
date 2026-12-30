extends Node
## Engine sound from the real Assetto Corsa Porsche 911 GT3 R samples.
##
## AC's car sound bank (`content/cars/ks_porsche_911_gt3_r_2016/sfx/*.bank`, FMOD Studio)
## stores its samples as PCM16 inside an FSB5 container. The engine layers were extracted on
## the desktop with `python-fsb5` + `ffmpeg` (32 kHz stereo OGG, ~0.6 MB total):
##   idle, onlow, onmid, onhigh, onveryhigh (throttle on)
##   offlow, offmid, offhigh (throttle off / engine braking)
##   skid (tyre slide)
## Playback: every layer loops in its own AudioStreamPlayer; every frame the layers whose
## rpm band is nearest get volume (linear crossfade between neighbours) and pitch
## (rpm / layer's rpm), throttle picks the on or the off set, and tyre slip fades in skid.

const DIR := "res://sounds/engine/"
## rpm = the revs a layer was recorded around; pitch = rpm / rpm_ref.
const ON_LAYERS := [
	{"file": "idle.ogg", "rpm": 950.0},
	{"file": "onlow.ogg", "rpm": 2300.0},
	{"file": "onmid.ogg", "rpm": 4500.0},
	{"file": "onhigh.ogg", "rpm": 6400.0},
	{"file": "onveryhigh.ogg", "rpm": 8000.0},
]
const OFF_LAYERS := [
	{"file": "offlow.ogg", "rpm": 1800.0},
	{"file": "offmid.ogg", "rpm": 4300.0},
	{"file": "offhigh.ogg", "rpm": 6800.0},
]
## Kept for main.gd (the old synth used it for the firing frequency).
var cylinders: int = 6
var master_gain: float = 0.85
var engine_gain: float = 0.75
var skid_gain: float = 0.7

var _on_players: Array[AudioStreamPlayer] = []
var _off_players: Array[AudioStreamPlayer] = []
var _on_weights: Array[float] = []
var _off_weights: Array[float] = []
var _on_pitch: Array[float] = []
var _off_pitch: Array[float] = []
var _skid_player: AudioStreamPlayer
var _skid_w: float = 0.0
var _rpm_smooth: float = 900.0
var _load_smooth: float = 0.0
var _ready_ok: bool = false

func _exit_tree() -> void:
	shutdown()

func shutdown() -> void:
	# Release looping playback before scene teardown (also when returning to the menu).
	for player: AudioStreamPlayer in _on_players + _off_players:
		if is_instance_valid(player):
			player.stop()
			player.stream = null
	if is_instance_valid(_skid_player):
		_skid_player.stop()
		_skid_player.stream = null
	_on_players.clear()
	_off_players.clear()
	_skid_player = null
	_ready_ok = false

func _ready() -> void:
	for def in ON_LAYERS:
		var p := _make_player(DIR + String(def["file"]))
		_on_players.append(p)
		_on_weights.append(0.0)
		_on_pitch.append(1.0)
	for def in OFF_LAYERS:
		var p := _make_player(DIR + String(def["file"]))
		_off_players.append(p)
		_off_weights.append(0.0)
		_off_pitch.append(1.0)
	_skid_player = _make_player(DIR + "skid.ogg")
	_skid_player.volume_db = -80.0
	_ready_ok = _on_players.size() == ON_LAYERS.size() and _on_players[0] != null
	Log.info("engine audio: real AC samples, on=%d off=%d ok=%s" % [_on_players.size(), _off_players.size(), str(_ready_ok)])

func _make_player(path: String) -> AudioStreamPlayer:
	var p := AudioStreamPlayer.new()
	var st := load(path) as AudioStream
	if st != null and "loop" in st:
		st.set("loop", true)
	if st != null:
		p.stream = st
	p.volume_db = -80.0
	add_child(p)
	p.play()
	return p

## Call every frame with the physics telemetry: rpm (revs), gas (0..1), tyre slip (1.0 =
## grip peak), on_track (false: grass/gravel).
func update_engine(delta: float, rpm: float, gas: float, slip: float = 0.0, on_track: bool = true) -> void:
	if not _ready_ok:
		return
	var r := maxf(rpm, 600.0)
	var load := clampf(gas, 0.0, 1.0)
	var k := 1.0 - exp(-delta * 12.0)
	_rpm_smooth += (r - _rpm_smooth) * k
	_load_smooth += (load - _load_smooth) * (1.0 - exp(-delta * 6.0))
	var rs := _rpm_smooth
	var ld := _load_smooth
	# ---- on-throttle set: crossfade neighbours by rpm ----
	var on_w: Array[float] = []
	on_w.resize(ON_LAYERS.size())
	on_w.fill(0.0)
	var n_on := ON_LAYERS.size()
	if rs <= float(ON_LAYERS[0]["rpm"]):
		on_w[0] = 1.0
	elif rs >= float(ON_LAYERS[n_on - 1]["rpm"]):
		on_w[n_on - 1] = 1.0
	else:
		for i in n_on - 1:
			var a: float = float(ON_LAYERS[i]["rpm"])
			var b: float = float(ON_LAYERS[i + 1]["rpm"])
			if rs >= a and rs <= b:
				var t := (rs - a) / (b - a)
				on_w[i] = 1.0 - t
				on_w[i + 1] = t
				break
	# ---- off-throttle set ----
	var off_w: Array[float] = []
	off_w.resize(OFF_LAYERS.size())
	off_w.fill(0.0)
	var n_off := OFF_LAYERS.size()
	if rs <= float(OFF_LAYERS[0]["rpm"]):
		off_w[0] = 1.0
	elif rs >= float(OFF_LAYERS[n_off - 1]["rpm"]):
		off_w[n_off - 1] = 1.0
	else:
		for i in n_off - 1:
			var a2: float = float(OFF_LAYERS[i]["rpm"])
			var b2: float = float(OFF_LAYERS[i + 1]["rpm"])
			if rs >= a2 and rs <= b2:
				var t2 := (rs - a2) / (b2 - a2)
				off_w[i] = 1.0 - t2
				off_w[i + 1] = t2
				break
	# throttle decides how much of the off-throttle (engine braking) set is heard
	var on_gain := 0.45 + 0.55 * ld
	var off_gain := (1.0 - ld) * 0.55
	var w_k := 1.0 - exp(-delta * 10.0)
	for i in n_on:
		var target: float = on_w[i] * on_gain
		_on_weights[i] += (target - _on_weights[i]) * w_k
		var p := _on_players[i]
		var pitch: float = clampf(rs / float(ON_LAYERS[i]["rpm"]), 0.55, 1.9)
		_on_pitch[i] += (pitch - _on_pitch[i]) * k
		p.pitch_scale = _on_pitch[i]
		var vol: float = _on_weights[i] * engine_gain * master_gain
		p.volume_db = linear_to_db(maxf(vol, 0.0001))
	for i in n_off:
		var target2: float = off_w[i] * off_gain
		_off_weights[i] += (target2 - _off_weights[i]) * w_k
		var p2 := _off_players[i]
		var pitch2: float = clampf(rs / float(OFF_LAYERS[i]["rpm"]), 0.55, 1.9)
		_off_pitch[i] += (pitch2 - _off_pitch[i]) * k
		p2.pitch_scale = _off_pitch[i]
		var vol2: float = _off_weights[i] * engine_gain * master_gain
		p2.volume_db = linear_to_db(maxf(vol2, 0.0001))
	# ---- tyre skid ----
	var skid_target := clampf((slip - 1.05) * 1.2, 0.0, 1.0)
	if not on_track:
		skid_target = maxf(skid_target, 0.25)
	_skid_w += (skid_target - _skid_w) * (1.0 - exp(-delta * 8.0))
	if _skid_player != null:
		_skid_player.pitch_scale = 0.9 + 0.25 * clampf(slip - 1.0, 0.0, 1.0)
		_skid_player.volume_db = linear_to_db(maxf(_skid_w * skid_gain * master_gain, 0.0001))
