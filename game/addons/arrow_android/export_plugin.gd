@tool
extends EditorExportPlugin
## Android Gradle builds only: copies Reminders.java into the build template
## (res://android/build/src/main/java) and adds the receiver and the two permissions
## it needs to the manifest. Other platforms are untouched.

const SRC := "res://addons/arrow_android/java/org/arrowbloom/Reminders.java"
const DST := "res://android/build/src/main/java/org/arrowbloom/Reminders.java"


func _get_name() -> String:
	return "ArrowBloomAndroid"


func _supports_platform(platform: EditorExportPlatform) -> bool:
	return platform is EditorExportPlatformAndroid


func _export_begin(_features: PackedStringArray, _is_debug: bool, _path: String, _flags: int) -> void:
	if not DirAccess.dir_exists_absolute("res://android/build"):
		return
	DirAccess.make_dir_recursive_absolute(DST.get_base_dir())
	var err := DirAccess.copy_absolute(ProjectSettings.globalize_path(SRC), ProjectSettings.globalize_path(DST))
	if err != OK:
		push_error("arrow_android: could not copy Reminders.java (%d)" % err)


func _get_android_manifest_element_contents(_platform: EditorExportPlatform, _debug: bool) -> String:
	return """
    <uses-permission android:name="android.permission.POST_NOTIFICATIONS" />
    <uses-permission android:name="android.permission.RECEIVE_BOOT_COMPLETED" />
"""


func _get_android_manifest_application_element_contents(_platform: EditorExportPlatform, _debug: bool) -> String:
	return """
        <receiver android:name="org.arrowbloom.Reminders" android:exported="false">
            <intent-filter>
                <action android:name="android.intent.action.BOOT_COMPLETED" />
                <action android:name="android.intent.action.MY_PACKAGE_REPLACED" />
            </intent-filter>
        </receiver>
"""
