class_name Towns
extends Node3D
## Small towns on the terrain's flat sites, laid out by wave function collapse.
##
## Each town is a grid of street, building and park tiles. The street map goes
## to the terrain shader, which paints the roads; buildings are drawn with one
## MultiMesh per town, with rooms behind the windows (shaders/building.gdshader).

## Tiles per side, and metres per tile. The whole town must fit inside
## TerrainBake.TOWN_FLAT_RADIUS.
const TILES := 17
const TILE_SIZE := 40.0
## Storeys buried below ground, so walls reach down on slightly uneven ground.
const STOREY := 3.5
const BASEMENT := STOREY * 2.0

## Tile kinds, as sent to the terrain shader (in the high four bits).
enum Kind { WILD, ROAD, DOWNTOWN, SUBURB, PARK }

const WALL_COLORS: Array[Color] = [
	Color(0.62, 0.58, 0.52), Color(0.5, 0.33, 0.27), Color(0.68, 0.66, 0.62),
	Color(0.44, 0.45, 0.47), Color(0.7, 0.6, 0.46), Color(0.55, 0.42, 0.34),
]
const ROOF_COLORS: Array[Color] = [Color(0.32, 0.14, 0.1), Color(0.2, 0.2, 0.22), Color(0.36, 0.22, 0.15)]

@export var layout_seed := 312

var _terrain: Terrain
var _wfc := WaveFunctionCollapse.new()
## Per WFC tile: {"kind": Kind, "links": road directions as bits, "tower": bool}.
var _tiles: Array[Dictionary] = []
var _core_mask := 0
var _town_mask := 0
var _wild_mask := 0
## Per town: layout (WFC tile per cell) and buildings per cell. A building is
## a Rect2 footprint relative to the town centre plus its roof height.
var _layouts: Array[PackedInt32Array] = []
var _buildings: Array[Dictionary] = []


func _ready() -> void:
	_terrain = get_tree().get_first_node_in_group("terrain") as Terrain
	if _terrain == null:
		return
	_define_tiles()
	var maps: Array[Image] = []
	var rects := PackedVector4Array()
	for i in _terrain.town_sites.size():
		var rng := RandomNumberGenerator.new()
		rng.seed = layout_seed + i
		var layout := _wfc.solve(TILES, TILES, rng, _tiles_allowed_at)
		if layout.is_empty():
			push_warning("Towns: no layout found for town %d" % i)
			layout.resize(TILES * TILES)
			layout.fill(_tiles.size() - 1)  # All wild: an empty field.
		_layouts.append(layout)
		_buildings.append({})
		var site := _terrain.town_sites[i]
		_build_town(i, site, rng)
		maps.append(_street_map(layout))
		rects.append(Vector4(site.x, site.z, _half_size(), 0.0))
	if not maps.is_empty():
		var texture := Texture2DArray.new()
		texture.create_from_images(maps)
		_terrain.material.set_shader_parameter("town_maps", texture)
		_terrain.material.set_shader_parameter("town_rects", rects)
		_terrain.material.set_shader_parameter("town_tiles", float(TILES))
		_terrain.material.set_shader_parameter("town_count", maps.size())
	_terrain.towns = self


## Height of the roof at a world position, or -INF if there's no building.
func roof_at(x: float, z: float) -> float:
	for i in _buildings.size():
		var local := Vector2(x - _terrain.town_sites[i].x, z - _terrain.town_sites[i].z)
		var half := _half_size()
		if absf(local.x) >= half or absf(local.y) >= half:
			continue
		var cell := Vector2i(((local + Vector2(half, half)) / TILE_SIZE).floor())
		for building: Array in _buildings[i].get(cell, []):
			if (building[0] as Rect2).has_point(local):
				return building[1]
		return -INF
	return -INF


## True on town land, streets and lots alike (used to keep the forest out).
func covers(x: float, z: float) -> bool:
	for i in _layouts.size():
		var local := Vector2(x - _terrain.town_sites[i].x, z - _terrain.town_sites[i].z) + Vector2.ONE * _half_size()
		var cell := Vector2i((local / TILE_SIZE).floor())
		if cell.x < 0 or cell.y < 0 or cell.x >= TILES or cell.y >= TILES:
			continue
		return _tiles[_layouts[i][cell.y * TILES + cell.x]]["kind"] != Kind.WILD
	return false


