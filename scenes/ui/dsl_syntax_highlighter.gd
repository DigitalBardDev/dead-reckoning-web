extends SyntaxHighlighter

const COLOR_TEXT := Color(0.86, 0.90, 0.96, 1.0)
const COLOR_KEYWORD := Color(0.56, 0.72, 1.0, 1.0)
const COLOR_BUILTIN := Color(0.42, 0.90, 0.76, 1.0)
const COLOR_TELEMETRY := Color(0.95, 0.80, 0.45, 1.0)
const COLOR_NUMBER := Color(0.96, 0.64, 0.44, 1.0)
const COLOR_STRING := Color(0.68, 0.92, 0.56, 1.0)
const COLOR_COMMENT := Color(0.48, 0.55, 0.64, 1.0)

const KEYWORDS: Dictionary = {
	"let": true,
	"fn": true,
	"if": true,
	"elif": true,
	"else": true,
	"while": true,
	"return": true,
	"true": true,
	"false": true,
	"and": true,
	"or": true,
	"not": true,
}

const BUILTINS: Dictionary = {
	"set_thrust": true,
	"debug": true,
	"abs": true,
	"min": true,
	"max": true,
	"clamp": true,
	"sqrt": true,
	"sin": true,
	"cos": true,
	"atan2": true,
	"sign": true,
	"deg_to_rad": true,
	"rad_to_deg": true,
}

const TELEMETRY: Dictionary = {
	"pos_x": true,
	"pos_y": true,
	"vx": true,
	"vy": true,
	"angle": true,
	"angular_vel": true,
	"fuel": true,
	"hull_damage": true,
	"pad_x": true,
	"pad_y": true,
	"pad_width": true,
	"dx_to_pad": true,
	"dy_to_pad": true,
	"gravity": true,
	"wind_x": true,
	"wind_y": true,
	"altitude": true,
	"clearance_left": true,
	"clearance_right": true,
	"lidar_x": true,
	"lidar_y": true,
	"lidar_down": true,
	"lidar_left": true,
	"lidar_right": true,
	"lidar_up": true,
	"obstacle_dist": true,
	"obstacle_gap_dy": true,
	"obstacle_gap_height": true,
	"obstacle_gap_y": true,
	"vgate_dist": true,
	"vgate_dx": true,
	"vgate_width": true,
	"mass": true,
	"max_thrust_up": true,
	"max_thrust_down": true,
	"max_thrust_lat": true,
	"max_ang_accel": true,
	"safe_vx": true,
	"safe_vy": true,
	"safe_angle": true,
	"dt": true,
	"tick": true,
	"grav_x": true,
	"grav_y": true,
	"door_open": true,
	"door_ticks_to_toggle": true,
	"door_dist": true,
	"door_phase": true,
	"door_period": true,
	"door_switch_dx": true,
	"door_switch_dy": true,
	"pad_nx": true,
	"pad_ny": true,
	"pad_angle": true,
	"threat_dist": true,
	"threat_dx": true,
	"threat_dy": true,
	"threat_vx": true,
	"threat_vy": true,
	"threat_tti": true,
}


func _get_line_syntax_highlighting(line_idx: int) -> Dictionary:
	var result: Dictionary = {}
	var text_edit: TextEdit = get_text_edit()
	if text_edit == null:
		return result

	var line: String = text_edit.get_line(line_idx)
	var n: int = line.length()
	var i: int = 0

	while i < n:
		var ch: String = line[i]
		if ch == "#":
			result[i] = {"color": COLOR_COMMENT}
			break

		if ch == "\"":
			result[i] = {"color": COLOR_STRING}
			i += 1
			while i < n:
				if line[i] == "\\" and (i + 1) < n:
					i += 2
					continue
				if line[i] == "\"":
					i += 1
					break
				i += 1
			if i < n:
				result[i] = {"color": COLOR_TEXT}
			continue

		if _is_digit(ch):
			result[i] = {"color": COLOR_NUMBER}
			while i < n and (_is_digit(line[i]) or line[i] == "." or line[i] == "e" or line[i] == "E"):
				i += 1
			if i < n:
				result[i] = {"color": COLOR_TEXT}
			continue

		if _is_ident_start(ch):
			var start_i: int = i
			i += 1
			while i < n and _is_ident_part(line[i]):
				i += 1
			var word: String = line.substr(start_i, i - start_i)
			if KEYWORDS.has(word):
				result[start_i] = {"color": COLOR_KEYWORD}
				if i < n:
					result[i] = {"color": COLOR_TEXT}
			elif BUILTINS.has(word):
				result[start_i] = {"color": COLOR_BUILTIN}
				if i < n:
					result[i] = {"color": COLOR_TEXT}
			elif TELEMETRY.has(word):
				result[start_i] = {"color": COLOR_TELEMETRY}
				if i < n:
					result[i] = {"color": COLOR_TEXT}
			continue

		i += 1

	return result


static func _is_digit(ch: String) -> bool:
	var code: int = ch.unicode_at(0)
	return code >= 48 and code <= 57


static func _is_ident_start(ch: String) -> bool:
	var code: int = ch.unicode_at(0)
	return (code >= 65 and code <= 90) or (code >= 97 and code <= 122) or code == 95


static func _is_ident_part(ch: String) -> bool:
	return _is_ident_start(ch) or _is_digit(ch)
