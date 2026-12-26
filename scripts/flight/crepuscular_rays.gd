class_name CrepuscularRays
extends CompositorEffect
## Shafts of sunlight streaming past clouds, ridges and jets whenever the sun
## is in or near the view. A screen-space effect at half resolution; the work
## is done in shaders/crepuscular_rays.glsl. Needs the Forward+ or Mobile renderer.

const CONTEXT := &"crepuscular_rays"
const SHADER_PATH := "res://shaders/crepuscular_rays.glsl"
const FORMAT := RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT

## Unit vector pointing at the sun.
var sun_direction := Vector3.UP
var strength := 0.5

var _device: RenderingDevice
var _shader := RID()
var _pipeline := RID()
var _sampler := RID()


func _init() -> void:
	effect_callback_type = EFFECT_CALLBACK_TYPE_POST_TRANSPARENT
	access_resolved_color = true
	access_resolved_depth = true
	_device = RenderingServer.get_rendering_device()
	# Loaded here, not preloaded: if the shader is missing, only the rays are lost.
	var shader_file := load(SHADER_PATH) as RDShaderFile
	if _device and shader_file:
		RenderingServer.call_on_render_thread(_create_pipeline.bind(shader_file))


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and _device:
		# Freeing the shader frees its pipeline.
		for rid: RID in [_shader, _sampler]:
			if rid.is_valid():
				_device.free_rid(rid)


func _create_pipeline(shader_file: RDShaderFile) -> void:
	_shader = _device.shader_create_from_spirv(shader_file.get_spirv())
	if not _shader.is_valid():
		return
	_pipeline = _device.compute_pipeline_create(_shader)
	var state := RDSamplerState.new()
	state.min_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	state.mag_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	_sampler = _device.sampler_create(state)


func _render_callback(_type: int, render_data: RenderData) -> void:
	if not _pipeline.is_valid():
		return
	var buffers := render_data.get_render_scene_buffers() as RenderSceneBuffersRD
	var scene := render_data.get_render_scene_data()
	if buffers == null or scene == null:
		return
	var size := buffers.get_internal_size()
	if size.x < 16 or size.y < 16:
		return

	# Where the sun is on screen. Fades out as it leaves the view.
	var local := scene.get_cam_transform().basis.inverse() * sun_direction
	if local.z > -0.05:
		return
	var projection := scene.get_cam_projection()
	var sun := Vector2(
		0.5 + 0.5 * projection.x.x * local.x / -local.z,
		0.5 - 0.5 * absf(projection.y.y) * local.y / -local.z)
	var outside := maxf(absf(sun.x - 0.5), absf(sun.y - 0.5)) - 0.5
	var fade := 1.0 - smoothstep(0.0, 0.35, outside)
	if fade <= 0.0:
		return

	var half := Vector2i(ceili(size.x / 2.0), ceili(size.y / 2.0))
	if buffers.has_texture(CONTEXT, &"mask") and buffers.get_texture_format(CONTEXT, &"mask").width != half.x:
		buffers.clear_context(CONTEXT)
	var usage := RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice.TEXTURE_USAGE_STORAGE_BIT
	for texture_name: StringName in [&"mask", &"rays"]:
		if not buffers.has_texture(CONTEXT, texture_name):
			buffers.create_texture(CONTEXT, texture_name, FORMAT, usage,
				RenderingDevice.TEXTURE_SAMPLES_1, half, 1, 1, true, false)
	var mask := buffers.get_texture_slice(CONTEXT, &"mask", 0, 0, 1, 1)
	var rays := buffers.get_texture_slice(CONTEXT, &"rays", 0, 0, 1, 1)
	var color := buffers.get_color_layer(0)
	var depth := buffers.get_depth_layer(0)

	_device.draw_command_begin_label("Crepuscular rays", Color.ORANGE)
	_run(0, color, depth, mask, half, sun, size, fade)
	_run(1, mask, depth, rays, half, sun, size, fade)
	_run(2, rays, depth, color, size, sun, size, fade)
	_device.draw_command_end_label()


func _run(mode: int, source: RID, depth: RID, target: RID, target_size: Vector2i, sun: Vector2, screen: Vector2i, fade: float) -> void:
	var constants := PackedFloat32Array([sun.x, sun.y, target_size.x, target_size.y,
		strength * fade, float(screen.x) / screen.y, 0.9]).to_byte_array()
	constants.append_array(PackedInt32Array([mode]).to_byte_array())

	var uniforms: Array[RDUniform] = []
	for binding in 2:
		var texture := RDUniform.new()
		texture.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
		texture.binding = binding
		texture.add_id(_sampler)
		texture.add_id(source if binding == 0 else depth)
		uniforms.append(texture)
	var image := RDUniform.new()
	image.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
	image.binding = 2
	image.add_id(target)
	uniforms.append(image)

	var list := _device.compute_list_begin()
	_device.compute_list_bind_compute_pipeline(list, _pipeline)
	_device.compute_list_bind_uniform_set(list, UniformSetCacheRD.get_cache(_shader, 0, uniforms), 0)
	_device.compute_list_set_push_constant(list, constants, constants.size())
	_device.compute_list_dispatch(list, ceili(target_size.x / 8.0), ceili(target_size.y / 8.0), 1)
	_device.compute_list_end()
