class_name WallSlidePhysics
extends AirPhysics

@export var air_name: String

@export var air_anim: String
@export var wall_anim: String

@export var slideable_threshold: float = cos(deg_to_rad(30.0))
@export var stick_intensity: float = 300.0
@onready var fall_gravity_factor: float = gravity_factor

### persistent vars
var initial_dir: int
var wall_buffer: float
var is_wj_chained: bool

### Main logic
func _on_enter() -> void: 
	character.set_state("action", null)
	wall_buffer = 0.075

func _on_exit() -> void: pass

func _update(delta: float) -> void: 
	character.velocity.x += initial_dir * stick_intensity * delta
	
	if not character.is_walled():
		wall_buffer -= delta
		animation = air_anim
		anim_is_directional = true
		set_facing = true
	else:
		wall_buffer = 0.075
		animation = wall_anim
		anim_is_directional = false
		set_facing = false
		character.facing_direction = initial_dir 
	
	if character.velocity.y < 0:
		gravity_factor = 1.0
	else:
		gravity_factor = fall_gravity_factor
	
	## regular air movement and gravity stuff
	super(delta)

func _general_update(_delta: float) -> void:
	if character.is_grounded():
		is_wj_chained = false

### Transitions
func _startup_check() -> bool:
	var move_dir: int = 0
	if character.input["left"][0]:
		move_dir -= 1
	if character.input["right"][0]: 
		move_dir += 1
	
	var left_wall_check: bool = (move_dir < 0 or is_wj_chained) and character.is_walled_left()
	var right_wall_check: bool = (move_dir > 0 or is_wj_chained) and character.is_walled_right()
	
	var left_normal: Vector2 = Vector2.ZERO if not left_wall_check else character.collider.left_info.normal.normalized()
	var right_normal: Vector2 = Vector2.ZERO if not right_wall_check else character.collider.right_info.normal.normalized()
	
	var left_normal_check: bool = left_wall_check and left_normal.dot(Vector2.RIGHT) >= slideable_threshold
	var right_normal_check: bool = right_wall_check and right_normal.dot(Vector2.LEFT) >= slideable_threshold
	
	var is_wall_valid: bool = left_normal_check or right_normal_check
	var airborne: bool = not character.is_grounded()
	
	if is_wall_valid and airborne:
		if character.physics != self:
			initial_dir = -1 if left_normal_check else 1
		return true
	return false

func _transition_check() -> String:
	if character.is_grounded():
		return ground_name
	if wall_buffer <= 0:
		return air_name
	return name
