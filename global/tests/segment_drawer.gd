extends CollisionShape2D

func _draw() -> void:
	if get_tree().debug_collisions_hint: return
	var segment: SegmentShape2D = shape
	draw_line(segment.a, segment.b, Color.WHITE)
