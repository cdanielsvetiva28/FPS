class_name JetReflections
extends ReflectionProbe
## Image-based lighting from the player's surroundings, on High graphics.
##
## The sky already lights every object from its own image. This adds what the
## sky doesn't know about: the island, sea and clouds, captured around the
## player's jet and reflected in the paint and canopy of nearby aircraft.
## Below High, jets reflect the sky alone.

## Jets sit on their own render layer: they receive the reflections but aren't
## captured (the probe is inside the player's jet).
const JET_LAYER := 1 << 1

## Capture again after flying this far (metres). Each capture is spread over
## several frames.
@export var recapture_distance := 350.0

var _player: PlayerJet


func _ready() -> void:
	if Game.graphics_quality < Game.Quality.HIGH:
		queue_free()
		return
	update_mode = UPDATE_ONCE
	size = Vector3.ONE * 1600.0
	max_distance = 16000.0
	ambient_mode = AMBIENT_DISABLED  # Ambient light stays with the sky.
	reflection_mask = JET_LAYER
	cull_mask = 0xFFFFF & ~JET_LAYER & ~Atmosphere.HAZE_LAYER
	process_priority = 50


func _process(_delta: float) -> void:
	if _player == null:
		_player = get_tree().get_first_node_in_group("player_jet") as PlayerJet
	if _player and global_position.distance_to(_player.global_position) > recapture_distance:
		# Moving a probe makes it capture again.
		global_position = _player.global_position
