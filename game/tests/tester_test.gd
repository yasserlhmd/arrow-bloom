extends Node
## Friend-testing features: feedback panel and note, What's new, version text.
## Run: godot --headless --path game -- --tester-test
## (Uses a scratch save: the player's own save is put back afterwards.)

var failures := 0


func check(ok: bool, what: String) -> void:
	if not ok:
		failures += 1
		print("TESTER FAIL: ", what)


func run(main) -> void:
	await get_tree().process_frame
	var t: Tester = main.tester
	var saved: Dictionary = Save.data.duplicate(true)
	var saved_queue: Array = t.queue.duplicate(true)

	# Version helpers.
	check(Tester._newer("0.10.0", "0.9.9"), "0.10.0 > 0.9.9")
	check(not Tester._newer("0.8.4", "0.8.4"), "equal is not newer")
	check(Tester._newer("1.0", "0.9.12"), "1.0 > 0.9.12")
	check(Tester.version_text().begins_with("Version " + Tester.version()), "version text")
	check(Tester.channel() == "app", "native channel")

	# Notes file is exported and parses; newest first.
	var notes := Tester.notes()
	check(notes.size() > 0, "whats_new.json has entries")
	check(str(notes[0].get("version", "")) == Tester.version(), "first note is the current version " + Tester.version())
	for i in range(1, notes.size()):
		check(Tester._newer(str(notes[i - 1]["version"]), str(notes[i]["version"])), "notes newest first")
	check(Tester.notes_since(Tester.version()).is_empty(), "nothing new since current")
	check(Tester.notes_since("0.0.1").size() == notes.size(), "everything new since 0.0.1")

	# What's new: brand-new player sees nothing; a returning one sees notes.
	main._show(main.home)
	Save.data.erase("news_seen")
	Save.data["level"] = 1
	Save.data["trained"] = false
	check(not t._maybe_whats_new(), "new player: no what's new")
	check(Save.data["news_seen"] == Tester.version(), "seen version stored")
	Save.data["news_seen"] = "0.0.1"
	check(t._maybe_whats_new(), "returning player: what's new shown")
	check(main.overlay.visible, "what's new panel visible")
	main.overlay.visible = false
	check(not t._maybe_whats_new(), "shown only once per version")

	# Feedback from inside a level, with a rating and a note.
	main._start_level(3)
	await get_tree().process_frame
	t.open_feedback()
	await get_tree().process_frame
	check(main.overlay.visible, "feedback panel visible")
	check(t._stars.size() == 5, "five rating stars in a level")
	t._rate(4)
	check(t._rating == 4, "rating set")
	t._rate(4)
	check(t._rating == 0, "tapping the same star clears it")
	t._rate(5)
	var before := t.queue.size()
	t._submit({"level": "3", "mode": "level", "in_level": true})
	check(t.queue.size() == before + 1, "rating alone is enough to send")
	var item: Dictionary = t.queue[-1]
	check(item["rating"] == 5 and item["level"] == "3", "item has level and rating")
	check(item["version"] == Tester.version() and str(item["device"]) != "", "item has version and device")
	check(not item["sent"], "not sent without a server")
	t._note = ""
	t._rating = 0
	t._submit({"level": "", "mode": "home", "in_level": false})
	check(t.queue.size() == before + 1, "empty feedback is not sent")
	var text := Tester.as_text(t.make_item({"level": "12", "mode": "level"}, "Too hard!\nThe blue arrow", 2))
	check(text.contains("Level: 12 (rated 2/5)") and text.contains("Too hard!") and text.contains("Device:"), "share text: " + text)
	var home_text := Tester.as_text(t.make_item({"level": "", "mode": "home"}, "Love it", 0))
	check(home_text.contains("Reached level") and not home_text.contains("rated"), "share text from home")

	# Feedback from the home screen has no rating row.
	main._show(main.home)
	t.open_feedback()
	await get_tree().process_frame
	check(t._stars.is_empty(), "no stars outside a level")
	main.overlay.visible = false

	# Pause menu and More list the feedback button.
	main._start_level(1)
	await get_tree().process_frame
	main._pause()
	check(_has_button(main.overlay, "Send feedback"), "pause menu has Send feedback")
	main.overlay.visible = false
	main._show(main.home)
	main._open_more()
	check(_has_button(main.overlay, "Send feedback") and _has_button(main.overlay, "What's new"), "More has feedback + what's new")
	check(not _has_button(main.overlay, "Add to Home screen"), "no install button outside the web")
	main.overlay.visible = false

	# Put the player's save and notes back.
	Save.data = saved
	Save.save()
	t.queue = saved_queue
	t._save_queue()
	print("TESTER failures=%d" % failures)
	get_tree().quit(1 if failures else 0)


func _has_button(root: Node, text: String) -> bool:
	for n in root.find_children("*", "", true, false):
		if (n is Button and n.text == text) or (n is Label and n.text == text and n.get_parent() is HBoxContainer and n.get_parent().get_parent() is Button):
			return true
	return false
