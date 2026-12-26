extends SceneTree
## Rebuilds assets/terrain/island.res from the settings on the Terrain node in
## scenes/flight/flight_test.tscn. Run it after changing those settings or the
## erosion code (from the project folder):
##
##     godot --headless --path . --script tools/bake_terrain.gd


func _initialize() -> void:
	# Loaded by path, not as classes: scripts that use autoloads can't be
	# compiled this early.
	var scene := (load("res://scenes/flight/flight_test.tscn") as PackedScene).instantiate()
	var terrain := scene.get_node("Terrain")
	var started := Time.get_ticks_msec()
	var bake: Resource = terrain.call("bake")
	var path: String = terrain.get("BAKED_PATH")
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var error := ResourceSaver.save(bake, path, ResourceSaver.FLAG_COMPRESS)
	var heights: PackedFloat32Array = bake.get("heights")
	var sorted := heights.duplicate()
	sorted.sort()
	print("Baked %s in %.1f s (%s). Highest point %.0f m. Towns at %s" % [path,
		(Time.get_ticks_msec() - started) / 1000.0, error_string(error), sorted[-1], bake.get("town_sites")])
	scene.free()
	quit(0 if error == OK else 1)
