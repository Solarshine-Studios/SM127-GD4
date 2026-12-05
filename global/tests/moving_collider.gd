class_name MovingCollider
extends Node2D

signal on_touch(collider: CharacterCollider, normal: Vector2, hit_pos: Vector2)

var _prev_transform: Transform2D
var _has_prev_transform: bool = false
var _last_delta_transform: Transform2D = Transform2D.IDENTITY

func _ready() -> void:
	process_physics_priority = -20
	_prev_transform = global_transform
	_has_prev_transform = true

func _physics_process(_delta: float) -> void:
	sync_transform_delta()

func sync_transform_delta() -> void:
	if not _has_prev_transform:
		_prev_transform = global_transform
		_has_prev_transform = true
		_last_delta_transform = Transform2D.IDENTITY
		return

	var cur_transform := global_transform
	_last_delta_transform = cur_transform * _prev_transform.affine_inverse()
	_prev_transform = cur_transform

func get_delta_transform() -> Transform2D:
	return _last_delta_transform

func apply_delta_to_point(point: Vector2) -> Vector2:
	return _last_delta_transform * point

func apply_reverse_delta_to_point(point: Vector2) -> Vector2:
	return _last_delta_transform.affine_inverse() * point

func apply_linear_delta_to_vector(vec: Vector2) -> Vector2:
	return _last_delta_transform.basis_xform(vec)

func predict_point(point: Vector2, lookahead: float = 1.0) -> Vector2:
	if is_zero_approx(lookahead) or _last_delta_transform == Transform2D.IDENTITY:
		return point
	var delta_vec: Vector2 = (_last_delta_transform * point) - point
	return point + (delta_vec * lookahead)

func touched(collider: CharacterCollider, normal: Vector2, hit_pos: Vector2) -> void:
	on_touch.emit(collider, normal, hit_pos)
