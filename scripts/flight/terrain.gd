class_name Terrain
extends Node3D
## The flight map's island: eroded mountains in the middle, sea at the edges.
##
## The shape comes from a TerrainBake (heights, ground layers and town sites).
## It's drawn as a geometry clipmap: square rings of grid around the camera,
## each ring twice as coarse as the one inside it. The rings follow the camera
## and shaders/terrain.gdshader lifts them to the height map, so detail is
## always where the player is and the triangle count never changes.
##
## Aircraft don't collide with it physically; they compare their altitude
## against `surface_at()`.

const BAKED_PATH := "res://assets/terrain/island.res"
const CACHE_PATH := "user://island_cache.res"
## Grid squares along each side of a clipmap ring. Must be a multiple of 4.
const RING_CELLS := 128
const LAYERS: Array[String] = ["grass", "sand", "rock", "snow"]

## Changing any of these re-bakes the island the next time the level loads
## (takes about ten seconds, once). Run tools/bake_terrain.gd to store the result.
@export_group("Shape")
@export var size := 12000.0
## Height map points per side.
@export var resolution := 1025
@export var max_height := 1100.0
@export var noise_seed := 2047
## Simulated raindrops. More = deeper valleys; 0 = no erosion.
@export var erosion_droplets := 160000
@export var town_count := 3

@export_group("Clipmap")
## Rings around the camera. Each one doubles the distance covered.
@export_range(3, 8) var ring_count := 6

## Set by Towns; adds buildings to `surface_at()`.
var towns: Towns
var town_sites := PackedVector3Array()
var material: ShaderMaterial

var _heights := PackedFloat32Array()
var _grid := 0
var _cell := 1.0
var _rings: Array[MeshInstance3D] = []
## Ring meshes by hole position: 0..3 = hole shifted by (x, z) cells, 4 = no hole.
var _ring_meshes: Array[ArrayMesh] = []


func _ready() -> void:
	add_to_group("terrain")
	# Follow the camera after the jets have moved it this frame.
	process_priority = 100
	var data := _load_bake()
	_heights = data.heights
	_grid = data.resolution
	_cell = size / (_grid - 1)
	town_sites = data.town_sites
	_build_material(data)
	_build_rings()


func _process(_delta: float) -> void:
	var camera := get_viewport().get_camera_3d()
	if camera:
		_center_rings(camera.global_position)


## Ground height in metres at a world position. Below 0 is under the sea.
func height_at(x: float, z: float) -> float:
	var gx := (x / size + 0.5) * (_grid - 1)
	var gz := (z / size + 0.5) * (_grid - 1)
	if gx < 0.0 or gz < 0.0 or gx >= _grid - 1 or gz >= _grid - 1:
		return TerrainBake.SEABED
	var xi := int(gx)
	var zi := int(gz)
	var i := zi * _grid + xi
	return lerpf(
		lerpf(_heights[i], _heights[i + 1], gx - xi),
		lerpf(_heights[i + _grid], _heights[i + _grid + 1], gx - xi),
		gz - zi)


## Height of whatever a jet would hit here: ground, sea or a rooftop.
func surface_at(x: float, z: float) -> float:
	var surface := maxf(height_at(x, z), 0.0)
	return maxf(surface, towns.roof_at(x, z)) if towns else surface


## Builds the island from this node's settings. Slow; see `_load_bake()`.
func bake() -> TerrainBake:
	return TerrainBake.bake(size, resolution, max_height, noise_seed, erosion_droplets, town_count)


func _load_bake() -> TerrainBake:
	var key := TerrainBake.make_key(size, resolution, max_height, noise_seed, erosion_droplets, town_count)
	for path: String in [BAKED_PATH, CACHE_PATH]:
		if ResourceLoader.exists(path):
			var stored := load(path) as TerrainBake
			if stored and stored.key == key:
				return stored
	print("Terrain: settings changed, eroding a new island. This takes about ten seconds, once.")
	var fresh := bake()
	ResourceSaver.save(fresh, CACHE_PATH, ResourceSaver.FLAG_COMPRESS)
	return fresh


