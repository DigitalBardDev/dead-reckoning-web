extends RefCounted

const BURN_RATE_UP: float = 2.5
const BURN_RATE_DOWN: float = 1.2
const BURN_RATE_LEFT: float = 0.6
const BURN_RATE_RIGHT: float = 0.6
const BURN_RATE_CW: float = 0.3
const BURN_RATE_CCW: float = 0.3
const FINE_THRUST_SCALE: float = 0.25


static func zero() -> Dictionary:
	return {
		"up": 0.0,
		"down": 0.0,
		"left": 0.0,
		"right": 0.0,
		"cw": 0.0,
		"ccw": 0.0,
	}


static func create(up: float, left: float, right: float, cw: float, ccw: float, down: float = 0.0) -> Dictionary:
	return {
		"up": _sanitize_throttle(up),
		"down": _sanitize_throttle(down),
		"left": _sanitize_throttle(left),
		"right": _sanitize_throttle(right),
		"cw": _sanitize_throttle(cw),
		"ccw": _sanitize_throttle(ccw),
	}


static func from_dict(raw: Dictionary) -> Dictionary:
	return create(
		float(raw.get("up", 0.0)),
		float(raw.get("left", 0.0)),
		float(raw.get("right", 0.0)),
		float(raw.get("cw", 0.0)),
		float(raw.get("ccw", 0.0)),
		float(raw.get("down", 0.0))
	)


static func from_manual_inputs(
	up_pressed: bool,
	left_pressed: bool,
	right_pressed: bool,
	cw_pressed: bool,
	ccw_pressed: bool,
	fine_pressed: bool,
	down_pressed: bool = false
) -> Dictionary:
	var scale: float = FINE_THRUST_SCALE if fine_pressed else 1.0
	return {
		"up": scale if up_pressed else 0.0,
		"down": scale if down_pressed else 0.0,
		"left": scale if left_pressed else 0.0,
		"right": scale if right_pressed else 0.0,
		"cw": scale if cw_pressed else 0.0,
		"ccw": scale if ccw_pressed else 0.0,
	}


static func compute_burn_needed(cmd: Dictionary, dt: float) -> float:
	var clean: Dictionary = from_dict(cmd)
	var rate: float = (
		clean["up"] * BURN_RATE_UP
		+ clean["left"] * BURN_RATE_LEFT
		+ clean["right"] * BURN_RATE_RIGHT
		+ clean["cw"] * BURN_RATE_CW
		+ clean["ccw"] * BURN_RATE_CCW
	)
	if clean["down"] > 0.0:
		rate += clean["down"] * BURN_RATE_DOWN
	return maxf(0.0, rate * maxf(0.0, dt))


static func apply_fuel_burn(cmd: Dictionary, current_fuel: float, dt: float) -> Dictionary:
	var clean: Dictionary = from_dict(cmd)
	var fuel: float = maxf(0.0, current_fuel)
	var burn_needed: float = compute_burn_needed(clean, dt)

	if burn_needed <= 0.0:
		return {
			"effective": clean,
			"fuel_remaining": fuel,
			"fuel_burned": 0.0,
			"scale": 1.0,
		}

	if fuel <= 0.0:
		return {
			"effective": zero(),
			"fuel_remaining": 0.0,
			"fuel_burned": 0.0,
			"scale": 0.0,
		}

	if fuel >= burn_needed:
		return {
			"effective": clean,
			"fuel_remaining": maxf(0.0, fuel - burn_needed),
			"fuel_burned": burn_needed,
			"scale": 1.0,
		}

	# Partial final tick: scale all thrusters proportionally by (fuel / burn_needed).
	var ratio: float = fuel / burn_needed
	var scaled: Dictionary = {
		"up": clean["up"] * ratio,
		"down": clean["down"] * ratio,
		"left": clean["left"] * ratio,
		"right": clean["right"] * ratio,
		"cw": clean["cw"] * ratio,
		"ccw": clean["ccw"] * ratio,
	}
	return {
		"effective": scaled,
		"fuel_remaining": 0.0,
		"fuel_burned": fuel,
		"scale": ratio,
	}


static func _sanitize_throttle(val: float) -> float:
	if is_nan(val) or is_inf(val):
		return 0.0
	return clampf(val, 0.0, 1.0)


class Recorder extends RefCounted:
	var level_id: String = ""
	var seed_value: int = 0
	var mode: String = "manual"
	var script_source: String = ""
	var input_log: Array[Dictionary] = []

	func start(p_level_id: String, p_seed: int, p_mode: String, p_script: String = "") -> void:
		level_id = p_level_id
		seed_value = p_seed
		mode = p_mode
		script_source = p_script
		input_log.clear()

	func record(tick: int, cmd: Dictionary) -> void:
		var clean: Dictionary = _clean_cmd(cmd)
		input_log.append({
			"tick": tick,
			"up": clean["up"],
			"down": clean["down"],
			"left": clean["left"],
			"right": clean["right"],
			"cw": clean["cw"],
			"ccw": clean["ccw"],
		})

	func get_command_at(tick: int) -> Dictionary:
		if tick < 0 or tick >= input_log.size():
			return {"up": 0.0, "down": 0.0, "left": 0.0, "right": 0.0, "cw": 0.0, "ccw": 0.0}
		return _clean_cmd(input_log[tick])

	func export_replay() -> Dictionary:
		return {
			"level_id": level_id,
			"seed": seed_value,
			"mode": mode,
			"script": script_source,
			"input_log": input_log.duplicate(true),
		}

	static func _clean_cmd(raw: Dictionary) -> Dictionary:
		var out: Dictionary = {}
		for key in ["up", "down", "left", "right", "cw", "ccw"]:
			var v: float = float(raw.get(key, 0.0))
			out[key] = 0.0 if (is_nan(v) or is_inf(v)) else clampf(v, 0.0, 1.0)
		return out
