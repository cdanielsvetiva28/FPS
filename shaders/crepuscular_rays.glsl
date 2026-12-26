#[compute]
#version 450
// Crepuscular rays, in three passes (see scripts/flight/crepuscular_rays.gd):
//   0  Keep only bright sky near the sun; hills, jets and clouds go dark.
//   1  Smear that away from the sun, so the dark shapes cast streaks.
//   2  Add the streaks to the picture.

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(set = 0, binding = 0) uniform sampler2D source;
layout(set = 0, binding = 1) uniform sampler2D depth_texture;
layout(rgba16f, set = 0, binding = 2) uniform restrict image2D target;

layout(push_constant, std430) uniform Params {
	vec2 sun;  // Sun's place on screen, 0..1.
	vec2 size;  // Target size in pixels.
	float strength;
	float aspect;
	float reach;  // How far toward the sun each pixel looks, 0..1.
	int mode;
} params;

const int SAMPLES = 48;

void main() {
	ivec2 pixel = ivec2(gl_GlobalInvocationID.xy);
	if (pixel.x >= int(params.size.x) || pixel.y >= int(params.size.y)) {
		return;
	}
	vec2 uv = (vec2(pixel) + 0.5) / params.size;

	if (params.mode == 0) {
		vec3 light = vec3(0.0);
		// Reversed depth: 0 is the sky.
		if (textureLod(depth_texture, uv, 0.0).r <= 0.0) {
			vec3 color = textureLod(source, uv, 0.0).rgb;
			float level = max(color.r, max(color.g, color.b));
			float away = length((uv - params.sun) * vec2(params.aspect, 1.0)) / 0.13;
			// Clouds are dimmer than the glow behind them, so they block it too.
			light = color / max(level, 0.001) * smoothstep(1.05, 1.7, level) * exp(-away * away);
		}
		imageStore(target, pixel, vec4(light, 1.0));
	} else if (params.mode == 1) {
		vec2 stride = (params.sun - uv) * params.reach / float(SAMPLES);
		// Shift each pixel's samples a little to hide banding.
		float shift = fract(52.9829189 * fract(dot(vec2(pixel), vec2(0.06711056, 0.00583715))));
		vec2 at = uv + stride * shift;
		vec3 total = vec3(0.0);
		float weight = 1.0;
		float weights = 0.0;
		for (int i = 0; i < SAMPLES; i++) {
			// Beyond the screen's edge there's nothing to sample.
			if (at == clamp(at, vec2(0.0), vec2(1.0))) {
				total += textureLod(source, at, 0.0).rgb * weight;
			}
			weights += weight;
			weight *= 0.985;
			at += stride;
		}
		imageStore(target, pixel, vec4(total / weights, 1.0));
	} else {
		vec4 color = imageLoad(target, pixel);
		color.rgb += textureLod(source, uv, 0.0).rgb * params.strength;
		imageStore(target, pixel, color);
	}
}
