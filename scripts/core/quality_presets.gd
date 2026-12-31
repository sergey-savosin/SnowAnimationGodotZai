extends RefCounted
## Пресеты качества для спайка (этап 0). Числа — из Architecture.md, §8 (пересмотрены
## по результатам замеров на Iris Xe, см. Plan.md, этап 0).
## Скрипт без class_name: подключается через preload, чтобы не зависеть
## от кэша глобальных классов при headless-запусках.
##
## Стоимость на Iris Xe (GPU, медиана): Medium ≈ 6.6 мс, High ≈ 13.3 мс.
## SSR и TAA исключены из всех пресетов (3.5 и 4.4 мс соответственно).

const NAMES: Array[String] = ["low", "medium", "high"]

const PRESETS: Dictionary = {
	"low": {
		"fog_size": 32, "fog_depth": 32, "fog_length": 40.0,
		"scale": 0.6667, "particles": 8000, "ssao": false, "ssr": false,
	},
	"medium": {
		"fog_size": 48, "fog_depth": 48, "fog_length": 60.0,
		"scale": 0.8333, "particles": 15000, "ssao": false, "ssr": false,
	},
	"high": {
		"fog_size": 64, "fog_depth": 64, "fog_length": 80.0,
		"scale": 1.0, "particles": 25000, "ssao": true, "ssr": false,
	},
}

## Доли частиц по слоям: ближний / средний / дальний
const LAYER_SHARES: Dictionary = {"NearFlakes": 0.15, "MidFlakes": 0.45, "FarFlakes": 0.40}


static func get_preset(name: String) -> Dictionary:
	return PRESETS.get(name, {})


## Применяет к сцене то, что меняется во время выполнения.
## ВАЖНО: fog_size и fog_depth движок читает только при старте (проверено:
## установка во время выполнения не меняет время кадра). Надёжный способ задать
## их — override.cfg (см. tools/run_stage0.ps1); значит, переключение пресета
## в приложении не меняет разрешение тумана — оно фиксируется на старте.
## target_height — внутренняя высота рендера для пресета scale = 1.0 (обычно 1080).
static func apply(scene: Node, preset: Dictionary, target_height: int = 1080) -> void:
	if preset.is_empty():
		return
	ProjectSettings.set_setting(
			"rendering/environment/volumetric_fog/volume_size", int(preset["fog_size"]))
	ProjectSettings.set_setting(
			"rendering/environment/volumetric_fog/volume_depth", int(preset["fog_depth"]))

	var world_env: WorldEnvironment = scene.get_node_or_null("WorldEnvironment") as WorldEnvironment
	if world_env != null and world_env.environment != null:
		var env: Environment = world_env.environment
		env.volumetric_fog_length = float(preset["fog_length"])
		env.ssao_enabled = bool(preset["ssao"])
		env.ssr_enabled = bool(preset["ssr"])

	set_particle_total(scene, int(preset["particles"]))

	var window: Window = scene.get_window()
	if window != null:
		window.scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR
		window.scaling_3d_scale = float(preset["scale"]) * float(target_height) / float(window.size.y)


## Распределяет общее число частиц по слоям согласно LAYER_SHARES.
static func set_particle_total(scene: Node, total: int) -> void:
	for node: Node in scene.find_children("*", "GPUParticles3D", true, false):
		var particles: GPUParticles3D = node as GPUParticles3D
		var share: float = float(LAYER_SHARES.get(particles.name, 0.0))
		particles.amount = int(round(float(total) * share))
