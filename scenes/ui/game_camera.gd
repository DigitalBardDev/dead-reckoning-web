extends Camera2D

const OVERVIEW_MIN_ZOOM: float = 0.25
const OVERVIEW_MAX_ZOOM: float = 1.60
const FLIGHT_BASE_ZOOM: float = 0.95
const FLIGHT_MAX_ZOOM: float = 1.85
const REFERENCE_VIEWPORT_WIDTH: float = 820.0
const ZOOM_START_DISTANCE: float = 260.0
const PAD_APPROACH_OFFSET: float = 28.0
const FOLLOW_LERP: float = 5.0

var _target_pos: Vector2 = Vector2(0.0, -140.0)
var _target_zoom: float = 1.0
var _overview_mode: bool = true


func _init() -> void:
	process_callback = Camera2D.CAMERA2D_PROCESS_PHYSICS


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	make_current()


static func compute_visible_world_rect(
	camera_pos_godot: Vector2,
	camera_zoom: float,
	viewport_size: Vector2
) -> Rect2:
	var safe_zoom: float = maxf(0.01, camera_zoom)
	var safe_vp := Vector2(maxf(1.0, viewport_size.x), maxf(1.0, viewport_size.y))
	var world_size: Vector2 = safe_vp / safe_zoom
	return Rect2(camera_pos_godot - world_size * 0.5, world_size)


static func compute_fit_camera(bounds_godot: Rect2, viewport_size: Vector2) -> Dictionary:
	var safe_vp := Vector2(maxf(64.0, viewport_size.x), maxf(64.0, viewport_size.y))
	var safe_w: float = maxf(1.0, bounds_godot.size.x)
	var safe_h: float = maxf(1.0, bounds_godot.size.y)
	var zoom_x: float = safe_vp.x / safe_w
	var zoom_y: float = safe_vp.y / safe_h
	var fit_zoom: float = clampf(minf(zoom_x, zoom_y), OVERVIEW_MIN_ZOOM, OVERVIEW_MAX_ZOOM)
	var center: Vector2 = bounds_godot.get_center()
	return {
		"position": center,
		"zoom": fit_zoom,
		"visible_rect": compute_visible_world_rect(center, fit_zoom, safe_vp),
	}


static func compute_offscreen_pad_indicator(
	camera_pos_godot: Vector2,
	camera_zoom: float,
	viewport_size: Vector2,
	pad_pos_godot: Vector2,
	edge_margin: float = 36.0
) -> Dictionary:
	var safe_vp := Vector2(maxf(64.0, viewport_size.x), maxf(64.0, viewport_size.y))
	var safe_zoom: float = maxf(0.01, camera_zoom)
	var center: Vector2 = safe_vp * 0.5
	var screen_pos: Vector2 = (pad_pos_godot - camera_pos_godot) * safe_zoom + center
	var world_dist: float = camera_pos_godot.distance_to(pad_pos_godot)

	var pad_vis_margin: float = 12.0
	var on_screen: bool = (
		screen_pos.x >= pad_vis_margin
		and screen_pos.x <= safe_vp.x - pad_vis_margin
		and screen_pos.y >= pad_vis_margin
		and screen_pos.y <= safe_vp.y - pad_vis_margin
	)
	if on_screen:
		return {
			"visible": false,
			"position": screen_pos,
			"rotation": 0.0,
			"distance": world_dist,
		}

	var dir: Vector2 = screen_pos - center
	if dir.length_squared() < 1e-6:
		dir = Vector2.RIGHT
	var norm_dir: Vector2 = dir.normalized()

	var min_x: float = minf(edge_margin, safe_vp.x * 0.25)
	var max_x: float = maxf(safe_vp.x - edge_margin, safe_vp.x * 0.75)
	var min_y: float = minf(edge_margin + 36.0, safe_vp.y * 0.35)
	var max_y: float = maxf(safe_vp.y - edge_margin, safe_vp.y * 0.75)

	var t_best: float = INF
	if absf(norm_dir.x) > 1e-6:
		var tx: float = ((max_x - center.x) if norm_dir.x > 0.0 else (min_x - center.x)) / norm_dir.x
		if tx > 0.0:
			t_best = minf(t_best, tx)
	if absf(norm_dir.y) > 1e-6:
		var ty: float = ((max_y - center.y) if norm_dir.y > 0.0 else (min_y - center.y)) / norm_dir.y
		if ty > 0.0:
			t_best = minf(t_best, ty)
	if not is_finite(t_best):
		t_best = 0.0

	var clamped_pos: Vector2 = center + norm_dir * t_best
	clamped_pos.x = clampf(clamped_pos.x, min_x, max_x)
	clamped_pos.y = clampf(clamped_pos.y, min_y, max_y)

	return {
		"visible": true,
		"position": clamped_pos,
		"rotation": norm_dir.angle(),
		"distance": world_dist,
	}


