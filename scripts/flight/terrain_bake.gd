class_name TerrainBake
extends Resource
## The finished island: eroded heights, splat weights and town sites.
##
## Eroding the island takes a while, so the result is stored in
## assets/terrain/island.res. tools/bake_terrain.gd rebuilds that file. If the
## Terrain node's settings no longer match it, the game bakes a new one at load
## and keeps it in user://.

## Bump when the bake code changes, so old files are rebuilt.
const VERSION := 1
## Flat ground around each town centre, and where it has blended back into the
## natural terrain (metres).
const TOWN_FLAT_RADIUS := 460.0
const TOWN_BLEND_RADIUS := 800.0
const SEABED := -40.0

@export var key := ""
## Grid points per side.
@export var resolution := 0
@export var heights := PackedFloat32Array()
## RGBA8, one pixel per grid point: grass, sand, rock, snow.
@export var splat := PackedByteArray()
## World x and z of each town centre, with ground height in y.
@export var town_sites := PackedVector3Array()


static func make_key(size: float, grid: int, max_height: float, noise_seed: int, droplets: int, towns: int) -> String:
	return "v%d/%.1f/%d/%.1f/%d/%d/%d" % [VERSION, size, grid, max_height, noise_seed, droplets, towns]


static func bake(size: float, grid: int, max_height: float, noise_seed: int, droplets: int, towns: int) -> TerrainBake:
	var result := TerrainBake.new()
	result.key = make_key(size, grid, max_height, noise_seed, droplets, towns)
	result.resolution = grid
	var cell := size / (grid - 1)
	var raw := _base_heights(size, grid, max_height, noise_seed)

	var erosion := HydraulicErosion.new()
	erosion.droplets = droplets
	var eroded := erosion.erode(raw, grid, cell, -12.0, noise_seed)

	result.town_sites = _find_town_sites(eroded, size, grid, towns)
	for site in result.town_sites:
		_flatten(eroded, size, grid, site)
	# Whole 1/64ths of a metre: invisible, but the file compresses far better.
	for i in eroded.size():
		eroded[i] = roundf(eroded[i] * 64.0) / 64.0
	result.heights = eroded
	result.splat = _splat_weights(eroded, erosion.flow, erosion.sediment, grid, cell, noise_seed)
	return result


## The island before erosion: ridged noise that falls off into the sea.
static func _base_heights(size: float, grid: int, max_height: float, noise_seed: int) -> PackedFloat32Array:
	var noise := FastNoiseLite.new()
	noise.seed = noise_seed
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = 0.00022
	noise.fractal_octaves = 5
	var detail := FastNoiseLite.new()
	detail.seed = noise_seed + 1
	detail.frequency = 0.004

	var heights := PackedFloat32Array()
	heights.resize(grid * grid)
	var cell := size / (grid - 1)
	var half := size * 0.5
	for zi in grid:
		for xi in grid:
			var x := xi * cell - half
			var z := zi * cell - half
			var n := noise.get_noise_2d(x, z) * 0.5 + 0.5
			# Ridged, peaky mountains with flatter lowlands.
			var h := pow(clampf((n - 0.32) / 0.68, 0.0, 1.0), 1.7) * max_height
			h += detail.get_noise_2d(x, z) * 12.0
			# Fall off toward the edges so the island ends in sea.
			var edge := Vector2(x, z).length() / half
			h *= clampf((1.0 - edge) * 2.5, 0.0, 1.0)
			heights[zi * grid + xi] = h + SEABED
	return heights


