extends Node2D

# Deterministic, seed-driven Procedural Horizon / Sky Bands & Nebula Dust backdrop.
# Completely occludes the viewport background with layered orbital sky strata,
# soft nebula dust ribbons, distant parallax horizon ridge, and sparse zenith stars.
# Uses an isolated SHA-256 visual RNG stream so simulation RNGs and run_hash remain untouched.

const WindModel = preload("res://core/sim/wind_model.gd")

const TILE_W: float = 2800.0
const TILE_H: float = 1800.0
const LAYER_PARALLAX: Array[float] = [0.08, 0.18, 0.34]
const LAYER_COUNTS: Array[int] = [42, 22, 14]
const NEBULA_RIBBON_COUNT: int = 6
const SKY_GRADIENT_BANDS: int = 16
const RIDGE_SEGMENTS: int = 36

const PALETTES: Array[Dictionary] = [
	{
		"name": "orbital_cobalt",
		"zenith": Color(0.018, 0.030, 0.062, 1.0),
		"mid": Color(0.030, 0.052, 0.098, 1.0),
		"horizon": Color(0.058, 0.095, 0.155, 1.0),
		"ground": Color(0.022, 0.034, 0.058, 1.0),
		"nebula_a": Color(0.14, 0.32, 0.58, 1.0),
		"nebula_b": Color(0.10, 0.42, 0.56, 1.0),
		"ridge": Color(0.042, 0.064, 0.104, 0.72),
	},
	{
		"name": "nocturnal_indigo",
		"zenith": Color(0.022, 0.024, 0.060, 1.0),
		"mid": Color(0.042, 0.044, 0.098, 1.0),
		"horizon": Color(0.078, 0.072, 0.148, 1.0),
		"ground": Color(0.026, 0.028, 0.054, 1.0),
		"nebula_a": Color(0.28, 0.20, 0.56, 1.0),
		"nebula_b": Color(0.16, 0.28, 0.58, 1.0),
		"ridge": Color(0.052, 0.048, 0.098, 0.72),
	},
	{
		"name": "arctic_ion",
		"zenith": Color(0.016, 0.034, 0.056, 1.0),
		"mid": Color(0.028, 0.062, 0.092, 1.0),
		"horizon": Color(0.052, 0.110, 0.142, 1.0),
		"ground": Color(0.020, 0.040, 0.056, 1.0),
		"nebula_a": Color(0.10, 0.42, 0.48, 1.0),
		"nebula_b": Color(0.16, 0.34, 0.54, 1.0),
		"ridge": Color(0.036, 0.074, 0.098, 0.72),
	},
	{
		"name": "martian_dusk",
		"zenith": Color(0.022, 0.026, 0.054, 1.0),
		"mid": Color(0.048, 0.044, 0.082, 1.0),
		"horizon": Color(0.098, 0.068, 0.096, 1.0),
		"ground": Color(0.032, 0.026, 0.044, 1.0),
		"nebula_a": Color(0.38, 0.20, 0.32, 1.0),
		"nebula_b": Color(0.24, 0.24, 0.46, 1.0),
		"ridge": Color(0.062, 0.046, 0.068, 0.74),
	},
	{
		"name": "deep_meridian",
		"zenith": Color(0.018, 0.028, 0.048, 1.0),
		"mid": Color(0.034, 0.054, 0.082, 1.0),
		"horizon": Color(0.064, 0.096, 0.126, 1.0),
		"ground": Color(0.022, 0.034, 0.050, 1.0),
		"nebula_a": Color(0.16, 0.36, 0.46, 1.0),
		"nebula_b": Color(0.22, 0.30, 0.50, 1.0),
		"ridge": Color(0.044, 0.066, 0.088, 0.72),
	},
]

var _level_id: String = ""
var _seed_value: int = 0
var _stream_seed: int = 0
var _palette: Dictionary = PALETTES[0]
var _layers: Array[Array] = [[], [], []]
var _nebulae: Array[Dictionary] = []
var _ridge_heights: PackedFloat32Array = PackedFloat32Array()

var _level_bounds: Rect2 = Rect2(Vector2(-750.0, -680.0), Vector2(1500.0, 940.0))
var _cam_pos: Vector2 = Vector2.ZERO
var _cam_zoom: float = 1.0
var _viewport_size: Vector2 = Vector2(1152.0, 648.0)


func _ready() -> void:
	z_index = -95


