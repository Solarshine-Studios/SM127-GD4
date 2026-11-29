class_name CharacterCollider
extends Node2D

## constant values for collision engine
const SNAP_LENGTH: float = 6.0
const MAX_SLIDE_COUNT: int = 3
const SKIN_OFFSET: float = 0.05
const AXIS_THRESHOLD: float = cos(deg_to_rad(45.0))

## cached after every update
var ceiling_info: Dictionary = {"is_colliding": false}
var floor_info: Dictionary = {"is_colliding": false}
var left_info: Dictionary = {"is_colliding": false}
var right_info: Dictionary = {"is_colliding": false}
var working_position: Vector2
var last_position: Vector2

## variables for tracking ground status
var is_grounded: bool = false
var ground_normal: Vector2 = Vector2.UP
var ground_tangent: Vector2 = Vector2.RIGHT

@export var draw_debug: bool
@onready var character: Character = owner

## TODO:
## - fix the thing where mario loses speed when landing on a slope pointing in the direction he's moving
## - fix the thing where mario can walk up a really steep slope that doesn't even play the walk animation
## - add the main minkowski sum thing to make mario not an ant
## - make one-ways actually one-way

## Initialize
func _ready() -> void:
	if character != null:
		last_position = character.global_position
		working_position = last_position

## Main loop
func _update(delta: float) -> void:
	if delta <= 0.0:
		return

	clear_misc_contact_info()
	if not is_grounded:
		clear_floor_info()

	working_position = last_position
	var space_state: PhysicsDirectSpaceState2D = get_world_2d().direct_space_state

	var motion: Vector2 = character.velocity * delta
	if should_detach_from_ground():
		detach_from_ground()

	# unfort the ray doesn't always detect ground collision if you're already touching the ground :P
	# so, groundedness is actually tracked separately from ray hits
	if motion.is_zero_approx():
		if is_grounded:
			floor_info["is_colliding"] = true
	else:
		if is_grounded:
			motion = _follow_ground(delta, motion, space_state)
		if not motion.is_zero_approx():
			step_recursive(motion, space_state, 0)

	character.global_position = working_position
	last_position = character.global_position

	if draw_debug:
		queue_redraw()

func step_recursive(motion: Vector2, space_state: PhysicsDirectSpaceState2D, depth: int) -> void:
	if depth >= MAX_SLIDE_COUNT or motion.is_zero_approx():
		return

	var global_point: Vector2 = working_position
	var global_cast_to: Vector2 = working_position + motion

	var query := PhysicsRayQueryParameters2D.create(global_point, global_cast_to)
	query.exclude = [character]
	query.collision_mask = character.collision_mask

	var hit_result: Dictionary = space_state.intersect_ray(query)
	if hit_result.is_empty():
		working_position = global_cast_to
		return

	var normal: Vector2 = (hit_result.normal as Vector2).normalized()
	var hit_pos: Vector2 = hit_result.position
	record_ray_contact(normal, hit_pos)

	working_position = hit_pos + (normal * SKIN_OFFSET)

	if normal.dot(Vector2.UP) >= AXIS_THRESHOLD:
		var keep_x: float = 0.0 if is_zero_approx(character.velocity.x) else character.velocity.x
		character.velocity = Vector2(keep_x, 0.0)
		return

	var remaining_motion: Vector2 = (global_cast_to - hit_pos).slide(normal)
	character.velocity = character.velocity.slide(normal)

	if not remaining_motion.is_zero_approx():
		step_recursive(remaining_motion, space_state, depth + 1)

## Transition to airborne mode
func detach_from_ground() -> void:
	is_grounded = false
	floor_info["is_colliding"] = false
	floor_info.erase("normal")
	floor_info.erase("position")

func should_detach_from_ground() -> bool:
	if not is_grounded:
		return false
	if character != null and character.has_method("can_snap") and not character.can_snap():
		return true
	return false

## Ground following
func _find_adjacent_ground(from_pos: Vector2, space_state: PhysicsDirectSpaceState2D) -> Dictionary:
	var query := PhysicsRayQueryParameters2D.create(from_pos, from_pos - (ground_normal * SNAP_LENGTH))
	query.exclude = [character]
	query.collision_mask = character.collision_mask
	return space_state.intersect_ray(query)

