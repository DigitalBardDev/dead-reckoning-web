extends Node2D

signal run_started(level_id: String, seed_value: int, mode: String)
signal telemetry_updated(telemetry: Dictionary)
signal run_finished(summary: Dictionary)
signal vm_fault_recorded(fault: Dictionary)

const ThrusterCommand = preload("res://core/sim/thruster_command.gd")
const WindModel = preload("res://core/sim/wind_model.gd")
const LevelDefinitions = preload("res://core/sim/level_definitions.gd")
const Scoring = preload("res://core/sim/scoring.gd")
const SimState = preload("res://core/sim/simulation_state.gd")
const DslVm = preload("res://core/vm/vm.gd")

const MODE_MANUAL: String = "manual"
const MODE_AUTOPILOT: String = "autopilot"
const MODE_REPLAY: String = "replay"

@export var lander_scene: PackedScene = preload("res://scenes/lander/lander.tscn")

var _level_config: Dictionary = {}
var _level_node: Node2D = null
var _lander: RigidBody2D = null
var _wind_model = WindModel.new()
var _recorder = ThrusterCommand.Recorder.new()
var _vm = DslVm.new()

var _mode: String = MODE_MANUAL
var _seed: int = 1001
var _replay_log: Array[Dictionary] = []

var _fuel: float = SimState.INITIAL_FUEL
var _hull_damage: float = 0.0
var _tick: int = 0
var _status: String = Scoring.STATUS_RUNNING
var _liftoff_state: String = Scoring.LIFTOFF_NOT_REQUIRED
var _score: int = 0
var _last_off_pad_hit_tick: int = -1000
var _active: bool = false
var _last_telemetry: Dictionary = {}
var _last_score_breakdown: Dictionary = {}


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_PAUSABLE


func compile_script_preview(script_source: String) -> Dictionary:
	return DslVm.new().load_source(script_source)


func preview_level(level_id: String, run_seed: int = -1, mode: String = MODE_MANUAL) -> Dictionary:
	var canonical_id: String = LevelDefinitions.resolve_level_id(level_id)
	if canonical_id.is_empty():
		return {"ok": false, "error": "Unknown level_id '%s'." % level_id}

	_seed = LevelDefinitions.get_default_seed(canonical_id) if run_seed < 0 else run_seed
	_level_config = LevelDefinitions.get_level(canonical_id, _seed)
	_mode = mode
	_wind_model.configure(str(_level_config["wind_mode"]), _seed, canonical_id, _level_config)
	_mount_level_and_lander()

	_fuel = SimState.INITIAL_FUEL
	_hull_damage = 0.0
	_tick = 0
	_status = Scoring.STATUS_RUNNING
	_liftoff_state = Scoring.initial_liftoff_state(_level_config)
	_score = 0
	_last_off_pad_hit_tick = -1000
	_last_score_breakdown = {}
	_active = false

	if _lander != null:
		_lander.freeze_lander()

	var spawn_aero: Vector2 = _level_config["spawn_pos"]
	var ground_y: float = SimState.sample_terrain_height_at(spawn_aero.x, _level_config)
	var init_alt: float = maxf(0.0, (spawn_aero.y - SimState.LANDER_HALF_HEIGHT) - ground_y)
	var wind_aero: Vector2 = _wind_model.sample_wind(init_alt, 0.0, spawn_aero.x)
	_last_telemetry = SimState.build_telemetry(
		SimState.aero_to_godot_pos(spawn_aero),
		Vector2.ZERO,
		deg_to_rad(float(_level_config["spawn_angle_deg"])),
		0.0,
		_fuel,
		_hull_damage,
		wind_aero,
		init_alt,
		SimState.RAYCAST_MAX_RANGE,
		SimState.RAYCAST_MAX_RANGE,
		_level_config,
		0
	)
	telemetry_updated.emit(_last_telemetry)
	return {"ok": true}


