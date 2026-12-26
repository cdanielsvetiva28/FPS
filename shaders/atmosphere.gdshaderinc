// Rayleigh and Mie scattering, shared by the sky, the haze over distant
// objects, the sea and the clouds, so they all agree on colour.
//
// Rayleigh: air molecules scatter blue far more than red. Blue sky overhead,
// red sun and orange horizon when sunlight takes the long way through the air.
// Mie: haze and dust scatter all colours, mostly forward. The glow round the sun.
//
// Everything is set by scripts/flight/atmosphere.gd. Distances are in metres.

uniform vec3 sun_direction = vec3(0.0, 1.0, 0.0);
uniform vec3 sun_intensity = vec3(20.0);
uniform vec3 rayleigh = vec3(5.8e-6, 13.5e-6, 33.1e-6);
uniform float mie = 2.0e-5;

const float PLANET_RADIUS = 6371000.0;
const float ATMOSPHERE_TOP = 80000.0;
const float RAYLEIGH_HEIGHT = 8000.0;
const float MIE_HEIGHT = 1200.0;
const float MIE_FORWARD = 0.78;

// How many times more air the sun's light crosses than from straight overhead
// (Kasten and Young).
float air_mass(float sun_height) {
	float up = clamp(sun_height, 0.0, 1.0);
	return 1.0 / (up + 0.50572 * pow(6.07995 + degrees(asin(up)), -1.6364));
}

vec3 sun_transmittance(float altitude) {
	float mass = air_mass(sun_direction.y);
	return exp(-mass * (rayleigh * RAYLEIGH_HEIGHT * exp(-altitude / RAYLEIGH_HEIGHT)
			+ mie * 1.1 * MIE_HEIGHT * exp(-altitude / MIE_HEIGHT)));
}

// Light scattered toward the eye along a ray of `span` metres starting at
// `altitude`. `transmittance` is how much of what's behind it gets through.
vec3 scatter(float altitude, vec3 ray, float span, int steps, out vec3 transmittance) {
	float toward_sun = dot(ray, sun_direction);
	float phase_r = 0.0596831 * (1.0 + toward_sun * toward_sun);
	float g2 = MIE_FORWARD * MIE_FORWARD;
	float phase_m = 0.0795775 * (1.0 - g2) / pow(1.0 + g2 - 2.0 * MIE_FORWARD * toward_sun, 1.5);

	vec3 light = vec3(0.0);
	transmittance = vec3(1.0);
	float near = 0.0;
	for (int i = 0; i < steps; i++) {
		// Shorter steps near the eye, where the air is thickest.
		float portion = float(i + 1) / float(steps);
		float far = span * portion * portion;
		float middle = (near + far) * 0.5;
		// Altitude above a curved planet.
		float h = max(altitude + ray.y * middle + middle * middle * (1.0 - ray.y * ray.y) / (2.0 * PLANET_RADIUS), 0.0);
		vec3 air = rayleigh * exp(-h / RAYLEIGH_HEIGHT);
		float haze = mie * exp(-h / MIE_HEIGHT);
		vec3 extinction = air + haze * 1.1;
		vec3 step_transmittance = exp(-extinction * (far - near));
		// The second part stands in for light that has bounced more than once.
		vec3 source = (air * phase_r + haze * phase_m) * sun_transmittance(h)
				+ (air + haze) * 0.028 * sun_transmittance(6000.0);
		light += transmittance * source * (1.0 - step_transmittance) / extinction;
		transmittance *= step_transmittance;
		near = far;
	}
	return light * sun_intensity;
}

// Haze between the camera and a point, as Godot's FOG (colour, amount).
vec4 haze_between(vec3 eye, vec3 point) {
	vec3 to_point = point - eye;
	float span = length(to_point);
	vec3 transmittance;
	vec3 light = scatter(max(eye.y, 0.0), to_point / max(span, 0.001), span, 5, transmittance);
	float amount = 1.0 - dot(transmittance, vec3(0.333));
	return vec4(light / max(amount, 0.0001), amount);
}
