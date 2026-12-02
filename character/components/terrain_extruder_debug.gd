class_name TerrainExtruderDebug
extends Node2D

var extruded_segments: Array[TerrainExtruder.ExtrudedSegment] = []

func _draw() -> void:
	## blue means you snap to it, orange means you detach from it
	## specifically, in the context of following a ground path
	## there are other ways to detach from the ground
	for segment in extruded_segments:
		var color: Color = Color.ORANGE if segment.is_corner else Color.CYAN
		draw_line(to_local(segment.a), to_local(segment.b), color, 2.0)