func _build_material(data: TerrainBake) -> void:
	material = ShaderMaterial.new()
	material.shader = load("res://shaders/terrain.gdshader")
	var height_image := Image.create_from_data(_grid, _grid, false, Image.FORMAT_RF, data.heights.to_byte_array())
	height_image.generate_mipmaps()
	var splat_image := Image.create_from_data(_grid, _grid, false, Image.FORMAT_RGBA8, data.splat)
	splat_image.generate_mipmaps()
	material.set_shader_parameter("height_map", ImageTexture.create_from_image(height_image))
	material.set_shader_parameter("splat_map", ImageTexture.create_from_image(splat_image))
	material.set_shader_parameter("map_size", size)
	material.set_shader_parameter("map_points", float(_grid))
	material.set_shader_parameter("ring_cells", float(RING_CELLS))
	var albedo: Array[String] = []
	var normal: Array[String] = []
	for layer in LAYERS:
		albedo.append("res://assets/textures/%s_albedo.png" % layer)
		normal.append("res://assets/textures/%s_normal.png" % layer)
	material.set_shader_parameter("layer_albedo", TextureTools.mipmapped_array(albedo))
	material.set_shader_parameter("layer_normal", TextureTools.mipmapped_array(normal))


# --- Geometry clipmap ------------------------------------------------------------

func _build_rings() -> void:
	for hole in 5:
		_ring_meshes.append(_make_ring_mesh(hole))
	for level in ring_count:
		var ring := MeshInstance3D.new()
		ring.mesh = _ring_meshes[4 if level == 0 else 0]
		ring.material_override = material
		ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		# The mesh is flat until the shader lifts it, so tell culling how tall it is.
		var half := RING_CELLS * 0.5
		ring.custom_aabb = AABB(Vector3(-half, -100.0, -half), Vector3(RING_CELLS, max_height + 200.0, RING_CELLS))
		var cell := _ring_cell(level)
		ring.scale = Vector3(cell, 1.0, cell)
		add_child(ring)
		_rings.append(ring)
	_center_rings(Vector3.ZERO)


## The finest ring has two squares per height map point; each ring doubles that.
func _ring_cell(level: int) -> float:
	return _cell * 0.5 * (1 << level)


func _center_rings(eye: Vector3) -> void:
	material.set_shader_parameter("clip_center", Vector2(eye.x, eye.z))
	var inner := Vector2.ZERO
	for level in ring_count:
		# Move in steps of two squares, so vertices always land on the same
		# ground points and the terrain doesn't shimmer.
		var step := _ring_cell(level) * 2.0
		var center := Vector2(floorf(eye.x / step), floorf(eye.z / step)) * step
		_rings[level].position = Vector3(center.x, 0.0, center.y)
		if level > 0:
			# The ring inside may sit one square off-centre; use the matching hole.
			var shift := (inner - center) / _ring_cell(level)
			_rings[level].mesh = _ring_meshes[roundi(shift.y) * 2 + roundi(shift.x)]
		inner = center


## A flat grid of 1 m squares, centred, with the middle half cut out unless
## `hole` is 4.
func _make_ring_mesh(hole: int) -> ArrayMesh:
	var points := RING_CELLS + 1
	var vertices := PackedVector3Array()
	vertices.resize(points * points)
	for zi in points:
		for xi in points:
			vertices[zi * points + xi] = Vector3(xi - RING_CELLS / 2, 0.0, zi - RING_CELLS / 2)

	var skip := Rect2i()
	if hole < 4:
		skip = Rect2i(RING_CELLS / 4 + hole % 2, RING_CELLS / 4 + hole / 2, RING_CELLS / 2, RING_CELLS / 2)
	var indices := PackedInt32Array()
	for zi in RING_CELLS:
		for xi in RING_CELLS:
			if skip.has_point(Vector2i(xi, zi)):
				continue
			var a := zi * points + xi
			var b := a + 1
			var c := a + points
			var d := c + 1
			indices.append_array(PackedInt32Array([a, b, c, b, d, c]))

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh
