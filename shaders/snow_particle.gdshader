shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, unshaded;

// Шейдер хлопьев снега (этап 0).
// Билборд-квадр разворачивается к камере; освещение считается аналитически:
// фоновая подсветка + конус ближайшего фонаря, параметры которого совпадают
// с SpotLight3D в сцене. Это дешевле настоящей подсветки частиц и даёт
// полный художественный контроль над эффектом «снежинки в луче».

// Мягкий диск хлопьи
uniform sampler2D flake_texture : source_color, filter_linear_mipmap, repeat_disable;
uniform vec4 flake_color : source_color = vec4(1.0, 1.0, 1.0, 1.0);

// Фоновая (небесная) подсветка хлопьев вне луча
uniform vec3 ambient_color : source_color = vec3(0.35, 0.45, 0.8);
uniform float ambient_energy : hint_range(0.0, 2.0) = 0.25;

// Аналитический конус ближайшего фонаря
uniform vec3 lamp_position = vec3(0.0, 5.0, 0.0);
uniform vec3 lamp_direction = vec3(0.0, -1.0, 0.0);
uniform float lamp_angle_deg : hint_range(1.0, 89.0) = 45.0;
uniform float lamp_range : hint_range(1.0, 100.0) = 18.0;
uniform vec3 lamp_color : source_color = vec3(1.0, 0.8, 0.55);
uniform float lamp_energy : hint_range(0.0, 50.0) = 3.0;

// Мягкие частицы: затухание по глубине в метрах; 0 — выключено
uniform float soft_distance : hint_range(0.0, 2.0) = 0.4;
uniform sampler2D depth_buffer : hint_depth_texture, repeat_disable, filter_nearest;


void vertex() {
	// Билборд: квадр разворачивается к камере, сохраняя масштаб частицы.
	// Вращение не нужно — хлопья радиально симметричны.
	vec3 particle_scale = vec3(
			length(MODEL_MATRIX[0].xyz),
			length(MODEL_MATRIX[1].xyz),
			length(MODEL_MATRIX[2].xyz));
	mat4 billboard_world = mat4(
			INV_VIEW_MATRIX[0] * particle_scale.x,
			INV_VIEW_MATRIX[1] * particle_scale.y,
			INV_VIEW_MATRIX[2] * particle_scale.z,
			MODEL_MATRIX[3]);
	MODELVIEW_MATRIX = VIEW_MATRIX * billboard_world;
}


// Глубина сцены (из буфера) в пространстве камеры, м; отрицательные значения.
// В Godot 4.3+ (Vulkan/D3D12) значение hint_depth_texture — это готовый NDC z
// в диапазоне [0, 1] с обратным порядком (1 — близко, 0 — далеко), поэтому оно
// подаётся в INV_PROJECTION_MATRIX без пересчёта «* 2 - 1». Проверено на 4.8.
// Встроенные величины недоступны в пользовательских функциях — передаём явно.
float _scene_view_z(float ndc_z, vec2 screen_uv, mat4 inv_projection) {
	vec4 view_pos = inv_projection * vec4(screen_uv * 2.0 - 1.0, ndc_z, 1.0);
	view_pos.xyz /= view_pos.w;
	return view_pos.z;
}


void fragment() {
	vec4 tex = texture(flake_texture, UV);
	if (tex.a < 0.01) {
		discard;
	}

	vec3 world_pos = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;

	// Освещение конусом фонаря: угол к оси + затухание по дистанции
	vec3 to_flake = world_pos - lamp_position;
	float dist = length(to_flake);
	vec3 dir = to_flake / max(dist, 0.0001);
	float cos_outer = cos(radians(lamp_angle_deg));
	float cos_inner = cos(radians(lamp_angle_deg * 0.45));
	float cone = smoothstep(cos_outer, cos_inner, dot(dir, lamp_direction));
	float atten = clamp(1.0 - dist / lamp_range, 0.0, 1.0);
	atten *= atten;

	vec3 light = ambient_color * ambient_energy + lamp_color * (lamp_energy * cone * atten);
	ALBEDO = flake_color.rgb * light;
	ALPHA = tex.a * flake_color.a * COLOR.a;

	if (soft_distance > 0.0) {
		// Мягкие частицы: растворяем хлопью у поверхности геометрии
		float scene_depth = texture(depth_buffer, SCREEN_UV).x;
		float scene_z = -_scene_view_z(scene_depth, SCREEN_UV, INV_PROJECTION_MATRIX);
		float fade = clamp((scene_z - (-VERTEX.z)) / soft_distance, 0.0, 1.0);
		ALPHA *= fade;
	}
}
