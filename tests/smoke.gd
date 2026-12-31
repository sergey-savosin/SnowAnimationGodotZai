extends SceneTree
## Headless smoke-тест проекта. Запуск:
##   godot --headless --path . --script res://tests/smoke.gd
## Перед запуском нужен импорт: godot --headless --path . --import
## Проверяет загрузку ресурсов, конфигурацию рендера, имена свойств в сцене
## и состав сцены спайка.
## Ограничение: в headless-режиме шейдеры не компилируются — их проверяют
## запуски с окном (tests/screenshot.gd, tools/benchmark.gd) по ошибкам в консоли.

const SPIKE_SCENE: String = "res://scenes/spike.tscn"
const EXPECTED_PARTICLES: int = 15000

const RESOURCE_PATHS: Array[String] = [
	"res://scenes/spike.tscn",
	"res://shaders/snow_particle.gdshader",
	"res://scripts/spike/spike_camera.gd",
	"res://scripts/core/quality_presets.gd",
	"res://tests/screenshot.gd",
	"res://tools/benchmark.gd",
]

const EXPECTED_NODES: Array[String] = [
	"WorldEnvironment",
	"Blockout/Road",
	"Blockout/Houses/House1",
	"Blockout/Lamp/SpotLight3D",
	"Blockout/Lamp/Bulb",
	"Moon",
	"WindowLight",
	"Snow/NearFlakes",
	"Snow/MidFlakes",
	"Snow/FarFlakes",
	"CameraRig/Camera3D",
]

## Свойства, которых нет в списке ClassDB, но которые допустимы в тексте сцен
const DYNAMIC_PROPERTY_PREFIXES: Array[String] = [
	"shader_parameter/",
	"surface_material_override/",
]
const DYNAMIC_PROPERTIES: Array[String] = ["script"]

var _failures: Array[String] = []
var _checks: int = 0
var _property_cache: Dictionary = {}


func _initialize() -> void:
	var version: Dictionary = Engine.get_version_info()
	print("Godot %s | headless smoke-тест" % version["string"])

	var render_method: String = ProjectSettings.get_setting("rendering/renderer/rendering_method")
	_check(render_method == "forward_plus",
			"Метод рендера должен быть forward_plus, сейчас %s" % render_method)

	for path: String in RESOURCE_PATHS:
		_check_resource(path)
	_audit_scene_properties(SPIKE_SCENE)
	await _check_spike_scene()
	_report()


func _check(condition: bool, message: String) -> void:
	_checks += 1
	if not condition:
		_failures.append(message)


func _check_resource(path: String) -> void:
	var res: Resource = load(path)
	if res == null:
		_failures.append("Ресурс не загрузился: %s" % path)
		return
	if res is Script:
		var scr: Script = res as Script
		_check(scr.can_instantiate(), "Скрипт с ошибками: %s" % path)
	elif res is Shader:
		var shader: Shader = res as Shader
		_check(not shader.code.is_empty(), "Пустой шейдер: %s" % path)
	print("  ok  %s" % path)


## Godot молча игнорирует неизвестные свойства в сценах — сверяем каждое имя
## с ClassDB, чтобы опечатка не пряталась в файле.
func _audit_scene_properties(path: String) -> void:
	var text: String = FileAccess.get_file_as_string(path)
	var audited: int = 0
	var type: String = ""
	var line_no: int = 0
	var exported: Dictionary = _collect_exported_properties()
	for raw_line: String in text.split("\n"):
		line_no += 1
		var line: String = raw_line.strip_edges()
		if line.begins_with("[sub_resource type=\"") or line.begins_with("[node "):
			var start: int = line.find("type=\"")
			type = line.substr(start + 6, line.find("\"", start + 6) - (start + 6)) if start >= 0 else ""
			continue
		if line.is_empty() or line.begins_with("["):
			continue
		var eq: int = line.find(" = ")
		if eq < 0 or type.is_empty():
			continue
		var property: String = line.substr(0, eq)
		if DYNAMIC_PROPERTIES.has(property) or exported.has(property):
			continue
		var is_dynamic: bool = false
		for prefix: String in DYNAMIC_PROPERTY_PREFIXES:
			if property.begins_with(prefix):
				is_dynamic = true
		if is_dynamic:
			continue
		audited += 1
		_check(_type_has_property(type, property),
				"%s:%d: у %s нет свойства %s" % [path, line_no, type, property])
	print("  ok  аудит свойств %s: проверено %d" % [path, audited])