## Picks the flattest dry lowland for each town, well apart from each other.
static func _find_town_sites(heights: PackedFloat32Array, size: float, grid: int, count: int) -> PackedVector3Array:
	var cell := size / (grid - 1)
	var half := size * 0.5
	var candidates: Array[Dictionary] = []
	var z := -half * 0.75
	while z <= half * 0.75:
		var x := -half * 0.75
		while x <= half * 0.75:
			var lowest := INF
			var highest := -INF
			var total := 0.0
			var samples := 0
			for ring in 4:
				for spoke in (1 if ring == 0 else 12):
					var angle := spoke * TAU / 12.0
					var radius := ring * TOWN_FLAT_RADIUS / 3.0
					var xi := clampi(roundi((x + cos(angle) * radius + half) / cell), 0, grid - 1)
					var zi := clampi(roundi((z + sin(angle) * radius + half) / cell), 0, grid - 1)
					var h := heights[zi * grid + xi]
					lowest = minf(lowest, h)
					highest = maxf(highest, h)
					total += h
					samples += 1
			if lowest > 4.0 and highest < 330.0:
				candidates.append({"site": Vector3(x, total / samples, z), "score": highest - lowest})
			x += 150.0
		z += 150.0
	candidates.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a["score"] < b["score"])

	var sites := PackedVector3Array()
	for candidate in candidates:
		if sites.size() >= count:
			break
		var site: Vector3 = candidate["site"]
		var clear := true
		for other in sites:
			if Vector2(site.x - other.x, site.z - other.z).length() < 3000.0:
				clear = false
				break
		if clear:
			sites.append(site)
	return sites


static func _flatten(heights: PackedFloat32Array, size: float, grid: int, site: Vector3) -> void:
	var cell := size / (grid - 1)
	var half := size * 0.5
	var reach := ceili(TOWN_BLEND_RADIUS / cell)
	var cx := roundi((site.x + half) / cell)
	var cz := roundi((site.z + half) / cell)
	for zi in range(maxi(cz - reach, 0), mini(cz + reach, grid - 1) + 1):
		for xi in range(maxi(cx - reach, 0), mini(cx + reach, grid - 1) + 1):
			var distance := Vector2(xi * cell - half - site.x, zi * cell - half - site.z).length()
			var i := zi * grid + xi
			heights[i] = lerpf(site.y, heights[i], smoothstep(TOWN_FLAT_RADIUS, TOWN_BLEND_RADIUS, distance))


## How much of each ground layer shows at every grid point. Height and slope
## decide most of it; the erosion results add scree and silt where water ran.
static func _splat_weights(heights: PackedFloat32Array, flow: PackedFloat32Array, sediment: PackedFloat32Array,
		grid: int, cell: float, noise_seed: int) -> PackedByteArray:
	var patches := FastNoiseLite.new()
	patches.seed = noise_seed + 2
	patches.frequency = 0.02
	var splat := PackedByteArray()
	splat.resize(grid * grid * 4)
	for zi in grid:
		for xi in grid:
			var i := zi * grid + xi
			var h := heights[i]
			var left := heights[i - 1] if xi > 0 else h
			var right := heights[i + 1] if xi < grid - 1 else h
			var up := heights[i - grid] if zi > 0 else h
			var down := heights[i + grid] if zi < grid - 1 else h
			# Rise over run: 1.0 is 45 degrees.
			var steepness := Vector2(right - left, down - up).length() / (2.0 * cell)
			var patch := patches.get_noise_2d(xi, zi)
			var wetness := smoothstep(60.0, 260.0, flow[i])

			var rock := smoothstep(0.42, 0.72, steepness + patch * 0.12)
			rock = maxf(rock, smoothstep(380.0, 620.0, h + patch * 120.0) * 0.85)
			var snow := smoothstep(520.0, 640.0, h + patch * 60.0) * (1.0 - smoothstep(0.65, 1.0, steepness))
			var sand := 1.0 - smoothstep(5.0, 13.0, h + patch * 4.0)
			# Silt: stream beds and the fans below them.
			var silt := maxf(wetness * 0.75, smoothstep(14.0, 40.0, sediment[i]) * 0.6)
			sand = maxf(sand, silt * (1.0 - smoothstep(250.0, 420.0, h)))

			var grass := 1.0
			grass *= 1.0 - sand
			grass *= 1.0 - rock
			sand *= 1.0 - rock
			grass *= 1.0 - snow
			sand *= 1.0 - snow
			rock *= 1.0 - snow
			var total := maxf(grass + sand + rock + snow, 0.0001)
			splat[i * 4] = roundi(grass / total * 255.0)
			splat[i * 4 + 1] = roundi(sand / total * 255.0)
			splat[i * 4 + 2] = roundi(rock / total * 255.0)
			splat[i * 4 + 3] = roundi(snow / total * 255.0)
	return splat
