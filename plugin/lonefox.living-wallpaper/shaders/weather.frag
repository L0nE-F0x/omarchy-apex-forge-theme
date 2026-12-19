#version 440
// Living wallpaper, pass 3: what falls through the air — rain in sheets
// sorted by distance, the veil of far rain, splashes on the roofs, snow, and
// the lightning channel. Drawn over pass 2 (premultiplied "over"), and only
// while something is falling or flashing: Panel.qml hides it otherwise, so
// fair weather costs nothing here.
//
// Shares its maps and most uniforms with living.frag; see there.
//
// Rebuild after editing:  /usr/lib/qt6/bin/qsb --qt6 -o weather.frag.qsb weather.frag

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    float time;
    float aspect;
    float blend;
    float rain;
    float snow;
    float fog;
    float storm;
    float gust;
    float lightning;
    float boltDepth;
    float daylight;
    float weatherGain;
    float cursorOn;
    vec2 uvScale;
    vec2 uvOffset;
    vec2 cursor;
    vec2 wind;
    vec4 ground;
    vec4 bolt;
    vec4 glowColor;
};

layout(binding = 1) uniform sampler2D lightCur;
layout(binding = 2) uniform sampler2D lightNext;
layout(binding = 3) uniform sampler2D scene;
layout(binding = 4) uniform sampler2D atmos;

// ------------------------------------------------------------------ noise

float hash12(vec2 p) {
    vec3 p3 = fract(vec3(p.xyx) * 0.1031);
    p3 += dot(p3, p3.yzx + 33.33);
    return fract((p3.x + p3.y) * p3.z);
}

vec2 hash22(vec2 p) {
    vec3 p3 = fract(vec3(p.xyx) * vec3(0.1031, 0.1030, 0.0973));
    p3 += dot(p3, p3.yzx + 33.33);
    return fract((p3.xx + p3.yz) * p3.zy);
}