func start_run(
	level_id: String,
	run_seed: int = -1,
	mode: String = MODE_MANUAL,
	script_source: String = "",
	replay_input_log: Array[Dictionary] = []
) -> Dictionary:
	var canonical_id: String = LevelDefinitions.resolve_level_id(level_id)
	if canonical_id.is_empty():
		return {"ok": false, "error": "Unknown level_id '%s'." % level_id}

	_seed = LevelDefinitions.get_default_seed(canonical_id) if run_seed < 0 else run_seed
	_level_config = LevelDefinitions.get_level(canonical_id, _seed)
	_mode = mode
	_replay_log = replay_input_log.duplicate(true)

	if _mode == MODE_AUTOPILOT:
		var compile_res: Dictionary = _vm.load_source(script_source)
		if not compile_res["ok"]:
			_active = false
			return {"ok": false, "errors": compile_res["errors"]}
	else:
		_vm.reset()

	_wind_model.configure(str(_level_config["wind_mode"]), _seed, canonical_id, _level_config)
	_recorder.start(canonical_id, _seed, _mode, script_source)

	_mount_level_and_lander()

	_fuel = SimState.INITIAL_FUEL
	_hull_damage = 0.0
	_tick = 0
	_status = Scoring.STATUS_RUNNING
	_liftoff_state = Scoring.initial_liftoff_state(_level_config)
	_score = 0
	_last_off_pad_hit_tick = -1000
	_last_score_breakdown = {}
	_active = true

	run_started.emit(canonical_id, _seed, _mode)
	return {"ok": true}


func get_status() -> String:
	return _status


func get_liftoff_state() -> String:
	return _liftoff_state


func get_score() -> int:
	return _score


func get_tick() -> int:
	return _tick


func get_fuel() -> float:
	return _fuel


func get_hull_damage() -> float:
	return _hull_damage


func get_last_telemetry() -> Dictionary:
	return _last_telemetry.duplicate()


func get_lander() -> RigidBody2D:
	return _lander


func get_pad_godot_pos() -> Vector2:
	if _level_config.is_empty():
		return Vector2.ZERO
	return SimState.aero_to_godot_pos(Vector2(float(_level_config["pad_x"]), float(_level_config["pad_y"])))


func get_level_config() -> Dictionary:
	return _level_config


func get_mode() -> String:
	return _mode


func is_running() -> bool:
	return _active and _status == Scoring.STATUS_RUNNING


func get_debug_log() -> Array[Dictionary]:
	return _vm.get_debug_log()


func get_fault_log() -> Array[Dictionary]:
	return _vm.get_fault_log()


func get_last_fault() -> Variant:
	return _vm.get_last_fault()


func get_vm():
	return _vm


func export_replay() -> Dictionary:
	return _recorder.export_replay()


func get_run_summary() -> Dictionary:
	var aero_pos: Vector2 = SimState.godot_to_aero_pos(_lander.global_position) if _lander else Vector2.ZERO
	var aero_vel: Vector2 = SimState.godot_to_aero_vel(_lander.linear_velocity) if _lander else Vector2.ZERO
	var angle_deg: float = SimState.godot_rot_to_aero_angle_deg(_lander.rotation) if _lander else 0.0
	var ang_vel_deg: float = rad_to_deg(_lander.angular_velocity) if _lander else 0.0

	var display_status: String = _status
	if _status == Scoring.STATUS_LANDED and _hull_damage > 0.0:
		display_status = "ROUGH LANDING"

	var breakdown: Dictionary = _last_score_breakdown.duplicate()
	if breakdown.is_empty():
		breakdown = {
			"precision_pts": 0.0,
			"fuel_pts": 0.0,
			"time_pts": 0.0,
			"damage_penalty": 0.0,
			"raw": 0.0,
			"final_score": _score,
		}

	var summary: Dictionary = {
		"level_id": str(_level_config.get("level_id", "")),
		"level_name": str(_level_config.get("display_name", "")),
		"seed": _seed,
		"mode": _mode,
		"status": _status,
		"display_status": display_status,
		"liftoff_state": _liftoff_state,
		"wind_zone": str(_level_config.get("wind_zone", "")),
		"tick": _tick,
		"score": _score,
		"score_breakdown": breakdown,
		"pos_x": aero_pos.x,
		"pos_y": aero_pos.y,
		"vx": aero_vel.x,
		"vy": aero_vel.y,
		"angle": angle_deg,
		"angular_vel": ang_vel_deg,
		"fuel": _fuel,
		"fuel_remaining": _fuel,
		"hull_damage": _hull_damage,
		"command_count": _recorder.input_log.size(),
		"fault_count": _vm.get_fault_log().size(),
		"last_fault": _vm.get_last_fault(),
	}
	var run_hash: String = SimState.compute_run_hash(summary)
	summary["hash"] = run_hash
	summary["run_hash"] = run_hash
	return summary


