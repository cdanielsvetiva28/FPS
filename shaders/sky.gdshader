// Sky lit by Rayleigh and Mie scattering (see atmosphere.gdshaderinc). Also
// what image-based lighting samples, so ambient light and reflections follow
// the sun's height.
shader_type sky;

#include "res://shaders/atmosphere.gdshaderinc"

uniform vec3 sea_color : source_color = vec3(0.02, 0.09, 0.15);
// Degrees. The real sun is 0.53; a little bigger reads better on screen.
uniform float sun_size = 0.9;
uniform float sun_brightness = 40.0;

void sky() {
	vec3 ray = normalize(EYEDIR);
	float altitude = max(POSITION.y, 1.0);
	// Distance to the edge of the atmosphere, or to the sea below the horizon.
	float up = ray.y;
	float r = PLANET_RADIUS + altitude;
	float b = r * up;
	float outer = PLANET_RADIUS + ATMOSPHERE_TOP;
	float span = -b + sqrt(max(b * b - r * r + outer * outer, 0.0));
	float ground = b * b - r * r + PLANET_RADIUS * PLANET_RADIUS;
	bool below = up < 0.0 && ground > 0.0;
	if (below) {
		span = -b - sqrt(ground);
	}

	vec3 transmittance;
	vec3 color = scatter(altitude, ray, span, 20, transmittance);
	if (below) {
		color += sea_color * transmittance * 0.6;
	} else if (!AT_CUBEMAP_PASS) {
		// Left out of the lighting: the sun is already a DirectionalLight3D.
		float away = degrees(acos(clamp(dot(ray, sun_direction), -1.0, 1.0)));
		float disc = 1.0 - smoothstep(sun_size * 0.5 - 0.06, sun_size * 0.5 + 0.06, away);
		color += transmittance * disc * sun_brightness;
	}
	COLOR = color;
}
