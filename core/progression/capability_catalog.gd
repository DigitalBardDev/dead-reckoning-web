extends RefCounted

# Pure-GDScript v2 capability & sensor catalog with deterministic bitmask helpers.
# Zero scene-tree or simulation-state dependencies.

const CAP_BASE_TELEMETRY: String = "base_telemetry"
const CAP_WIND_GRAV_PROBE: String = "wind_grav_probe"
const CAP_VM_TIER_2: String = "vm_tier_2"
const CAP_DOOR_CYCLE_SENSOR: String = "door_cycle_sensor"
const CAP_LIDAR_ARRAY: String = "lidar_array"
const CAP_PAD_VECTOR_SENSOR: String = "pad_vector_sensor"
const CAP_VM_TIER_3_MATH: String = "vm_tier_3_math"
const CAP_THREAT_RADAR: String = "threat_radar"

const BIT_BASE_TELEMETRY: int = 0
const BIT_WIND_GRAV_PROBE: int = 1
const BIT_VM_TIER_2: int = 2
const BIT_DOOR_CYCLE_SENSOR: int = 3
const BIT_LIDAR_ARRAY: int = 4
const BIT_PAD_VECTOR_SENSOR: int = 5
const BIT_VM_TIER_3_MATH: int = 6
const BIT_THREAT_RADAR: int = 7

const DEFAULT_MASK: int = 1 << BIT_BASE_TELEMETRY
const ALL_MASK: int = (1 << 8) - 1

const VM_TIER_1_GAS: int = 400
const VM_TIER_1_INSTRUCTIONS: int = 512
const VM_TIER_2_GAS: int = 700
const VM_TIER_2_INSTRUCTIONS: int = 1024
const VM_TIER_3_GAS: int = 1000
const VM_TIER_3_INSTRUCTIONS: int = 2048

const CAPABILITY_ORDER: Array[String] = [
	CAP_BASE_TELEMETRY,
	CAP_WIND_GRAV_PROBE,
	CAP_VM_TIER_2,
	CAP_DOOR_CYCLE_SENSOR,
	CAP_LIDAR_ARRAY,
	CAP_PAD_VECTOR_SENSOR,
	CAP_VM_TIER_3_MATH,
	CAP_THREAT_RADAR,
]

