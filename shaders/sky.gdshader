shader_type sky;
// Daytime sky for the track: blue gradient, soft procedural clouds and a sun disc.
// Rayleigh + Mie scattering adds a warm horizon glow and a brighter sun halo so the
// track reads more atmospheric. Still cheap enough for mobile (a few noise octaves
// per sky pixel, no textures).

uniform vec3 sky_top : source_color = vec3(0.16, 0.38, 0.76);
uniform vec3 sky_horizon : source_color = vec3(0.70, 0.82, 0.95);
uniform vec3 ground_color : source_color = vec3(0.26, 0.29, 0.31);
uniform vec3 cloud_color : source_color = vec3(1.0, 0.99, 0.97);
uniform vec3 sun_glow_color : source_color = vec3(1.0, 0.82, 0.55);
uniform float cloud_cover : hint_range(0.0, 1.0) = 0.42;
uniform float cloud_scale = 0.55;
uniform float cloud_speed = 0.003;

float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float noise2(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float a = hash21(i);
	float b = hash21(i + vec2(1.0, 0.0));
	float c = hash21(i + vec2(0.0, 1.0));
	float d = hash21(i + vec2(1.0, 1.0));
	return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

float fbm(vec2 p) {
    float v = 0.0;
    float amp = 0.5;
    // 6 octaves: base shape + fine detail in a single pass (was 2×5 = 10 noise evals).
    for (int i = 0; i < 6; i++) {
        v += amp * noise2(p);
        p = p * 2.03 + vec2(17.1, 9.7);
        amp *= 0.5;
    }
    return v;
}

void sky() {
	vec3 dir = normalize(EYEDIR);
	float h = clamp(dir.y, 0.0, 1.0);
	// Base blue gradient, slightly richer toward the zenith.
	vec3 col = mix(sky_horizon, sky_top, pow(h, 0.55));
	// Warm horizon glow (Rayleigh-style): the band near dir.y = 0 picks up a warm tint.
	float horizon_band = pow(1.0 - h, 6.0);
	col += vec3(0.09, 0.05, 0.02) * horizon_band;
	if (dir.y > 0.015) {
		vec2 uv = dir.xz / (dir.y + 0.16) * cloud_scale + vec2(TIME * cloud_speed, TIME * cloud_speed * 0.4);
		float n = fbm(uv);
		// Fine cloud detail derived from the same fbm field (cheaper than a second fbm pass).
		float detail = noise2(uv * 2.7 + vec2(4.0, 1.0));
		float c = smoothstep(cloud_cover, cloud_cover + 0.28, n * 0.75 + detail * 0.25);
		float fade = smoothstep(0.015, 0.22, dir.y);
		// slightly darker cloud bottoms
		vec3 cc = mix(cloud_color * 0.82, cloud_color, smoothstep(0.45, 0.85, n));
		col = mix(col, cc, c * fade * 0.9);
	}
	if (dir.y < 0.0) {
		col = mix(sky_horizon, ground_color, clamp(-dir.y * 5.0, 0.0, 1.0));
	}
	if (LIGHT0_ENABLED) {
		float d = max(dot(dir, normalize(LIGHT0_DIRECTION)), 0.0);
		// Soft warm Mie halo around the sun, plus the tight core disc.
		col += sun_glow_color * pow(d, 6.0) * 0.18;
		col += LIGHT0_COLOR * (pow(d, 900.0) * 2.0 + pow(d, 24.0) * 0.16);
	}
	COLOR = col;
}
