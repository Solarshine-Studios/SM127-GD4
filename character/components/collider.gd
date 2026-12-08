class_name CharacterCollider
extends Node2D

## constant values for collision engine
const SNAP_LENGTH: float = 6.0
const MAX_SLIDE_COUNT: int = 3
const SKIN_OFFSET: float = 0.05
const AXIS_THRESHOLD: float = cos(deg_to_rad(45.0))
const PROBE_DISTANCE: float = SKIN_OFFSET + 0.05

## constant values for backface exclusion and one way handling
const FACING_DOT_TOLERANCE: float = 0.1
const MAX_RAY_STEPS: float = 8
const RAY_STEP_EPSILON: float = 0.005
const ONE_WAY_OPPOSE_THRESHOLD: float = -0.15

class CollisionInfo:
	var is_colliding: bool
	var normal: Vector2
	var hit_pos: Vector2

enum GraceKind {Floor, Ceiling, CeilingCorner}
class GraceInfo:
	var kind: GraceKind
	var normal: Vector2
	var pos: Vector2

## cached after every update
var ceiling_info := CollisionInfo.new()
var floor_info := CollisionInfo.new()
var left_info := CollisionInfo.new()
var right_info := CollisionInfo.new()
var working_position: Vector2
var last_position: Vector2

## variables for tracking ground status
var is_grounded: bool = false
var ground_normal: Vector2 = Vector2.UP
var ground_tangent: Vector2 = Vector2.RIGHT

## variables for tracking moving platform status
var ground_platform: MovingCollider = null
var last_platform: MovingCollider = null
var _notified_platforms: Array[MovingCollider] = []

@export var draw_debug: bool
@onready var character: Character = owner
@onready var terrain_extruder: TerrainExtruder = get_node("TerrainExtruder")
@onready var offset: Vector2 = position
@export var collision_radius: Vector2
@export var do_grace: bool = true
@export var grace_nudge: float = 8.0
@export var corner_grace_nudge: float = 5.0

var prev_diff: float

## TODO:
## - fix the thing where mario doesn't stop cleanly on walls and instead nudges into them
## - figure out how to consistently detect segments of fast moving platforms without clipping...

## Initialize
func _ready() -> void:
	if character != null:
		last_position = global_position
		working_position = last_position

## Main loop
func _update(delta: float) -> void:
	if delta <= 0.0:
		return
	
	var had_ground_platform: bool
	var cached_last_platform: MovingCollider = last_platform
	if is_instance_valid(ground_platform):
		had_ground_platform = true
	
	_notified_platforms.clear()
	clear_misc_contact_info()
	if not is_grounded:
		clear_floor_info()

	working_position = last_position
	
	var ground_carried: bool
	if is_instance_valid(ground_platform) and is_grounded:
		ground_carried = true
		_carry_movement(ground_platform, true)

	terrain_extruder.rebuild_for_point(working_position, collision_radius, character.collision_mask)

	var motion: Vector2 = character.velocity * delta
	if should_detach_from_ground():
		detach_from_ground(delta)

	# unfort the ray doesn't always detect ground collision if you're already touching the ground :P
	# so, groundedness is actually tracked separately from ray hits
	if motion.is_zero_approx():
		if is_grounded:
			floor_info.is_colliding = true
	else:
		if is_grounded:
			motion = _follow_ground(delta, motion)
		step_recursive(motion, 0)
	
	probe_misc_contacts()
	
	if not ground_carried and is_instance_valid(last_platform) and is_misc_colliding():
		print(Engine.get_physics_frames(), " last platform carrying")
		_carry_movement(last_platform, false)
	else:
		print("a: ", ground_carried, ", b: ", is_instance_valid(last_platform), ", c: ", is_misc_colliding())
	
	if not had_ground_platform and is_instance_valid(cached_last_platform) and not is_instance_valid(last_platform):
		apply_exit_velocity(cached_last_platform, delta)
	
	character.global_position = working_position - offset
	global_position = character.global_position + offset
	last_position = global_position

