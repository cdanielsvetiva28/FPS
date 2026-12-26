// Town buildings: a plain box per building, with rooms behind every window.
//
// Interior mapping: for each window pixel, the view ray is continued into an
// imaginary room and intersected with its walls, floor, ceiling and back wall.
// The rooms have real depth and parallax but cost no geometry.
//
// INSTANCE_CUSTOM: r = random seed, g = style (0 = walls with windows,
// 1 = glass curtain wall). Instance colour = wall colour.
shader_type spatial;

uniform float storey = 3.5;
uniform float basement = 7.0;
uniform float window_width = 3.6;
uniform float room_depth = 5.5;
// Share of rooms with the lights on.
uniform float lit_rooms = 0.4;
uniform bool rooms_enabled = true;

varying vec3 local_position;
varying vec3 local_normal;
varying vec3 local_view;
varying flat vec3 dimensions;
varying flat vec3 wall_color;
varying flat vec2 look;

void vertex() {
	dimensions = vec3(length(MODEL_MATRIX[0].xyz), length(MODEL_MATRIX[1].xyz), length(MODEL_MATRIX[2].xyz));
	local_position = VERTEX * dimensions;
	local_normal = NORMAL;
	mat3 rotation = mat3(MODEL_MATRIX[0].xyz / dimensions.x, MODEL_MATRIX[1].xyz / dimensions.y, MODEL_MATRIX[2].xyz / dimensions.z);
	vec3 world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	local_view = transpose(rotation) * (world - CAMERA_POSITION_WORLD);
	wall_color = pow(COLOR.rgb, vec3(2.2));
	look = INSTANCE_CUSTOM.rg;
}

float hash(vec3 p) {
	p = fract(p * vec3(0.1031, 0.1137, 0.0973));
	p += dot(p, p.yzx + 33.33);
	return fract((p.x + p.y) * p.z);
}

// `at` = where the ray enters, in the window's square (0..1, y up).
// `ray` = its direction in room units (z into the room).
vec3 room_color(vec2 at, vec3 ray, vec3 id, out float lit) {
	float h1 = hash(id);
	float h2 = hash(id + 17.0);
	float h3 = hash(id + 41.0);
	lit = step(1.0 - lit_rooms, h3);

	// Distance to each pair of walls; the nearest one is what we see.
	// (Rays parallel to a wall are nudged, so nothing divides by zero.)
	if (abs(ray.x) < 0.0001) { ray.x = 0.0001; }
	if (abs(ray.y) < 0.0001) { ray.y = 0.0001; }
	float t_side = ((ray.x > 0.0 ? 1.0 : 0.0) - at.x) / ray.x;
	float t_level = ((ray.y > 0.0 ? 1.0 : 0.0) - at.y) / ray.y;
	float t_back = 1.0 / max(ray.z, 0.0001);
	float t = min(t_back, min(t_side, t_level));
	vec3 hit = vec3(at, 0.0) + ray * t;

	vec3 paint = mix(vec3(0.62, 0.56, 0.47), vec3(0.42, 0.52, 0.56), h1) * mix(0.7, 1.1, h2);
	vec3 color;
	if (t == t_back) {
		color = paint;
		// A door or a picture on the back wall.
		vec2 door = abs(hit.xy - vec2(mix(0.25, 0.75, h2), 0.35));
		if (door.x < 0.12 && door.y < 0.35) { color = vec3(0.2, 0.12, 0.07); }
	} else if (t == t_side) {
		color = paint * 0.75;
	} else if (ray.y > 0.0) {
		color = vec3(0.75);
		// Ceiling light panel.
		vec2 panel = abs(hit.xz - vec2(0.5));
		if (panel.x < 0.22 && panel.y < 0.12) { color = vec3(1.0 + 3.0 * lit); }
	} else {
		color = mix(vec3(0.22, 0.14, 0.08), vec3(0.2, 0.21, 0.23), step(0.5, h1));
	}

	// Furniture: cut-out silhouettes standing on a plane inside the room.
	float plane = mix(0.35, 0.7, h1);
	float t_plane = plane / max(ray.z, 0.0001);
	if (t_plane < t) {
		vec2 f = at + ray.xy * t_plane;
		float left = mix(0.05, 0.45, h2);
		bool desk = f.x > left && f.x < left + 0.45 && f.y < 0.28;
		bool shelf = f.x > left + 0.5 && f.x < left + 0.68 && f.y < 0.62;
		if (desk || shelf) {
			color = mix(vec3(0.16, 0.09, 0.05), vec3(0.3, 0.3, 0.32), h3) * (desk ? 1.0 : 0.7);
			hit.z = plane;
		}
	}
	// Daylight fades toward the back; lamps light the whole room.
	return color * mix(mix(0.5, 0.12, hit.z), 0.9, lit);
}

