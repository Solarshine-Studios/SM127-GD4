class_name AirPhysics
extends MovementPhysics

@export_group("Air Overshoot")
@export var overshoot_friction_time: float = 0.8

@export_group("Air Misc")
@export var max_fall_speed: float = 640.0
@export var ground_name: String

## 0 means not forced
var force_move_dir: int = 0

## Overrides the base class 
func _get_friction_time(current_speed: float) -> float:
	if current_speed > top_speed:
		return overshoot_friction_time
	return friction_time

### Main logic
func _on_enter() -> void: pass

func _on_exit() -> void:
	super._on_exit()
	animation = "fall"
	anim_is_directional = true

func _update(delta: float) -> void:
	## Gravity
	var total_gravity: float = character.get_gravity_sum()
	character.velocity.y += total_gravity / (1.0/60.0) * delta
	character.velocity.y = minf(character.velocity.y, max_fall_speed)
	
	## Movement
	var move_dir: int = 0
	if force_move_dir != 0:
		move_dir = force_move_dir
	else:
		if character.input["left"][0]: 
			move_dir -= 1
		if character.input["right"][0]: 
			move_dir += 1
	
	if move_dir != 0:
		do_movement(delta, move_dir)
	else:
		do_friction(delta)

func _general_update(_delta: float) -> void: pass

### Transitions
func _startup_check() -> bool:
	return not character.is_grounded()

func _transition_check() -> String:
	if character.is_grounded():
		return ground_name
	return name
