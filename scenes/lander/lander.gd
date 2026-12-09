extends RigidBody2D

const SimState = preload("res://core/sim/simulation_state.gd")

@onready var _sensor_rig: Node2D = $SensorRig
@onready var _ray_altitude: RayCast2D = $SensorRig/RayAltitude
@onready var _ray_left: RayCast2D = $SensorRig/RayClearanceLeft
@onready var _ray_right: RayCast2D = $SensorRig/RayClearanceRight
@onready var _plume_up: Polygon2D = $Visuals/PlumeUp
@onready var _plume_down: Polygon2D = $Visuals/PlumeDown
@onready var _plume_left: Polygon2D = $Visuals/PlumeLeft
@onready var _plume_right: Polygon2D = $Visuals/PlumeRight
@onready var _plume_cw: Polygon2D = $Visuals/PlumeCw
@onready var _plume_ccw: Polygon2D = $Visuals/PlumeCcw

var _step_force: Vector2 = Vector2.ZERO
var _step_torque: float = 0.0
var _step_contacts: Array[Dictionary] = []
var _last_free_velocity: Vector2 = Vector2.ZERO
var _pre_impact_velocity: Vector2 = Vector2.ZERO

var _pending_reset: bool = false
var _reset_pos: Vector2 = Vector2.ZERO
var _reset_vel: Vector2 = Vector2.ZERO
var _reset_rot: float = 0.0


func _ready() -> void:
	_configure_physics_properties()
	_configure_sensors()


func _configure_physics_properties() -> void:
	mass = SimState.MASS
	inertia = SimState.INERTIA
	gravity_scale = 0.0
	continuous_cd = RigidBody2D.CCD_MODE_CAST_SHAPE
	linear_damp_mode = RigidBody2D.DAMP_MODE_REPLACE
	linear_damp = 0.0
	angular_damp_mode = RigidBody2D.DAMP_MODE_REPLACE
	angular_damp = 0.0
	contact_monitor = true
	max_contacts_reported = 8
	can_sleep = false


func _configure_sensors() -> void:
	var rad: float = deg_to_rad(SimState.CLEARANCE_ANGLE_DEG)
	var r: float = SimState.RAYCAST_MAX_RANGE
	if _ray_altitude != null:
		_ray_altitude.position = Vector2(0.0, SimState.LANDER_HALF_HEIGHT)
		_ray_altitude.target_position = Vector2(0.0, r)
		_ray_altitude.exclude_parent = true
		_ray_altitude.enabled = true
	if _ray_left != null:
		_ray_left.position = Vector2.ZERO
		_ray_left.target_position = Vector2(-sin(rad) * r, cos(rad) * r)
		_ray_left.exclude_parent = true
		_ray_left.enabled = true
	if _ray_right != null:
		_ray_right.position = Vector2.ZERO
		_ray_right.target_position = Vector2(sin(rad) * r, cos(rad) * r)
		_ray_right.exclude_parent = true
		_ray_right.enabled = true


func reset_for_spawn(godot_pos: Vector2, godot_vel: Vector2, godot_rot: float) -> void:
	_configure_physics_properties()
	freeze = false
	global_position = godot_pos
	rotation = godot_rot
	linear_velocity = godot_vel
	angular_velocity = 0.0
	_step_force = Vector2.ZERO
	_step_torque = 0.0
	_step_contacts.clear()
	_last_free_velocity = godot_vel
	_pre_impact_velocity = godot_vel
	_pending_reset = true
	_reset_pos = godot_pos
	_reset_vel = godot_vel
	_reset_rot = godot_rot
	_hide_all_plumes()


func set_step_forces(force_godot: Vector2, torque_godot: float, effective_cmd: Dictionary) -> void:
	_step_force = force_godot
	_step_torque = torque_godot
	update_plumes(effective_cmd)


func sync_visual_state(
	godot_pos: Vector2,
	godot_rot: float,
	godot_vel: Vector2,
	godot_ang_vel: float,
	effective_cmd: Dictionary
) -> void:
	freeze = true
	freeze_mode = RigidBody2D.FREEZE_MODE_KINEMATIC
	global_position = godot_pos
	rotation = godot_rot
	linear_velocity = godot_vel
	angular_velocity = godot_ang_vel
	update_plumes(effective_cmd)


