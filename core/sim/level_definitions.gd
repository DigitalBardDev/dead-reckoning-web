extends RefCounted

const WindModel = preload("res://core/sim/wind_model.gd")

const LEVEL_ORDER: PackedStringArray = [
	"calibration",
	"crosswind",
	"turbulence",
]

const MAX_TICKS: int = 7200


static func get_level(level_id: String) -> Dictionary:
	match level_id:
		"calibration":
			return _level_1_calibration()
		"crosswind":
			return _level_2_crosswind()
		"turbulence":
			return _level_3_turbulence()
		_:
			return {}


static func has_level(level_id: String) -> bool:
	return LEVEL_ORDER.has(level_id)


static func get_all_level_ids() -> PackedStringArray:
	return LEVEL_ORDER


# Coordinates below are in aerospace (+Y up) space with pad flush at y = 0.0.
static func _level_1_calibration() -> Dictionary:
	return {
		"level_id": "calibration",
		"level_number": 1,
		"display_name": "Level 1 — Calibration",
		"scene_path": "res://scenes/levels/level_1_calibration.tscn",
		"gravity": 3.72,
		"wind_mode": WindModel.MODE_CALM,
		"pad_x": 0.0,
		"pad_y": 0.0,
		"pad_width": 160.0,
		"safe_vx": 3.0,
		"safe_vy": 5.0,
		"safe_angle": 8.0,
		"spawn_pos": Vector2(-60.0, 320.0),
		"spawn_vel": Vector2(0.0, 0.0),
		"spawn_angle_deg": 0.0,
		"corridor": {
			"min_x": -600.0,
			"max_x": 600.0,
			"min_y": -120.0,
			"max_y": 650.0,
		},
		"max_ticks": MAX_TICKS,
		"terrain_left": PackedVector2Array([
			Vector2(-640.0, 260.0),
			Vector2(-480.0, 140.0),
			Vector2(-320.0, 50.0),
			Vector2(-160.0, 0.0),
			Vector2(-80.0, 0.0),
		]),
		"terrain_right": PackedVector2Array([
			Vector2(80.0, 0.0),
			Vector2(160.0, 0.0),
			Vector2(320.0, 55.0),
			Vector2(480.0, 150.0),
			Vector2(640.0, 260.0),
		]),
	}


static func _level_2_crosswind() -> Dictionary:
	return {
		"level_id": "crosswind",
		"level_number": 2,
		"display_name": "Level 2 — Crosswind",
		"scene_path": "res://scenes/levels/level_2_crosswind.tscn",
		"gravity": 3.72,
		"wind_mode": WindModel.MODE_STEADY,
		"pad_x": 40.0,
		"pad_y": 0.0,
		"pad_width": 130.0,
		"safe_vx": 2.5,
		"safe_vy": 4.5,
		"safe_angle": 10.0,
		"spawn_pos": Vector2(-120.0, 350.0),
		"spawn_vel": Vector2(0.0, 0.0),
		"spawn_angle_deg": 0.0,
		"corridor": {
			"min_x": -600.0,
			"max_x": 600.0,
			"min_y": -120.0,
			"max_y": 650.0,
		},
		"max_ticks": MAX_TICKS,
		"terrain_left": PackedVector2Array([
			Vector2(-640.0, 300.0),
			Vector2(-460.0, 180.0),
			Vector2(-260.0, 75.0),
			Vector2(-110.0, 0.0),
			Vector2(-25.0, 0.0),
		]),
		"terrain_right": PackedVector2Array([
			Vector2(105.0, 0.0),
			Vector2(190.0, 0.0),
			Vector2(340.0, 90.0),
			Vector2(500.0, 200.0),
			Vector2(640.0, 310.0),
		]),
	}


static func _level_3_turbulence() -> Dictionary:
	return {
		"level_id": "turbulence",
		"level_number": 3,
		"display_name": "Level 3 — Turbulence / Shear",
		"scene_path": "res://scenes/levels/level_3_turbulence.tscn",
		"gravity": 5.5,
		"wind_mode": WindModel.MODE_TURBULENCE,
		"pad_x": 80.0,
		"pad_y": 0.0,
		"pad_width": 110.0,
		"safe_vx": 2.2,
		"safe_vy": 4.0,
		"safe_angle": 10.0,
		"spawn_pos": Vector2(-150.0, 380.0),
		"spawn_vel": Vector2(0.0, 0.0),
		"spawn_angle_deg": 0.0,
		"corridor": {
			"min_x": -600.0,
			"max_x": 600.0,
			"min_y": -120.0,
			"max_y": 650.0,
		},
		"max_ticks": MAX_TICKS,
		"terrain_left": PackedVector2Array([
			Vector2(-640.0, 340.0),
			Vector2(-440.0, 220.0),
			Vector2(-240.0, 110.0),
			Vector2(-60.0, 20.0),
			Vector2(25.0, 0.0),
		]),
		"terrain_right": PackedVector2Array([
			Vector2(135.0, 0.0),
			Vector2(220.0, 25.0),
			Vector2(360.0, 130.0),
			Vector2(500.0, 240.0),
			Vector2(640.0, 350.0),
		]),
	}