func step_recursive(motion: Vector2, depth: int) -> void:
	if depth >= MAX_SLIDE_COUNT or motion.is_zero_approx():
		return

	var global_point: Vector2 = working_position
	var global_cast_to: Vector2 = working_position + motion

	var hit_result: Dictionary = ray_check(global_point, global_cast_to, FACING_DOT_TOLERANCE)
	if hit_result.is_empty():
		working_position = global_cast_to
		return

	var grace_info: GraceInfo = _try_grace_nudge(global_point, motion)
	if grace_info:
		working_position = grace_info.pos
		return

	var normal: Vector2 = (hit_result.normal as Vector2).normalized()
	var hit_pos: Vector2 = hit_result.position
	var hit_platform: MovingCollider = hit_result.moving_platform
	if is_instance_valid(hit_platform):
		last_platform = hit_platform
		touch_notify(hit_result, normal, hit_pos)

	record_ray_contact(normal, hit_pos)
	if normal.dot(Vector2.UP) >= AXIS_THRESHOLD and is_instance_valid(hit_platform):
		ground_platform = hit_platform

	var contact_skin: float = maxf(SKIN_OFFSET, 0.25) if (normal.dot(Vector2.UP) >= AXIS_THRESHOLD and character.velocity.y > 0.0) else SKIN_OFFSET
	var surface_pos: Vector2 = hit_pos + (normal * contact_skin)
	working_position = surface_pos

	if normal.dot(Vector2.UP) >= AXIS_THRESHOLD:
		var keep_x: float = character.velocity.x
		character.velocity = Vector2(keep_x, 0.0)
		touch_notify(hit_result, normal, hit_pos)
		return

	var remaining_motion: Vector2 = (global_cast_to - hit_pos).slide(normal)
	character.velocity = character.velocity.slide(normal)

	if remaining_motion.is_zero_approx():
		touch_notify(hit_result, normal, hit_pos)
		return

	# fixes clipping due to float imprecision
	var into_surface: float = remaining_motion.dot(-normal)
	if into_surface > 0.0:
		remaining_motion += normal * into_surface
	step_recursive(remaining_motion, depth + 1)

## Backface exclusion and one ways
func ray_check(
	from_pos: Vector2,
	to_pos: Vector2,
	max_dot: float = FACING_DOT_TOLERANCE
) -> Dictionary:
	var move_vector: Vector2 = to_pos - from_pos
	if move_vector.is_zero_approx():
		return {}

	var total_length: float = move_vector.length()
	var ray_dir: Vector2 = move_vector / total_length
	var traveled: float = 0.0

	for _i in range(MAX_RAY_STEPS):
		var current_from: Vector2 = from_pos + ray_dir * traveled
		var hit: Dictionary = terrain_extruder.intersect_ray(
			current_from,
			to_pos,
			max_dot,
			ground_platform
		)
		if hit.is_empty():
			return {}

		ray_dir = hit.ray_dir
		var hit_normal: Vector2 = (hit.normal as Vector2).normalized()
		if ray_dir.dot(hit_normal) <= max_dot:
			return hit

		var hit_pos: Vector2 = hit.position
		traveled = from_pos.distance_to(hit_pos) + RAY_STEP_EPSILON
		if traveled >= total_length:
			return {}

	return {}

## Transition to airborne mode
func apply_exit_velocity(platform: MovingCollider, delta: float) -> void:
	# is it realistic? not entirely. does it feel better? YEA, A LOT. 
	var exit_vel: Vector2 = get_exit_velocity(platform.get_delta_transform(), working_position, delta)
	if absf(character.velocity.x) <= absf(character.velocity.x + exit_vel.x):
		character.velocity.x += exit_vel.x
	character.velocity.y += min(exit_vel.y, 0.0)

func detach_from_ground(delta: float) -> void:
	is_grounded = false
	if is_instance_valid(ground_platform):
		apply_exit_velocity(ground_platform, delta)
		ground_platform = null
	floor_info.is_colliding = false
	floor_info.normal = Vector2.ZERO
	floor_info.hit_pos = Vector2.ZERO

func should_detach_from_ground() -> bool:
	if not is_grounded:
		return false
	if character != null and character.has_method("can_snap") and not character.can_snap():
		return true
	return false