func update_plumes(effective_cmd: Dictionary) -> void:
	_update_plume(_plume_up, float(effective_cmd.get("up", 0.0)), true)
	_update_plume(_plume_down, float(effective_cmd.get("down", 0.0)), true)
	_update_plume(_plume_left, float(effective_cmd.get("left", 0.0)), false)
	_update_plume(_plume_right, float(effective_cmd.get("right", 0.0)), false)
	_update_plume(_plume_cw, float(effective_cmd.get("cw", 0.0)), false)
	_update_plume(_plume_ccw, float(effective_cmd.get("ccw", 0.0)), false)


func freeze_lander() -> void:
	_step_force = Vector2.ZERO
	_step_torque = 0.0
	linear_velocity = Vector2.ZERO
	angular_velocity = 0.0
	freeze = true
	_hide_all_plumes()


func _hide_all_plumes() -> void:
	for p in [_plume_up, _plume_down, _plume_left, _plume_right, _plume_cw, _plume_ccw]:
		if p != null:
			p.visible = false


func _update_plume(plume: Polygon2D, throttle: float, vertical: bool) -> void:
	if plume == null:
		return
	plume.visible = throttle > 0.01
	if plume.visible:
		var factor: float = 0.35 + throttle * 0.9
		plume.scale = Vector2(1.0, factor) if vertical else Vector2(factor, 1.0)


func consume_step_contacts() -> Array[Dictionary]:
	var copy: Array[Dictionary] = _step_contacts.duplicate(true)
	_step_contacts.clear()
	return copy


func get_pre_step_velocity() -> Vector2:
	return _pre_impact_velocity


func sample_sensors() -> Dictionary:
	if _sensor_rig != null:
		_sensor_rig.global_rotation = 0.0
	return {
		"altitude": _measure_ray(_ray_altitude),
		"clearance_left": _measure_ray(_ray_left),
		"clearance_right": _measure_ray(_ray_right),
	}


func _measure_ray(ray: RayCast2D) -> float:
	if ray == null:
		return SimState.RAYCAST_MAX_RANGE
	ray.force_raycast_update()
	if not ray.is_colliding():
		return SimState.RAYCAST_MAX_RANGE
	var dist: float = ray.global_position.distance_to(ray.get_collision_point())
	return clampf(dist, 0.0, SimState.RAYCAST_MAX_RANGE)


func _integrate_forces(state: PhysicsDirectBodyState2D) -> void:
	if _pending_reset:
		_pending_reset = false
		state.transform = Transform2D(_reset_rot, _reset_pos)
		state.linear_velocity = _reset_vel
		state.angular_velocity = 0.0
		_last_free_velocity = _reset_vel
		_pre_impact_velocity = _reset_vel
		return

	var contact_count: int = state.get_contact_count()
	if contact_count > 0:
		_pre_impact_velocity = _last_free_velocity
		for i in range(contact_count):
			var collider: Object = state.get_contact_collider_object(i)
			var is_node: bool = collider is Node
			var col_node: Node = collider as Node if is_node else null
			var is_pad: bool = col_node != null and col_node.is_in_group("landing_pad")
			var is_launch_pad: bool = col_node != null and col_node.is_in_group("launch_pad")
			var is_obstacle: bool = col_node != null and col_node.is_in_group("obstacle")
			_step_contacts.append({
				"is_pad": is_pad,
				"is_launch_pad": is_launch_pad,
				"is_obstacle": is_obstacle,
				"position": state.get_contact_collider_position(i),
				"normal": state.get_contact_local_normal(i),
			})
	else:
		_last_free_velocity = state.linear_velocity
		_pre_impact_velocity = state.linear_velocity

	if _step_force != Vector2.ZERO:
		state.apply_central_force(_step_force)
	if _step_torque != 0.0:
		state.apply_torque(_step_torque)
	_step_force = Vector2.ZERO
	_step_torque = 0.0