func _follow_ground(delta: float, motion: Vector2, space_state: PhysicsDirectSpaceState2D) -> Vector2:
	# don't want to lose speed on slope movement
	var follow_velocity: float = motion.dot(ground_tangent)
	if is_zero_approx(follow_velocity):
		return Vector2.ZERO

	var direction: float = sign(follow_velocity)
	var remaining_dist: float = abs(follow_velocity)
	var current_pos: Vector2 = working_position

	for _i in range(MAX_SLIDE_COUNT):
		if is_zero_approx(remaining_dist):
			working_position = current_pos
			character.velocity = ground_tangent * (follow_velocity / delta)
			floor_info["is_colliding"] = true
			floor_info["normal"] = ground_normal
			floor_info["position"] = working_position
			return Vector2.ZERO

		var step_vector: Vector2 = ground_tangent * (remaining_dist * direction)
		var next_pos: Vector2 = current_pos + step_vector

		var query := PhysicsRayQueryParameters2D.create(current_pos, next_pos)
		query.exclude = [character]
		query.collision_mask = character.collision_mask

		var hit: Dictionary = space_state.intersect_ray(query)
		if not hit.is_empty():
			var hit_normal: Vector2 = (hit.normal as Vector2).normalized()
			var hit_pos: Vector2 = hit.position
			var traveled: float = current_pos.distance_to(hit_pos)
			remaining_dist = max(0.0, remaining_dist - traveled)
			
			# can be walked on
			if hit_normal.dot(Vector2.UP) >= AXIS_THRESHOLD:
				set_floor_contact(hit_normal, hit_pos)
				current_pos = hit_pos + (hit_normal * SKIN_OFFSET)
				continue
			# can't be walked on, time to stop
			else:
				record_ray_contact(hit_normal, hit_pos)
				working_position = hit_pos + (hit_normal * SKIN_OFFSET)
				character.velocity = character.velocity.slide(hit_normal)
				return (next_pos - hit_pos).slide(hit_normal)
		
		var snap_ray: Dictionary = _find_adjacent_ground(next_pos, space_state)
		if not snap_ray.is_empty():
			# found the next polyline, we oughta follow it
			var snap_normal: Vector2 = (snap_ray.normal as Vector2).normalized()
			if snap_normal.dot(Vector2.UP) >= AXIS_THRESHOLD:
				var snap_pos: Vector2 = (snap_ray.position as Vector2) + (snap_normal * SKIN_OFFSET)
				set_floor_contact(snap_normal, snap_pos)
				current_pos = snap_pos
				remaining_dist = 0.0
				continue

		detach_from_ground()
		working_position = next_pos
		return ground_tangent * (remaining_dist * direction)

	working_position = current_pos
	return Vector2.ZERO

## Set/reset collision flags
func set_floor_contact(normal: Vector2, hit_pos: Vector2) -> void:
	is_grounded = true
	ground_normal = normal
	ground_tangent = Vector2(normal.y, -normal.x).normalized()
	floor_info["is_colliding"] = true
	floor_info["normal"] = normal
	floor_info["position"] = hit_pos

func clear_floor_info() -> void:
	floor_info.clear()
	floor_info["is_colliding"] = false

func record_ray_contact(normal: Vector2, hit_pos: Vector2) -> void:
	if normal.is_zero_approx():
		return

	var normalized: Vector2 = normal.normalized()

	if normalized.dot(Vector2.UP) >= AXIS_THRESHOLD:
		set_floor_contact(normalized, hit_pos)

	elif normalized.dot(Vector2.DOWN) >= AXIS_THRESHOLD:
		ceiling_info["is_colliding"] = true
		ceiling_info["normal"] = normalized
		ceiling_info["position"] = hit_pos

	elif normalized.dot(Vector2.RIGHT) >= AXIS_THRESHOLD:
		left_info["is_colliding"] = true
		left_info["normal"] = normalized
		left_info["position"] = hit_pos

	elif normalized.dot(Vector2.LEFT) >= AXIS_THRESHOLD:
		right_info["is_colliding"] = true
		right_info["normal"] = normalized
		right_info["position"] = hit_pos

func clear_misc_contact_info() -> void:
	ceiling_info.clear()
	left_info.clear()
	right_info.clear()

	ceiling_info["is_colliding"] = false
	left_info["is_colliding"] = false
	right_info["is_colliding"] = false

## Debug visuals
func _draw() -> void:
	if not draw_debug:
		return
	draw_circle(Vector2.ZERO, 4, Color.BLUE)
