# Sets the Poing AdMob plugin's Android App ID project setting.
# The plugin builds the setting name itself, so ask it instead of guessing:
#   godot --headless --path game -s <abs path to this file> -- <app id>
extends SceneTree

func _init() -> void:
	var args := OS.get_cmdline_user_args()
	var app_id: String = args[0] if args.size() > 0 else ""
	var path := "res://addons/admob/internal/services/project_settings_service.gd"
	var s = load(path)
	if s == null or app_id == "":
		printerr("admob_app_id: missing service script or app id")
		quit(1)
		return
	var inst = s.new()
	var key: String = inst.get_android_setting_path("app_id")
	if inst is Node:
		inst.free()
	ProjectSettings.set_setting(key, app_id)
	var err := ProjectSettings.save()
	print("admob_app_id: %s = %s (save %d)" % [key, app_id, err])
	quit(0 if err == OK and key != "" else 1)