## Ground following
func _find_adjacent_ground(from_pos: Vector2) -> Dictionary:
	var to_pos: Vector2 = from_pos - (ground_normal * SNAP_LENGTH)
	return ray_check(from_pos, to_pos, FACING_DOT_TOLERANCE)

func _follow_ground(delta: float, motion: Vector2) -> Vector2:
	var follow_velocity: float = motion.dot(ground_tangent)
	if is_zero_approx(follow_velocity):
		return Vector2.ZERO

	var direction: float = sign(follow_velocity)
	var remaining_dist: float = abs(follow_velocity)
	var current_pos: Vector2 = working_position

	for slide_index: int in range(MAX_SLIDE_COUNT):
		if is_zero_approx(remaining_dist):
			# move the character along the slope, but preserve x speed
			# this is done to keep it feeling snappy
			var last_vel_x: float = character.velocity.x
			character.velocity = ground_tangent * (follow_velocity / delta)
			character.velocity.x = last_vel_x

			working_position = current_pos
			set_floor_contact(ground_normal, working_position)
			return Vector2.ZERO

		var step_vector: Vector2 = ground_tangent * (remaining_dist * direction)
		var next_pos: Vector2 = current_pos + step_vector

		var hit: Dictionary = ray_check(
			current_pos,
			next_pos,
			FACING_DOT_TOLERANCE
		)
		if not hit.is_empty():
			var hit_normal: Vector2 = (hit.normal as Vector2).normalized()
			var hit_pos: Vector2 = hit.position
			var hit_platform: MovingCollider = hit.moving_platform
			if hit_platform != null:
				last_platform = hit_platform

			var traveled: float = current_pos.distance_to(hit_pos)
			remaining_dist = max(0.0, remaining_dist - traveled)

			# can be walked on
			if hit_normal.dot(Vector2.UP) >= AXIS_THRESHOLD:
				if hit_platform != null:
					ground_platform = hit_platform
				set_floor_contact(hit_normal, hit_pos)
				current_pos = hit_pos + (hit_normal * SKIN_OFFSET)
				continue
			# can't be walked on, time to stop
			else:
				# this is not a situation where the player should ever move vertically
				# so let's just stop them
				record_ray_contact(hit_normal, hit_pos)
				if not signf(hit_normal.x) == signf(character.velocity.x):
					if signf(hit_normal.x) < 0:
						character.velocity.x = minf(character.velocity.x, 0.0)
					else:
						character.velocity.x = maxf(character.velocity.x, 0.0)
				# i haven't a clue why but this stops all ground/air flickering
				var snap_direction: float = -signf(ground_normal.dot(hit_normal))
				character.velocity.y = minf(character.velocity.y, 40.0 * snap_direction)
				touch_notify(hit, hit_normal, hit_pos)
				return Vector2(character.velocity.x, 0)

		var snap_ray: Dictionary = _find_adjacent_ground(next_pos)
		if not snap_ray.is_empty():
			# found the next polyline, we oughta follow it
			var snap_normal: Vector2 = (snap_ray.normal as Vector2).normalized()
			if snap_normal.dot(Vector2.UP) >= AXIS_THRESHOLD:
				var snap_platform: MovingCollider = snap_ray.moving_platform
				if is_instance_valid(snap_platform):
					ground_platform = snap_platform
					last_platform = snap_platform
				var snap_pos: Vector2 = (snap_ray.position as Vector2) + (snap_normal * SKIN_OFFSET)
				set_floor_contact(snap_normal, snap_pos)
				current_pos = snap_pos
				remaining_dist = 0.0
				continue

		detach_from_ground(delta)
		working_position = next_pos
		return ground_tangent * (remaining_dist * direction)

	working_position = current_pos
	return Vector2.ZERO

