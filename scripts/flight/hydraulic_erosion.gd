class_name HydraulicErosion
extends RefCounted
## Droplet-based hydraulic erosion for a square heightmap.
##
## Thousands of simulated raindrops land at random, run downhill, pick up soil
## where they're fast and drop it where they slow down. That carves gullies and
## ridges into the mountains and builds fans and flats at the bottom.
##
## Everything here works in grid cells, not metres: heights are divided by the
## cell size first, so a height difference of 1 between neighbours is a 45° slope.

var droplets := 160000
var max_steps := 64
## 0 = water turns downhill instantly, 1 = it never turns.
var inertia := 0.06
## How much soil fast water can carry.
var capacity := 5.0
var min_capacity := 0.004
var erode_rate := 0.28
var deposit_rate := 0.25
var evaporation := 0.018
var gravity := 4.0
## Soil is taken from a disc this many cells wide, which keeps gullies smooth.
var brush_radius := 2

## Results, one value per grid point: how much water passed, and how much soil
## settled (metres). The terrain's splat map uses both.
var flow := PackedFloat32Array()
var sediment := PackedFloat32Array()


## Returns an eroded copy of `source` (metres, `n` x `n`). Droplets stop once
## they run below `stop_height` (metres), i.e. a little way out to sea.
func erode(source: PackedFloat32Array, n: int, cell_size: float, stop_height: float, rng_seed: int) -> PackedFloat32Array:
	var heights := source.duplicate()
	var count := n * n
	for i in count:
		heights[i] /= cell_size
	var water_map := PackedFloat32Array()
	water_map.resize(count)
	var soil_map := PackedFloat32Array()
	soil_map.resize(count)
	var stop := stop_height / cell_size

	var brush_offsets := PackedInt32Array()
	var brush_weights := PackedFloat32Array()
	var weight_sum := 0.0
	for by in range(-brush_radius, brush_radius + 1):
		for bx in range(-brush_radius, brush_radius + 1):
			var weight := brush_radius + 0.5 - Vector2(bx, by).length()
			if weight > 0.0:
				brush_offsets.append(by * n + bx)
				brush_weights.append(weight)
				weight_sum += weight
	for i in brush_weights.size():
		brush_weights[i] /= weight_sum
	var brush_size := brush_offsets.size()

	var rng := RandomNumberGenerator.new()
	rng.seed = rng_seed
	var margin := brush_radius + 1.0
	var limit := n - 2.0 - margin

	for d in droplets:
		var x := rng.randf_range(margin, limit)
		var y := rng.randf_range(margin, limit)
		var dir_x := 0.0
		var dir_y := 0.0
		var speed := 1.0
		var water := 1.0
		var soil := 0.0

		for step in max_steps:
			var xi := int(x)
			var yi := int(y)
			var u := x - xi
			var v := y - yi
			var i := yi * n + xi
			var h00 := heights[i]
			var h10 := heights[i + 1]
			var h01 := heights[i + n]
			var h11 := heights[i + n + 1]
			var height := (h00 * (1.0 - u) + h10 * u) * (1.0 - v) + (h01 * (1.0 - u) + h11 * u) * v
			if height < stop:
				break
			water_map[i] += water

			# Turn toward the steepest way down.
			var gradient_x := (h10 - h00) * (1.0 - v) + (h11 - h01) * v
			var gradient_y := (h01 - h00) * (1.0 - u) + (h11 - h10) * u
			dir_x = dir_x * inertia - gradient_x * (1.0 - inertia)
			dir_y = dir_y * inertia - gradient_y * (1.0 - inertia)
			var length := sqrt(dir_x * dir_x + dir_y * dir_y)
			if length < 0.000001:
				break
			dir_x /= length
			dir_y /= length
			x += dir_x
			y += dir_y
			if x < margin or y < margin or x > limit or y > limit:
				break

			var nxi := int(x)
			var nyi := int(y)
			var nu := x - nxi
			var nv := y - nyi
			var j := nyi * n + nxi
			var new_height := (heights[j] * (1.0 - nu) + heights[j + 1] * nu) * (1.0 - nv) \
				+ (heights[j + n] * (1.0 - nu) + heights[j + n + 1] * nu) * nv
			var drop := new_height - height

			var can_carry := maxf(-drop * speed * water * capacity, min_capacity)
			if soil > can_carry or drop > 0.0:
				# Too much soil, or running uphill: fill the hollow behind us.
				var settle := minf(drop, soil) if drop > 0.0 else (soil - can_carry) * deposit_rate
				soil -= settle
				heights[i] += settle * (1.0 - u) * (1.0 - v)
				heights[i + 1] += settle * u * (1.0 - v)
				heights[i + n] += settle * (1.0 - u) * v
				heights[i + n + 1] += settle * u * v
				soil_map[i] += settle
			else:
				# Never dig deeper than the drop itself, or we'd leave pits.
				var dig := minf((can_carry - soil) * erode_rate, -drop)
				soil += dig
				for b in brush_size:
					heights[i + brush_offsets[b]] -= dig * brush_weights[b]

			speed = sqrt(maxf(speed * speed - drop * gravity, 0.01))
			water *= 1.0 - evaporation

	for i in count:
		heights[i] *= cell_size
		soil_map[i] *= cell_size
	flow = water_map
	sediment = soil_map
	return heights
