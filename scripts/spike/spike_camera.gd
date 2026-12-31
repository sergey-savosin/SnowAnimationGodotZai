extends Camera3D
## Камера спайка (этап 0): фиксированный ракурс, наводится на цель при запуске.

@export var target: Vector3 = Vector3(2.5, 2.0, 3.0)


func _ready() -> void:
	look_at_from_position(position, target, Vector3.UP)
