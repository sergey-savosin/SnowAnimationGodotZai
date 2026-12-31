extends SceneTree
## Снимок кадра для визуальной проверки. Запуск (с окном):
##   godot --path . --script res://tests/screenshot.gd -- [scene=...] [frames=90] [out=res://build/shot.png] [preset=low|medium|high]
## Размер фрогксельного буфера тумана (fog_size/fog_depth) задаётся через
## override.cfg — см. tools/run_stage0.ps1.

const QualityPresets := preload("res://scripts/core/quality_presets.gd")

const DEFAULT_SCENE: String = "res://scenes/spike.tscn"
const DEFAULT_OUT: String = "res://build/screenshot.png"
const DEFAULT_FRAMES: int = 90


func _initialize() -> void:
	var args: Dictionary = _parse_args(OS.get_cmdline_user_args())
	var scene_path: String = args.get("scene", DEFAULT_SCENE)
	var out_path: String = args.get("out", DEFAULT_OUT)
	var frames: int = int(args.get("frames", str(DEFAULT_FRAMES)))

	var packed: PackedScene = load(scene_path) as PackedScene
	if packed == null:
		printerr("SCREENSHOT FAILED: сцена не загрузилась: %s" % scene_path)
		quit(1)
		return
	var scene: Node = packed.instantiate()
	root.add_child(scene)
	# Сцена входит в дерево только после первого кадра
	await process_frame

	var preset_name: String = args.get("preset", "")
	if not preset_name.is_empty():
		var preset: Dictionary = QualityPresets.get_preset(preset_name)
		if preset.is_empty():
			printerr("Неизвестный пресет: %s" % preset_name)
		else:
			QualityPresets.apply(scene, preset)
			print("Пресет %s: fog %sx%s, Length %s, scale %s" % [
					preset_name, preset["fog_size"], preset["fog_depth"],
					preset["fog_length"], root.scaling_3d_scale])
	if args.has("soft"):
		_set_shader_param(scene, "soft_distance", float(args["soft"]))
		print("soft_distance = %s" % args["soft"])

	for _i: int in frames:
		await process_frame
	await RenderingServer.frame_post_draw

	var image: Image = root.get_texture().get_image()
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(out_path.get_base_dir()))
	var err: Error = image.save_png(out_path)
	if err == OK:
		print("SCREENSHOT OK %s (%dx%d)" % [
				ProjectSettings.globalize_path(out_path), image.get_width(), image.get_height()])
	else:
		printerr("SCREENSHOT FAILED: %s" % error_string(err))
	quit(0 if err == OK else 1)


func _set_shader_param(scene: Node, name: StringName, value: Variant) -> void:
	for node: Node in scene.find_children("*", "GPUParticles3D", true, false):
		var mesh: Mesh = (node as GPUParticles3D).draw_pass_1
		if mesh != null:
			var material: Material = mesh.surface_get_material(0)
			if material is ShaderMaterial:
				(material as ShaderMaterial).set_shader_parameter(name, value)


func _parse_args(raw: PackedStringArray) -> Dictionary:
	var result: Dictionary = {}
	for arg: String in raw:
		var parts: PackedStringArray = arg.split("=", true, 1)
		if parts.size() == 2:
			result[parts[0].lstrip("-")] = parts[1]
		elif not arg.is_empty():
			result[arg.lstrip("-")] = "true"
	return result
