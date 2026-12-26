// Haze over everything solid in view: distant mountains lose contrast and turn
// toward the sky's colour. Runs as a full-screen quad after opaque objects and
// before transparent ones. Unlike built-in fog it dims red, green and blue by
// different amounts, which is what makes far hills blue.
shader_type spatial;
render_mode unshaded, depth_test_disabled, depth_draw_never, cull_disabled, fog_disabled, shadows_disabled;

#include "res://shaders/atmosphere.gdshaderinc"

uniform sampler2D screen_texture : hint_screen_texture, filter_nearest;
uniform sampler2D depth_texture : hint_depth_texture, filter_nearest;

void vertex() {
	POSITION = vec4(VERTEX.xy * 2.0, 1.0, 1.0);
}

void fragment() {
	float depth = texture(depth_texture, SCREEN_UV).r;
	if (depth <= 0.0) {
		discard;  // Sky.
	}
	vec4 view = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, depth, 1.0);
	vec3 point = (INV_VIEW_MATRIX * vec4(view.xyz / view.w, 1.0)).xyz;
	vec3 to_point = point - CAMERA_POSITION_WORLD;
	float span = length(to_point);
	vec3 transmittance;
	vec3 light = scatter(max(CAMERA_POSITION_WORLD.y, 0.0), to_point / max(span, 0.001), span, 6, transmittance);
	ALBEDO = texture(screen_texture, SCREEN_UV).rgb * transmittance + light;
}
