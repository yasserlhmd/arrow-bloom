class_name Palette
extends RefCounted
## Colour themes. Light, dark and high contrast are free; the rest are earned
## with coins.

const THEMES := {
	"light": {"title": "Light", "price": 0, "bg": "#F5F1EA", "ink": "#2B2D42", "dot": "#E4DED3", "button": "#2B2D42", "panel": "#FFFDF8", "button_text": "#F5F1EA"},
	"dark": {"title": "Dark", "price": 0, "bg": "#171925", "ink": "#ECEAF4", "dot": "#2C2F42", "button": "#3A3E5C", "panel": "#23263A", "button_text": "#F5F1EA"},
	"contrast": {"title": "High contrast", "price": 0, "bg": "#000000", "ink": "#FFFFFF", "dot": "#3A3A3A", "button": "#FFFFFF", "panel": "#111111", "button_text": "#000000", "thick": true},
	"ocean": {"title": "Ocean", "price": 300, "bg": "#0B3954", "ink": "#E0FBFC", "dot": "#155E83", "button": "#087E8B", "panel": "#0E4A6B", "button_text": "#E0FBFC"},
	"sunset": {"title": "Sunset", "price": 300, "bg": "#FFE8D6", "ink": "#6B2737", "dot": "#F5C9A8", "button": "#B23A48", "panel": "#FFF4EA", "button_text": "#FFF4EA"},
	"forest": {"title": "Forest", "price": 400, "bg": "#1F2D24", "ink": "#E9F5DB", "dot": "#30443A", "button": "#3E7C59", "panel": "#26382D", "button_text": "#E9F5DB"},
}


## Colour-blind safe colours (Okabe-Ito), used by the board when the setting is on.
const CB_COLORS := {
	"hint": Color("#0072B2"), "error": Color("#D55E00"), "lock": Color("#CC79A7"),
	"two_way": Color("#56B4E9"), "chain": Color("#E69F00"), "coin": Color("#C9A800"),
}
## Width multiplier for the "Larger arrows" setting.
const ARROW_SCALE := 1.3
static var colorblind := false
static var big_arrows := false


static func get_theme(name: String) -> Dictionary:
	var t: Dictionary = THEMES.get(name, THEMES["light"]).duplicate()
	for k in t:
		if t[k] is String and String(t[k]).begins_with("#"):
			t[k] = Color(t[k])
	return t


static func is_dark(t: Dictionary) -> bool:
	return Color(t["bg"]).get_luminance() < 0.4