func configure_seed(level_id: String, run_seed: int) -> void:
	if _level_id == level_id and _seed_value == run_seed and not _layers[0].is_empty():
		return
	_level_id = level_id
	_seed_value = run_seed
	_stream_seed = WindModel.derive_stream_seed(level_id, run_seed, "visual_starfield")

	var rng := RandomNumberGenerator.new()
	rng.seed = _stream_seed

	_palette = PALETTES[rng.randi_range(0, PALETTES.size() - 1)]
	_layers = [[], [], []]
	_nebulae.clear()
	_ridge_heights = PackedFloat32Array()

	# Deterministic elongated nebula dust ribbons across upper & mid sky
	var neb_a: Color = _palette["nebula_a"]
	var neb_b: Color = _palette["nebula_b"]
	for n_idx in range(NEBULA_RIBBON_COUNT):
		var base_c: Color = neb_a if (n_idx % 2 == 0) else neb_b
		var rx: float = rng.randf_range(240.0, 520.0)
		var ry: float = rng.randf_range(58.0, 130.0)
		var tilt: float = rng.randf_range(-0.18, 0.18)
		_nebulae.append({
			"u": rng.randf_range(0.0, TILE_W),
			"y_frac": rng.randf_range(0.14, 0.72),
			"rx": rx,
			"ry": ry,
			"tilt": tilt,
			"parallax": lerpf(0.04, 0.12, float(n_idx) / float(maxi(1, NEBULA_RIBBON_COUNT - 1))),
			"color": Color(base_c.r, base_c.g, base_c.b, rng.randf_range(0.032, 0.064)),
		})

	# Distant procedural horizon ridge silhouette profile (seamless periodic wave + deterministic noise)
	var ph1: float = rng.randf_range(0.0, TAU)
	var ph2: float = rng.randf_range(0.0, TAU)
	var ph3: float = rng.randf_range(0.0, TAU)
	for i in range(RIDGE_SEGMENTS + 1):
		var t: float = float(i) / float(RIDGE_SEGMENTS)
		var h: float = (
			28.0
			+ sin(t * TAU * 2.0 + ph1) * 20.0
			+ sin(t * TAU * 5.0 + ph2) * 11.0
			+ sin(t * TAU * 9.0 + ph3) * 5.0
		)
		_ridge_heights.append(maxf(6.0, h))

	# Sparse, restrained zenith pinpoint stars (fade out naturally near the atmospheric horizon)
	var star_tints: Array[Color] = [
		Color(0.84, 0.91, 1.0, 1.0),
		Color(0.95, 0.97, 1.0, 1.0),
		Color(0.76, 0.88, 1.0, 1.0),
		Color(1.0, 0.93, 0.82, 1.0),
	]
	for layer_idx in range(LAYER_COUNTS.size()):
		var count: int = LAYER_COUNTS[layer_idx]
		var list: Array = []
		for _i in range(count):
			var u: float = rng.randf_range(0.0, TILE_W)
			var v: float = rng.randf_range(0.0, TILE_H)
			var base_tint: Color = star_tints[rng.randi_range(0, star_tints.size() - 1)]
			var radius: float = 1.0
			var alpha: float = 0.25
			if layer_idx == 0:
				radius = rng.randf_range(0.70, 1.15)
				alpha = rng.randf_range(0.16, 0.36)
			elif layer_idx == 1:
				radius = rng.randf_range(0.95, 1.45)
				alpha = rng.randf_range(0.22, 0.44)
			else:
				radius = rng.randf_range(0.85, 1.25)
				alpha = rng.randf_range(0.08, 0.16)
			list.append({
				"u": u,
				"v": v,
				"radius": radius,
				"color": Color(base_tint.r, base_tint.g, base_tint.b, alpha),
			})
		_layers[layer_idx] = list

	queue_redraw()


func set_level_bounds(bounds_godot: Rect2) -> void:
	if bounds_godot.size.x < 10.0 or bounds_godot.size.y < 10.0:
		return
	if _level_bounds.position.distance_squared_to(bounds_godot.position) < 0.25 and _level_bounds.size.distance_squared_to(bounds_godot.size) < 0.25:
		return
	_level_bounds = bounds_godot
	queue_redraw()


func set_camera_state(cam_pos: Vector2, cam_zoom: float, viewport_size: Vector2) -> void:
	var safe_zoom: float = maxf(0.05, cam_zoom)
	if (
		_cam_pos.distance_squared_to(cam_pos) < 0.04
		and absf(_cam_zoom - safe_zoom) < 0.0005
		and _viewport_size.distance_squared_to(viewport_size) < 1.0
	):
		return
	_cam_pos = cam_pos
	_cam_zoom = safe_zoom
	_viewport_size = viewport_size
	queue_redraw()


