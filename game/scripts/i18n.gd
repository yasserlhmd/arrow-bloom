class_name I18n
extends RefCounted
## Languages. Every player-facing string goes through tr() (or
## TranslationServer.translate() in static code); English text is the key.
## Translations live in res://i18n/<code>.json as {"English": "translation"}.
## tools/check_i18n.py (run in CI) fails when a key has no translation.

const LANGS := [["en", "English"], ["ar", "العربية"]]
const RTL := ["ar", "fa", "he", "ur"]

static var lang := "en"
static var _loaded := {}
## Set when the scene reloads after a language change, so the splash is skipped.
static var reloaded := false


## Picks the saved language, else the device language when we have it, else English.
static func setup(saved: String) -> void:
	var l := saved
	if l == "" or l == "auto":
		l = OS.get_locale_language()
	set_lang(l if has(l) else "en")


static func has(code: String) -> bool:
	for e in LANGS:
		if e[0] == code:
			return true
	return false


static func set_lang(code: String) -> void:
	if code != "en" and not _loaded.has(code):
		var f := FileAccess.open("res://i18n/%s.json" % code, FileAccess.READ)
		if f:
			var d = JSON.parse_string(f.get_as_text())
			if d is Dictionary:
				var t := Translation.new()
				t.locale = code
				for k in d:
					t.add_message(k, d[k])
				TranslationServer.add_translation(t)
				_loaded[code] = true
	lang = code
	TranslationServer.set_locale(code)


static func is_rtl() -> bool:
	return lang in RTL


static func name_of(code: String) -> String:
	for e in LANGS:
		if e[0] == code:
			return e[1]
	return code
