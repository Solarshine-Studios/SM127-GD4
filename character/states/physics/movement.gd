class_name MovementPhysics
extends PhysicsState

@export_group("Movement")
@export var top_speed: float = 216.0
## how much speed you lose every tick when above top speed
@export var overshoot_speed: float = 3.5
## whether turning around can use skid movement values
@export var allow_skidding: bool = false
## how fast you need to be moving to initate a skid 
@export var skid_threshold: float = 96.0

@export_group("Curves")
## the amount of time it takes to reach top speed
@export var accel_time: float
@export_exp_easing var accel_curve: float = 1.0
## the amount of time it takes to come to a full stop
@export var friction_time: float
@export_exp_easing var friction_curve: float = 1.0
## the amount of time it takes to change direction via skidding
@export var skid_time: float
@export_exp_easing var skid_curve: float = 1.0

@export_group("Misc")
@export var set_facing: bool = true

## Overrideable
func get_friction_time(_current_speed: float) -> float:
	return friction_time

## Turning stuff
var is_turning: bool = false
var is_skidding: bool = false
var turn_start_vel: float = 0.0
var turn_dir: int = 0

func _reset_turn_override() -> void:
	is_turning = false
	is_skidding = false
	turn_start_vel = 0.0
	turn_dir = 0

### Movement logic
func do_movement(delta: float, move_dir: int) -> void:
	var target_vel: float = top_speed * move_dir
	var relative_vel: float = character.velocity.x * move_dir
	
	if is_turning and move_dir != turn_dir:
		turn_start_vel = character.velocity.x
		turn_dir = move_dir
		if relative_vel < -skid_threshold:
			is_skidding = true
	
	if not is_turning and relative_vel < 0.0:
		is_turning = true
		turn_start_vel = character.velocity.x
		turn_dir = move_dir
		if relative_vel < -skid_threshold:
			is_skidding = true
	
	var step: float
	
	# changing direction
	if is_turning:
		if allow_skidding and is_skidding:
			step = CurveHelper.step_from_velocity(
				delta,
				character.velocity.x,
				turn_start_vel,
				target_vel,
				skid_time,
				skid_curve,
				top_speed
			)
		else:
			step = CurveHelper.step_from_velocity(
				delta,
				character.velocity.x,
				turn_start_vel,
				target_vel,
				accel_time,
				accel_curve,
				top_speed
			)
	
	# accelerating to max speed
	elif relative_vel < top_speed:
		step = CurveHelper.step_from_velocity(
			delta,
			character.velocity.x,
			0.0,
			target_vel,
			accel_time,
			accel_curve,
			top_speed
		)
		
	# correcting down to max speed
	else:
		step = overshoot_speed
	
	character.velocity.x = move_toward(character.velocity.x, target_vel, step)
	
	if is_turning and is_equal_approx(character.velocity.x, target_vel):
		character.velocity.x = target_vel
		_reset_turn_override()
	
	if set_facing:
		character.facing_direction = move_dir

func do_friction(delta: float) -> void:
	var current_speed: float = absf(character.velocity.x)
	if is_zero_approx(current_speed):
		_reset_turn_override()
	
	var step: float = CurveHelper.step_from_velocity(
		delta,
		character.velocity.x,
		character.velocity.x,
		0.0,
		get_friction_time(current_speed),
		friction_curve,
		top_speed
	)
	character.velocity.x = move_toward(character.velocity.x, 0.0, step)

### Main logic
func _on_enter() -> void: _reset_turn_override()
func _on_exit() -> void: _reset_turn_override()
func _update(_delta: float) -> void: pass
func _general_update(_delta: float) -> void: pass

### Transitions
func _startup_check() -> bool: return false
func _transition_check() -> String: return name