## Anti-snagging
func _try_grace_nudge(from_pos: Vector2, motion: Vector2) -> GraceInfo:
	if not do_grace: return null

	## Ledge grace
	if absf(motion.x) > absf(motion.y):
		var probe_length: Vector2 = Vector2(signf(motion.x) * collision_radius.x, 0)
		var wall_probe: Dictionary = ray_check(from_pos - probe_length, from_pos + probe_length)
		## If we're colliding with the wall, continue
		if not wall_probe.is_empty():
			var wall_normal: Vector2 = (wall_probe.normal as Vector2).normalized()
			if wall_normal.dot(Vector2.UP) < AXIS_THRESHOLD:
				var clear_pos: Vector2 = from_pos + Vector2(0, -grace_nudge)
				var clear_check: Dictionary = ray_check(clear_pos - probe_length, clear_pos + probe_length)
				## If we wouldn't collide with the wall with grace length in account, continue
				if clear_check.is_empty():
					var floor_check: Dictionary = ray_check(clear_pos + probe_length, from_pos + probe_length)
					## If there's a surface past that wall, continue
					if not floor_check.is_empty():
						var floor_normal: Vector2 = (floor_check.normal as Vector2).normalized()
						## If it's a valid floor, teleport the player to it
						if floor_normal.dot(Vector2.UP) >= AXIS_THRESHOLD:
							var grace_info := GraceInfo.new()
							grace_info.pos = floor_check.position + (floor_check.normal * SKIN_OFFSET)
							grace_info.normal = floor_check.normal
							grace_info.kind = GraceKind.Floor
							return grace_info

	## Ceiling grace
	if absf(motion.x) > absf(motion.y) and character.velocity.y > -0.5:
		var probe_length: Vector2 = Vector2(signf(motion.x) * collision_radius.x, 0)
		var wall_probe: Dictionary = ray_check(from_pos - probe_length, from_pos + probe_length)
		## If we're colliding with the wall, continue
		if not wall_probe.is_empty():
			var wall_normal: Vector2 = (wall_probe.normal as Vector2).normalized()
			if wall_normal.dot(Vector2.UP) < AXIS_THRESHOLD:
				var clear_pos: Vector2 = from_pos + Vector2(0, grace_nudge)
				var clear_check: Dictionary = ray_check(clear_pos - probe_length, clear_pos + probe_length)
				## If we wouldn't collide with the wall with grace length in account, continue
				if clear_check.is_empty():
					var ceiling_check: Dictionary = ray_check(clear_pos + probe_length, from_pos + probe_length)
					## If there's a surface past that wall, continue
					if not ceiling_check.is_empty():
						var ceiling_normal: Vector2 = (ceiling_check.normal as Vector2).normalized()
						## If it's a valid ceiling, teleport the player under it
						if ceiling_normal.dot(Vector2.DOWN) >= AXIS_THRESHOLD:
							var grace_info := GraceInfo.new()
							grace_info.pos = ceiling_check.position + (ceiling_check.normal * SKIN_OFFSET)
							grace_info.normal = ceiling_check.normal
							grace_info.kind = GraceKind.Ceiling
							return grace_info

	## Ceiling corners grace
	for corner_index: int in range(2):
		var direction_sign: float = -1 if corner_index == 0 else 1
		if character.velocity.y < 0:
			var probe_length: Vector2 = Vector2(0, collision_radius.y)
			var ceiling_probe: Dictionary = ray_check(from_pos + probe_length, from_pos - probe_length)
			## If we're colliding with the ceiling, continue
			if not ceiling_probe.is_empty():
				var ceiling_normal: Vector2 = (ceiling_probe.normal as Vector2).normalized()
				if ceiling_normal.dot(Vector2.DOWN) >= AXIS_THRESHOLD:
					var clear_pos: Vector2 = from_pos + Vector2(corner_grace_nudge * direction_sign, 0)
					var clear_check: Dictionary = ray_check(clear_pos + probe_length, clear_pos - probe_length)
					## If we wouldn't collide with the ceiling with corner grace length in account, continue
					if clear_check.is_empty():
						var wall_check: Dictionary = ray_check(from_pos + probe_length, clear_pos + probe_length)
						## Sanity check to make sure this isn't gonna put us in a wall
						if wall_check.is_empty():
							var grace_info := GraceInfo.new()
							grace_info.pos = clear_pos
							grace_info.kind = GraceKind.CeilingCorner
							return grace_info

	return null

