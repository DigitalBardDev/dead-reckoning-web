extends SceneTree

const Compiler = preload("res://core/vm/compiler.gd")
const DslVm = preload("res://core/vm/vm.gd")
const LevelDefinitions = preload("res://core/sim/level_definitions.gd")
const Scoring = preload("res://core/sim/scoring.gd")
const SimState = preload("res://core/sim/simulation_state.gd")
const ScoreVerifier = preload("res://core/sim/score_verifier.gd")
const StarterTemplate = preload("res://core/sim/starter_template.gd")

const ORACLE_SEEDS_PER_LEVEL: int = 100
const MIN_SURVIVAL_RATE: float = 0.98
const FUZZ_CASE_COUNT: int = 1000
const FUZZ_TICKS_PER_PROGRAM: int = 60
const FUZZ_SEED: int = 20260401
const MAX_MS_PER_FUZZ_CASE: int = 500

# Unified closed-loop PID/PD oracle script in the custom DSL handling:
# - Level 1 (1g, 0 wind, pronounced elevation ridges)
# - Level 2 (3g, steady crosswind breeze)
# - Level 3 (1.5g, launch-pad liftoff -> obstacle gate/spire -> localized pad wind)
# - Level 4 (1.5g, launch-pad liftoff -> overhead vertical gate -> dual horizontal gates -> localized pad wind)
const ORACLE_AUTOPILOT_SCRIPT: String = """
let started_on_ground = false
let checked_start = false

fn on_tick() {
	if not checked_start {
		checked_start = true
		if altitude < 5.0 {
			started_on_ground = true
		}
	}

	let abs_dx = abs(dx_to_pad)
	let target_vy = -2.4
	let target_vx = 0.0

	if started_on_ground {
		if vgate_dist < 999.0 {
			# Overhead vertical gate traversal (Level 4)
			target_vx = clamp(vgate_dx * 0.55, -20.0, 20.0)
			if abs(vgate_dx) < 22.0 {
				target_vy = 34.0
			} elif vgate_dist < 50.0 {
				target_vy = 2.0
			} else {
				target_vy = 16.0
			}
		} elif obstacle_dist < 999.0 {
			# Horizontal gates and spires (Levels 3 & 4)
			target_vy = clamp(obstacle_gap_dy * 0.52, -26.0, 32.0)

			if abs(obstacle_gap_dy) < 28.0 and lidar_x > 55.0 {
				let max_vx = 52.0
				if obstacle_dist < 85.0 {
					max_vx = 38.0
				}
				if abs_dx < 110.0 {
					max_vx = min(max_vx, 18.0)
				}
				target_vx = clamp(dx_to_pad * 0.42, -max_vx, max_vx)
			} elif obstacle_dist < 155.0 or lidar_x < 105.0 {
				target_vx = clamp(dx_to_pad * 0.05, -4.0, 4.0)
			} else {
				target_vx = clamp(dx_to_pad * 0.24, -26.0, 26.0)
			}

			if lidar_down < 36.0 {
				target_vy = max(target_vy, 14.0)
			}
			if lidar_up < 32.0 {
				target_vy = min(target_vy, -12.0)
			}
		} elif abs_dx > 36.0 {
			# Cleared all obstacles -> smooth braking approach to target pad
			target_vx = clamp(dx_to_pad * 0.24, -44.0, 44.0)
			let desired_dy = -85.0
			target_vy = clamp((dy_to_pad - desired_dy) * 0.28, -22.0, 16.0)
			if lidar_down < 50.0 {
				target_vy = max(target_vy, 12.0)
			}
		} else {
			# Final controlled touchdown on target pad
			target_vx = clamp(dx_to_pad * 0.30, -9.0, 9.0)
			if lidar_down > 75.0 {
				target_vy = -24.0
			} elif lidar_down > 25.0 {
				target_vy = -9.5
			} else {
				target_vy = -2.4
			}
		}
	} else {
		# Airborne start (Level 1 1g hills & Level 2 3g crosswind)
		let max_vx = 42.0
		if abs_dx < 60.0 {
			max_vx = 14.0
		}
		target_vx = clamp(dx_to_pad * 0.32, -max_vx, max_vx)

		if abs_dx > 42.0 {
			let min_clr = min(altitude, min(clearance_left, clearance_right))
			if min_clr < 70.0 {
				target_vy = 16.0
			} elif altitude < 105.0 {
				target_vy = 3.0
			} elif altitude > 200.0 {
				target_vy = -16.0
			} else {
				target_vy = -2.5
			}
		} elif altitude > 80.0 {
			target_vy = -26.0
		} elif altitude > 22.0 {
			target_vy = -9.0
		} else {
			target_vy = -2.4
		}
	}

	let hover_up = (-gravity * mass - wind_y) / max_thrust_up
	let up_cmd = clamp(hover_up + (target_vy - vy) * 0.30, 0.0, 1.0)

	let lat_accel = (target_vx - vx) * 2.15 - (wind_x / mass)
	let lat_norm = (lat_accel * mass) / max_thrust_lat
	let right_cmd = clamp(lat_norm, 0.0, 1.0)
	let left_cmd = clamp(-lat_norm, 0.0, 1.0)

	let rot_cmd = (-angle * 0.10) - (angular_vel * 0.05)
	let cw_cmd = clamp(rot_cmd, 0.0, 1.0)
	let ccw_cmd = clamp(-rot_cmd, 0.0, 1.0)

	set_thrust(up_cmd, left_cmd, right_cmd, cw_cmd, ccw_cmd)
}
"""

