class_name WallJumpAction
extends ActionState

const TILE_SIZE: int = 32

@export var jump_height: float
@export var kick_power: float = 350
@export var force_move_time: float

@onready var slide_physics: WallSlidePhysics = get_parent()
@export var air_physics: AirPhysics

var pressed_buffer: float
var force_move_buffer: float
var jump_dir: int

var jump_released: bool = false
const HEIGHT_MULT: float = 0.7

## jump heights are tracked in tiles here, not velocity
## this makes em easy to track and easy to tweak :)
func get_jump_power() -> float:
	var gravity_per_sec: float = character.BASE_GRAVITY / get_physics_process_delta_time() 
	return sqrt(jump_height * gravity_per_sec * TILE_SIZE * 2)

### Main logic
func _on_enter() -> void:
	jump_released = false
	character.set_state("physics", air_physics)
	
	jump_dir = -slide_physics.initial_dir
	character.facing_direction = jump_dir
	character.velocity.x += kick_power * jump_dir
	character.velocity.y = min(-get_jump_power(), character.velocity.y)
	
	slide_physics.is_wj_chained = true
	air_physics.force_move_dir = jump_dir
	force_move_buffer = force_move_time

func _on_exit() -> void:
	air_physics.force_move_dir = 0
	## acts as if you released jump if the state is halted early
	_update(0)

func _update(delta: float) -> void:
	character.facing_direction = jump_dir
	
	force_move_buffer -= delta
	if force_move_buffer <= 0:
		air_physics.force_move_dir = 0
	
	## jump height variation
	if not jump_released and not character.input["jump"][0]:
		jump_released = true
		character.velocity.y *= HEIGHT_MULT

func _general_update(delta: float) -> void:
	var jump_just_pressed: bool = character.input["jump"][1]
	if jump_just_pressed and not character.is_grounded():
		pressed_buffer = 0.075
	else:
		pressed_buffer -= delta

### Transitions
func _startup_check() -> bool:
	return pressed_buffer > 0

func _transition_check() -> String:
	if character.velocity.y > 2 or character.physics is GroundPhysics:
		return ""
	return name