float vnoise(vec2 p) {
    vec2 i = floor(p);
    vec2 f = fract(p);
    vec2 u = f * f * (3.0 - 2.0 * f);
    float a = hash12(i);
    float b = hash12(i + vec2(1.0, 0.0));
    float c = hash12(i + vec2(0.0, 1.0));
    float d = hash12(i + vec2(1.0, 1.0));
    return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

// Linear-interpolated value noise: straight runs with sharp kinks, which is
// what a lightning channel looks like.
float lnoise(float x, float seed) {
    float i = floor(x);
    return mix(hash12(vec2(i, seed)), hash12(vec2(i + 1.0, seed)), fract(x));
}

float luma(vec3 c) { return dot(c, vec3(0.299, 0.587, 0.114)); }

vec2 toAspect(vec2 v) { return v * vec2(aspect, 1.0); }

float invDepth(float code) { return (exp2(code * 7.6511) - 1.0) / 200.0; }

vec3 lightHalf(vec2 tuv, float side) {
    vec2 q = vec2(side + clamp(tuv.x, 0.002, 0.998) * 0.5, clamp(tuv.y, 0.002, 0.998));
    vec3 a = textureLod(lightCur, q, 0.0).rgb;
    return blend > 0.0 ? mix(a, textureLod(lightNext, q, 0.0).rgb, blend) : a;
}

// One sheet of falling streaks at a single distance. q = screen position
// (x scaled by aspect) sheared along the fall line; returns coverage.
float rainLayer(vec2 q, float cellW, float spacing, float len, float speed,
                float width, float density, float seed, float pix) {
    float col = floor(q.x / cellW);
    vec2 cr = hash22(vec2(col, seed));
    float yy = (q.y - time * speed * (0.85 + 0.3 * cr.x)) / spacing + cr.y * 17.0;
    float seg = floor(yy);
    vec2 sr = hash22(vec2(col * 1.37 + seg * 0.71, seed + 3.1));
    if (sr.x > density) return 0.0;
    float lenN = len / spacing;
    float head = 1.0 - (1.0 - lenN) * fract(sr.x * 7.31 + sr.y * 3.7);
    float t = (fract(yy) - (head - lenN)) / lenN;          // 0 tail .. 1 head
    if (t < 0.0 || t > 1.0) return 0.0;
    float xc = (col + 0.15 + 0.7 * sr.y) * cellW;
    float w = max(width, pix);
    float across = 1.0 - smoothstep(0.0, w, abs(q.x - xc));
    float along = smoothstep(0.0, 0.85, t) * (1.0 - smoothstep(0.93, 1.0, t));
    return across * along * (width / w);
}

// Drops landing on roofs and roads: a bright fleck that spreads into a ring.
// g = ground-plane position in drop cells.
float splashes(vec2 g, float rate) {
    vec2 id = floor(g);
    vec2 r = hash22(id);
    float cyc = time * (1.3 + r.x) + r.y * 7.0;
    float life = fract(cyc);
    vec2 h = hash22(id + floor(cyc) * 1.91);
    if (h.x > rate) return 0.0;
    vec2 c = (vec2(h.y, fract(h.x * 13.7)) - 0.5) * 0.5;
    vec2 f = fract(g) - 0.5;
    float d = length(f - c);
    float ring = exp(-pow((d - life * 0.22) / 0.055, 2.0)) * (1.0 - life) * 0.55;
    float fleck = exp(-d * d / 0.012) * (1.0 - smoothstep(0.0, 0.3, life));
    // A cell can only draw inside itself: fade before the edge, never clip.
    float edge = 1.0 - smoothstep(0.38, 0.5, max(abs(f.x), abs(f.y)));
    return (ring + fleck) * edge;
}

// Snowflakes at one distance: soft discs (big, blurred bokeh up close).
float snowLayer(vec2 p, float cell, float speed, float size, float sway,
                float density, float seed, float pix) {
    p.y -= time * speed;
    p.x += sin(p.y * 5.0 + seed * 3.0 + time * 0.7) * sway;
    vec2 g = p / cell;
    vec2 id = floor(g);
    vec2 r = hash22(id + seed);
    if (r.x > density) return 0.0;
    vec2 o = (hash22(id + seed + 5.17) - 0.5) * 0.55;
    vec2 wob = vec2(sin(time * (0.8 + r.y) + r.x * 40.0), cos(time * (0.6 + r.x) + r.y * 30.0)) * 0.12;
    float d = length(fract(g) - 0.5 - o - wob) * cell;
    float s = size * (0.55 + 0.9 * r.y);
    float soft = max(s * 0.55, pix);
    return (1.0 - smoothstep(s - soft, s + pix * 0.5, d)) * (0.65 + 0.35 * r.y);
}

// Lightning channel from the top of the frame to (end x, end y): a slow
// wander plus two scales of sharp kinks, pinned at both ends.
float boltX(float t, float seed) {
    float wander = (lnoise(t * 3.5, seed) - 0.5) * 0.06;
    float kinks = (lnoise(t * 16.0, seed + 1.0) - 0.5) * 0.032 + (lnoise(t * 55.0, seed + 2.0) - 0.5) * 0.011;
    return mix(bolt.x, bolt.y, t) + (wander + kinks) * sin(t * 3.14159);
}

// (core, glow) of the channel and a few forks.
vec2 boltShape(vec2 uv, float pix) {
    float yEnd = bolt.z;
    float seed = bolt.w;
    float t = clamp((uv.y + 0.02) / (yEnd + 0.02), 0.0, 1.0);
    float d = abs(uv.x - boltX(t, seed)) * aspect;
    // A white-hot core a couple of pixels wide, a tight glow, a faint halo.
    float core = exp(-d * d / (pix * pix * 1.6));
    float glow = exp(-d * d / 0.00003) * 0.30 + exp(-d * d / 0.0012) * 0.07;
    for (int i = 0; i < 3; i++) {
        float fi = float(i);
        vec2 r = hash22(vec2(seed, fi * 7.3));
        float t0 = 0.18 + 0.55 * r.x;
        float t1 = t0 + 0.12 + 0.22 * r.y;
        if (t < t0 || t > t1) continue;
        float u = (t - t0) / (t1 - t0);
        float side = r.x > 0.5 ? 1.0 : -1.0;
        float bx = boltX(t0, seed) + side * (t - t0) * (0.25 + 0.3 * r.y) * yEnd
                 + (lnoise(t * 45.0, seed + fi * 5.0) - 0.5) * 0.012 * u;
        float bd = abs(uv.x - bx) * aspect;
        float fade = (1.0 - u) * 0.6;
        core += exp(-bd * bd / (pix * pix * 1.0)) * fade;
        glow += exp(-bd * bd / 0.00002) * 0.18 * fade;
    }
    return vec2(core, glow);
}

// Premultiplied "over" of one sheet onto what is gathered so far.
void over(inout vec4 acc, vec3 c, float a) {
    a = clamp(a, 0.0, 1.0);
    acc = acc * (1.0 - a) + vec4(c * a, a);
}

void main() {
    vec2 uv = qt_TexCoord0;
    vec2 tuv = uvOffset + uv * uvScale;
    float pix = max(fwidth(uv.y), 1e-5);

    vec3 sc = textureLod(scene, tuv, 0.0).rgb;
    float dist = min(1.0 / max(invDepth(sc.r), 0.002), 400.0);
    float up = clamp(sc.b * 2.0, 0.0, 1.0);
    float water = clamp(sc.b * 2.0 - 1.0, 0.0, 1.0);
    float distG = 1.0 / max(ground.x + ground.y * tuv.y + ground.z * tuv.y * tuv.y, 0.012);
    vec2 gq = vec2((uv.x - 0.5) * aspect * distG, distG);

    float wg = weatherGain;
    float rainV = rain * wg;
    float snowV = snow * wg;
    float fogV = fog * wg;
    float night = 1.0 - smoothstep(0.15, 0.55, daylight);

    // Fog in front of a far sheet dims it (same terms as living.frag).
    float haze = fogV * 0.9 + rainV * 0.28 + snowV * 0.4 + storm * min(wg, 1.0) * 0.15;
    float fogAmt = 0.0;
    if (haze > 0.0 && dist > 1.6) {
        float bank = textureLod(atmos, uv, 0.0).g;
        float sub = clamp(1.0 - sc.g / (0.10 + 0.22 * fogV), 0.0, 1.0);
        float pooled = fogV * sub * sub * (0.4 + 1.2 * smoothstep(0.35, 0.75, bank)) * 0.32 * pow(min(dist, 60.0), 0.8);
        fogAmt = 1.0 - exp(-(0.04 * haze * (0.6 + 0.8 * bank) * min(dist, 70.0) + pooled));
    }
    float layerFog = 1.0 - fogAmt * 0.5;

    // Light a drop or a flake catches here. Drops refract light from all
    // around, so even away from a lamp they carry the city's general glow.
    vec3 city = lightHalf(tuv, 0.0);
    vec3 amb = lightHalf(tuv, 0.5);
    vec2 cp = toAspect(uv - cursor);
    vec3 catchL = city * 3.2 + mix(amb, vec3(luma(amb)), 0.65) * (0.35 + 0.75 * daylight)
                + glowColor.rgb * 0.07 * night
                + vec3(0.13, 0.135, 0.15) * (1.0 - 0.5 * daylight)
                + glowColor.rgb * exp(-dot(cp, cp) / 0.006) * 0.6 * cursorOn
                + vec3(0.75, 0.8, 1.0) * lightning * (0.25 + 0.75 * exp(-abs(uv.x - bolt.y) * aspect * 2.5));

    vec4 acc = vec4(0.0);

    if (rainV > 0.0) {
        float slant = clamp(wind.x * 0.45, -0.6, 0.6) * (1.0 + gust * 0.35 * sin(time * 0.9 + uv.y * 2.0));
        vec2 rq = toAspect(uv);
        rq.x -= rq.y * slant;
        // Gusts sweep through as denser sheets.
        float sheet = 0.55 + 0.45 * smoothstep(-0.4, 0.4, sin(rq.x * 4.0 + time * (0.6 + abs(wind.x)) + sin(time * 0.37) * 2.0));
        float dens = rainV * sheet;
        // Further out the drops are too fine to see one by one: the rain
        // hangs in front of the distant city as a moving, streaky veil.
        float far = smoothstep(6.0, 40.0, dist);
        if (far > 0.0) {
            float colId = floor(rq.x * 420.0);
            float streak = hash12(vec2(colId, floor(rq.y * 7.0 - time * 7.0 + hash12(vec2(colId, 3.0)) * 9.0)));
            float veil = smoothstep(0.55, 1.0, streak) * (0.6 + 0.4 * sin(rq.x * 37.0 + time * 1.3));
            // (thin over open sky: the rain stops at the cloud base)
            over(acc, catchL * 0.9, veil * far * rainV * 0.35 * (1.0 - 0.75 * (1.0 - smoothstep(0.012, 0.05, sc.r))));
        }
        // Far to near. Most of the rain hangs between the camera and the
        // nearest roof, so the near sheets cover everything; the far ones
        // only show where the city is behind them.
        if (dist > 3.5)
            over(acc, catchL, rainLayer(rq, 0.0052, 0.09, 0.023, 0.72, 0.0008, dens * 0.90, 5.0, pix) * smoothstep(3.5, 5.5, dist) * 0.65 * layerFog);
        if (dist > 1.6)
            over(acc, catchL * 1.05, rainLayer(rq, 0.010, 0.17, 0.042, 1.10, 0.0010, dens * 0.85, 4.0, pix) * smoothstep(1.6, 2.4, dist) * 0.65 * layerFog);
        // Splashes on roofs and roads, sized by distance (additive).
        float roof = up * (1.0 - water) * (1.0 - smoothstep(6.0, 14.0, distG));
        if (roof > 0.0)
            acc.rgb += catchL * splashes(gq * 30.0, 0.35 + 0.5 * rainV) * roof * min(rainV * 1.6, 1.0) * 0.9;
        over(acc, catchL * 1.1, rainLayer(rq, 0.019, 0.32, 0.080, 1.65, 0.0015, dens * 0.75, 3.0, pix) * 0.60);
        over(acc, catchL * 1.15, rainLayer(rq, 0.036, 0.62, 0.155, 2.4, 0.0025, dens * 0.60, 2.0, pix) * 0.50);
        over(acc, catchL * 1.2, rainLayer(rq, 0.070, 1.20, 0.30, 3.4, 0.0042, dens * 0.40, 1.0, pix) * 0.26);
    }

    if (snowV > 0.0) {
        vec2 sp = toAspect(uv);
        sp.x -= time * wind.x * 0.06;
        vec3 flake = catchL * 0.9 + vec3(0.62, 0.64, 0.68) * (0.45 + 0.55 * daylight);
        over(acc, flake * 0.9, snowLayer(sp * 1.11 + 0.9, 0.010, 0.030, 0.0012, 0.007, snowV * 0.75, 4.0, pix) * smoothstep(3.5, 5.5, dist) * 0.8 * layerFog);
        over(acc, flake * 0.95, snowLayer(sp * 1.07 + 0.6, 0.020, 0.040, 0.0022, 0.012, snowV * 0.70, 3.0, pix) * smoothstep(1.6, 2.4, dist) * 0.8 * layerFog);
        over(acc, flake, snowLayer(sp * 1.03 + 0.3, 0.042, 0.055, 0.0045, 0.020, snowV * 0.65, 2.0, pix) * 0.8);
        over(acc, flake * 1.05, snowLayer(sp, 0.10, 0.075, 0.0150, 0.030, snowV * 0.45, 1.0, pix) * 0.32);
    }

    // The lightning channel, hidden by whatever stands in front of the strike.
    if (lightning > 0.0 && bolt.z > 0.0 && uv.y < bolt.z + 0.02 && abs(uv.x - 0.5 * (bolt.x + bolt.y)) < 0.22) {
        vec2 b = boltShape(uv, pix);
        float behind = 1.0 - smoothstep(boltDepth - 0.015, boltDepth + 0.015, sc.r);
        acc.rgb += vec3(0.82, 0.88, 1.0) * (b.x * 2.6 + b.y * 1.2) * min(lightning * 1.5, 1.0) * behind;
    }

    fragColor = acc * qt_Opacity;
}