## Имена @export-переменных из скриптов проекта: ClassDB о них не знает,
## но в сценах они допустимы.
func _collect_exported_properties() -> Dictionary:
	var result: Dictionary = {}
	_scan_exports("res://scripts", result)
	return result


func _scan_exports(dir_path: String, result: Dictionary) -> void:
	var dir: DirAccess = DirAccess.open(dir_path)
	if dir == null:
		return
	dir.list_dir_begin()
	var name: String = dir.get_next()
	while not name.is_empty():
		var full_path: String = dir_path.path_join(name)
		if dir.current_is_dir():
			if not name.begins_with("."):
				_scan_exports(full_path, result)
		elif name.get_extension() == "gd":
			for line: String in FileAccess.get_file_as_string(full_path).split("\n"):
				var stripped: String = line.strip_edges()
				if not stripped.begins_with("@export"):
					continue
				var var_pos: int = stripped.find("var ")
				if var_pos < 0:
					continue
				var rest: String = stripped.substr(var_pos + 4).strip_edges()
				var end: int = rest.find(":")
				for stop: String in [" =", "=", "\n"]:
					var candidate: int = rest.find(stop)
					if candidate >= 0 and (end < 0 or candidate < end):
						end = candidate
				var prop_name: String = rest if end < 0 else rest.substr(0, end)
				result[prop_name.strip_edges()] = true
		name = dir.get_next()
	dir.list_dir_end()


func _type_has_property(type: String, property: String) -> bool:
	if not _property_cache.has(type):
		var names: Dictionary = {}
		for prop: Dictionary in ClassDB.class_get_property_list(type):
			names[prop["name"]] = true
		_property_cache[type] = names
	return (_property_cache[type] as Dictionary).has(property)


func _check_spike_scene() -> void:
	var packed: PackedScene = load(SPIKE_SCENE) as PackedScene
	if packed == null:
		return
	var scene: Node = packed.instantiate()
	root.add_child(scene)
	# Сцена входит в дерево и получает _ready только после первого кадра
	await process_frame

	for path: String in EXPECTED_NODES:
		_check(scene.get_node_or_null(path) != null, "Нет узла %s" % path)

	var camera: Node = scene.get_node_or_null("CameraRig/Camera3D")
	if camera != null:
		_check(camera.get_script() != null, "К камере не прикреплён скрипт")
		var camera3d: Camera3D = camera as Camera3D
		_check(camera3d.is_node_ready(), "Камера не прошла _ready")
		var target: Vector3 = camera3d.get("target")
		var expected: Vector3 = (target - camera3d.position).normalized()
		_check((-camera3d.basis.z).dot(expected) > 0.999,
				"Камера смотрит не туда: %s, ожидалось %s" % [-camera3d.basis.z, expected])

	var total: int = 0
	for node: Node in scene.find_children("*", "GPUParticles3D", true, false):
		total += (node as GPUParticles3D).amount
	_check(total == EXPECTED_PARTICLES, "Частиц %d, ожидается %d" % [total, EXPECTED_PARTICLES])

	var world_env: WorldEnvironment = scene.get_node_or_null("WorldEnvironment") as WorldEnvironment
	if world_env != null and world_env.environment != null:
		var env: Environment = world_env.environment
		_check(env.volumetric_fog_enabled, "Volumetric fog выключен")
		_check(env.glow_enabled, "Glow выключен")

	var lamp: SpotLight3D = scene.get_node_or_null("Blockout/Lamp/SpotLight3D") as SpotLight3D
	if lamp != null:
		_check(lamp.shadow_enabled, "У фонаря выключены тени")
		_check(lamp.light_volumetric_fog_energy > 0.0, "У фонаря нулевая энергия в тумане")

	scene.free()


func _report() -> void:
	if _failures.is_empty():
		print("SMOKE OK — проверок: %d" % _checks)
		quit(0)
		return
	for failure: String in _failures:
		printerr("FAIL: %s" % failure)
	print("SMOKE FAILED — ошибок: %d из %d" % [_failures.size(), _checks])
	quit(1)
