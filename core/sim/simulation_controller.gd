extends Node2D

signal run_started(level_id: String, seed_value: int, mode: String)
signal telemetry_updated(telemetry: Dictionary)
signal run_finished(summary: Dictionary)
signal vm_fault_recorded(fault: Dictionary)

const ThrusterCommand = preload("res://core/sim/thruster_command.gd")
const LevelDefinitions = preload("res://core/sim/level_definitions.gd")
const Scoring = preload("res://core/sim/scoring.gd")
const SimState = preload("res://core/sim/simulation_state.gd")
const ScoreVerifier = preload("res://core/sim/score_verifier.gd")
const DslVm = preload("res://core/vm/vm.gd")
const CapabilityCatalog = preload("res://core/progression/capability_catalog.gd")
const ReplayGhost = preload("res://core/sim/replay_ghost.gd")
const GhostLanderScript = preload("res://scenes/lander/ghost_lander.gd")

const MODE_MANUAL: String = "manual"
const MODE_AUTOPILOT: String = "autopilot"
const MODE_REPLAY: String = "replay"

@export var lander_scene: PackedScene = preload("res://scenes/lander/lander.tscn")

var _sim = SimState.new()
var _ghost = ReplayGhost.new()
var _level_node: Node2D = null
var _lander: RigidBody2D = null
var _ghost_visual: Node2D = null

var _mode: String = MODE_MANUAL
var _seed: int = 1001
var _replay_log: Array[Dictionary] = []
var _active: bool = false
var _is_sandbox_run: bool = false
var _sim_speed_steps: int = 1
var _is_paused: bool = false
var _last_seen_fault_seq: int = 0
var _last_score_breakdown: Dictionary = {}
var _last_verification: Dictionary = {}
var _last_finished_record: Dictionary = {}


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_INHERIT


func set_sim_speed(speed_multiplier: float) -> void:
	if speed_multiplier >= 3.5:
		_sim_speed_steps = 4
	elif speed_multiplier >= 1.5:
		_sim_speed_steps = 2
	else:
		_sim_speed_steps = 1


func get_sim_speed() -> float:
	return float(_sim_speed_steps)


func get_sim_speed_steps() -> int:
	return _sim_speed_steps


func set_paused(paused: bool) -> void:
	_is_paused = paused


func is_paused() -> bool:
	return _is_paused


func compile_script_preview(script_source: String, capability_mask: int = CapabilityCatalog.ALL_MASK) -> Dictionary:
	return DslVm.new().load_source(script_source, capability_mask)


func preview_level(level_id: String, run_seed: int = -1, mode: String = MODE_MANUAL) -> Dictionary:
	var canonical_id: String = LevelDefinitions.resolve_level_id(level_id)
	if canonical_id.is_empty():
		return {"ok": false, "error": "Unknown level_id '%s'." % level_id}

	_seed = LevelDefinitions.get_default_seed(canonical_id) if run_seed < 0 else run_seed
	_mode = mode
	_active = false
	_is_sandbox_run = false
	_last_seen_fault_seq = 0
	_last_score_breakdown = {}
	_last_verification = {}
	_last_finished_record = {}

	var start_res: Dictionary = _sim.start(canonical_id, _seed, "")
	if not start_res["ok"]:
		return start_res

	_mount_level_and_lander()
	if _lander != null:
		_lander.sync_visual_state(_sim.godot_pos, _sim.godot_rot, Vector2.ZERO, 0.0, ThrusterCommand.zero())
	_sync_level_hazards()
	_reset_and_sync_ghost(0)

	var tel: Dictionary = _sim._sample_telemetry()
	_sim.last_telemetry = tel
	telemetry_updated.emit(tel)
	return {"ok": true}


