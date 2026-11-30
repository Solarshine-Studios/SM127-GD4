class_name TerrainExtruder
extends Node2D

## This script exists to give the character volume when colliding with terrain.
## Because the collider is a single ray, and inherently does not have size,
## the script extrudes the edges of nearby terrain by the intended size of the character.
## That way, you get the benefits of using a single ray, while still letting the character have volume.

const MAX_BRIDGE_DISTANCE: float = 0.05
const CORNER_THRESHOLD_DEGREES: float = 75.0
const SEAM_JOIN_TOLERANCE: float = 4.0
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
		if segment.one_way:
			if ray_dir.dot(segment.normal) >= -0.0001:
				continue
		elif ray_dir.dot(segment.normal) > max_dot:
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

			for shape_idx in range(collision_object.shape_owner_get_shape_count(owner_id)):
				_add_shape_segments(
					collision_object.shape_owner_get_shape(owner_id, shape_idx),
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
	var shifted_a: Array[Vector2] = []
	var shifted_b: Array[Vector2] = []
	var normals: Array[Vector2] = []
	var directions: Array[Vector2] = []

	shifted_a.resize(count)
	shifted_b.resize(count)
	normals.resize(count)
	directions.resize(count)

	for index: int in range(count):
		var raw_segment: RawSegment = raw[index]
		var direction: Vector2 = (raw_segment.b - raw_segment.a).normalized()
		var normalized: Vector2 = Vector2(direction.y, -direction.x).normalized()
		if raw_segment.flip_normal:
			normalized = -normalized
		var offset: Vector2 = normalized * _extrusion_distance_for_normal(normalized, actor_radius)

		directions[index] = direction
		normals[index] = normalized
		shifted_a[index] = raw_segment.a + offset
		shifted_b[index] = raw_segment.b + offset

	var out: Array[ExtrudedSegment] = []
	var max_joint: float = maxf(actor_radius.x, actor_radius.y) * MAX_JOINT_MULTIPLIER

	for index: int in range(count):
		var raw_segment: RawSegment = raw[index]
		var extruded_segment := ExtrudedSegment.new()
		extruded_segment.a = shifted_a[index]
		extruded_segment.b = shifted_b[index]
		extruded_segment.normal = normals[index]
		extruded_segment.one_way = raw_segment.one_way
		extruded_segment.source = raw_segment.source

		var join_index: int = _find_matching_next_segment(raw, index)
		if join_index != -1:
			var angle_degrees: float = rad_to_deg(normals[index].angle_to(normals[join_index]))
			var is_sharp_corner: bool = absf(angle_degrees) >= CORNER_THRESHOLD_DEGREES

			var intersection: Variant = Geometry2D.line_intersects_line(
				shifted_a[index], directions[index],
				shifted_a[join_index], directions[join_index]
			)
			if intersection is Vector2:
				var point: Vector2 = intersection
				if point.distance_to(raw_segment.b) <= max_joint and point.distance_to(raw[join_index].a) <= max_joint:
					extruded_segment.b = point
					shifted_a[join_index] = point
					if is_sharp_corner:
						extruded_segment.is_corner = true
			else:
				if extruded_segment.b.distance_to(shifted_a[join_index]) > MAX_BRIDGE_DISTANCE:
					var bridge := ExtrudedSegment.new()
					bridge.a = extruded_segment.b
					bridge.b = shifted_a[join_index]
					bridge.normal = (normals[index] + normals[join_index]).normalized()
					if bridge.normal.is_zero_approx():
						bridge.normal = normals[index]
					bridge.one_way = raw_segment.one_way
					bridge.source = raw_segment.source
					out.append(bridge)

		out.append(extruded_segment)

	return out

## right, we need to find stuff (minor details) 
func _find_matching_next_segment(raw: Array[RawSegment], index: int) -> int:
	var end_point: Vector2 = raw[index].b
	var source: CollisionObject2D = raw[index].source
	var best_index: int = -1
	var best_distance: float = SEAM_JOIN_TOLERANCE

	for raw_index in range(raw.size()):
		if raw_index == index:
			continue
		if raw[raw_index].source != source:
			continue
		var distance: float = end_point.distance_to(raw[raw_index].a)
		if distance <= best_distance:
			best_distance = distance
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
func _extrusion_distance_for_normal(normalized: Vector2, radius: Vector2) -> float:
	var x_term: float = radius.x * normalized.x
	var y_term: float = radius.y * normalized.y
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
