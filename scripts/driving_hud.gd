extends Control
## AC-style driving HUD, drawn with _draw() over the 3D view:
##  - bottom bar: fuel bar, rpm bar with redline, big gear letter, speed, lap time
##    (current / last / best), ABS and TC lamps;
##  - pedal widget: vertical throttle (blue), brake (red) and handbrake (grey) bars with
##    a green lamp on top (lit while ABS or TC is working), like AC's pedal app.

var _state: Dictionary = {}
var _font: Font
## AC's `CarPedalsForm::isGasOk`: the throttle has been pressed fully since the app started.
var _gas_ok: bool = false

const BAR_BG := Color(0.05, 0.05, 0.06, 0.62)
const WHITE := Color(0.95, 0.95, 0.95)
const DIM := Color(0.62, 0.62, 0.62)
const RED := Color(0.92, 0.22, 0.15)
const BLUE := Color(0.15, 0.35, 1.0)
const GREEN := Color(0.2, 0.9, 0.3)
const GREY := Color(0.55, 0.55, 0.58)

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_font = ThemeDB.fallback_font

func set_state(s: Dictionary) -> void:
	_state = s
	queue_redraw()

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

func _draw() -> void:
	if _font == null or _state.is_empty():
		return
	var w := size.x
	var h := size.y
	# ---------------- bottom bar ----------------
	var bw := 800.0
	var bh := 80.0
	var bx := (w - bw) * 0.5
	var by := h - bh - 8.0
	draw_rect(Rect2(bx, by, bw, bh), BAR_BG, true)
	var small := 12
	var mid := 15
	var big := 36
	# Fuel
	var fuel := float(_state.get("fuel", 0.0))
	var cap := maxf(float(_state.get("fuel_capacity", 1.0)), 1.0)
	var frac := clampf(fuel / cap, 0.0, 1.0)
	draw_string(_font, Vector2(bx + 16, by + 20), "FUEL 燃油", HORIZONTAL_ALIGNMENT_LEFT, -1, small, DIM)
	draw_rect(Rect2(bx + 16, by + 44, 92, 9), Color(0.25, 0.25, 0.27), true)
	draw_rect(Rect2(bx + 16, by + 44, 92.0 * frac, 9), WHITE, true)
	for i in 5:
		draw_rect(Rect2(bx + 16 + 92.0 * i / 4.0 - 1.0, by + 40, 2, 4), DIM, true)
	draw_string(_font, Vector2(bx + 16, by + 70), "%.1f L" % fuel, HORIZONTAL_ALIGNMENT_LEFT, -1, small, DIM)
	# RPM bar
	var rpm := float(_state.get("rpm", 0.0))
	var max_rpm := maxf(float(_state.get("max_rpm", 8000.0)), 1000.0)
	var rfrac := clampf(rpm / max_rpm, 0.0, 1.05)
	draw_string(_font, Vector2(bx + 128, by + 20), "转速 RPM", HORIZONTAL_ALIGNMENT_LEFT, -1, small, DIM)
	var rw := 200.0
	draw_rect(Rect2(bx + 128, by + 42, rw, 12), Color(0.25, 0.25, 0.27), true)
	draw_rect(Rect2(bx + 128 + rw * 0.86, by + 42, rw * 0.14, 12), Color(0.55, 0.12, 0.1), true)
	draw_rect(Rect2(bx + 128, by + 42, rw * minf(rfrac, 1.0), 12), WHITE, true)
	if rfrac > 1.0:
		draw_rect(Rect2(bx + 128, by + 42, rw, 12), RED, false, 2.0)
	draw_string(_font, Vector2(bx + 128, by + 70), "%d rpm" % int(rpm), HORIZONTAL_ALIGNMENT_LEFT, -1, small, DIM)
	# Gear
	var gear_txt := _gear_text(int(_state.get("gear", 1)))
	var gx := bx + 372.0
	var gw := _font.get_string_size(gear_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, big + 8).x
	draw_string(_font, Vector2(gx - gw * 0.5, by + 50), gear_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, big + 8, WHITE)
	var gl := _font.get_string_size("档位", HORIZONTAL_ALIGNMENT_LEFT, -1, small).x
	draw_string(_font, Vector2(gx - gl * 0.5, by + 70), "档位", HORIZONTAL_ALIGNMENT_LEFT, -1, small, DIM)
	# Speed
	var kmh := int(round(float(_state.get("speed_kmh", 0.0))))
	var sx := bx + 448.0
	draw_string(_font, Vector2(sx, by + 46), str(kmh), HORIZONTAL_ALIGNMENT_LEFT, -1, big, WHITE)
	draw_string(_font, Vector2(sx + _font.get_string_size(str(kmh), HORIZONTAL_ALIGNMENT_LEFT, -1, big).x + 6, by + 46), "KMH", HORIZONTAL_ALIGNMENT_LEFT, -1, small, DIM)
	draw_string(_font, Vector2(sx, by + 70), "速度", HORIZONTAL_ALIGNMENT_LEFT, -1, small, DIM)
	# Lap times
	var lx := bx + 560.0
	var lap_t := int(_state.get("lap_time_ms", 0))
	var last_t := int(_state.get("last_lap_ms", 0))
	var best_t := int(_state.get("best_lap_ms", 0))
	draw_string(_font, Vector2(lx, by + 18), "单圈 第 %d 圈" % int(_state.get("lap_count", 0)), HORIZONTAL_ALIGNMENT_LEFT, -1, small, DIM)
	draw_string(_font, Vector2(lx, by + 44), _fmt_time(lap_t), HORIZONTAL_ALIGNMENT_LEFT, -1, 22, WHITE)
	draw_string(_font, Vector2(lx, by + 62), "上圈 %s" % _fmt_time(last_t), HORIZONTAL_ALIGNMENT_LEFT, -1, small, DIM)
	draw_string(_font, Vector2(lx, by + 76), "最佳 %s" % _fmt_time(best_t), HORIZONTAL_ALIGNMENT_LEFT, -1, small, GREEN if best_t > 0 else DIM)
	# ABS / TC lamps (top right of the bar)
	var abs_on := float(_state.get("abs", 0.0)) > 0.05
	var tc_on := float(_state.get("tc", 0.0)) > 0.05
	var ix := bx + bw - 92.0
	draw_string(_font, Vector2(ix, by + 20), "ABS", HORIZONTAL_ALIGNMENT_LEFT, -1, mid, RED if abs_on else Color(0.3, 0.3, 0.3))
	draw_string(_font, Vector2(ix + 42, by + 20), "TC", HORIZONTAL_ALIGNMENT_LEFT, -1, mid, GREEN if tc_on else Color(0.3, 0.3, 0.3))
	# ---------------- pedal widget: AC's built-in "Pedals" app ----------------
	# Layout from rustyAC's port (crates/rustyac-gui/src/app_pedals.rs, CarPedalsForm):
	# form 130x100, background (0.2, 0.2, 0.2, 0.9) with a white border; four 10x50 bars at
	# y = 40: CLUTCH x=35 blue, BRAKE x=50 red, GAS x=65 green, FF x=80 grey (red when the
	# force exceeds 1); GAS LED 10x5 at (65, 33): red until the throttle has been pressed
	# fully once, then green. Bar borders light up in the bar's colour while it is pressed.
	var pw := 130.0
	var ph := 100.0
	var px := bx + bw - pw - 8.0
	var py := by - ph - 14.0
	draw_rect(Rect2(px, py, pw, ph), Color(0.2, 0.2, 0.2, 0.9), true)
	draw_rect(Rect2(px, py, pw, ph), WHITE, false, 1.0)
	var clutch_in := clampf(float(_state.get("clutch", 1.0)), 0.0, 1.0)
	var clutch := clampf(1.0 - clutch_in, 0.0, 1.0)
	var gas := clampf(float(_state.get("gas", 0.0)), 0.0, 1.0)
	var brk := clampf(float(_state.get("brake", 0.0)), 0.0, 1.0)
	var ff := clampf(float(_state.get("ff", 0.0)), 0.0, 1.0)
	var ff_raw := float(_state.get("ff_raw", 0.0))
	if gas >= 0.999:
		_gas_ok = true
	# [x, value, fore colour, border colour]
	var bars := [
		[35.0, clutch, BLUE, BLUE if clutch > 0.0 else GREY],
		[50.0, brk, RED, RED if brk > 0.0 else GREY],
		[65.0, gas, GREEN, GREEN if gas >= 0.999 else GREY],
		[80.0, ff, RED if ff_raw > 1.0 else GREY, GREY],
	]
	for b in bars:
		var x := px + float(b[0])
		var y := py + 40.0
		var v: float = clampf(float(b[1]), 0.0, 1.0)
		if v > 0.0:
			draw_rect(Rect2(x, y + 50.0 * (1.0 - v), 10.0, 50.0 * v), b[2], true)
		draw_rect(Rect2(x, y, 10.0, 50.0), b[3], false, 1.0)
	# GAS LED (10x5 at 65, 33)
	draw_rect(Rect2(px + 65.0, py + 33.0, 10.0, 5.0), GREEN if _gas_ok else RED, true)
	draw_rect(Rect2(px + 65.0, py + 33.0, 10.0, 5.0), WHITE, false, 1.0)
