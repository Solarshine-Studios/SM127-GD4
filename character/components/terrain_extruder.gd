class_name TerrainExtruder
extends Node2D

## This script exists to give the character volume when colliding with terrain.
## Because the collider is a single ray, and inherently does not have size,
## the script extrudes the edges of nearby terrain by the intended size of the character.
## That way, you get the benefits of using a single ray, while still letting the character have volume.

const MAX_BRIDGE_DISTANCE: float = 0.05
const CORNER_THRESHOLD_DEGREES: float = 75.0
const SEAM_JOIN_TOLERANCE: float = 1.0
const MAX_JOINT_MULTIPLIER: float = 3.0

class RawSegment:
	var a: Vector2
	var b: Vector2
	var source: CollisionObject2D
	var flip_normal: bool = false
	var one_way: bool = false
	var one_way_margin: float = 0.0

class ExtrudedSegment:
	var a: Vector2
	var b: Vector2
	var normal: Vector2
	var is_corner: bool = false
	var one_way: bool = false
	var source: CollisionObject2D
	var moving_platform: MovingCollider

var extruded_segments: Array[ExtrudedSegment] = []
var _raw_segments: Array[RawSegment] = []

@export var search_margin: float = 128.0
@export var draw_debug: bool = false
var debug_node: TerrainExtruderDebug

func _ready() -> void:
	if draw_debug:
		debug_node = TerrainExtruderDebug.new()
		owner.owner.add_child.call_deferred(debug_node)

## if u wanna get into terrain_extruder.gd this is the best place to start
## don't trust that guy on reddit who says to do it in chronological order hes dumb
func rebuild_for_point(world_pos: Vector2, actor_radius: Vector2, collision_mask: int) -> void:
	extruded_segments.clear()
	_raw_segments.clear()

	var search_radius: float = maxf(actor_radius.x, actor_radius.y) + search_margin
	_collect_nearby_segments(world_pos, search_radius, collision_mask)

	if not _raw_segments.is_empty():
		extruded_segments = _build_extruded_segments(_raw_segments, actor_radius)

	if draw_debug and is_instance_valid(debug_node):
		debug_node.global_transform = Transform2D.IDENTITY
		debug_node.extruded_segments = extruded_segments
		debug_node.queue_redraw()

func intersect_ray(
	from_pos: Vector2,
	to_pos: Vector2,
	max_dot: float,
	ground_platform: MovingCollider
) -> Dictionary:
	if extruded_segments.is_empty():
		return {}

	var best_hit: Dictionary = {}
	var best_distance_squared: float = INF

	for segment in extruded_segments:
		var working_from: Vector2 = from_pos
		var working_to: Vector2 = to_pos
		
		var working_a: Vector2 = segment.a
		var working_b: Vector2 = segment.b
		
		if is_instance_valid(segment.moving_platform) and ground_platform != segment.moving_platform:
			var moving_collider: MovingCollider = segment.moving_platform
			# okay so obviously we want to move this segment to its last position when checking
			working_a = moving_collider.apply_reverse_delta_to_point(working_a)
			working_b = moving_collider.apply_reverse_delta_to_point(working_b)
			# and then logically we'd make end of the raycast also go back by that same amount
			working_to = moving_collider.apply_reverse_delta_to_point(working_to)
		
		var move_vector: Vector2 = working_to - working_from
		var total_length: float = move_vector.length()
		var ray_dir: Vector2 = move_vector / total_length
		
		var dot_val: float = ray_dir.dot(segment.normal)
		if segment.one_way:
			if dot_val >= -0.0001:
				continue
		else:
			var allowed_dot: float = minf(1.0, max_dot + 0.25) if segment.is_corner else max_dot
			if dot_val > allowed_dot:
				continue
		
		var hit: Variant = Geometry2D.segment_intersects_segment(working_from, working_to, working_a, working_b)
		if hit is Vector2:
			var world_point: Vector2 = hit
			if is_instance_valid(segment.moving_platform) and ground_platform != segment.moving_platform:
				# and then we want to undo that position moving
				# and put the character at the actual end point
				var moving_collider: MovingCollider = segment.moving_platform
				world_point = moving_collider.apply_delta_to_point(world_point)
			
			var distance_squared: float = from_pos.distance_squared_to(world_point)
			if distance_squared < best_distance_squared:
				best_distance_squared = distance_squared
				best_hit = {
					"position": world_point,
					"normal": segment.normal,
					"collider": segment.source,
					"is_corner": segment.is_corner,
					"one_way": segment.one_way,
					"moving_platform": segment.moving_platform,
					"predicted": false,
					"sweep_time": 1.0,
					"ray_dir": ray_dir
				}

	return best_hit