func build_verification_record() -> Dictionary:
	var summary: Dictionary = get_run_summary()
	var replay: Dictionary = _recorder.export_replay()
	return {
		"level_id": str(summary["level_id"]),
		"seed": int(summary["seed"]),
		"mode": str(summary["mode"]),
		"script": str(replay["script"]),
		"input_log": replay["input_log"],
		"status": str(summary["status"]),
		"score": int(summary["score"]),
		"tick": int(summary["tick"]),
		"fuel_remaining": float(summary["fuel_remaining"]),
		"hull_damage": float(summary["hull_damage"]),
		"run_hash": str(summary["run_hash"]),
	}


func _physics_process(_delta: float) -> void:
	if not _active or _status != Scoring.STATUS_RUNNING or _lander == null:
		return

	var aero_pos: Vector2 = SimState.godot_to_aero_pos(_lander.global_position)
	_liftoff_state = Scoring.update_liftoff_state(
		_liftoff_state,
		aero_pos,
		_level_config,
		SimState.LANDER_HALF_WIDTH,
		SimState.LANDER_HALF_HEIGHT
	)

	# Process collisions observed during the previous physics step first.
	var contacts: Array[Dictionary] = _lander.consume_step_contacts()
	if not contacts.is_empty():
		_handle_contacts(contacts)
		if _status != Scoring.STATUS_RUNNING:
			return

	var oob_res: Dictionary = Scoring.check_corridor_or_timeout(aero_pos.x, aero_pos.y, _tick, _level_config)
	if oob_res["aborted"]:
		_conclude_run(Scoring.STATUS_ABORTED, 0)
		return

	var sensors: Dictionary = _lander.sample_sensors()
	var altitude: float = float(sensors["altitude"])
	var wind_aero: Vector2 = _wind_model.sample_wind(altitude, float(_tick) * SimState.FIXED_DT, aero_pos.x)

	var telemetry: Dictionary = SimState.build_telemetry(
		_lander.global_position,
		_lander.linear_velocity,
		_lander.rotation,
		_lander.angular_velocity,
		_fuel,
		_hull_damage,
		wind_aero,
		altitude,
		float(sensors["clearance_left"]),
		float(sensors["clearance_right"]),
		_level_config,
		_tick
	)
	_last_telemetry = telemetry
	telemetry_updated.emit(telemetry)

	var raw_cmd: Dictionary = _sample_command(telemetry)
	_recorder.record(_tick, raw_cmd)

	var burn_res: Dictionary = ThrusterCommand.apply_fuel_burn(raw_cmd, _fuel, SimState.FIXED_DT)
	_fuel = float(burn_res["fuel_remaining"])
	var effective_cmd: Dictionary = burn_res["effective"]

	var dyn: Dictionary = SimState.compute_godot_forces_and_torque(
		effective_cmd,
		_lander.rotation,
		float(_level_config["gravity"]),
		wind_aero
	)
	_lander.set_step_forces(dyn["force"], float(dyn["torque"]), effective_cmd)
	_tick += 1


func _sample_command(telemetry: Dictionary) -> Dictionary:
	match _mode:
		MODE_MANUAL:
			return ThrusterCommand.from_manual_inputs(
				Input.is_action_pressed("thrust_up"),
				Input.is_action_pressed("thrust_left"),
				Input.is_action_pressed("thrust_right"),
				Input.is_action_pressed("rot_cw"),
				Input.is_action_pressed("rot_ccw"),
				Input.is_action_pressed("fine_thrust")
			)
		MODE_AUTOPILOT:
			var vm_res: Dictionary = _vm.execute_tick(telemetry, _tick)
			if not vm_res["ok"] and vm_res["fault"] != null:
				vm_fault_recorded.emit(vm_res["fault"])
			return ThrusterCommand.from_dict(vm_res["thrust"])
		MODE_REPLAY:
			if _tick < _replay_log.size():
				return ThrusterCommand.from_dict(_replay_log[_tick])
			return ThrusterCommand.zero()
		_:
			return ThrusterCommand.zero()