var _failures: Array[String] = []
var _ran: bool = false


func _process(_delta: float) -> bool:
	if _ran:
		return true
	_ran = true

	var t_start: int = Time.get_ticks_msec()
	_run_solvability_oracle()
	_run_grammar_and_mutation_fuzzer()
	var total_ms: int = Time.get_ticks_msec() - t_start

	if _failures.is_empty():
		print("[TIER2] PASS: All Tier 2 oracle & fuzz checks passed in %d ms." % total_ms)
		quit(0)
	else:
		for msg in _failures:
			push_error("[TIER2] FAIL: " + msg)
			printerr("[TIER2] FAIL: " + msg)
		printerr("[TIER2] %d failure(s) detected (%d ms)." % [_failures.size(), total_ms])
		quit(1)
	return true


func _run_solvability_oracle() -> void:
	print("[TIER2][ORACLE] Starting 100-seed solvability oracle across Levels 1..4...")
	var compiled: Dictionary = Compiler.compile(ORACLE_AUTOPILOT_SCRIPT)
	if not compiled["ok"]:
		_failures.append("Oracle autopilot script failed to compile: %s" % str(compiled["errors"]))
		return

	var bytecode: Dictionary = compiled["bytecode"]
	var level_ids: PackedStringArray = LevelDefinitions.get_all_level_ids()

	for level_id in level_ids:
		var t_lvl: int = Time.get_ticks_msec()
		var landed: int = 0
		var clean: int = 0
		var rough: int = 0
		var destroyed: int = 0
		var aborted: int = 0
		var verified_checks: int = 0

		var score_sum: float = 0.0
		var score_min: int = 1000
		var score_max: int = 0
		var fuel_sum: float = 0.0
		var fuel_min: float = 100.0
		var fuel_max: float = 0.0

		for s in range(1, ORACLE_SEEDS_PER_LEVEL + 1):
			var runner = SimState.new()
			var start_res: Dictionary = runner.start(level_id, s)
			if not start_res["ok"]:
				_failures.append("Oracle failed to start %s seed %d" % [level_id, s])
				continue

			var inv: Dictionary = LevelDefinitions.validate_level_invariants(runner.level)
			if not inv["ok"]:
				_failures.append("Level invariant failure on %s seed %d: %s" % [level_id, s, str(inv["errors"])])
				continue

			runner.mode = "autopilot"
			runner.script_source = ORACLE_AUTOPILOT_SCRIPT
			runner.recorder.mode = "autopilot"
			runner.recorder.script_source = ORACLE_AUTOPILOT_SCRIPT
			runner.vm.load_bytecode(bytecode)

			for _t in range(LevelDefinitions.MAX_TICKS + 1):
				if runner.status != Scoring.STATUS_RUNNING:
					break
				runner.step_with_script()

			var summary: Dictionary = runner.get_summary()
			var st: String = str(summary["status"])
			var sc: int = int(summary["score"])
			var init_fl: float = maxf(1e-6, float(summary["initial_fuel"]))
			var fl_pct: float = clampf((float(summary["fuel"]) / init_fl) * 100.0, 0.0, 100.0)

			if bool(runner.level.get("starts_on_launch_pad", false)) and st == Scoring.STATUS_LANDED:
				if str(summary["liftoff_state"]) != Scoring.LIFTOFF_CLEARED:
					_failures.append("%s seed %d reported LANDED without CLEARED liftoff state!" % [level_id, s])

			match st:
				Scoring.STATUS_LANDED:
					landed += 1
					if float(summary["hull_damage"]) == 0.0:
						clean += 1
					else:
						rough += 1
					score_sum += float(sc)
					score_min = mini(score_min, sc)
					score_max = maxi(score_max, sc)
					fuel_sum += fl_pct
					fuel_min = minf(fuel_min, fl_pct)
					fuel_max = maxf(fuel_max, fl_pct)
				Scoring.STATUS_DESTROYED:
					destroyed += 1
				_:
					aborted += 1

			# Deterministically verify score on sampled seeds per level.
			if s == 1 or s == 50 or s == 100:
				var rec: Dictionary = runner.build_verification_record()
				var ver: Dictionary = ScoreVerifier.verify_run(rec)
				if ver["verdict"] != ScoreVerifier.RESULT_VERIFIED:
					_failures.append("Score verification MISMATCH on %s seed %d: %s" % [level_id, s, str(ver["reasons"])])
				else:
					verified_checks += 1

		var survival_rate: float = float(landed) / float(ORACLE_SEEDS_PER_LEVEL)
		var avg_score: float = (score_sum / float(landed)) if landed > 0 else 0.0
		var avg_fuel: float = (fuel_sum / float(landed)) if landed > 0 else 0.0
		if landed == 0:
			score_min = 0
			fuel_min = 0.0
		var elapsed_lvl: int = Time.get_ticks_msec() - t_lvl

		print(
			"[TIER2][ORACLE] %s: survival=%d/%d (%.1f%%; clean=%d, rough=%d, destroyed=%d, aborted=%d) | score avg=%.1f min=%d max=%d | fuel avg=%.1f%% min=%.1f%% max=%.1f%% | verified=%d/3 (%d ms)" % [
				level_id,
				landed,
				ORACLE_SEEDS_PER_LEVEL,
				survival_rate * 100.0,
				clean,
				rough,
				destroyed,
				aborted,
				avg_score,
				score_min,
				score_max,
				avg_fuel,
				fuel_min,
				fuel_max,
				verified_checks,
				elapsed_lvl,
			]
		)

		if survival_rate < MIN_SURVIVAL_RATE:
			_failures.append(
				"Level '%s' oracle survival %.1f%% is below required %.1f%% threshold" % [
					level_id,
					survival_rate * 100.0,
					MIN_SURVIVAL_RATE * 100.0,
				]
			)