## Detect surfaces besides ground
func probe_misc_contacts() -> void:
	_probe_single_dir(Vector2.UP, ceiling_info)
	_probe_single_dir(Vector2.LEFT, left_info)
	_probe_single_dir(Vector2.RIGHT, right_info)

func _probe_single_dir(dir: Vector2, info: CollisionInfo) -> void:
	if info.is_colliding:
		return

	var hit: Dictionary = ray_check(
		working_position - (dir * SKIN_OFFSET),
		working_position + (dir * PROBE_DISTANCE),
		FACING_DOT_TOLERANCE
	)
	if hit.is_empty():
		return

	var normalized: Vector2 = (hit.normal as Vector2).normalized()
	if normalized.dot(-dir) >= AXIS_THRESHOLD:
		info.is_colliding = true
		info.normal = hit.normal
		info.hit_pos = hit.position
		var hit_platform: MovingCollider = hit.moving_platform
		if is_instance_valid(hit_platform):
			last_platform = hit_platform

## Set/reset collision flags
func set_floor_contact(normal: Vector2, hit_pos: Vector2) -> void:
	is_grounded = true
	ground_normal = normal
	ground_tangent = Vector2(normal.y, -normal.x).normalized()
	floor_info.is_colliding = true
	floor_info.normal = normal
	floor_info.hit_pos = hit_pos

func clear_floor_info() -> void:
	floor_info.is_colliding = false
	floor_info.normal = Vector2.ZERO
	floor_info.hit_pos = Vector2.ZERO

func clear_misc_contact_info() -> void:
	var to_clear: Array[CollisionInfo] = [ceiling_info, left_info, right_info]
	for contact_info: CollisionInfo in to_clear:
		contact_info.is_colliding = false
		contact_info.normal = Vector2.ZERO
		contact_info.hit_pos = Vector2.ZERO
	last_platform = null

func record_ray_contact(normal: Vector2, hit_pos: Vector2) -> void:
	if normal.is_zero_approx():
		return

	var normalized: Vector2 = normal.normalized()

	if normalized.dot(Vector2.UP) >= AXIS_THRESHOLD:
		set_floor_contact(normalized, hit_pos)

	elif normalized.dot(Vector2.DOWN) >= AXIS_THRESHOLD:
		ceiling_info.is_colliding = true
		ceiling_info.normal = normalized
		ceiling_info.hit_pos = hit_pos

	elif normalized.dot(Vector2.RIGHT) >= AXIS_THRESHOLD:
		left_info.is_colliding = true
		left_info.normal = normalized
		left_info.hit_pos = hit_pos

	elif normalized.dot(Vector2.LEFT) >= AXIS_THRESHOLD:
		right_info.is_colliding = true
		right_info.normal = normalized
		right_info.hit_pos = hit_pos

func is_misc_colliding() -> bool:
	return ceiling_info.is_colliding or left_info.is_colliding or right_info.is_colliding

## Moving platforms
func _carry_movement(platform: MovingCollider, update_ground_basis: bool) -> void:
	if not is_instance_valid(platform):
		return

	working_position = platform.apply_delta_to_point(working_position)

	if update_ground_basis and is_grounded:
		var rotated_normal: Vector2 = platform.apply_linear_delta_to_vector(ground_normal).normalized()
		if not rotated_normal.is_zero_approx():
			ground_normal = rotated_normal
			ground_tangent = Vector2(ground_normal.y, -ground_normal.x).normalized()

func touch_notify(hit_result: Dictionary, normal: Vector2, hit_pos: Vector2) -> void:
	var platform: MovingCollider = hit_result.moving_platform
	if platform == null or platform in _notified_platforms:
		return

	_notified_platforms.append(platform)
	last_platform = platform
	platform.touched(self, normal, hit_pos)

func get_exit_velocity(delta_xform: Transform2D, point: Vector2, delta: float) -> Vector2:
	if delta <= 0.0:
		return Vector2.ZERO
	return ((delta_xform * point) - point) / delta

## Debug visuals
func _draw() -> void:
	if not draw_debug:
		return
	draw_circle(Vector2.ZERO, 4, Color.CYAN)
	draw_rect(Rect2(-collision_radius, collision_radius * 2), Color.RED, false, 2.0)