func _handle_contacts(contacts: Array[Dictionary]) -> void:
	var aero_pos: Vector2 = SimState.godot_to_aero_pos(_lander.global_position)
	var pre_vel_godot: Vector2 = _lander.get_pre_step_velocity()
	var aero_vel: Vector2 = SimState.godot_to_aero_vel(pre_vel_godot)
	var angle_deg: float = SimState.godot_rot_to_aero_angle_deg(_lander.rotation)

	var touched_pad: bool = false
	var touched_launch_pad: bool = false
	var touched_hazard: bool = false
	for c in contacts:
		if c.get("is_pad", false):
			touched_pad = true
		elif c.get("is_launch_pad", false):
			touched_launch_pad = true
		else:
			touched_hazard = true

	# Liftoff safeguard: ignore launch-pad resting/separation contact prior to liftoff clearance.
	if _liftoff_state == Scoring.LIFTOFF_ON_LAUNCH_PAD and touched_launch_pad and not touched_hazard and not touched_pad:
		return

	if touched_pad and Scoring.is_touchdown_allowed(_liftoff_state):
		var td: Dictionary = Scoring.evaluate_pad_touchdown(
			aero_pos.x,
			aero_vel.x,
			aero_vel.y,
			angle_deg,
			_fuel,
			SimState.INITIAL_FUEL,
			_hull_damage,
			_tick,
			_level_config,
			SimState.LANDER_HALF_WIDTH
		)
		if td["on_pad_valid"]:
			_hull_damage = float(td["hull_damage"])
			if td["status"] == Scoring.STATUS_LANDED:
				var dx_to_pad: float = float(_level_config["pad_x"]) - aero_pos.x
				_last_score_breakdown = Scoring.compute_score_breakdown(
					dx_to_pad,
					float(_level_config["pad_width"]),
					_fuel,
					SimState.INITIAL_FUEL,
					_tick,
					_hull_damage
				)
			_conclude_run(str(td["status"]), int(td["score"]))
			return
		# Straddling the pad edge counts as off-pad contact.
		touched_hazard = true

	# Returning to the launch pad after liftoff counts as off-pad contact, not victory.
	if touched_launch_pad and _liftoff_state == Scoring.LIFTOFF_CLEARED:
		touched_hazard = true

	if touched_hazard:
		var impact_speed: float = aero_vel.length()
		var hit: Dictionary = Scoring.evaluate_off_pad_contact(
			impact_speed,
			_hull_damage,
			_tick,
			_last_off_pad_hit_tick
		)
		_hull_damage = float(hit["hull_damage"])
		_last_off_pad_hit_tick = int(hit["last_hit_tick"])
		if hit["status"] == Scoring.STATUS_DESTROYED:
			_conclude_run(Scoring.STATUS_DESTROYED, 0)


func _conclude_run(final_status: String, final_score: int) -> void:
	_status = final_status
	_score = final_score
	_active = false
	if _lander != null:
		_lander.freeze_lander()
	run_finished.emit(get_run_summary())


func _mount_level_and_lander() -> void:
	if _level_node != null:
		_level_node.queue_free()
		_level_node = null
	if _lander != null:
		_lander.queue_free()
		_lander = null

	var level_packed: PackedScene = load(str(_level_config["scene_path"]))
	if level_packed != null:
		_level_node = level_packed.instantiate()
		_level_node.configure_level(str(_level_config["level_id"]), _seed)
		add_child(_level_node)

	_lander = lander_scene.instantiate()
	add_child(_lander)
	_lander.reset_for_spawn(
		SimState.aero_to_godot_pos(_level_config["spawn_pos"]),
		Vector2(float(_level_config["spawn_vel"].x), -float(_level_config["spawn_vel"].y)),
		deg_to_rad(float(_level_config["spawn_angle_deg"]))
	)
