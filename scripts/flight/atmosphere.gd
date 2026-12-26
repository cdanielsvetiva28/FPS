class_name Atmosphere
extends Node3D
## Sunlight, sky and haze for the flight map, all from one physical model of
## Rayleigh and Mie scattering (shaders/atmosphere.gdshaderinc).
##
## Turn the Sun node to change the time of day: this recolours the sunlight, the
## sky, ambient light, reflections, haze and clouds to match. Low sun = red.
## It also sets up crepuscular rays on Medium and High graphics.

## Render layer for the haze quad, kept out of the reflection probe.
const HAZE_LAYER := 1 << 19

@export var sun: DirectionalLight3D
@export var world_environment: WorldEnvironment
## Meshes and MultiMeshes whose materials use atmosphere.gdshaderinc.
@export var hazy_objects: Array[GeometryInstance3D] = []

@export_group("Air")
## Scattering per metre for red, green and blue, in millionths. Earth: 5.8, 13.5, 33.1.
@export var rayleigh := Vector3(5.8, 13.5, 33.1)
## Haze per metre, in millionths. 10 = crystal clear, 60 = humid, 200 = murky.
@export var haze := 13.0
@export var sky_brightness := 6.0
## Sunlight before the air dims and reddens it.
@export var sun_energy := 2.6

@export_group("Crepuscular Rays")
@export var ray_strength := 1.8


func _ready() -> void:
	var to_sun := sun.global_basis.z.normalized()
	_color_sunlight(to_sun)

	var sky_material := ShaderMaterial.new()
	sky_material.shader = load("res://shaders/sky.gdshader")
	apply_to(sky_material)
	var environment := world_environment.environment
	environment.sky.sky_material = sky_material

	_add_haze_quad()
	for object in hazy_objects:
		var hazy := _material_of(object)
		if hazy:
			apply_to(hazy)
			hazy.set_shader_parameter("sun_color", _sun_tint(to_sun, 1500.0) * 1.15)
			hazy.set_shader_parameter("shade_color", Vector3(0.36, 0.42, 0.54) * lerpf(0.55, 1.0, to_sun.y))

	if Game.graphics_quality >= Game.Quality.MEDIUM:
		var rays := CrepuscularRays.new()
		rays.sun_direction = to_sun
		rays.strength = ray_strength
		var compositor := Compositor.new()
		compositor.compositor_effects = [rays]
		world_environment.compositor = compositor


## Gives a material that includes atmosphere.gdshaderinc this scene's air and sun.
func apply_to(material: ShaderMaterial) -> void:
	material.set_shader_parameter("sun_direction", sun.global_basis.z.normalized())
	material.set_shader_parameter("sun_intensity", Vector3.ONE * sky_brightness)
	material.set_shader_parameter("rayleigh", rayleigh * 1e-6)
	material.set_shader_parameter("mie", haze * 1e-6)


## Share of red, green and blue sunlight that reaches `altitude`. Mirrors
## sun_transmittance() in atmosphere.gdshaderinc.
func _sun_tint(to_sun: Vector3, altitude: float) -> Vector3:
	var up := clampf(to_sun.y, 0.0, 1.0)
	var air_mass := 1.0 / (up + 0.50572 * pow(6.07995 + rad_to_deg(asin(up)), -1.6364))
	var depth := rayleigh * 1e-6 * 8000.0 * exp(-altitude / 8000.0) \
		+ Vector3.ONE * haze * 1e-6 * 1.1 * 1200.0 * exp(-altitude / 1200.0)
	return Vector3(exp(-air_mass * depth.x), exp(-air_mass * depth.y), exp(-air_mass * depth.z))


func _color_sunlight(to_sun: Vector3) -> void:
	var tint := _sun_tint(to_sun, 500.0)
	var brightest := maxf(tint.x, maxf(tint.y, tint.z))
	# Light colours are stored as sRGB.
	sun.light_color = Color(tint.x / brightest, tint.y / brightest, tint.z / brightest).linear_to_srgb()
	sun.light_energy = sun_energy * brightest


func _add_haze_quad() -> void:
	var material := ShaderMaterial.new()
	material.shader = load("res://shaders/aerial_perspective.gdshader")
	# Before every other transparent object: sea, clouds, smoke.
	material.render_priority = Material.RENDER_PRIORITY_MIN
	apply_to(material)
	var quad := MeshInstance3D.new()
	quad.mesh = QuadMesh.new()
	quad.material_override = material
	quad.layers = HAZE_LAYER
	quad.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	quad.custom_aabb = AABB(Vector3.ONE * -50000.0, Vector3.ONE * 100000.0)
	add_child(quad)


func _material_of(object: GeometryInstance3D) -> ShaderMaterial:
	if object.material_override:
		return object.material_override as ShaderMaterial
	var mesh_instance := object as MeshInstance3D
	return mesh_instance.get_active_material(0) as ShaderMaterial if mesh_instance else null