static func _wrap_centered(val: float, span: float) -> float:
	var wrapped: float = fposmod(val + span * 0.5, span)
	return wrapped - span * 0.5


func compute_layer_star_world_pos(layer_idx: int, star_idx: int) -> Vector2:
	if layer_idx < 0 or layer_idx >= _layers.size():
		return Vector2.ZERO
	var list: Array = _layers[layer_idx]
	if star_idx < 0 or star_idx >= list.size():
		return Vector2.ZERO
	var st: Dictionary = list[star_idx]
	var p: float = LAYER_PARALLAX[layer_idx]
	var wx: float = _cam_pos.x + _wrap_centered(float(st["u"]) - _cam_pos.x * p, TILE_W)
	var wy: float = _cam_pos.y + _wrap_centered(float(st["v"]) - _cam_pos.y * p, TILE_H)
	return Vector2(wx, wy)


func get_layer_summary() -> Dictionary:
	var counts: Array[int] = []
	for l in _layers:
		counts.append(l.size())
	var first_pos: Vector2 = compute_layer_star_world_pos(0, 0) if not _layers[0].is_empty() else Vector2.ZERO
	return {
		"level_id": _level_id,
		"seed": _seed_value,
		"stream_seed": _stream_seed,
		"palette_name": str(_palette.get("name", "")),
		"sky_band_count": SKY_GRADIENT_BANDS,
		"layer_counts": counts,
		"nebula_count": _nebulae.size(),
		"ridge_points": _ridge_heights.size(),
		"level_bounds": _level_bounds,
		"parallax_factors": LAYER_PARALLAX.duplicate(),
		"first_star_pos": first_pos,
	}


func _sample_sky_color(y_world: float, sky_top_y: float, horizon_y: float) -> Color:
	var zenith_c: Color = _palette["zenith"]
	var mid_c: Color = _palette["mid"]
	var horizon_c: Color = _palette["horizon"]
	var ground_c: Color = _palette["ground"]
	var span: float = maxf(120.0, horizon_y - sky_top_y)
	var t: float = (y_world - sky_top_y) / span
	if t <= 0.0:
		return zenith_c
	if t < 0.58:
		return zenith_c.lerp(mid_c, t / 0.58)
	if t <= 1.0:
		return mid_c.lerp(horizon_c, (t - 0.58) / 0.42)
	var below_t: float = clampf((y_world - horizon_y) / 140.0, 0.0, 1.0)
	return horizon_c.lerp(ground_c, below_t)


func _draw_nebula_ellipse(center: Vector2, rx: float, ry: float, tilt: float, col: Color) -> void:
	var pts := PackedVector2Array()
	var segs: int = 24
	var ct: float = cos(tilt)
	var st: float = sin(tilt)
	for i in range(segs):
		var a: float = TAU * float(i) / float(segs)
		var lx: float = cos(a) * rx
		var ly: float = sin(a) * ry
		pts.append(center + Vector2(lx * ct - ly * st, lx * st + ly * ct))
	draw_colored_polygon(pts, col)