## adding segments to the testerrr
func _collect_nearby_segments(center: Vector2, max_distance: float, collision_mask: int) -> void:
	var tree := get_tree()
	if tree == null or tree.current_scene == null:
		return

	var max_distance_squared: float = max_distance * max_distance

	for collision_object in _find_collision_objects(tree.current_scene):
		if (collision_object.collision_layer & collision_mask) == 0:
			continue

		collision_object.force_update_transform()

		for owner_id in collision_object.get_shape_owners():
			if collision_object.is_shape_owner_disabled(owner_id):
				continue

			var one_way_info := _extract_one_way_info(collision_object, owner_id)
			var xform: Transform2D = collision_object.global_transform * collision_object.shape_owner_get_transform(owner_id)

			for shape_index in range(collision_object.shape_owner_get_shape_count(owner_id)):
				_add_shape_segments(
					collision_object.shape_owner_get_shape(owner_id, shape_index),
					xform,
					center,
					max_distance_squared,
					collision_object,
					one_way_info.one_way,
					one_way_info.margin
				)

func _add_shape_segments(
	shape: Shape2D,
	xform: Transform2D,
	center: Vector2,
	max_distance_squared: float,
	source: CollisionObject2D,
	one_way: bool,
	one_way_margin: float
) -> void:
	if shape is SegmentShape2D:
		var segment_shape := shape as SegmentShape2D
		var flip_segment_normal: bool = one_way and xform.determinant() < 0.0
		_try_add_segment(
			xform * segment_shape.a,
			xform * segment_shape.b,
			center,
			max_distance_squared,
			source,
			flip_segment_normal,
			one_way,
			one_way_margin
		)

	elif shape is ConcavePolygonShape2D:
		var concave_shape := shape as ConcavePolygonShape2D
		var segments: PackedVector2Array = concave_shape.segments
		for index: int in range(0, segments.size() - 1, 2):
			_try_add_segment(
				xform * segments[index],
				xform * segments[index + 1],
				center,
				max_distance_squared,
				source,
				false,
				one_way,
				one_way_margin
			)

	elif shape is ConvexPolygonShape2D:
		var convex_shape := shape as ConvexPolygonShape2D
		var points: PackedVector2Array = convex_shape.points
		var point_count: int = points.size()
		if point_count < 2:
			return

		var global_points := PackedVector2Array()
		global_points.resize(point_count)
		for index: int in range(point_count):
			global_points[index] = xform * points[index]

		var flip_normal: bool = _signed_area_2d(global_points) < 0.0
		for index: int in range(point_count):
			_try_add_segment(
				global_points[index],
				global_points[(index + 1) % point_count],
				center,
				max_distance_squared,
				source,
				flip_normal,
				one_way,
				one_way_margin
			)

func _try_add_segment(
	a: Vector2,
	b: Vector2,
	center: Vector2,
	max_distance_squared: float,
	source: CollisionObject2D,
	flip_normal: bool,
	one_way: bool,
	one_way_margin: float
) -> void:
	if a.distance_squared_to(b) <= 0.0001:
		return
	var closest: Vector2 = Geometry2D.get_closest_point_to_segment(center, a, b)
	if center.distance_squared_to(closest) <= max_distance_squared:
		var segment := RawSegment.new()
		segment.a = a
		segment.b = b
		segment.source = source
		segment.flip_normal = flip_normal
		segment.one_way = one_way
		segment.one_way_margin = one_way_margin
		_raw_segments.append(segment)

## now to build shapes with those added segments
func _build_extruded_segments(raw: Array[RawSegment], actor_radius: Vector2) -> Array[ExtrudedSegment]:
	var rect_corners: Array[Vector2] = [
		Vector2(-actor_radius.x, -actor_radius.y),
		Vector2(actor_radius.x, -actor_radius.y),
		Vector2(actor_radius.x, actor_radius.y),
		Vector2(-actor_radius.x, actor_radius.y),
	]
	var out: Array[ExtrudedSegment] = []

	for raw_segment: RawSegment in raw:
		var delta: Vector2 = raw_segment.b - raw_segment.a
		if delta.is_zero_approx():
			continue

		if raw_segment.one_way:
			var one_way_segment := _build_one_way_extruded_segment(raw_segment, actor_radius)
			if one_way_segment != null:
				out.append(one_way_segment)
			continue

		var candidates: Array[Vector2] = []
		for corner: Vector2 in rect_corners:
			var point_a: Vector2 = raw_segment.a + corner
			var point_b: Vector2 = raw_segment.b + corner
			if raw_segment.flip_normal:
				point_a = Vector2(raw_segment.a.x - corner.x, raw_segment.a.y - corner.y)
				point_b = Vector2(raw_segment.b.x - corner.x, raw_segment.b.y - corner.y)
			candidates.append(point_a)
			candidates.append(point_b)

		var hull: PackedVector2Array = Geometry2D.convex_hull(PackedVector2Array(candidates))
		if hull.size() < 3:
			continue

		var signed_area: float = 0.0
		for index: int in range(hull.size()):
			var point_1: Vector2 = hull[index]
			var point_2: Vector2 = hull[(index + 1) % hull.size()]
			signed_area += (point_1.x * point_2.y - point_2.x * point_1.y)
		var is_counter_clockwise: bool = signed_area >= 0.0

		for index: int in range(hull.size()):
			var a: Vector2 = hull[index]
			var b: Vector2 = hull[(index + 1) % hull.size()]
			var edge: Vector2 = b - a
			if edge.is_zero_approx():
				continue

			var tangent: Vector2 = edge.normalized()
			var outward_normal: Vector2 = Vector2(tangent.y, -tangent.x) if is_counter_clockwise else Vector2(-tangent.y, tangent.x)
			if raw_segment.flip_normal:
				outward_normal = -outward_normal

			var segment := ExtrudedSegment.new()
			segment.a = a
			segment.b = b
			segment.normal = outward_normal.normalized()
			var raw_dir: Vector2 = delta.normalized()
			segment.is_corner = absf(tangent.dot(raw_dir)) < 0.999
			segment.one_way = raw_segment.one_way
			segment.source = raw_segment.source
			segment.moving_platform = _extract_moving_body(raw_segment.source)
			out.append(segment)

	return out

