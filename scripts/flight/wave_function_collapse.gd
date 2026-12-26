class_name WaveFunctionCollapse
extends RefCounted
## Wave function collapse on a 2D grid.
##
## Every cell starts as "could be any tile". Repeatedly, the cell with the
## fewest options left is fixed to one tile, and options that no longer fit are
## removed from its neighbours, and from theirs. If a cell runs out of options,
## the grid is started over.
##
## Tiles describe their four edges with socket names; two tiles can be
## neighbours when `connect_sockets()` has paired the sockets that touch.
## Up to 63 tiles (options are stored as bits of an int).

enum { NORTH, EAST, SOUTH, WEST }

const STEPS: Array[Vector2i] = [Vector2i(0, -1), Vector2i(1, 0), Vector2i(0, 1), Vector2i(-1, 0)]

var _sockets: Array[PackedStringArray] = []
var _weights := PackedFloat32Array()
var _pairs := {}
## _allowed[direction][tile]: bitmask of tiles that fit on that side.
var _allowed: Array[PackedInt64Array] = []


## `sockets` in the order north, east, south, west. Returns the tile's index.
func add_tile(sockets: PackedStringArray, weight: float) -> int:
	assert(sockets.size() == 4 and _sockets.size() < 63)
	_sockets.append(sockets)
	_weights.append(weight)
	_allowed.clear()
	return _sockets.size() - 1


func connect_sockets(a: String, b: String) -> void:
	_pairs[a + "|" + b] = true
	_pairs[b + "|" + a] = true
	_allowed.clear()


func tiles_fit(a: int, direction: int, b: int) -> bool:
	return _pairs.has(_sockets[a][direction] + "|" + _sockets[b][(direction + 2) % 4])


## Fills a width x height grid (row by row) with tile indices. `allowed_at`, if
## given, takes a Vector2i cell and returns a bitmask of the tiles allowed there.
## Returns an empty array if no attempt worked out.
func solve(width: int, height: int, rng: RandomNumberGenerator, allowed_at := Callable(), attempts := 60) -> PackedInt32Array:
	_build_rules()
	for attempt in attempts:
		var options := _attempt(width, height, rng, allowed_at)
		if options.is_empty():
			continue
		var tiles := PackedInt32Array()
		for option in options:
			tiles.append(_lowest_bit(option))
		return tiles
	return PackedInt32Array()


func _build_rules() -> void:
	if not _allowed.is_empty():
		return
	for direction in 4:
		var masks := PackedInt64Array()
		for a in _sockets.size():
			var mask := 0
			for b in _sockets.size():
				if tiles_fit(a, direction, b):
					mask |= 1 << b
			masks.append(mask)
		_allowed.append(masks)


func _attempt(width: int, height: int, rng: RandomNumberGenerator, allowed_at: Callable) -> PackedInt64Array:
	var all := (1 << _sockets.size()) - 1
	var options := PackedInt64Array()
	options.resize(width * height)
	var dirty: Array[Vector2i] = []
	for y in height:
		for x in width:
			var mask := all
			if allowed_at.is_valid():
				mask &= int(allowed_at.call(Vector2i(x, y)))
			if mask == 0:
				return PackedInt64Array()
			options[y * width + x] = mask
			if mask != all:
				dirty.append(Vector2i(x, y))
	if not _propagate(options, width, height, dirty):
		return PackedInt64Array()

	while true:
		var cell := _least_certain(options, rng)
		if cell < 0:
			return options
		options[cell] = 1 << _pick(options[cell], rng)
		if not _propagate(options, width, height, [Vector2i(cell % width, cell / width)]):
			return PackedInt64Array()
	return options


## The undecided cell with the lowest entropy, or -1 when all are decided.
func _least_certain(options: PackedInt64Array, rng: RandomNumberGenerator) -> int:
	var best := -1
	var best_entropy := INF
	for i in options.size():
		var mask := options[i]
		if mask & (mask - 1) == 0:
			continue
		var total := 0.0
		var sum := 0.0
		for tile in _weights.size():
			if mask & (1 << tile):
				total += _weights[tile]
				sum += _weights[tile] * log(_weights[tile])
		# A little noise breaks ties at random.
		var entropy := log(total) - sum / total + rng.randf() * 0.001
		if entropy < best_entropy:
			best_entropy = entropy
			best = i
	return best


func _pick(mask: int, rng: RandomNumberGenerator) -> int:
	var total := 0.0
	for tile in _weights.size():
		if mask & (1 << tile):
			total += _weights[tile]
	var roll := rng.randf() * total
	var last := 0
	for tile in _weights.size():
		if mask & (1 << tile):
			last = tile
			roll -= _weights[tile]
			if roll <= 0.0:
				break
	return last


## Removes options that no longer fit. Returns false if a cell has none left.
func _propagate(options: PackedInt64Array, width: int, height: int, dirty: Array[Vector2i]) -> bool:
	while not dirty.is_empty():
		var cell: Vector2i = dirty.pop_back()
		var mask := options[cell.y * width + cell.x]
		for direction in 4:
			var next := cell + STEPS[direction]
			if next.x < 0 or next.y < 0 or next.x >= width or next.y >= height:
				continue
			var fits := 0
			for tile in _sockets.size():
				if mask & (1 << tile):
					fits |= _allowed[direction][tile]
			var i := next.y * width + next.x
			var reduced := options[i] & fits
			if reduced == 0:
				return false
			if reduced != options[i]:
				options[i] = reduced
				dirty.append(next)
	return true


static func _lowest_bit(mask: int) -> int:
	var bit := 0
	while mask & (1 << bit) == 0:
		bit += 1
	return bit