func start_run(
	level_id: String,
	run_seed: int = -1,
	mode: String = MODE_MANUAL,
	script_source: String = "",
	replay_input_log: Array[Dictionary] = [],
	capability_mask: int = CapabilityCatalog.ALL_MASK,
	is_sandbox: bool = false
) -> Dictionary:
	var canonical_id: String = LevelDefinitions.resolve_level_id(level_id)
	if canonical_id.is_empty():
		return {"ok": false, "error": "Unknown level_id '%s'." % level_id}

	_seed = LevelDefinitions.get_default_seed(canonical_id) if run_seed < 0 else run_seed
	_mode = mode
	_is_sandbox_run = is_sandbox
	_replay_log = replay_input_log.duplicate(true)
	_last_seen_fault_seq = 0
	_last_score_breakdown = {}
	_last_verification = {}
	_last_finished_record = {}

	var script_for_sim: String = script_source if _mode == MODE_AUTOPILOT else ""
	var start_res: Dictionary = _sim.start(canonical_id, _seed, script_for_sim, capability_mask)
	if not start_res["ok"]:
		_active = false
		return start_res

	_mount_level_and_lander()
	if _lander != null:
		_lander.sync_visual_state(_sim.godot_pos, _sim.godot_rot, _sim.godot_vel, _sim.godot_ang_vel, ThrusterCommand.zero())
	_sync_level_hazards()
	_reset_and_sync_ghost(0)

	var init_tel: Dictionary = _sim._sample_telemetry()
	_sim.last_telemetry = init_tel
	telemetry_updated.emit(init_tel)

	_active = true
	run_started.emit(canonical_id, _seed, _mode)
	return {"ok": true}


func _is_text_input_focused() -> bool:
	var vp: Viewport = get_viewport()
	if vp != null:
		var focus_owner: Control = vp.gui_get_focus_owner()
		if (focus_owner is TextEdit) or (focus_owner is LineEdit):
			return true
	var tree: SceneTree = get_tree()
	if tree != null and tree.root != null:
		var root_focus: Control = tree.root.gui_get_focus_owner()
		if (root_focus is TextEdit) or (root_focus is LineEdit):
			return true
	return false


func is_fine_thrust_limiter_active() -> bool:
	if _is_text_input_focused():
		return false
	return Input.is_action_pressed("fine_thrust") or Input.is_key_pressed(KEY_SHIFT)


func step_one_tick() -> void:
	if not _active or _sim.status != Scoring.STATUS_RUNNING:
		return

	var raw_cmd: Dictionary = ThrusterCommand.zero()
	match _mode:
		MODE_MANUAL:
			if _is_text_input_focused():
				raw_cmd = ThrusterCommand.zero()
			else:
				raw_cmd = ThrusterCommand.from_manual_inputs(
					Input.is_action_pressed("thrust_up"),
					Input.is_action_pressed("thrust_left"),
					Input.is_action_pressed("thrust_right"),
					Input.is_action_pressed("rot_cw"),
					Input.is_action_pressed("rot_ccw"),
					is_fine_thrust_limiter_active(),
					Input.is_action_pressed("thrust_down")
				)
			_sim.step_with_command(raw_cmd)
		MODE_AUTOPILOT:
			_sim.step_with_script()
			var faults: Array[Dictionary] = _sim.vm.get_fault_log()
			for entry in faults:
				var seq: int = int(entry.get("seq", 0))
				if seq > _last_seen_fault_seq:
					_last_seen_fault_seq = seq
					vm_fault_recorded.emit(entry)
			raw_cmd = _sim.vm.get_last_thrust()
		MODE_REPLAY:
			if _sim.tick < _replay_log.size():
				raw_cmd = ThrusterCommand.from_dict(_replay_log[_sim.tick])
			_sim.step_with_command(raw_cmd)
		_:
			_sim.step_with_command(raw_cmd)

	if not _sim.last_telemetry.is_empty():
		telemetry_updated.emit(_sim.last_telemetry)

	var active_plumes: Dictionary = raw_cmd if _sim.fuel > 0.0 and _sim.status == Scoring.STATUS_RUNNING else ThrusterCommand.zero()
	if _lander != null:
		_lander.sync_visual_state(_sim.godot_pos, _sim.godot_rot, _sim.godot_vel, _sim.godot_ang_vel, active_plumes)
	_sync_level_hazards()
	_sync_ghost_to_active_tick()

	if _sim.status != Scoring.STATUS_RUNNING:
		_conclude_run()


