extends CollisionPolygon2D

func _draw() -> void:
	if get_tree().debug_collisions_hint: return
	var new_poly: PackedVector2Array = polygon
	draw_polygon(new_poly, [Color.WHITE])
