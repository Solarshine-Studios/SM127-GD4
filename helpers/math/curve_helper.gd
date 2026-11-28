class_name CurveHelper

static func _seek_time(target_y: float, curve: float, iterations: int = 20) -> float:
	if target_y <= 0.0:
		return 0.0
	if target_y >= 1.0:
		return 1.0
	if is_equal_approx(curve, 1.0):
		return target_y

	var low: float = 0.0
	var high: float = 1.0
	var y0: float = ease(0.0, curve)
	var y1: float = ease(1.0, curve)
	var ascending: bool = y1 >= y0

	for _i in range(iterations):
		var mid: float = 0.5 * (low + high)
		var val: float = ease(mid, curve)
		if ascending:
			if val < target_y:
				low = mid
			else:
				high = mid
		else:
			if val > target_y:
				low = mid
			else:
				high = mid

	return 0.5 * (low + high)

static func step_from_velocity(
	delta: float,
	current_vel: float,
	start_vel: float,
	target_vel: float,
	duration: float,
	curve: float,
	reference_span: float = -1.0
) -> float:
	var span: float = absf(target_vel - start_vel)
	if span <= 0.0:
		return 0.0
	if duration <= 0.0 or delta <= 0.0:
		return span

	var effective_duration: float = duration
	if reference_span > 0.0:
		effective_duration = duration * (span / reference_span)

	var current_y: float = clampf(absf(current_vel - start_vel) / span, 0.0, 1.0)
	var time: float = _seek_time(current_y, curve)
	var next_time: float = clampf(time + (delta / effective_duration), 0.0, 1.0)
	var next_y: float = ease(next_time, curve)
	var next_vel: float = lerpf(start_vel, target_vel, next_y)
	return absf(next_vel - current_vel)
