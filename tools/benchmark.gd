extends SceneTree
## Замер производительности спайка (этап 0). Запуск (с окном):
##   godot --path . --script res://tools/benchmark.gd -- [preset=medium] [duration=20]
##       [out=res://build/benchmark.csv] [vsync=off|on] [taa=off|on] [target_h=1080]
##       [fog=on|off] [particles=N] [soft=0.4] [ssao=on|off] [ssr=on|off]
##       [fog_size=N] [fog_depth=N]
## fog_size/fog_depth из аргументов применяются во время выполнения — это A/B-проверка
## того, подхватывает ли их движок на лету. Надёжный способ задать их при старте —
## override.cfg (tools/run_stage0.ps1).

const QualityPresets := preload("res://scripts/core/quality_presets.gd")

const SCENE_PATH: String = "res://scenes/spike.tscn"
const WARMUP_SECONDS: float = 3.0

var _frame_dt: PackedFloat32Array = []
var _frame_gpu: PackedFloat32Array = []
var _frame_cpu: PackedFloat32Array = []


func _initialize() -> void:
	var args: Dictionary = _parse_args(OS.get_cmdline_user_args())
	var duration: float = float(args.get("duration", "20"))
	var out_path: String = args.get("out", "res://build/benchmark.csv")
	var target_height: int = int(args.get("target_h", "1080"))

	var vsync_off: bool = args.get("vsync", "off") == "off"
	DisplayServer.window_set_vsync_mode(
			DisplayServer.VSYNC_DISABLED if vsync_off else DisplayServer.VSYNC_ENABLED)
	Engine.max_fps = int(args.get("fps_cap", "0"))
	root.use_taa = args.get("taa", "off") == "on"

	var packed: PackedScene = load(SCENE_PATH) as PackedScene
	if packed == null:
		printerr("BENCHMARK FAILED: сцена не загрузилась: %s" % SCENE_PATH)
		quit(1)
		return
	var scene: Node = packed.instantiate()
	root.add_child(scene)
	# Сцена входит в дерево только после первого кадра
	await process_frame

	var preset_name: String = args.get("preset", "medium")
	var preset: Dictionary = QualityPresets.get_preset(preset_name)
	QualityPresets.apply(scene, preset, target_height)

	var env: Environment = (scene.get_node("WorldEnvironment") as WorldEnvironment).environment
	if args.has("fog_size"):
		ProjectSettings.set_setting(
				"rendering/environment/volumetric_fog/volume_size", int(args["fog_size"]))
	if args.has("fog_depth"):
		ProjectSettings.set_setting(
				"rendering/environment/volumetric_fog/volume_depth", int(args["fog_depth"]))
	if args.has("particles"):
		QualityPresets.set_particle_total(scene, int(args["particles"]))
	if args.has("fog"):
		env.volumetric_fog_enabled = args["fog"] == "on"
	if args.has("ssao"):
		env.ssao_enabled = args["ssao"] == "on"
	if args.has("ssr"):
		env.ssr_enabled = args["ssr"] == "on"
	if args.has("glow"):
		env.glow_enabled = args["glow"] == "on"
	if args.has("shadows"):
		var lamp: SpotLight3D = scene.get_node("Blockout/Lamp/SpotLight3D") as SpotLight3D
		lamp.shadow_enabled = args["shadows"] == "on"
	if args.has("soft"):
		_set_shader_param(scene, "soft_distance", float(args["soft"]))
	if args.has("msaa"):
		var samples: int = int(args["msaa"])
		root.msaa_3d = (Viewport.MSAA_4X if samples >= 4 else
				(Viewport.MSAA_2X if samples == 2 else Viewport.MSAA_DISABLED))
	if args.has("fxaa"):
		root.screen_space_aa = Viewport.SCREEN_SPACE_AA_FXAA if args["fxaa"] == "on" else Viewport.SCREEN_SPACE_AA_DISABLED

	var vp: RID = root.get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(vp, true)

	await _wait_seconds(WARMUP_SECONDS)

	var previous: int = Time.get_ticks_usec()
	var end: int = previous + int(duration * 1000000.0)
	while previous < end:
		await process_frame
		var now: int = Time.get_ticks_usec()
		_frame_dt.append(float(now - previous) / 1000.0)
		previous = now
		_frame_gpu.append(RenderingServer.viewport_get_measured_render_time_gpu(vp))
		_frame_cpu.append(RenderingServer.viewport_get_measured_render_time_cpu(vp))

	RenderingServer.viewport_set_measure_render_time(vp, false)

	var summary: String = _build_summary(scene, preset_name, preset, args, vsync_off, duration)
	_write_csv(out_path)
	_write_text(out_path.get_basename() + ".txt", summary)
	print(summary)
	print("CSV: %s" % ProjectSettings.globalize_path(out_path))
	quit(0)


func _wait_seconds(seconds: float) -> void:
	var end: int = Time.get_ticks_msec() + int(seconds * 1000.0)
	while Time.get_ticks_msec() < end:
		await process_frame


func _set_shader_param(scene: Node, name: StringName, value: Variant) -> void:
	for node: Node in scene.find_children("*", "GPUParticles3D", true, false):
		var mesh: Mesh = (node as GPUParticles3D).draw_pass_1
		if mesh != null:
			var material: Material = mesh.surface_get_material(0)
			if material is ShaderMaterial:
				(material as ShaderMaterial).set_shader_parameter(name, value)