func _half_size() -> float:
	return TILES * TILE_SIZE * 0.5


# --- Layout ----------------------------------------------------------------------

## Edges: "road" continues a street and "kerb" is the side of one. A lot's
## "front" must face a kerb, so every building has a street; its other sides
## match lots of the same kind. Downtown and suburbs only meet across a street
## or a park.
func _define_tiles() -> void:
	_wfc.connect_sockets("road", "road")
	_wfc.connect_sockets("kerb", "front")
	for lot: String in ["downtown", "suburb", "park"]:
		_wfc.connect_sockets("kerb", lot)
		_wfc.connect_sockets("park", lot)
		_wfc.connect_sockets(lot, lot)

	# Streets, joining every combination of sides. Mostly long straights; many
	# corners would curl them into tiny loops.
	var weights := {1: 0.25, 2: 0.35, 3: 0.9, 4: 0.5}
	for links in range(1, 16):
		var count := (links & 1) + (links >> 1 & 1) + (links >> 2 & 1) + (links >> 3 & 1)
		var straight := links == 5 or links == 10
		var sockets := PackedStringArray()
		for direction in 4:
			sockets.append("road" if links & (1 << direction) else "kerb")
		_add_tile(sockets, 4.0 if straight else weights[count], Kind.ROAD, links)
	for direction in 4:
		var downtown := PackedStringArray(["downtown", "downtown", "downtown", "downtown"])
		downtown[direction] = "front"
		_add_tile(downtown, 1.6, Kind.DOWNTOWN, 0, true)
		_add_tile(downtown, 2.6, Kind.DOWNTOWN)
		var suburb := PackedStringArray(["suburb", "suburb", "suburb", "suburb"])
		suburb[direction] = "front"
		_add_tile(suburb, 1.6, Kind.SUBURB)
	_add_tile(["park", "park", "park", "park"], 0.35, Kind.PARK)
	_add_tile(["park", "park", "park", "park"], 1.0, Kind.WILD)


func _add_tile(sockets: PackedStringArray, weight: float, kind: Kind, links := 0, tower := false) -> void:
	var bit := 1 << _wfc.add_tile(sockets, weight)
	_tiles.append({"kind": kind, "links": links, "tower": tower})
	if kind == Kind.WILD:
		_wild_mask |= bit
		return
	if kind != Kind.SUBURB:
		_core_mask |= bit
	if kind != Kind.DOWNTOWN:
		_town_mask |= bit


## Round towns: downtown in the middle, suburbs around it, nothing past the edge.
func _tiles_allowed_at(cell: Vector2i) -> int:
	var distance := Vector2(cell - Vector2i(TILES / 2, TILES / 2)).length()
	if distance > TILES * 0.47:
		return _wild_mask
	return _core_mask if distance < TILES * 0.2 else _town_mask


## One byte per tile: Kind in the high four bits, road links in the low four.
func _street_map(layout: PackedInt32Array) -> Image:
	var bytes := PackedByteArray()
	for tile in layout:
		bytes.append(int(_tiles[tile]["kind"]) << 4 | int(_tiles[tile]["links"]))
	return Image.create_from_data(TILES, TILES, false, Image.FORMAT_R8, bytes)


# --- Buildings -------------------------------------------------------------------