func _run_grammar_and_mutation_fuzzer() -> void:
	print("[TIER2][FUZZ] Running %d grammar & mutation fuzz cases (seed=%d)..." % [FUZZ_CASE_COUNT, FUZZ_SEED])
	var t_fuzz: int = Time.get_ticks_msec()
	var rng := RandomNumberGenerator.new()
	rng.seed = FUZZ_SEED

	var compiled_ok: int = 0
	var compile_rejected: int = 0
	var ticks_executed: int = 0
	var runtime_faults: int = 0

	var token_pool: PackedStringArray = [
		"let", "fn", "on_tick", "if", "elif", "else", "while", "return",
		"true", "false", "and", "or", "not", "set_thrust", "debug",
		"abs", "min", "max", "clamp", "sqrt", "sin", "cos", "atan2", "sign",
		"deg_to_rad", "rad_to_deg", "pos_x", "pos_y", "vx", "vy", "angle",
		"altitude", "fuel", "wind_x", "dt", "tick", "x", "y", "z", "f1", "f2",
		"(", ")", "{", "}", ",", ";", "+", "-", "*", "/", "%", "=", "==", "!=",
		"<", "<=", ">", ">=", "0.0", "1.0", "-1.0", "1e308", "1e-308", "1e309",
		"1.2.3", "\"lbl\"", "\"unterminated", "#", "\n", "@", "$", "OS",
	]

	var base_lines: PackedStringArray = (ORACLE_AUTOPILOT_SCRIPT + "\n" + StarterTemplate.LEVEL_3_STARTER).strip_edges().split("\n")

	for case_idx in range(FUZZ_CASE_COUNT):
		var case_start: int = Time.get_ticks_msec()
		var src: String = _generate_fuzz_input(case_idx, rng, token_pool, base_lines)
		var res: Dictionary = Compiler.compile(src)

		if not res.has("ok") or not res.has("errors") or not res.has("bytecode"):
			_failures.append("Fuzz case %d: compiler returned malformed envelope" % case_idx)
			continue

		if not res["ok"]:
			compile_rejected += 1
			if res["bytecode"] != null:
				_failures.append("Fuzz case %d: failed compile returned non-null bytecode" % case_idx)
			if res["errors"].is_empty():
				_failures.append("Fuzz case %d: failed compile returned empty errors list" % case_idx)
		else:
			compiled_ok += 1
			var vm = DslVm.new()
			if not vm.load_bytecode(res["bytecode"]):
				_failures.append("Fuzz case %d: valid bytecode failed to load into VM" % case_idx)
				continue
			for tick in range(FUZZ_TICKS_PER_PROGRAM):
				var tel: Dictionary = {
					"pos_x": rng.randf_range(-500.0, 500.0),
					"pos_y": rng.randf_range(0.0, 500.0),
					"vx": rng.randf_range(-50.0, 50.0),
					"vy": rng.randf_range(-50.0, 50.0),
					"angle": rng.randf_range(-180.0, 180.0),
					"angular_vel": rng.randf_range(-90.0, 90.0),
					"fuel": rng.randf_range(0.0, 100.0),
					"altitude": rng.randf_range(0.0, 1000.0),
					"dx_to_pad": rng.randf_range(-300.0, 300.0),
					"dy_to_pad": rng.randf_range(-400.0, 0.0),
					"gravity": -3.72,
					"wind_x": rng.randf_range(-1050.0, 1050.0),
					"wind_y": rng.randf_range(-160.0, 160.0),
					"mass": 1000.0,
					"max_thrust_up": 18000.0,
					"max_thrust_lat": 4500.0,
					"max_ang_accel": 90.0,
					"dt": SimState.FIXED_DT,
					"tick": float(tick),
				}
				var tick_res: Dictionary = vm.execute_tick(tel, tick)
				ticks_executed += 1
				if int(tick_res["ops_used"]) > DslVm.MAX_OPS_PER_TICK + 1:
					_failures.append("Fuzz case %d tick %d: ops_used %d exceeded gas cap" % [case_idx, tick, int(tick_res["ops_used"])])
					break
				var thrust: Dictionary = tick_res["thrust"]
				for k in ["up", "left", "right", "cw", "ccw"]:
					var tv: float = float(thrust.get(k, -1.0))
					if is_nan(tv) or is_inf(tv) or tv < 0.0 or tv > 1.0:
						_failures.append("Fuzz case %d tick %d: invalid thrust %s=%s" % [case_idx, tick, k, str(tv)])
						break
				if not tick_res["ok"]:
					runtime_faults += 1
					for k in ["up", "left", "right", "cw", "ccw"]:
						if float(thrust.get(k, 1.0)) != 0.0:
							_failures.append("Fuzz case %d tick %d: fault did not zero thrust %s" % [case_idx, tick, k])
							break

		var case_ms: int = Time.get_ticks_msec() - case_start
		if case_ms > MAX_MS_PER_FUZZ_CASE:
			_failures.append("Fuzz case %d exceeded latency guard (%d ms > %d ms)" % [case_idx, case_ms, MAX_MS_PER_FUZZ_CASE])

	var elapsed_fuzz: int = Time.get_ticks_msec() - t_fuzz
	print(
		"[TIER2][FUZZ] Completed %d cases in %d ms (compiled=%d, rejected=%d, ticks=%d, runtime_faults=%d)." % [
			FUZZ_CASE_COUNT,
			elapsed_fuzz,
			compiled_ok,
			compile_rejected,
			ticks_executed,
			runtime_faults,
		]
	)