func verify_last_run() -> Dictionary:
	if _last_finished_record.is_empty():
		_last_verification = ScoreVerifier.verify_run({})
		return _last_verification.duplicate(true)
	_last_verification = ScoreVerifier.verify_run(_last_finished_record)
	return _last_verification.duplicate(true)


func get_last_verification() -> Dictionary:
	return _last_verification.duplicate(true)


func get_status() -> String:
	return _sim.status


func get_liftoff_state() -> String:
	return _sim.liftoff_state


func get_score() -> int:
	return _sim.score


func get_tick() -> int:
	return _sim.tick


func get_fuel() -> float:
	return _sim.fuel


func get_initial_fuel() -> float:
	return _sim.initial_fuel


func get_hull_damage() -> float:
	return _sim.hull_damage


func get_last_telemetry() -> Dictionary:
	return _sim.last_telemetry.duplicate()


func get_lander() -> RigidBody2D:
	return _lander


func set_ghost_replay(replay_record: Dictionary, sync_now: bool = true) -> Dictionary:
	var res: Dictionary = _ghost.load_replay(replay_record)
	if bool(res.get("ok", false)):
		if sync_now:
			_sync_ghost_to_active_tick()
	elif _ghost_visual != null:
		_ghost_visual.sync_pose(_ghost.get_pose())
	return res


func clear_ghost_replay() -> void:
	_ghost.clear()
	if _ghost_visual != null:
		_ghost_visual.sync_pose(_ghost.get_pose())


func set_ghost_enabled(enabled: bool) -> void:
	_ghost.set_enabled(enabled)
	_sync_ghost_to_active_tick()


func is_ghost_enabled() -> bool:
	return _ghost.is_enabled()


func has_ghost_replay() -> bool:
	return _ghost.is_loaded()


func get_ghost_pose() -> Dictionary:
	return _ghost.get_pose()


func get_ghost_visual() -> Node2D:
	return _ghost_visual


func build_pb_replay_record(verified: bool = false) -> Dictionary:
	return ReplayGhost.build_replay_record(_sim, verified)


func get_pad_godot_pos() -> Vector2:
	if _sim.level.is_empty():
		return Vector2.ZERO
	return SimState.aero_to_godot_pos(Vector2(float(_sim.level["pad_x"]), float(_sim.level["pad_y"])))


func get_level_config() -> Dictionary:
	return _sim.level


func get_capability_mask() -> int:
	return _sim.capability_mask


func get_active_projectiles() -> Array[Dictionary]:
	return _sim.active_projectiles.duplicate(true)


func get_turret_states() -> Array[Dictionary]:
	return _sim.turret_states.duplicate(true)


func get_door_trigger_ticks() -> Dictionary:
	return _sim.door_trigger_ticks.duplicate(true)


func get_mode() -> String:
	return _mode


func is_running() -> bool:
	return _active and _sim.status == Scoring.STATUS_RUNNING


func get_debug_log() -> Array[Dictionary]:
	return _sim.vm.get_debug_log()


func get_fault_log() -> Array[Dictionary]:
	return _sim.vm.get_fault_log()


func get_last_fault() -> Variant:
	return _sim.vm.get_last_fault()


func get_vm():
	return _sim.vm


func export_replay() -> Dictionary:
	return _sim.recorder.export_replay()


func get_run_summary() -> Dictionary:
	var base: Dictionary = _sim.get_summary()
	var display_status: String = str(base["status"])
	if display_status == Scoring.STATUS_LANDED and float(base["hull_damage"]) > 0.0:
		display_status = "ROUGH LANDING"

	var breakdown: Dictionary = _last_score_breakdown.duplicate()
	if breakdown.is_empty():
		breakdown = {
			"precision_pts": 0.0,
			"fuel_pts": 0.0,
			"time_pts": 0.0,
			"damage_penalty": 0.0,
			"raw": 0.0,
			"final_score": int(base["score"]),
		}

	var summary: Dictionary = base.duplicate(true)
	summary["level_name"] = str(_sim.level.get("display_name", ""))
	summary["display_status"] = display_status
	summary["score_breakdown"] = breakdown
	summary["fault_count"] = _sim.vm.get_total_fault_count()
	summary["last_fault"] = _sim.vm.get_last_fault()
	summary["is_sandbox"] = _is_sandbox_run
	summary["verification"] = _last_verification.duplicate(true)
	return summary