func _build_town(index: int, site: Vector3, rng: RandomNumberGenerator) -> void:
	var walls: Array[Dictionary] = []
	var roofs: Array[Dictionary] = []
	var trees: Array[Transform3D] = []
	for y in TILES:
		for x in TILES:
			var tile := _tiles[_layouts[index][y * TILES + x]]
			var cell := Vector2i(x, y)
			var center := (Vector2(cell) + Vector2(0.5, 0.5)) * TILE_SIZE - Vector2.ONE * _half_size()
			match tile["kind"]:
				Kind.DOWNTOWN:
					var tower: bool = tile["tower"]
					var footprint := Vector2(rng.randf_range(20.0, 25.0), rng.randf_range(20.0, 25.0)) if tower \
						else Vector2(rng.randf_range(24.0, 34.0), rng.randf_range(16.0, 26.0))
					if rng.randf() < 0.5:
						footprint = Vector2(footprint.y, footprint.x)
					var storeys := rng.randi_range(11, 24) if tower else rng.randi_range(3, 8)
					_add_building(index, cell, center, footprint, storeys, 1.0 if tower else 0.0, walls, rng)
				Kind.SUBURB:
					for corner: Vector2 in [Vector2(-1, -1), Vector2(1, -1), Vector2(-1, 1), Vector2(1, 1)]:
						if rng.randf() < 0.12:
							continue
						var spot := center + corner * 9.5
						var footprint := Vector2(rng.randf_range(8.0, 10.0), rng.randf_range(10.0, 13.0))
						var turned := rng.randf() < 0.5
						var storeys := rng.randi_range(1, 2)
						_add_building(index, cell, spot, Vector2(footprint.y, footprint.x) if turned else footprint,
							storeys, 0.0, walls, rng, 3.0)
						var roof_basis := Basis(Vector3.UP, PI * 0.5 if turned else 0.0) \
							* Basis.from_scale(Vector3(footprint.x + 1.0, 3.0, footprint.y + 1.0))
						roofs.append({"transform": Transform3D(roof_basis,
							Vector3(spot.x, storeys * STOREY + 1.5, spot.y)), "color": ROOF_COLORS[rng.randi() % ROOF_COLORS.size()]})
				Kind.PARK:
					for i in 7:
						var spot := center + Vector2(rng.randf_range(-16, 16), rng.randf_range(-16, 16))
						trees.append(Transform3D(Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3.ONE * rng.randf_range(1.0, 1.6)),
							Vector3(spot.x, -0.3, spot.y)))

	var building_material := ShaderMaterial.new()
	building_material.shader = load("res://shaders/building.gdshader")
	building_material.set_shader_parameter("storey", STOREY)
	building_material.set_shader_parameter("basement", BASEMENT)
	building_material.set_shader_parameter("rooms_enabled", Game.graphics_quality >= Game.Quality.MEDIUM)
	var box := BoxMesh.new()
	box.material = building_material
	_add_multimesh(site, box, walls)
	var roof_material := StandardMaterial3D.new()
	roof_material.vertex_color_use_as_albedo = true
	roof_material.vertex_color_is_srgb = true
	roof_material.roughness = 0.9
	var prism := PrismMesh.new()
	prism.material = roof_material
	_add_multimesh(site, prism, roofs)
	var tree_items: Array[Dictionary] = []
	for tree in trees:
		tree_items.append({"transform": tree})
	_add_multimesh(site, Forest.load_tree_mesh(), tree_items)


## `extra_roof` is the height of a pitched roof on top, for collisions.
func _add_building(index: int, cell: Vector2i, center: Vector2, footprint: Vector2, storeys: int, style: float,
		walls: Array[Dictionary], rng: RandomNumberGenerator, extra_roof := 0.0) -> void:
	var height := storeys * STOREY + (1.0 if extra_roof == 0.0 else 0.0)  # Parapet.
	var full := height + BASEMENT
	walls.append({
		"transform": Transform3D(Basis.from_scale(Vector3(footprint.x, full, footprint.y)),
			Vector3(center.x, full * 0.5 - BASEMENT, center.y)),
		"color": WALL_COLORS[rng.randi() % WALL_COLORS.size()],
		"custom": Color(rng.randf(), style, 0.0, 0.0),
	})
	if not _buildings[index].has(cell):
		_buildings[index][cell] = []
	_buildings[index][cell].append([Rect2(center - footprint * 0.5, footprint),
		_terrain.town_sites[index].y + height + extra_roof])


func _add_multimesh(site: Vector3, mesh: Mesh, items: Array[Dictionary]) -> void:
	if items.is_empty():
		return
	var multimesh := MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.use_colors = items[0].has("color")
	multimesh.use_custom_data = items[0].has("custom")
	multimesh.mesh = mesh
	multimesh.instance_count = items.size()
	for i in items.size():
		multimesh.set_instance_transform(i, items[i]["transform"])
		if multimesh.use_colors:
			multimesh.set_instance_color(i, items[i]["color"])
		if multimesh.use_custom_data:
			multimesh.set_instance_custom_data(i, items[i]["custom"])
	var instance := MultiMeshInstance3D.new()
	instance.multimesh = multimesh
	instance.position = site
	add_child(instance)
