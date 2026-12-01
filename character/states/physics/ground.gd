class_name GroundPhysics
extends MovementPhysics

@export_group("Ground Misc")
@export var idle_threshold: float
@export var air_name: String

### Main logic
func _on_enter() -> void: pass

func _on_exit() -> void:
	super._on_exit()

func _update(delta: float) -> void:
	## Movement
	var move_dir: int = 0
	if character.input["left"][0] and not character.is_walled_left():
		move_dir -= 1
	if character.input["right"][0] and not character.is_walled_right(): 
		move_dir += 1
	
	if move_dir != 0:
		do_movement(delta, move_dir)
	else:
		do_friction(delta)
	
	## Animation
	var current_speed: float = absf(character.velocity.x)
	if current_speed > idle_threshold:
		anim_speed = 1
		# makes it look like he's scrambling to get to top speed
		if move_dir != 0 and current_speed < top_speed:
			anim_speed = 2.5 - (1.5 * (current_speed / top_speed))
		if current_speed > top_speed:
			anim_speed = current_speed / top_speed
		animation = "walk"
	else:
		anim_speed = 1
		animation = "idle"
	
	## Coyote time
	character.container_override = self
	character.override_timer = 0.125

func _general_update(_delta: float) -> void: pass

### Transitions
func _startup_check() -> bool:
	return character.is_grounded()

func _transition_check() -> String:
	if not character.is_grounded():
		return air_name
	return name