const CATALOG: Dictionary = {
	CAP_BASE_TELEMETRY: {
		"id": CAP_BASE_TELEMETRY,
		"bit": BIT_BASE_TELEMETRY,
		"mask": 1 << BIT_BASE_TELEMETRY,
		"category": "starter",
		"display_name": "Base Telemetry & VM Tier 1",
		"blueprint_gate": "Available at E01",
		"cost": 0,
		"starter": true,
		"telemetry": [
			"pos_x", "pos_y", "vx", "vy", "angle", "angular_vel",
			"fuel", "hull_damage", "tick", "dt",
			"pad_x", "pad_y", "pad_width", "dx_to_pad", "dy_to_pad",
			"altitude", "mass", "max_thrust_up", "max_thrust_down", "max_thrust_lat", "max_ang_accel",
			"safe_vx", "safe_vy", "safe_angle",
		],
		"math_builtins": ["abs", "min", "max", "clamp", "sign"],
	},
	CAP_WIND_GRAV_PROBE: {
		"id": CAP_WIND_GRAV_PROBE,
		"bit": BIT_WIND_GRAV_PROBE,
		"mask": 1 << BIT_WIND_GRAV_PROBE,
		"category": "sensor",
		"display_name": "Wind & Gravity Probe",
		"blueprint_gate": "Clear E03",
		"cost": 150,
		"starter": false,
		"telemetry": ["wind_x", "wind_y", "gravity", "grav_x", "grav_y"],
		"math_builtins": [],
	},
	CAP_VM_TIER_2: {
		"id": CAP_VM_TIER_2,
		"bit": BIT_VM_TIER_2,
		"mask": 1 << BIT_VM_TIER_2,
		"category": "vm_capacity",
		"display_name": "VM Capacity Tier 2",
		"blueprint_gate": "Clear E05 or earn 3 Silver medals",
		"cost": 250,
		"starter": false,
		"telemetry": [],
		"math_builtins": [],
	},
	CAP_DOOR_CYCLE_SENSOR: {
		"id": CAP_DOOR_CYCLE_SENSOR,
		"bit": BIT_DOOR_CYCLE_SENSOR,
		"mask": 1 << BIT_DOOR_CYCLE_SENSOR,
		"category": "sensor",
		"display_name": "Door Cycle Sensor",
		"blueprint_gate": "Clear M02",
		"cost": 300,
		"starter": false,
		"telemetry": ["door_open", "door_ticks_to_toggle", "door_dist", "door_phase", "door_period", "door_switch_dx", "door_switch_dy"],
		"math_builtins": [],
	},
	CAP_LIDAR_ARRAY: {
		"id": CAP_LIDAR_ARRAY,
		"bit": BIT_LIDAR_ARRAY,
		"mask": 1 << BIT_LIDAR_ARRAY,
		"category": "sensor",
		"display_name": "Lidar & Obstacle Array",
		"blueprint_gate": "Clear M04",
		"cost": 400,
		"starter": false,
		"telemetry": [
			"clearance_left", "clearance_right",
			"lidar_x", "lidar_y", "lidar_down", "lidar_left", "lidar_right", "lidar_up",
			"obstacle_dist", "obstacle_gap_dy", "obstacle_gap_height", "obstacle_gap_y",
			"vgate_dist", "vgate_dx", "vgate_width",
		],
		"math_builtins": [],
	},
	CAP_PAD_VECTOR_SENSOR: {
		"id": CAP_PAD_VECTOR_SENSOR,
		"bit": BIT_PAD_VECTOR_SENSOR,
		"mask": 1 << BIT_PAD_VECTOR_SENSOR,
		"category": "sensor",
		"display_name": "Pad Vector Sensor",
		"blueprint_gate": "Unlock H01 (Clear M05)",
		"cost": 450,
		"starter": false,
		"telemetry": ["pad_nx", "pad_ny", "pad_angle"],
		"math_builtins": [],
	},
	CAP_VM_TIER_3_MATH: {
		"id": CAP_VM_TIER_3_MATH,
		"bit": BIT_VM_TIER_3_MATH,
		"mask": 1 << BIT_VM_TIER_3_MATH,
		"category": "vm_capacity",
		"display_name": "VM Capacity Tier 3 & Trig Math",
		"blueprint_gate": "Clear H03 or earn 2 Gold medals",
		"cost": 700,
		"starter": false,
		"telemetry": [],
		"math_builtins": ["sqrt", "sin", "cos", "atan2", "deg_to_rad", "rad_to_deg"],
	},
	CAP_THREAT_RADAR: {
		"id": CAP_THREAT_RADAR,
		"bit": BIT_THREAT_RADAR,
		"mask": 1 << BIT_THREAT_RADAR,
		"category": "sensor",
		"display_name": "Threat Radar",
		"blueprint_gate": "Clear H05",
		"cost": 850,
		"starter": false,
		"telemetry": ["threat_dist", "threat_dx", "threat_dy", "threat_vx", "threat_vy", "threat_tti"],
		"math_builtins": [],
	},
}


static func get_all_ids() -> Array[String]:
	return CAPABILITY_ORDER.duplicate()


static func is_valid_id(cap_id: String) -> bool:
	return CATALOG.has(cap_id)


static func get_capability(cap_id: String) -> Dictionary:
	if not CATALOG.has(cap_id):
		return {}
	return CATALOG[cap_id].duplicate(true)


static func get_bit(cap_id: String) -> int:
	if not CATALOG.has(cap_id):
		return -1
	return int(CATALOG[cap_id]["bit"])


static func get_bit_mask(cap_id: String) -> int:
	if not CATALOG.has(cap_id):
		return 0
	return int(CATALOG[cap_id]["mask"])