func _draw() -> void:
	var half_w: float = (_viewport_size.x / maxf(0.1, _cam_zoom)) * 0.5 + 180.0
	var half_h: float = (_viewport_size.y / maxf(0.1, _cam_zoom)) * 0.5 + 180.0
	var vis_rect := Rect2(_cam_pos - Vector2(half_w, half_h), Vector2(half_w * 2.0, half_h * 2.0))

	# Align sky strata smoothly to level framing bounds while covering the entire visible rect opaquely
	var sky_top_y: float = minf(vis_rect.position.y, _level_bounds.position.y - 60.0)
	var horizon_y: float = _level_bounds.position.y + _level_bounds.size.y * 0.80
	var vis_top: float = vis_rect.position.y
	var vis_bot: float = vis_rect.position.y + vis_rect.size.y

	# 1. Full-coverage opaque procedural sky bands (occludes any underlying canvas completely)
	var band_h: float = (vis_bot - vis_top) / float(SKY_GRADIENT_BANDS)
	for b in range(SKY_GRADIENT_BANDS):
		var y0: float = vis_top + float(b) * band_h
		var y_mid: float = y0 + band_h * 0.5
		var c: Color = _sample_sky_color(y_mid, sky_top_y, horizon_y)
		draw_rect(Rect2(vis_rect.position.x, y0, vis_rect.size.x, band_h + 1.5), c, true)

	# Soft atmospheric horizon glow band right along the planetary horizon line
	var glow_c: Color = _palette["horizon"]
	draw_rect(Rect2(vis_rect.position.x, horizon_y - 54.0, vis_rect.size.x, 54.0), Color(glow_c.r, glow_c.g, glow_c.b, 0.20), true)
	draw_rect(Rect2(vis_rect.position.x, horizon_y - 16.0, vis_rect.size.x, 20.0), Color(glow_c.r, glow_c.g, glow_c.b, 0.24), true)

	# 2. Seed-driven elongated nebula dust ribbons across upper & mid atmosphere
	var sky_span: float = maxf(240.0, horizon_y - sky_top_y)
	for neb in _nebulae:
		var np: float = float(neb["parallax"])
		var nx: float = _cam_pos.x + _wrap_centered(float(neb["u"]) - _cam_pos.x * np, TILE_W)
		var ny: float = sky_top_y + float(neb["y_frac"]) * sky_span + (_cam_pos.y - _level_bounds.get_center().y) * (1.0 - np) * 0.18
		var rx: float = float(neb["rx"])
		var ry: float = float(neb["ry"])
		var tilt: float = float(neb["tilt"])
		var col: Color = neb["color"]
		_draw_nebula_ellipse(Vector2(nx, ny), rx, ry, tilt, Color(col.r, col.g, col.b, col.a * 0.45))
		_draw_nebula_ellipse(Vector2(nx, ny), rx * 0.62, ry * 0.56, tilt, col)

	# 3. Sparse high-altitude stars (fade smoothly toward horizon glow so sky feels deep & uncluttered)
	var inv_zoom_scale: float = clampf(1.0 / sqrt(maxf(0.25, _cam_zoom)), 0.72, 1.35)
	for layer_idx in range(_layers.size()):
		var p: float = LAYER_PARALLAX[layer_idx]
		var list: Array = _layers[layer_idx]
		for st in list:
			var wx: float = _cam_pos.x + _wrap_centered(float(st["u"]) - _cam_pos.x * p, TILE_W)
			var wy: float = _cam_pos.y + _wrap_centered(float(st["v"]) - _cam_pos.y * p, TILE_H)
			if not vis_rect.has_point(Vector2(wx, wy)):
				continue
			if wy > horizon_y - 18.0:
				continue
			var alt_fade: float = clampf((horizon_y - wy) / maxf(120.0, sky_span * 0.45), 0.0, 1.0)
			if alt_fade < 0.08:
				continue
			var col: Color = st["color"]
			var faded := Color(col.r, col.g, col.b, col.a * alt_fade)
			var r: float = float(st["radius"]) * inv_zoom_scale
			draw_circle(Vector2(wx, wy), r, faded)

	# 4. Subtle distant parallax planetary horizon ridge silhouette (grounds the level cleanly)
	if _ridge_heights.size() >= 2:
		var ridge_p: float = 0.14
		var ridge_left: float = vis_rect.position.x - 40.0
		var ridge_w: float = vis_rect.size.x + 80.0
		var ridge_base_y: float = maxf(horizon_y + 220.0, vis_bot + 20.0)
		var ridge_poly := PackedVector2Array()
		var ridge_top := PackedVector2Array()
		var steps: int = 32
		for s in range(steps + 1):
			var fx: float = float(s) / float(steps)
			var wx: float = ridge_left + fx * ridge_w
			var sample_u: float = fposmod((wx - _cam_pos.x * (1.0 - ridge_p)) / TILE_W, 1.0)
			var f_idx: float = sample_u * float(RIDGE_SEGMENTS)
			var i0: int = clampi(int(floor(f_idx)), 0, RIDGE_SEGMENTS)
			var i1: int = clampi(i0 + 1, 0, RIDGE_SEGMENTS)
			var frac: float = f_idx - float(i0)
			var rh: float = lerpf(_ridge_heights[i0], _ridge_heights[i1], frac)
			var pt := Vector2(wx, horizon_y - rh)
			ridge_poly.append(pt)
			ridge_top.append(pt)
		ridge_poly.append(Vector2(ridge_left + ridge_w, ridge_base_y))
		ridge_poly.append(Vector2(ridge_left, ridge_base_y))
		var ridge_col: Color = _palette["ridge"]
		draw_colored_polygon(ridge_poly, ridge_col)
		var rim_col := Color(glow_c.r + 0.05, glow_c.g + 0.06, glow_c.b + 0.08, 0.36)
		draw_polyline(ridge_top, rim_col, 1.2, true)
