#version 440
// Living wallpaper, pass 1: the slow, soft fields of the weather, rendered
// at half resolution into a texture that living.frag samples.
//
//   r  open sky: cloud-deck noise; elsewhere: cloud-shadow noise on the
//      ground. living.frag tells the two apart with its own sky mask.
//   g  fog banks: density noise drifting over the city
//   b  ground detail: where puddles form and snow drifts
//   a  sun rays: how much open, bright sky the line to the sun crosses
//
// Everything here is smooth at a scale of tens of pixels, so a quarter of
// the pixels costs nothing visible and keeps the full-resolution pass small
// enough for the GPU to run it at full width.
//
// Rebuild after editing:  /usr/lib/qt6/bin/qsb --qt6 -o atmos.frag.qsb atmos.frag

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    float aspect;
    float blend;
    float cover;       // how much of the sky the cloud deck takes, 0..1
    float raysOn;      // 0 skips the ray march entirely
    vec2 uvScale;
    vec2 uvOffset;
    vec2 drift;        // integrated wind travel (wraps at 1024)
    vec2 sun;          // screen uv
    vec4 ground;       // ground plane: inverse depth per image row (scene.json)
};

layout(binding = 1) uniform sampler2D scene;
layout(binding = 2) uniform sampler2D lightCur;
layout(binding = 3) uniform sampler2D lightNext;

float hash12(vec2 p) {
    vec3 p3 = fract(vec3(p.xyx) * 0.1031);
    p3 += dot(p3, p3.yzx + 33.33);
    return fract((p3.x + p3.y) * p3.z);
}

// Repeats every 256 units, so the wrapped wind travel never shows a seam.
float vnoise(vec2 p) {
    vec2 i = floor(p);
    vec2 f = fract(p);
    vec2 u = f * f * (3.0 - 2.0 * f);
    float a = hash12(mod(i, 256.0));
    float b = hash12(mod(i + vec2(1.0, 0.0), 256.0));
    float c = hash12(mod(i + vec2(0.0, 1.0), 256.0));
    float d = hash12(mod(i + vec2(1.0, 1.0), 256.0));
    return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

float fbm(vec2 p, int octaves) {
    float s = 0.0, a = 0.5, n = 0.0;
    for (int i = 0; i < 5; i++) {
        if (i >= octaves) break;
        s += a * vnoise(p);
        n += a;
        p = p * 2.0 + vec2(17.31, 9.17);
        a *= 0.5;
    }
    return s / n;
}

float invDepth(float code) { return (exp2(code * 7.6511) - 1.0) / 200.0; }

float ambientLuma(vec2 tuv) {
    vec2 q = vec2(0.5 + clamp(tuv.x, 0.002, 0.998) * 0.5, clamp(tuv.y, 0.002, 0.998));
    vec3 a = textureLod(lightCur, q, 0.0).rgb;
    if (blend > 0.0) a = mix(a, textureLod(lightNext, q, 0.0).rgb, blend);
    return dot(a, vec3(0.299, 0.587, 0.114));
}

void main() {
    vec2 uv = qt_TexCoord0;
    vec2 tuv = uvOffset + uv * uvScale;
    float code = textureLod(scene, tuv, 0.0).r;
    float sky = 1.0 - smoothstep(0.012, 0.05, code);
    float dist = min(1.0 / max(invDepth(code), 0.002), 400.0);
    float distG = 1.0 / max(ground.x + ground.y * tuv.y + ground.z * tuv.y * tuv.y, 0.012);
    vec2 gp = vec2((uv.x - 0.5) * aspect * dist, dist);
    vec2 gq = vec2((uv.x - 0.5) * aspect * distG, distG);

    // Cloud deck on a ceiling plane (coordinates stretch toward the horizon),
    // or the same clouds' shadows sliding over the ground.
    float r = 0.5;
    if (sky > 0.5) {
        if (cover > 0.02) {
            // A point `above` the horizon line looks at the ceiling a
            // distance ~1/above away, so both coordinates scale by 1/above:
            // distant clouds come out wide and flat, overhead ones round.
            float above = max(0.205 - uv.y, 0.02);
            vec2 cq = vec2((uv.x - 0.5) * aspect, 1.0) * 0.2 / above + drift * 0.25;
            r = fbm(cq * vec2(1.0, 1.4), 5);
        }
    } else if (cover > 0.02) {
        r = fbm(gq * vec2(0.09, 0.07) + drift * 0.5, 4);
    }

    float bank = fbm(gp * vec2(0.18, 0.07) + drift * vec2(0.5, 0.25), 4);
    float detail = fbm(gq * 2.5, 3);

    // Sun rays: march toward the sun through the open-sky mask, weighted by
    // how bright the sky is there (the ambient map is blurred: soft shafts).
    float rays = 0.0;
    if (raysOn > 0.0) {
        vec2 toSun = sun - uv;
        float jitter = hash12(uv * 913.0);
        for (int k = 0; k < 16; k++) {
            vec2 st = uvOffset + (uv + toSun * ((float(k) + jitter) / 16.0)) * uvScale;
            float open = 1.0 - smoothstep(0.012, 0.05, textureLod(scene, st, 0.0).r);
            rays += open * ambientLuma(st);
        }
        rays /= 16.0;
    }

    fragColor = vec4(r, bank, detail, rays);
}