func _build_one_way_extruded_segment(raw_segment: RawSegment, actor_radius: Vector2) -> ExtrudedSegment:
	var dir: Vector2 = (raw_segment.b - raw_segment.a).normalized()
	if dir.is_zero_approx():
		return null

	var normal: Vector2 = Vector2(dir.y, -dir.x).normalized()
	if raw_segment.flip_normal:
		normal = -normal

	var perpendicular_dist: float = _projected_radius(normal, actor_radius)
	var parallel_dist: float = _projected_radius(dir, actor_radius)

	var perpendicular_offset: Vector2 = normal * perpendicular_dist
	var parallel_offset: Vector2 = dir * parallel_dist

	var segment := ExtrudedSegment.new()
	segment.a = raw_segment.a + perpendicular_offset - parallel_offset
	segment.b = raw_segment.b + perpendicular_offset + parallel_offset
	segment.normal = normal
	segment.is_corner = false
	segment.one_way = true
	segment.source = raw_segment.source
	segment.moving_platform = _extract_moving_body(raw_segment.source)
	return segment

## right, we need to find stuff (minor details) 
func _find_matching_next_segment(raw: Array[RawSegment], index: int) -> int:
	var segment: RawSegment = raw[index]
	var end_point: Vector2 = segment.b
	var source: CollisionObject2D = segment.source
	var cur_dir: Vector2 = (segment.b - segment.a).normalized()

	var best_index: int = -1
	var best_score: float = INF

	for raw_index in range(raw.size()):
		if raw_index == index:
			continue
		var candidate: RawSegment = raw[raw_index]
		if candidate.source != source:
			continue

		var distance: float = end_point.distance_to(candidate.a)
		if distance > SEAM_JOIN_TOLERANCE:
			continue

		var next_direction: Vector2 = (candidate.b - candidate.a).normalized()
		var backtrack_penalty: float = maxf(0.0, -cur_dir.dot(next_direction)) * 2.0
		var score: float = distance + backtrack_penalty

		if score < best_score:
			best_score = score
			best_index = raw_index

	return best_index

func _find_collision_objects(root: Node) -> Array[CollisionObject2D]:
	var found: Array[CollisionObject2D] = []
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var normalized: Node = stack.pop_back()
		if normalized is CollisionObject2D:
			found.append(normalized as CollisionObject2D)
		for child in normalized.get_children():
			stack.append(child)
	return found

## these are helpers
func _projected_radius(axis: Vector2, radius: Vector2) -> float:
	var x_term: float = radius.x * axis.x
	var y_term: float = radius.y * axis.y
	return sqrt(x_term * x_term + y_term * y_term)

func _signed_area_2d(points: PackedVector2Array) -> float:
	var area: float = 0.0
	var count: int = points.size()
	for index: int in range(count):
		var point_0: Vector2 = points[index]
		var point_1: Vector2 = points[(index + 1) % count]
		area += point_0.x * point_1.y - point_1.x * point_0.y
	return area * 0.5

func _extract_one_way_info(collision_object: CollisionObject2D, owner_id: int) -> Dictionary:
	var one_way: bool = false
	var margin: float = 0.0
	var targets: Array[Object] = [collision_object]
	var owner_node: Object = collision_object.shape_owner_get_owner(owner_id)
	if owner_node != null:
		targets.append(owner_node)

	for object in targets:
		var is_one_way: Variant = object.get("one_way_collision")
		if is_one_way is bool and is_one_way:
			one_way = true
		var margin_val: Variant = object.get("one_way_collision_margin")
		if margin_val is float or margin_val is int:
			margin = maxf(margin, float(margin_val))

	return {"one_way": one_way, "margin": margin}

func _extract_moving_body(collider: Variant) -> MovingCollider:
	while collider is Node:
		if collider is MovingCollider:
			return collider
		collider = (collider as Node).get_parent()
	return null