void fragment() {
	vec3 face = abs(local_normal);
	vec3 corner = local_position + dimensions * 0.5;
	ROUGHNESS = 0.9;
	SPECULAR = 0.3;
	if (face.y > 0.5) {
		// Flat roof: gravel with a lighter edge.
		vec2 edge = min(corner.xz, dimensions.xz - corner.xz);
		ALBEDO = mix(vec3(0.2, 0.19, 0.18), wall_color, step(min(edge.x, edge.y), 0.6));
	} else {
		bool on_x = face.x > 0.5;
		float along = on_x ? corner.z : corner.x;
		float width = on_x ? dimensions.z : dimensions.x;
		float columns = max(floor(width / window_width + 0.5), 1.0);
		vec2 size = vec2(width / columns, storey);
		vec2 grid = vec2(along, corner.y) / size;
		vec2 cell = floor(grid);
		vec2 at = fract(grid);
		vec2 pixel = max(fwidth(vec2(along, corner.y)) / size, vec2(0.0001));

		bool curtain = look.y > 0.5;
		// Window opening inside the cell: min corner, max corner.
		vec4 opening = curtain ? vec4(0.03, 0.12, 0.97, 0.98) : vec4(0.2, 0.28, 0.8, 0.85);
		vec2 inside = smoothstep(opening.xy - pixel * 0.5, opening.xy + pixel * 0.5, at)
				* (1.0 - smoothstep(opening.zw - pixel * 0.5, opening.zw + pixel * 0.5, at));
		float window = inside.x * inside.y;
		// No windows below ground or in the parapet.
		float top_floor = floor((dimensions.y + 0.01) / storey);
		window *= step(basement / storey, cell.y + 0.5) * step(cell.y + 0.5, top_floor);

		vec3 frame = curtain ? vec3(0.16, 0.18, 0.2) : wall_color;
		vec3 id = vec3(cell, floor(look.x * 997.0) + dot(step(vec3(0.5), local_normal), vec3(1.0, 2.0, 3.0)) * 7.0);
		// Rooms smaller than a few pixels turn into flat dark glass.
		float detail = rooms_enabled ? 1.0 - smoothstep(0.12, 0.4, max(pixel.x, pixel.y)) : 0.0;
		vec3 average = mix(vec3(0.05, 0.06, 0.07), vec3(0.32, 0.24, 0.14), step(1.0 - lit_rooms, hash(id + 41.0)));
		vec3 room = average;
		float lit = 0.0;
		if (detail > 0.0 && window > 0.0) {
			vec3 view = normalize(local_view);
			vec3 ray = vec3(on_x ? view.z : view.x, view.y, -dot(view, local_normal));
			ray /= vec3(size, room_depth);
			vec3 inside_color = room_color(at, ray, id, lit);
			room = mix(average, inside_color, detail);
		}
		ALBEDO = mix(frame, vec3(0.02), window);
		// Rooms aren't lit by the sun on the outside wall, so they carry their own light.
		EMISSION = room * window * 0.55;
		ROUGHNESS = mix(0.85, 0.06, window);
		SPECULAR = mix(0.3, 0.7, window);
	}
}
