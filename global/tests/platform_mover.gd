extends AnimationPlayer


func touched(_collider: CharacterCollider, _normal: Vector2, _hit_pos: Vector2) -> void:
	start_moving()

func start_moving() -> void:
	play("move")