func frame_level_bounds(bounds_godot: Rect2, viewport_size: Vector2, snap: bool = true) -> Dictionary:
	_overview_mode = true
	var fit: Dictionary = compute_fit_camera(bounds_godot, viewport_size)
	_target_pos = fit["position"]
	_target_zoom = float(fit["zoom"])
	if snap:
		global_position = _target_pos
		zoom = Vector2(_target_zoom, _target_zoom)
	return fit


func snap_to_targets(
	lander_pos_godot: Vector2,
	pad_pos_godot: Vector2,
	altitude: float,
	viewport_size: Vector2 = Vector2(REFERENCE_VIEWPORT_WIDTH, 600.0),
	pad_normal_aero: Vector2 = Vector2(0.0, 1.0)
) -> void:
	set_flight_targets(lander_pos_godot, pad_pos_godot, altitude, viewport_size, pad_normal_aero)
	global_position = _target_pos
	zoom = Vector2(_target_zoom, _target_zoom)


func set_targets(
	lander_pos_godot: Vector2,
	pad_pos_godot: Vector2,
	altitude: float,
	viewport_size: Vector2 = Vector2(REFERENCE_VIEWPORT_WIDTH, 600.0),
	pad_normal_aero: Vector2 = Vector2(0.0, 1.0)
) -> void:
	set_flight_targets(lander_pos_godot, pad_pos_godot, altitude, viewport_size, pad_normal_aero)


func set_flight_targets(
	lander_pos_godot: Vector2,
	pad_pos_godot: Vector2,
	_altitude: float,
	viewport_size: Vector2,
	pad_normal_aero: Vector2 = Vector2(0.0, 1.0)
) -> void:
	_overview_mode = false
	var width_scale: float = clampf(viewport_size.x / REFERENCE_VIEWPORT_WIDTH, 0.55, 1.35)
	var dist_to_pad: float = lander_pos_godot.distance_to(pad_pos_godot)
	var closeness: float = clampf(1.0 - (dist_to_pad / ZOOM_START_DISTANCE), 0.0, 1.0)
	var near_pad_weight: float = clampf(1.0 - (dist_to_pad / 320.0), 0.0, 1.0)
	var dock_weight: float = closeness * near_pad_weight
	var pad_weight: float = lerpf(0.08, 0.42, dock_weight)
	# Convert aerospace outward pad normal (+Y up) to Godot screen coordinates (+Y down)
	# so the framing offset always sits 28px in front of the pad along its approach lane.
	var pad_normal_godot := Vector2(pad_normal_aero.x, -pad_normal_aero.y)
	if pad_normal_godot.length_squared() < 1e-6:
		pad_normal_godot = Vector2(0.0, -1.0)
	else:
		pad_normal_godot = pad_normal_godot.normalized()
	_target_pos = lander_pos_godot.lerp(pad_pos_godot + pad_normal_godot * PAD_APPROACH_OFFSET, pad_weight)
	var base_z: float = FLIGHT_BASE_ZOOM * width_scale
	var max_z: float = FLIGHT_MAX_ZOOM * width_scale
	_target_zoom = lerpf(base_z, max_z, dock_weight)


func is_in_overview_mode() -> bool:
	return _overview_mode


func _physics_process(delta: float) -> void:
	var t: float = clampf(delta * FOLLOW_LERP, 0.0, 1.0)
	global_position = global_position.lerp(_target_pos, t)
	var current_z: float = lerpf(zoom.x, _target_zoom, t)
	zoom = Vector2(current_z, current_z)
