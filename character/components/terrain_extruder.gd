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

var extruded_segments: Array[ExtrudedSegment] = []
var _raw_segments: Array[RawSegment] = []

@export var search_margin: float = 128.0
@export var draw_debug: bool = false

## if u wanna get into terrain_extruder.gd this is the best place to start
## don't trust that guy on reddit who says to do it in chronological order hes dumb
func rebuild_for_point(world_pos: Vector2, actor_radius: Vector2, collision_mask: int) -> void:
	extruded_segments.clear()
	_raw_segments.clear()

	var search_radius: float = maxf(actor_radius.x, actor_radius.y) + search_margin
	_collect_nearby_segments(world_pos, search_radius, collision_mask)

	if not _raw_segments.is_empty():
		extruded_segments = _build_extruded_segments(_raw_segments, actor_radius)

	if draw_debug:
		queue_redraw()

func intersect_ray(from_pos: Vector2, to_pos: Vector2, ray_dir: Vector2, max_dot: float) -> Dictionary:
	if extruded_segments.is_empty():
		return {}

	var best_hit: Dictionary = {}
	var best_distance_squared: float = INF

	for segment in extruded_segments:
		var dot_val: float = ray_dir.dot(segment.normal)
		if segment.one_way:
			if dot_val >= -0.0001:
				continue
		else:
			var allowed_dot: float = minf(1.0, max_dot + 0.25) if segment.is_corner else max_dot
			if dot_val > allowed_dot:
				continue

		var hit: Variant = Geometry2D.segment_intersects_segment(from_pos, to_pos, segment.a, segment.b)
		if hit is Vector2:
			var point: Vector2 = hit
			var distance_squared: float = from_pos.distance_squared_to(point)
			if distance_squared < best_distance_squared:
				best_distance_squared = distance_squared
				best_hit = {
					"position": point,
					"normal": segment.normal,
					"collider": segment.source,
					"is_corner": segment.is_corner,
					"one_way": segment.one_way,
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
		_try_add_segment(xform * segment_shape.a, xform * segment_shape.b, center, max_distance_squared, source, false, one_way, one_way_margin)

	elif shape is ConcavePolygonShape2D:
		var concave_shape := shape as ConcavePolygonShape2D
		var segments: PackedVector2Array = concave_shape.segments
		for index: int in range(0, segments.size() - 1, 2):
			_try_add_segment(xform * segments[index], xform * segments[index + 1], center, max_distance_squared, source, false, one_way, one_way_margin)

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
	var count: int = raw.size()
	var base_a: Array[Vector2] = []
	var base_b: Array[Vector2] = []
	var raw_lengths: Array[float] = []
	var normals: Array[Vector2] = []
	var directions: Array[Vector2] = []

	base_a.resize(count)
	base_b.resize(count)
	raw_lengths.resize(count)
	normals.resize(count)
	directions.resize(count)

	for index: int in range(count):
		var raw_segment: RawSegment = raw[index]
		var delta: Vector2 = raw_segment.b - raw_segment.a
		var segment_length: float = delta.length()
		var direction: Vector2 = delta / segment_length
		var normalized: Vector2 = Vector2(direction.y, -direction.x).normalized()
		if raw_segment.flip_normal:
			normalized = -normalized
		var offset: Vector2 = normalized * _projected_radius(normalized, actor_radius)

		raw_lengths[index] = segment_length
		directions[index] = direction
		normals[index] = normalized
		base_a[index] = raw_segment.a + offset
		base_b[index] = raw_segment.b + offset

	var has_incoming_join: Array[bool] = []
	var outgoing_join: Array[int] = []
	has_incoming_join.resize(count)
	outgoing_join.resize(count)
	has_incoming_join.fill(false)
	outgoing_join.fill(-1)

	for index: int in range(count):
		var join_idx: int = _find_matching_next_segment(raw, index)
		outgoing_join[index] = join_idx
		if join_idx != -1:
			has_incoming_join[join_idx] = true

	var final_a: Array[Vector2] = base_a.duplicate()
	var final_b: Array[Vector2] = base_b.duplicate()
	var is_corner_segment: Array[bool] = []
	is_corner_segment.resize(count)
	is_corner_segment.fill(false)

	var max_joint: float = maxf(actor_radius.x, actor_radius.y) * MAX_JOINT_MULTIPLIER

	for index: int in range(count):
		var raw_segment: RawSegment = raw[index]
		var direction: Vector2 = directions[index]
		var normal: Vector2 = normals[index]
		var tangent_pad: float = _projected_radius(direction, actor_radius)

		if not has_incoming_join[index]:
			final_a[index] -= direction * tangent_pad
		if outgoing_join[index] == -1:
			final_b[index] += direction * tangent_pad

		var join_index: int = outgoing_join[index]
		if join_index != -1:
			var next_raw: RawSegment = raw[join_index]
			var next_direction: Vector2 = directions[join_index]
			var next_normal: Vector2 = normals[join_index]
			var angle_degrees: float = rad_to_deg(normal.angle_to(next_normal))
			var is_sharp: bool = absf(angle_degrees) >= CORNER_THRESHOLD_DEGREES

			var intersection: Variant = Geometry2D.line_intersects_line(
				base_a[index], direction,
				base_a[join_index], next_direction
			)

			var valid_joint: bool = false
			var joint_point: Vector2 = Vector2.ZERO
			if intersection is Vector2:
				var point: Vector2 = intersection
				var allow_distance: float = maxf(max_joint, maxf(raw_lengths[index], raw_lengths[join_index]) * 0.5)
				if point.distance_to(raw_segment.b) <= allow_distance and point.distance_to(next_raw.a) <= allow_distance:
					valid_joint = true
					joint_point = point

			if valid_joint:
				var prev_end: Vector2 = final_b[index]
				final_b[index] = joint_point
				if not has_incoming_join[join_index] or final_a[join_index].is_equal_approx(base_a[join_index]):
					final_a[join_index] = joint_point
				else:
					joint_point = final_a[join_index]
					final_b[index] = joint_point

				if is_sharp:
					is_corner_segment[index] = true
					is_corner_segment[join_index] = true
					if prev_end.distance_to(joint_point) > MAX_BRIDGE_DISTANCE:
						var cap := ExtrudedSegment.new()
						cap.a = prev_end
						cap.b = joint_point
						cap.normal = (normal + next_normal).normalized()
						if cap.normal.is_zero_approx():
							cap.normal = normal
						cap.is_corner = true
						cap.one_way = raw_segment.one_way and next_raw.one_way
						cap.source = raw_segment.source
			else:
				var mid_point: Vector2 = (final_b[index] + final_a[join_index]) * 0.5
				final_b[index] = mid_point
				final_a[join_index] = mid_point
				if is_sharp:
					is_corner_segment[index] = true
					is_corner_segment[join_index] = true

	var out: Array[ExtrudedSegment] = []
	for index: int in range(count):
		var raw_segment: RawSegment = raw[index]
		var segment := ExtrudedSegment.new()
		segment.a = final_a[index]
		segment.b = final_b[index]
		segment.normal = normals[index]
		segment.is_corner = is_corner_segment[index]
		segment.one_way = raw_segment.one_way
		segment.source = raw_segment.source
		out.append(segment)

	return out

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

## ghelpers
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

## Debug visuals
func _draw() -> void:
	if not draw_debug:
		return
	
	## blue means you snap to it, orange means you detach from it
	## specifically, in the context of following a ground path
	## there are other ways to detach from the ground
	for segment in extruded_segments:
		var color: Color = Color.ORANGE if segment.is_corner else Color.CYAN
		draw_line(to_local(segment.a), to_local(segment.b), color, 2.0)