func _build_summary(scene: Node, preset_name: String, preset: Dictionary, args: Dictionary,
		vsync_off: bool, duration: float) -> String:
	var window_size: Vector2i = root.size
	var scale: float = root.scaling_3d_scale
	var env: Environment = (scene.get_node("WorldEnvironment") as WorldEnvironment).environment

	var parts: PackedStringArray = []
	var total: int = 0
	for node: Node in scene.find_children("*", "GPUParticles3D", true, false):
		var amount: int = (node as GPUParticles3D).amount
		total += amount
		parts.append("%s=%d" % [node.name, amount])

	var gpu_valid: PackedFloat32Array = _positive_only(_frame_gpu)
	var cpu_valid: PackedFloat32Array = _positive_only(_frame_cpu)

	var lines: PackedStringArray = []
	lines.append("=== Замер: preset=%s ===" % preset_name)
	lines.append("GPU: %s | драйвер: %s | метод: %s | API: %s" % [
			RenderingServer.get_video_adapter_name(),
			RenderingServer.get_current_rendering_driver_name(),
			RenderingServer.get_current_rendering_method(),
			RenderingServer.get_video_adapter_api_version()])
	lines.append("Окно %dx%d, внутренний рендер ~%dx%d (scaling_3d_scale=%.3f), TAA=%s, VSync=%s" % [
			window_size.x, window_size.y, int(window_size.x * scale), int(window_size.y * scale),
			scale, "on" if root.use_taa else "off", "off" if vsync_off else "on"])
	lines.append("Туман: size=%s depth=%s length=%.0f enabled=%s | SSAO=%s SSR=%s" % [
			ProjectSettings.get_setting("rendering/environment/volumetric_fog/volume_size"),
			ProjectSettings.get_setting("rendering/environment/volumetric_fog/volume_depth"),
			env.volumetric_fog_length, env.volumetric_fog_enabled, env.ssao_enabled, env.ssr_enabled])
	lines.append("Частицы: %d (%s)" % [total, ", ".join(parts)])
	lines.append("Кадров: %d за %.1f с" % [_frame_dt.size(), duration])
	lines.append("FPS: среднее %.1f | минимум по секундам %.1f" % [
			1000.0 / _mean(_frame_dt), _min_fps_per_second()])
	lines.append("Кадр, мс: медиана %.2f | p95 %.2f | p99 %.2f | max %.2f" % [
			_percentile(_frame_dt, 0.5), _percentile(_frame_dt, 0.95),
			_percentile(_frame_dt, 0.99), _percentile(_frame_dt, 1.0)])
	lines.append("GPU, мс: медиана %.2f | p95 %.2f | p99 %.2f (кадров с замером: %d)" % [
			_percentile(gpu_valid, 0.5), _percentile(gpu_valid, 0.95),
			_percentile(gpu_valid, 0.99), gpu_valid.size()])
	lines.append("CPU, мс: медиана %.2f | p95 %.2f | p99 %.2f" % [
			_percentile(cpu_valid, 0.5), _percentile(cpu_valid, 0.95),
			_percentile(cpu_valid, 0.99)])
	return "\n".join(lines)


func _positive_only(values: PackedFloat32Array) -> PackedFloat32Array:
	var result: PackedFloat32Array = []
	for v: float in values:
		if v > 0.0:
			result.append(v)
	return result


func _mean(values: PackedFloat32Array) -> float:
	if values.is_empty():
		return 0.0
	var sum: float = 0.0
	for v: float in values:
		sum += v
	return sum / float(values.size())


func _percentile(values: PackedFloat32Array, p: float) -> float:
	if values.is_empty():
		return 0.0
	var sorted: PackedFloat32Array = values.duplicate()
	sorted.sort()
	var idx: int = clampi(int(round(p * float(sorted.size() - 1))), 0, sorted.size() - 1)
	return sorted[idx]


func _min_fps_per_second() -> float:
	var acc: float = 0.0
	var count: int = 0
	var worst: float = INF
	for dt: float in _frame_dt:
		acc += dt
		count += 1
		if acc >= 1000.0:
			worst = minf(worst, float(count) * 1000.0 / acc)
			acc = 0.0
			count = 0
	return 0.0 if worst == INF else worst


func _write_csv(path: String) -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(path.get_base_dir()))
	var file: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		printerr("Не удалось открыть для записи: %s (%s)" % [path, error_string(FileAccess.get_open_error())])
		return
	file.store_line("frame,dt_ms,gpu_ms,cpu_ms")
	for i: int in _frame_dt.size():
		file.store_line("%d,%.3f,%.3f,%.3f" % [i, _frame_dt[i], _frame_gpu[i], _frame_cpu[i]])
	file.close()


func _write_text(path: String, text: String) -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(path.get_base_dir()))
	var file: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		printerr("Не удалось открыть для записи: %s" % path)
		return
	file.store_string(text)
	file.close()


func _parse_args(raw: PackedStringArray) -> Dictionary:
	var result: Dictionary = {}
	for arg: String in raw:
		var parts: PackedStringArray = arg.split("=", true, 1)
		if parts.size() == 2:
			result[parts[0].lstrip("-")] = parts[1]
		elif not arg.is_empty():
			result[arg.lstrip("-")] = "true"
	return result
