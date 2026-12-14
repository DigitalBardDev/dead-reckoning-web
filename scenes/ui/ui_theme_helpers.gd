extends RefCounted

# Shared dark-slate aerospace styling primitives for MainUi and v2 modal panels.
# Pure UI StyleBox/Control builders with zero simulation or scene-tree coupling.

const BG_WINDOW := Color(0.05, 0.07, 0.11, 1.0)
const BG_CHROME := Color(0.07, 0.10, 0.15, 1.0)
const BG_SUBCHROME := Color(0.055, 0.08, 0.125, 1.0)
const BG_PANEL := Color(0.06, 0.09, 0.14, 0.97)
const BG_CARD := Color(0.08, 0.115, 0.175, 0.95)
const BG_RECESSED := Color(0.04, 0.06, 0.10, 0.96)

const BORDER_SUBTLE := Color(0.18, 0.25, 0.35, 1.0)
const BORDER_PANEL := Color(0.28, 0.42, 0.58, 0.92)
const BORDER_CARD := Color(0.22, 0.32, 0.45, 0.85)
const BORDER_EQUIPPED := Color(0.28, 0.78, 0.52, 0.88)
const BORDER_ACCENT := Color(0.30, 0.56, 0.82, 0.92)
const BORDER_DANGER := Color(0.86, 0.32, 0.30, 0.90)

const TEXT_PRIMARY := Color(0.92, 0.96, 1.0, 1.0)
const TEXT_SECONDARY := Color(0.76, 0.84, 0.94, 1.0)
const TEXT_MUTED := Color(0.58, 0.68, 0.80, 1.0)
const TEXT_SAFE := Color(0.36, 0.94, 0.58, 1.0)
const TEXT_WARN := Color(0.98, 0.82, 0.32, 1.0)
const TEXT_DANGER := Color(1.0, 0.44, 0.40, 1.0)
const TEXT_CYAN := Color(0.46, 0.88, 1.0, 1.0)


static func make_panel_style(
	bg: Color = BG_PANEL,
	border: Color = BORDER_PANEL,
	pad_x: float = 14.0,
	pad_y: float = 12.0,
	radius: int = 7
) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(radius)
	sb.content_margin_left = pad_x
	sb.content_margin_right = pad_x
	sb.content_margin_top = pad_y
	sb.content_margin_bottom = pad_y
	return sb


static func make_chrome_style(
	bg: Color,
	border_color: Color,
	pad_x: float = 8.0,
	pad_y: float = 4.0,
	border_top: bool = false,
	border_bottom: bool = true
) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border_color
	sb.border_width_top = 1 if border_top else 0
	sb.border_width_bottom = 1 if border_bottom else 0
	sb.content_margin_left = pad_x
	sb.content_margin_right = pad_x
	sb.content_margin_top = pad_y
	sb.content_margin_bottom = pad_y
	return sb


static func make_btn_style(bg: Color, border: Color, pad_x: float = 8.0, pad_y: float = 3.0, radius: int = 4) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(radius)
	sb.content_margin_left = pad_x
	sb.content_margin_right = pad_x
	sb.content_margin_top = pad_y
	sb.content_margin_bottom = pad_y
	return sb


static func style_button(
	btn: Button,
	normal_bg: Color,
	hover_bg: Color,
	pressed_bg: Color,
	border: Color,
	pad_x: float = 8.0,
	pad_y: float = 3.0,
	font_size: int = 12
) -> void:
	btn.add_theme_font_size_override("font_size", font_size)
	btn.add_theme_stylebox_override("normal", make_btn_style(normal_bg, border, pad_x, pad_y))
	btn.add_theme_stylebox_override("hover", make_btn_style(hover_bg, border.lightened(0.18), pad_x, pad_y))
	btn.add_theme_stylebox_override("pressed", make_btn_style(pressed_bg, border.lightened(0.32), pad_x, pad_y))
	btn.add_theme_stylebox_override("focus", make_btn_style(hover_bg, border.lightened(0.25), pad_x, pad_y))
	btn.add_theme_stylebox_override("disabled", make_btn_style(Color(0.08, 0.10, 0.14, 0.72), Color(0.18, 0.23, 0.30, 0.55), pad_x, pad_y))
	btn.add_theme_color_override("font_color", TEXT_PRIMARY)
	btn.add_theme_color_override("font_hover_color", Color.WHITE)
	btn.add_theme_color_override("font_disabled_color", Color(0.46, 0.54, 0.64, 0.85))


static func style_primary_button(btn: Button, pad_x: float = 10.0, pad_y: float = 4.0) -> void:
	style_button(btn, Color(0.10, 0.42, 0.28, 1.0), Color(0.14, 0.52, 0.35, 1.0), Color(0.08, 0.34, 0.22, 1.0), Color(0.32, 0.86, 0.56, 0.95), pad_x, pad_y)


static func style_accent_button(btn: Button, pad_x: float = 10.0, pad_y: float = 4.0) -> void:
	style_button(btn, Color(0.11, 0.26, 0.42, 1.0), Color(0.15, 0.34, 0.54, 1.0), Color(0.09, 0.22, 0.36, 1.0), Color(0.34, 0.64, 0.90, 0.92), pad_x, pad_y)


static func style_secondary_button(btn: Button, pad_x: float = 9.0, pad_y: float = 4.0) -> void:
	style_button(btn, Color(0.11, 0.15, 0.22, 1.0), Color(0.16, 0.22, 0.31, 1.0), Color(0.09, 0.12, 0.18, 1.0), Color(0.26, 0.36, 0.48, 0.85), pad_x, pad_y)


static func style_text_box(ctrl: Control, font_size: int = 12, pad_x: float = 8.0, pad_y: float = 6.0) -> void:
	ctrl.add_theme_font_size_override("font_size", font_size)
	ctrl.add_theme_stylebox_override("normal", make_panel_style(BG_RECESSED, BORDER_SUBTLE, pad_x, pad_y, 4))
	ctrl.add_theme_stylebox_override("focus", make_panel_style(BG_RECESSED, BORDER_ACCENT, pad_x, pad_y, 4))
	ctrl.add_theme_stylebox_override("read_only", make_panel_style(Color(0.045, 0.065, 0.105, 0.95), BORDER_SUBTLE, pad_x, pad_y, 4))


static func make_hdivider(color: Color = Color(0.20, 0.29, 0.40, 0.72)) -> ColorRect:
	var div := ColorRect.new()
	div.color = color
	div.custom_minimum_size = Vector2(0.0, 1.0)
	div.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return div


static func make_vdivider(height: float = 18.0, color: Color = Color(0.22, 0.30, 0.40, 0.70)) -> ColorRect:
	var div := ColorRect.new()
	div.color = color
	div.custom_minimum_size = Vector2(1.0, height)
	div.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	return div
