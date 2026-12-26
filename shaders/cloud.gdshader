// Cloud puffs: soft camera-facing sprites, lit by the sun and faded by the same
// haze as everything else.
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled;

#include "res://shaders/atmosphere.gdshaderinc"

uniform sampler2D puff : source_color, filter_linear_mipmap, repeat_disable;
uniform float opacity = 0.92;
uniform vec3 sun_color = vec3(1.0);
uniform vec3 shade_color = vec3(0.4, 0.45, 0.55);
// Fade puffs out when the camera flies right through them.
uniform float fade_near = 40.0;
uniform float fade_far = 260.0;

varying vec3 world_position;
varying flat vec4 haze;
varying flat float glow;

void vertex() {
	vec3 center = MODEL_MATRIX[3].xyz;
	float size = length(MODEL_MATRIX[0].xyz);
	vec3 right = INV_VIEW_MATRIX[0].xyz;
	vec3 up = INV_VIEW_MATRIX[1].xyz;
	world_position = center + (right * VERTEX.x + up * VERTEX.y) * size;
	POSITION = PROJECTION_MATRIX * VIEW_MATRIX * vec4(world_position, 1.0);
	haze = haze_between(CAMERA_POSITION_WORLD, center);
	// Thin edges light up when the sun is behind them.
	glow = pow(clamp(dot(normalize(center - CAMERA_POSITION_WORLD), sun_direction), 0.0, 1.0), 12.0);
}

void fragment() {
	vec4 tex = texture(puff, UV);
	float alpha = tex.a * opacity;
	alpha *= smoothstep(fade_near, fade_far, distance(world_position, CAMERA_POSITION_WORLD));

	// Treat the sprite as a ball to shade it: brighter on the sun's side.
	vec2 ball = UV * 2.0 - 1.0;
	vec3 view_normal = vec3(ball.x, -ball.y, sqrt(max(1.0 - dot(ball, ball), 0.05)));
	vec3 normal = normalize((INV_VIEW_MATRIX * vec4(view_normal, 0.0)).xyz);
	float lit = smoothstep(-0.7, 0.9, dot(normal, sun_direction));
	vec3 color = tex.rgb * mix(shade_color, sun_color, lit);
	color += sun_color * glow * (1.0 - tex.a) * 0.8;

	ALBEDO = color;
	ALPHA = alpha;
	FOG = haze;
}