func build_verification_record() -> Dictionary:
	return _sim.build_verification_record()


func _physics_process(_delta: float) -> void:
	if _is_paused or not _active or _sim.status != Scoring.STATUS_RUNNING:
		return
	for _step_idx in range(_sim_speed_steps):
		if not _active or _sim.status != Scoring.STATUS_RUNNING:
			break
		step_one_tick()


func _conclude_run() -> void:
	_active = false
	if _sim.status == Scoring.STATUS_LANDED:
		_last_score_breakdown = Scoring.compute_score_breakdown(
			_sim.pad_tangent_offset,
			float(_sim.level["pad_width"]),
			_sim.fuel,
			_sim.initial_fuel,
			_sim.tick,
			_sim.hull_damage,
			Scoring.get_time_bonus_horizon(_sim.level)
		)
	if _lander != null:
		_lander.freeze_lander()
	_last_finished_record = build_verification_record()
	if _is_sandbox_run:
		_last_verification = {
			"verdict": "UNVERIFIED",
			"skipped": true,
			"sandbox": true,
			"reasons": ["Score verification skipped for sandbox run."],
			"replayed": {},
		}
	elif _sim.status == Scoring.STATUS_LANDED:
		_last_verification = ScoreVerifier.verify_run(_last_finished_record)
	else:
		_last_verification = {
			"verdict": "UNVERIFIED",
			"skipped": true,
			"reasons": ["Score verification skipped for non-LANDED terminal status '%s'." % _sim.status],
			"replayed": {},
		}
	run_finished.emit(get_run_summary())


func _mount_level_and_lander() -> void:
	if _level_node != null:
		if _level_node.get_parent() == self:
			remove_child(_level_node)
		_level_node.queue_free()
		_level_node = null
	if _lander != null:
		if _lander.get_parent() == self:
			remove_child(_lander)
		_lander.queue_free()
		_lander = null
	if _ghost_visual != null:
		if _ghost_visual.get_parent() == self:
			remove_child(_ghost_visual)
		_ghost_visual.queue_free()
		_ghost_visual = null

	var level_packed: PackedScene = load(str(_sim.level["scene_path"]))
	if level_packed != null:
		_level_node = level_packed.instantiate()
		_level_node.configure_level(str(_sim.level["level_id"]), _seed)
		add_child(_level_node)

	_ghost_visual = GhostLanderScript.new()
	add_child(_ghost_visual)

	_lander = lander_scene.instantiate()
	add_child(_lander)
	_lander.reset_for_spawn(
		_sim.godot_pos,
		_sim.godot_vel,
		_sim.godot_rot
	)


func _sync_level_hazards() -> void:
	if _level_node != null and _level_node.has_method("update_hazards"):
		_level_node.update_hazards(_sim.tick, _sim.active_projectiles, _sim.door_trigger_ticks, _sim.turret_states)


func _ghost_matches_active_run() -> bool:
	if not _ghost.is_loaded() or _sim.level.is_empty():
		return false
	return _ghost.matches_run(str(_sim.level.get("level_id", "")), _seed, _mode)


func _reset_and_sync_ghost(target_tick: int) -> void:
	if _ghost_matches_active_run():
		_ghost.reset()
		if _ghost.is_enabled():
			_ghost.sync_to_tick(target_tick)
		if _ghost_visual != null:
			_ghost_visual.sync_pose(_ghost.get_pose())
	elif _ghost_visual != null:
		_ghost_visual.sync_pose({"loaded": false, "visible": false})


func _sync_ghost_to_active_tick() -> void:
	if _ghost_matches_active_run():
		if _ghost.is_enabled():
			_ghost.sync_to_tick(_sim.tick)
		if _ghost_visual != null:
			_ghost_visual.sync_pose(_ghost.get_pose())
	elif _ghost_visual != null:
		_ghost_visual.sync_pose({"loaded": false, "visible": false})
