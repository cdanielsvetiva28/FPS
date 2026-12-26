// Flight terrain.
//
// vertex():   geometry clipmap. Lifts the flat rings from scripts/flight/terrain.gd
//             to the height map, and slides each ring's outer vertices onto the
//             coarser grid outside it so the rings join without cracks or popping.
// fragment(): texture splatting. Blends grass, sand, rock and snow by the baked
//             splat map, letting the taller parts of each texture poke through at
//             the seams. Town streets are painted on top.
shader_type spatial;

uniform sampler2D height_map : filter_linear_mipmap, repeat_disable;
// Weights: r = grass, g = sand, b = rock, a = snow.
uniform sampler2D splat_map : filter_linear_mipmap_anisotropic, repeat_disable;
uniform sampler2DArray layer_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2DArray layer_normal : filter_linear_mipmap_anisotropic, repeat_enable;

uniform float map_size = 12000.0;
uniform float map_points = 1025.0;
uniform float ring_cells = 128.0;
// Camera x and z.
uniform vec2 clip_center;

// Textures repeat every 1 / tile_scale metres.
uniform float tile_scale = 0.05;
uniform float normal_strength = 0.8;
// Lower = harder edges between layers.
uniform float blend_softness = 0.22;

// Towns: street maps from scripts/flight/towns.gd, one byte per tile.
uniform sampler2DArray town_maps : filter_nearest, repeat_disable;
// xy = centre, z = half size (metres).
uniform vec4 town_rects[4];
uniform int town_count = 0;
uniform float town_tiles = 17.0;

varying vec3 world_position;

vec2 map_uv(vec2 xz) {
	return ((xz / map_size + 0.5) * (map_points - 1.0) + 0.5) / map_points;
}

void vertex() {
	float cell = length(MODEL_MATRIX[0].xyz);
	vec2 xz = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xz;
	// 0 through most of the ring, 1 at its outer edge.
	vec2 away = abs(xz - clip_center) / cell;
	float half_ring = ring_cells * 0.5;
	float morph = clamp((max(away.x, away.y) - half_ring * 0.7) / (half_ring * 0.26), 0.0, 1.0);
	// Odd vertices slide to their even neighbour: the next ring's grid.
	vec2 slide = fract(VERTEX.xz * 0.5) * 2.0 * morph;
	VERTEX.xz -= slide;
	xz -= slide * cell;
	VERTEX.y = textureLod(height_map, map_uv(xz), 0.0).r;
	NORMAL = vec3(0.0, 1.0, 0.0);
	world_position = vec3(xz.x, VERTEX.y, xz.y);
}

// Slope from the height map, not the mesh, so distant rings keep their shading.
vec3 ground_normal(vec2 xz) {
	float metres_per_point = map_size / (map_points - 1.0);
	float footprint = max(length(dFdx(xz)), length(dFdy(xz))) / metres_per_point;
	float lod = clamp(log2(max(footprint, 1.0)), 0.0, 5.0);
	float reach = metres_per_point * exp2(lod);
	float left = textureLod(height_map, map_uv(xz - vec2(reach, 0.0)), lod).r;
	float right = textureLod(height_map, map_uv(xz + vec2(reach, 0.0)), lod).r;
	float up = textureLod(height_map, map_uv(xz - vec2(0.0, reach)), lod).r;
	float down = textureLod(height_map, map_uv(xz + vec2(0.0, reach)), lod).r;
	return normalize(vec3(left - right, 2.0 * reach, up - down));
}

// Three scales, two of them turned, so the repeats never line up into a grid.
vec3 flat_albedo(float layer, vec2 uv, vec2 dx, vec2 dy) {
	const mat2 turn_a = mat2(vec2(0.1838, 0.1361), vec2(-0.1361, 0.1838));
	const mat2 turn_b = mat2(vec2(0.0105, -0.0188), vec2(0.0188, 0.0105));
	vec3 near = textureGrad(layer_albedo, vec3(uv, layer), dx, dy).rgb;
	vec3 middle = textureGrad(layer_albedo, vec3(turn_a * uv, layer), turn_a * dx, turn_a * dy).rgb;
	vec3 wide = textureGrad(layer_albedo, vec3(turn_b * uv, layer), turn_b * dx, turn_b * dy).rgb;
	return near * 0.3 + middle * 0.35 + wide * 0.35;
}

// Sideways tilt of a normal map, as an offset in world x and z.
vec2 tilt(float layer, vec2 uv, vec2 dx, vec2 dy) {
	vec2 n = textureGrad(layer_normal, vec3(uv, layer), dx, dy).rg * 2.0 - 1.0;
	return vec2(n.x, -n.y);
}

float brightness(vec3 color) {
	return dot(color, vec3(0.3, 0.59, 0.11));
}

float segment_distance(vec2 p, vec2 end) {
	return length(p - end * clamp(dot(p, end) / dot(end, end), 0.0, 1.0));
}

