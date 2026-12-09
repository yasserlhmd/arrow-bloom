@tool
extends EditorPlugin
## Registers the export plugin that puts the reminders receiver into Android
## Gradle builds (see reminders.gd and java/org/arrowbloom/Reminders.java).

var _export: EditorExportPlugin


func _enter_tree() -> void:
	_export = preload("export_plugin.gd").new()
	add_export_plugin(_export)


func _exit_tree() -> void:
	remove_export_plugin(_export)
	_export = null