func _generate_fuzz_input(
	case_idx: int,
	rng: RandomNumberGenerator,
	token_pool: PackedStringArray,
	base_lines: PackedStringArray
) -> String:
	var kind: int = case_idx % 6
	match kind:
		0:
			var count: int = rng.randi_range(1, 80)
			var parts: PackedStringArray = PackedStringArray()
			for _i in range(count):
				parts.append(token_pool[rng.randi_range(0, token_pool.size() - 1)])
			return " ".join(parts)
		1:
			var depth: int = rng.randi_range(8, 48)
			if rng.randi_range(0, 1) == 0:
				return "fn on_tick() { " + "if true { ".repeat(depth) + "let x = 1.0 " + "}".repeat(depth) + " }"
			return "fn on_tick() { let x = " + "(".repeat(depth) + "1.0" + ")".repeat(depth) + " }"
		2:
			var nums: PackedStringArray = ["0.0", "-0.0", "1e-308", "1e308", "1e200", "-1.0", "1e-12", "1e12", "vy", "altitude"]
			var ops: PackedStringArray = ["+", "-", "*", "/", "%"]
			var expr: String = nums[rng.randi_range(0, nums.size() - 1)]
			var chain: int = rng.randi_range(2, 10)
			for _i in range(chain):
				expr += " " + ops[rng.randi_range(0, ops.size() - 1)] + " " + nums[rng.randi_range(0, nums.size() - 1)]
			return "let acc = 1.0\nfn on_tick() {\n\tacc = %s\n\tlet r = sqrt(acc)\n\tset_thrust(r, acc, -acc, 0.0, 0.0)\n}" % expr
		3:
			var sub: int = rng.randi_range(0, 2)
			if sub == 0:
				var limit: float = rng.randf_range(5.0, 5000.0)
				return "let s = 0.0\nfn on_tick() {\n\tlet i = 0.0\n\twhile i < %f {\n\t\ts = s + 1.0\n\t\ti = i + 1.0\n\t}\n\tset_thrust(s, 0.0, 0.0, 0.0, 0.0)\n}" % limit
			if sub == 1:
				return "fn on_tick() {\n\twhile true {\n\t\tlet x = 1.0 + 1.0\n\t}\n}"
			var rec_n: int = rng.randi_range(2, 30)
			return "fn a(n) { if n <= 0.0 { return 1.0 } return b(n - 1.0) }\nfn b(n) { return a(n - 1.0) }\nfn on_tick() { let v = a(%d.0)\n\tset_thrust(v, 0.0, 0.0, 0.0, 0.0) }" % rec_n
		4:
			var lines: Array[String] = []
			for l in base_lines:
				lines.append(l)
			var mutations: int = rng.randi_range(1, 5)
			for _m in range(mutations):
				if lines.is_empty():
					break
				var op_type: int = rng.randi_range(0, 3)
				var idx: int = rng.randi_range(0, lines.size() - 1)
				if op_type == 0:
					lines.remove_at(idx)
				elif op_type == 1:
					lines.insert(idx, token_pool[rng.randi_range(0, token_pool.size() - 1)])
				elif op_type == 2:
					lines[idx] = lines[idx].replace("+", "/").replace("*", "%")
				else:
					lines.append(lines[idx])
			return "\n".join(lines)
		_:
			var mode: int = rng.randi_range(0, 2)
			if mode == 0:
				var g_count: int = rng.randi_range(55, 72)
				var out: PackedStringArray = PackedStringArray()
				for g in range(g_count):
					out.append("let g%d = %d.0" % [g, g])
				out.append("fn on_tick() { set_thrust(0.5, 0.0, 0.0, 0.0, 0.0) }")
				return "\n".join(out)
			if mode == 1:
				var pad_len: int = rng.randi_range(16000, 17000)
				return "fn on_tick() {}\n# " + "x".repeat(pad_len)
			return "fn on_tick() {\n\tlet i = 0.0\n\twhile i < 20.0 {\n\t\tdebug(\"f\", i / (i - 5.0))\n\t\ti = i + 1.0\n\t}\n}"