// Streets, pavements and lots. Returns colour, with coverage in a.
vec4 town_ground(vec2 xz) {
	float pixel = max(length(dFdx(xz)), length(dFdy(xz)));
	for (int i = 0; i < town_count; i++) {
		vec2 local = (xz - town_rects[i].xy) / town_rects[i].z;
		if (max(abs(local.x), abs(local.y)) >= 1.0) {
			continue;
		}
		vec2 grid = (local * 0.5 + 0.5) * town_tiles;
		ivec2 tile = ivec2(floor(grid));
		int code = int(texelFetch(town_maps, ivec3(tile, i), 0).r * 255.0 + 0.5);
		float metres = town_rects[i].z * 2.0 / town_tiles;
		vec2 p = (fract(grid) - 0.5) * metres;
		int links = code & 15;
		int kind = code >> 4;
		if (kind == 0) {
			return vec4(0.0);
		}
		vec3 paving = vec3(0.34, 0.33, 0.31);
		if (kind != 1) {
			// Lots: paved downtown, gardens in the suburbs, parks left alone.
			return kind == 2 ? vec4(paving * 0.85, 0.95) : vec4(0.12, 0.17, 0.07, kind == 3 ? 0.55 : 0.0);
		}
		float road = 1000.0;
		float half_tile = metres * 0.5;
		if ((links & 1) != 0) { road = min(road, segment_distance(p, vec2(0.0, -half_tile))); }
		if ((links & 2) != 0) { road = min(road, segment_distance(p, vec2(half_tile, 0.0))); }
		if ((links & 4) != 0) { road = min(road, segment_distance(p, vec2(0.0, half_tile))); }
		if ((links & 8) != 0) { road = min(road, segment_distance(p, vec2(-half_tile, 0.0))); }
		vec3 asphalt = vec3(0.055, 0.057, 0.062);
		// Dashed centre line, except across junctions.
		float along = min(abs(p.x), abs(p.y)) == abs(p.x) ? p.y : p.x;
		float dash = step(0.5, fract(along / 8.0)) * step(8.0, abs(along));
		float line = (1.0 - smoothstep(0.15, 0.15 + pixel, road)) * dash * clamp(0.6 / pixel, 0.0, 1.0);
		asphalt = mix(asphalt, vec3(0.6), line);
		vec3 color = mix(asphalt, paving, smoothstep(6.0 - pixel * 0.5, 6.0 + pixel * 0.5, road));
		float cover = 1.0 - smoothstep(9.0 - pixel * 0.5, 9.0 + pixel * 0.5, road);
		return vec4(color, cover);
	}
	return vec4(0.0);
}

void fragment() {
	vec2 xz = world_position.xz;
	vec3 normal = ground_normal(xz);
	vec4 weights = texture(splat_map, map_uv(xz));

	vec2 uv = xz * tile_scale;
	vec2 dx = dFdx(uv);
	vec2 dy = dFdy(uv);
	vec3 rock_p = world_position * tile_scale * 0.7;
	vec3 rock_dx = dFdx(rock_p);
	vec3 rock_dy = dFdy(rock_p);

	vec3 grass = vec3(0.0);
	vec3 sand = vec3(0.0);
	vec3 rock = vec3(0.0);
	vec3 snow = vec3(0.0);
	vec2 bump = vec2(0.0);
	// Texture brightness stands in for height: bright grains sit on top.
	vec4 tall = vec4(0.0);
	if (weights.r > 0.004) {
		grass = flat_albedo(0.0, uv, dx, dy) * vec3(0.95, 0.82, 0.8);
		tall.r = brightness(grass);
	}
	if (weights.g > 0.004) {
		sand = flat_albedo(1.0, uv, dx, dy);
		tall.g = brightness(sand) * 0.6;
	}
	if (weights.b > 0.004) {
		// Triplanar, so cliffs don't stretch.
		vec3 w = pow(abs(normal), vec3(4.0));
		w /= w.x + w.y + w.z;
		rock = textureGrad(layer_albedo, vec3(rock_p.zy, 2.0), rock_dx.zy, rock_dy.zy).rgb * w.x
				+ textureGrad(layer_albedo, vec3(rock_p.xz, 2.0), rock_dx.xz, rock_dy.xz).rgb * w.y
				+ textureGrad(layer_albedo, vec3(rock_p.xy, 2.0), rock_dx.xy, rock_dy.xy).rgb * w.z;
		tall.b = brightness(rock) * 1.4;
	}
	if (weights.a > 0.004) {
		snow = flat_albedo(3.0, uv, dx, dy);
		tall.a = brightness(snow) * 0.5;
	}

	// Height blend: only layers within blend_softness of the tallest show.
	vec4 score = weights + tall * 0.5;
	score *= step(0.004, weights);
	float top = max(max(score.r, score.g), max(score.b, score.a)) - blend_softness;
	vec4 blend = max(score - top, 0.0) * weights;
	blend /= max(dot(blend, vec4(1.0)), 0.0001);

	if (blend.r > 0.01) { bump += tilt(0.0, uv, dx, dy) * blend.r; }
	if (blend.g > 0.01) { bump += tilt(1.0, uv, dx, dy) * blend.g; }
	if (blend.b > 0.01) { bump += tilt(2.0, rock_p.xz, rock_dx.xz, rock_dy.xz) * blend.b * 1.5; }
	if (blend.a > 0.01) { bump += tilt(3.0, uv, dx, dy) * blend.a; }

	vec3 color = grass * blend.r + sand * blend.g + rock * blend.b + snow * blend.a;
	vec4 town = town_ground(xz);
	color = mix(color, town.rgb, town.a);
	bump *= 1.0 - town.a;

	normal = normalize(normal + vec3(bump.x, 0.0, bump.y) * normal_strength);
	NORMAL = normalize((VIEW_MATRIX * vec4(normal, 0.0)).xyz);
	ALBEDO = color;
	ROUGHNESS = mix(0.95, 0.6, blend.a);
	SPECULAR = 0.3;
}
