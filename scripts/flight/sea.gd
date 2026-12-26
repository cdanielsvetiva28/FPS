extends MeshInstance3D
## The sea. Gives its wave texture mipmaps (see TextureTools), without which the
## water sparkles with noise all the way to the horizon.


func _ready() -> void:
	var material := get_active_material(0) as ShaderMaterial
	material.set_shader_parameter("wave_normals", TextureTools.mipmapped("res://assets/textures/water_normal.png"))