static func get_cost(cap_id: String) -> int:
	if not CATALOG.has(cap_id):
		return -1
	return int(CATALOG[cap_id]["cost"])


static func is_valid_mask(mask: int) -> bool:
	if mask < 0:
		return false
	if (mask & ~ALL_MASK) != 0:
		return false
	return (mask & DEFAULT_MASK) == DEFAULT_MASK


static func sanitize_mask(mask: int) -> int:
	return (maxi(0, mask) & ALL_MASK) | DEFAULT_MASK


static func encode_mask(cap_ids: Array, include_starter: bool = true) -> int:
	var mask: int = DEFAULT_MASK if include_starter else 0
	for raw_id in cap_ids:
		var cid: String = str(raw_id)
		if CATALOG.has(cid):
			mask |= int(CATALOG[cid]["mask"])
	return mask


static func decode_mask(mask: int) -> Array[String]:
	var clean: int = maxi(0, mask) & ALL_MASK
	var out: Array[String] = []
	for cid in CAPABILITY_ORDER:
		if (clean & int(CATALOG[cid]["mask"])) != 0:
			out.append(cid)
	return out


static func has_capability(mask: int, cap_id: String) -> bool:
	var bit_mask: int = get_bit_mask(cap_id)
	if bit_mask == 0:
		return false
	return (maxi(0, mask) & bit_mask) == bit_mask


static func add_capability(mask: int, cap_id: String) -> int:
	var bit_mask: int = get_bit_mask(cap_id)
	if bit_mask == 0:
		return sanitize_mask(mask)
	return sanitize_mask(mask | bit_mask)


static func remove_capability(mask: int, cap_id: String) -> int:
	if cap_id == CAP_BASE_TELEMETRY:
		return sanitize_mask(mask)
	var bit_mask: int = get_bit_mask(cap_id)
	if bit_mask == 0:
		return sanitize_mask(mask)
	return sanitize_mask(mask & ~bit_mask)


static func get_vm_limits_for_mask(mask: int) -> Dictionary:
	var clean: int = sanitize_mask(mask)
	if has_capability(clean, CAP_VM_TIER_3_MATH):
		return {
			"vm_tier": 3,
			"gas_limit": VM_TIER_3_GAS,
			"max_instructions": VM_TIER_3_INSTRUCTIONS,
		}
	if has_capability(clean, CAP_VM_TIER_2):
		return {
			"vm_tier": 2,
			"gas_limit": VM_TIER_2_GAS,
			"max_instructions": VM_TIER_2_INSTRUCTIONS,
		}
	return {
		"vm_tier": 1,
		"gas_limit": VM_TIER_1_GAS,
		"max_instructions": VM_TIER_1_INSTRUCTIONS,
	}


static func get_allowed_telemetry_for_mask(mask: int) -> PackedStringArray:
	var clean: int = sanitize_mask(mask)
	var out: PackedStringArray = PackedStringArray()
	for cid in CAPABILITY_ORDER:
		if (clean & int(CATALOG[cid]["mask"])) == 0:
			continue
		for ident in CATALOG[cid]["telemetry"]:
			out.append(str(ident))
	return out


static func get_allowed_math_builtins_for_mask(mask: int) -> PackedStringArray:
	var clean: int = sanitize_mask(mask)
	var out: PackedStringArray = PackedStringArray()
	for cid in CAPABILITY_ORDER:
		if (clean & int(CATALOG[cid]["mask"])) == 0:
			continue
		for fn_name in CATALOG[cid]["math_builtins"]:
			out.append(str(fn_name))
	return out


static func get_required_capability_for_telemetry(identifier: String) -> String:
	for cid in CAPABILITY_ORDER:
		var list: Array = CATALOG[cid]["telemetry"]
		if identifier in list:
			return cid
	return ""


static func get_required_capability_for_builtin(fn_name: String) -> String:
	for cid in CAPABILITY_ORDER:
		var list: Array = CATALOG[cid]["math_builtins"]
		if fn_name in list:
			return cid
	return ""
