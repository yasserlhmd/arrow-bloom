extends RefCounted
## Checks from the Dec 2026 code audit: the gzipped level pack reads back the
## same as the plain one, and the game stops redrawing when nothing moves.

var failures := 0


func check(ok: bool, what: String) -> void:
	if not ok:
		failures += 1
		print("AUDIT FAIL: ", what)


func run(main) -> int:
	# Web builds ship levels.json.gz. Make one the way CI does and read it back.
	var plain := FileAccess.get_file_as_string(LevelSource.PACK_PATH)
	var gz := "user://audit_levels.json.gz"
	var f := FileAccess.open(gz, FileAccess.WRITE)
	f.store_buffer(plain.to_utf8_buffer().compress(FileAccess.COMPRESSION_GZIP))
	f.close()
	var back := LevelSource._read_pack(gz)
	check(back == plain, "gzipped level pack reads back the same")
	check(LevelSource._read_pack("user://missing.json.gz") == plain, "no gz file: the plain pack is used")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(gz))
	# Battery: on a real screen the engine only redraws when something changed.
	check(OS.low_processor_usage_mode == (DisplayServer.get_name() != "headless"), "low-processor mode is on outside headless runs")
	check(main.has_method("_ready"), "main is alive")
	print("AUDIT failures=", failures)
	return failures
