class_name Landmarks
extends Node3D
## Places Weatherline pylons (see docs/STORY.md) on the flight terrain: the
## Blender lattice tower scaled up to about 400 m, with a blinking beacon.
## Pylons are solid to aircraft and missiles; see `hits_pylon()`.

const PYLON := preload("res://assets/models/props/weatherline_pylon.glb")

## The pylon's shape in model units, before scaling (tools/blender/build_props.py):
## a square tower that narrows toward the top, a ring, and a core on top.
const TOWER_HEIGHT := 45.0
const TOWER_BASE := 4.7
const TOWER_TOP := 1.4
const RING_HEIGHT := 47.0
const RING_RADIUS := 4.85
const CORE_RADIUS := 0.8
const CORE_TOP := 52.0

@export var positions: Array[Vector2] = [
	Vector2(-2200, -1800), Vector2(2600, -900), Vector2(400, 1600), Vector2(-1500, 2400), Vector2(1800, -3200),
]
@export var scale_factor := 9.0

var _lights: Array[OmniLight3D] = []
var _time := 0.0
var _pylons: Array[Node3D] = []


func _ready() -> void:
	add_to_group("landmarks")
	var terrain := get_tree().get_first_node_in_group("terrain") as Terrain
	for p in positions:
		var ground := maxf(terrain.height_at(p.x, p.y), 0.0) if terrain else 0.0
		var pylon := PYLON.instantiate() as Node3D
		pylon.position = Vector3(p.x, ground - 5.0, p.y)
		pylon.rotation.y = randf() * TAU
		pylon.scale = Vector3.ONE * scale_factor
		add_child(pylon)
		_pylons.append(pylon)
		var light := OmniLight3D.new()
		light.light_color = Color(1.0, 0.2, 0.1)
		light.light_energy = 8.0
		light.omni_range = 160.0
		light.position = pylon.position + Vector3.UP * 51.5 * scale_factor
		add_child(light)
		_lights.append(light)
	Prop.apply_detail(self)


func _process(delta: float) -> void:
	_time += delta
	var on := fmod(_time, 1.5) < 0.3
	for light in _lights:
		light.visible = on


## True if something `radius` metres wide touches a pylon on its way from
## `from` to `to`. The lattice counts as solid: its gaps are too tight for a jet.
func hits_pylon(from: Vector3, to: Vector3, radius := 0.0) -> bool:
	var pylon := nearest_pylon(from)
	if pylon == null:
		return false
	var reach := RING_RADIUS * scale_factor * 1.5 + radius + from.distance_to(to)
	if _flat_distance(pylon.global_position, from) > reach:
		return false
	# Check every few metres, so nothing fast skips through between frames.
	var steps := maxi(ceili(from.distance_to(to) / 3.0), 1)
	var into_model := pylon.global_transform.affine_inverse()
	for i in steps + 1:
		if _inside_pylon(into_model * from.lerp(to, float(i) / steps), radius / scale_factor):
			return true
	return false


func nearest_pylon(point: Vector3) -> Node3D:
	var best: Node3D = null
	var best_distance := INF
	for pylon in _pylons:
		var distance := _flat_distance(pylon.global_position, point)
		if distance < best_distance:
			best_distance = distance
			best = pylon
	return best


## World height of a pylon's highest point.
func top_of(pylon: Node3D) -> float:
	return pylon.global_position.y + CORE_TOP * scale_factor


## `p` and `margin` are in model units.
func _inside_pylon(p: Vector3, margin: float) -> bool:
	var from_axis := Vector2(p.x, p.z).length()
	if p.y <= TOWER_HEIGHT + margin:
		var half := lerpf(TOWER_BASE, TOWER_TOP, clampf(p.y / TOWER_HEIGHT, 0.0, 1.0)) + margin
		if maxf(absf(p.x), absf(p.z)) < half:
			return true
	if absf(p.y - RING_HEIGHT) < 0.6 + margin and from_axis < RING_RADIUS + margin:
		return true
	return p.y > TOWER_HEIGHT and p.y < CORE_TOP + margin and from_axis < CORE_RADIUS + margin


static func _flat_distance(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()
