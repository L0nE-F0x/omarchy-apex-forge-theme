#version 440
// Living wallpaper, pass 2: the wallpaper, re-lit and re-weathered.
//
// This layer draws the whole picture (alpha 1): the current wallpaper,
// graded and weathered, plus light along the parts that already glow. With
// every effect at rest it reproduces the wallpaper underneath exactly, so the
// stock omarchy.background surface below only shows during the overlay's
// fade-in after a wallpaper change.
//
// `emCur` / `emNext` are wallpapers pre-multiplied by a mask of what is
// already lit (bake.sh), so the energy effects only brighten circuit traces,
// window lights and the reactor, in their own colour. `scene` holds the
// shared geometry of the four wallpapers and `lightCur` / `lightNext` the
// light each one throws (bake-scene.py):
//   scene.r  depth code (0 = open sky; decode below)
//   scene.g  height above the ground, fraction of the camera's height
//   scene.b  surface: 0 wall, 0.5 roof / road, 1 water
//   light    left half = city light (blurred emission), right = ambient
// `atmos` is pass 1 (atmos.frag) at half resolution: cloud / cloud-shadow
// noise, fog banks, ground detail and sun rays; `lightTex` is light.frag,
// also at half resolution: the energy fronts, heartbeat, flaring lights,
// cursor and desktop events. Pass 3 (weather.frag) draws the rain, snow and
// lightning channel over this one.
//
// Every time-varying input is integrated in Service.qml (heartbeat and front
// phases, envelopes, wind travel, event ages), so changing tempo never makes
// anything jump.
//
// Rebuild after editing:  /usr/lib/qt6/bin/qsb --qt6 -o living.frag.qsb living.frag

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    float time;        // ambient clock, seconds (wraps hourly)
    float aspect;      // screen width / height
    float embers;      // strength from living.json x intensity
    float dim;         // brownouts x power (dims while locked), Service.qml
    float falter;      // low battery: 0..1
    float flare;       // notification flash envelope
    float rec;         // screen recording: 0..1
    float blend;       // time-of-day handover: 0..1
    float rain;        // weather, 0..1 each, already eased
    float snow;
    float fog;
    float clouds;
    float storm;
    float wet;         // surfaces: lags the rain, dries over minutes
    float snowCover;   // settled snow
    float lightning;   // flash envelope of the current strike's strokes
    float daylight;    // 0 night .. 1 midday, per wallpaper
    float sunPower;    // how much the sun / sunset glow throws rays
    float weatherGain; // user strength for all weather visuals
    vec2 core;         // reactor centre, screen uv
    vec2 uvScale;      // screen uv -> image uv (PreserveAspectCrop)
    vec2 uvOffset;
    vec2 sun;          // sun / sunset glow, screen uv
    vec4 ground;       // ground plane: inverse depth per image row (scene.json)
    vec4 bolt;         // lightning: top x, end x (the flash centres on it), end y, seed
    vec4 glowColor;    // halo + ember colour
    vec4 flareColor;
};

layout(binding = 1) uniform sampler2D emCur;
layout(binding = 2) uniform sampler2D emNext;
layout(binding = 3) uniform sampler2D wallNext;
layout(binding = 4) uniform sampler2D wallCur;
layout(binding = 5) uniform sampler2D lightCur;
layout(binding = 6) uniform sampler2D lightNext;
layout(binding = 7) uniform sampler2D scene;
layout(binding = 8) uniform sampler2D atmos;
layout(binding = 9) uniform sampler2D lightTex;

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

float luma(vec3 c) { return dot(c, vec3(0.299, 0.587, 0.114)); }

vec2 toAspect(vec2 v) { return v * vec2(aspect, 1.0); }

// ------------------------------------------------------------ scene maps

// Inverse depth, 1 at the nearest roof. bake-scene.py stores ln(1 + 200 n) / ln(201).
float invDepth(float code) { return (exp2(code * 7.6511) - 1.0) / 200.0; }

vec3 lightHalf(vec2 tuv, float side) {
    vec2 q = vec2(side + clamp(tuv.x, 0.002, 0.998) * 0.5, clamp(tuv.y, 0.002, 0.998));
    vec3 a = textureLod(lightCur, q, 0.0).rgb;
    return blend > 0.0 ? mix(a, textureLod(lightNext, q, 0.0).rgb, blend) : a;
}

// The city's own light (blurred emission) and the ambient colour around a point.
vec3 cityLight(vec2 tuv) { return lightHalf(tuv, 0.0); }
vec3 ambientLight(vec2 tuv) { return lightHalf(tuv, 0.5); }

// --------------------------------------------------------------- weather

// Raindrops on the river: expanding rings. Returns the surface tilt (for
// refraction) in xy and the crest brightness in z.
vec3 ripples(vec2 g, float rate) {
    vec3 acc = vec3(0.0);
    for (int i = 0; i < 2; i++) {
        vec2 gg = g + float(i) * vec2(0.5, 0.37);
        vec2 id = floor(gg);
        vec2 r = hash22(id + float(i) * 11.0);
        float cyc = time * (0.55 + 0.4 * r.x) + r.y * 5.0;
        float life = fract(cyc);
        vec2 h = hash22(id + floor(cyc) * 2.3 + float(i));
        if (h.x > rate) continue;
        vec2 c = (vec2(h.y, fract(h.x * 9.1)) - 0.5) * 0.3;
        vec2 f = fract(gg) - 0.5;
        vec2 d = f - c;
        float dist = length(d);
        float k = (dist - life * 0.30) / 0.05;
        float edge = 1.0 - smoothstep(0.36, 0.5, max(abs(f.x), abs(f.y)));
        float wave = sin(k * 3.0) * exp(-k * k) * (1.0 - life) * (1.0 - life) * edge;
        acc.xy += d / max(dist, 1e-4) * wave;
        acc.z += max(wave, 0.0);
    }
    return acc;
}

// ------------------------------------------------------------------ main

void main() {
    vec2 uv = qt_TexCoord0;
    vec2 tuv = uvOffset + uv * uvScale;
    float pix = max(fwidth(uv.y), 1e-5);

    vec3 sc = textureLod(scene, tuv, 0.0).rgb;
    float sky = 1.0 - smoothstep(0.012, 0.05, sc.r);
    float dist = min(1.0 / max(invDepth(sc.r), 0.002), 400.0);
    float height = sc.g;
    float up = clamp(sc.b * 2.0, 0.0, 1.0);
    float water = clamp(sc.b * 2.0 - 1.0, 0.0, 1.0);
    // Position on the fitted ground plane: x sideways, y away from the
    // camera, in units of the distance to the nearest roof. Smooth where the
    // depth channel steps, so small patterns keep their shape; foreshortening
    // comes free.
    float distG = 1.0 / max(ground.x + ground.y * tuv.y + ground.z * tuv.y * tuv.y, 0.012);
    vec2 gq = vec2((uv.x - 0.5) * aspect * distG, distG);
    float nearG = 1.0 - smoothstep(12.0, 20.0, distG);
    vec4 at = textureLod(atmos, uv, 0.0);

    float wg = weatherGain;
    float rainV = rain * wg;
    float snowV = snow * wg;
    float fogV = fog * wg;
    float cloudV = clouds * min(wg, 1.0);
    float stormV = storm * min(wg, 1.0);
    float wetV = wet * wg;

    // ------------------------------------------------- sample position

    // The light pass: the warp events push through the picture (rg), the
    // light along traces (b) and in the air (a).
    vec4 lt = textureLod(lightTex, uv, 0.0);
    vec2 warp = (lt.rg - 0.5) / 60.0;
    lt.zw *= vec2(8.0, 0.25);

    // The river is never still: a slow swell bends its reflections, and
    // rain stipples it with rings.
    vec3 rip = vec3(0.0);
    if (water > 0.0) {
        float swell = sin(gq.x * 9.0 + time * 0.8 + sin(gq.y * 4.0 + time * 0.3) * 1.5)
                    + sin(gq.y * 13.0 - time * 1.1 + gq.x * 3.0) * 0.6;
        warp.x += swell * 0.0006 * water * nearG;
        if (rainV > 0.0) {
            rip = ripples(gq * 14.0, 0.25 + 0.55 * rainV) * nearG;
            warp += rip.xy * vec2(0.0016, 0.0024) * water * min(rainV * 2.0, 1.0);
        }
    }

    vec2 suv = tuv + warp * uvScale;
    vec3 base = textureLod(wallCur, suv, 0.0).rgb;
    vec3 em = textureLod(emCur, suv, 0.0).rgb;
    if (blend > 0.0) {
        base = mix(base, textureLod(wallNext, suv, 0.0).rgb, blend);
        em = mix(em, textureLod(emNext, suv, 0.0).rgb, blend);
    }
    vec3 city = cityLight(tuv);
    vec3 amb = ambientLight(tuv);
    // How much of this pixel is the painting's own light (the bake mask).
    float litMask = clamp(luma(em) / max(luma(base), 0.02), 0.0, 1.0);

    // Daylight fades out what only makes sense at night, and back.
    float night = 1.0 - smoothstep(0.15, 0.55, daylight);

    // Haze grows with distance; true fog also pools near the ground, so the
    // towers rise out of it. Both drift with the wind (atmos.g).
    float fogAmt = 0.0;
    float haze = fogV * 0.9 + rainV * 0.28 + snowV * 0.4 + stormV * 0.15;
    if (haze > 0.0) {
        float bank = at.g;
        float sigmaD = 0.04 * haze * (0.6 + 0.8 * bank);
        float layer = 0.10 + 0.22 * fogV;
        float sub = clamp(1.0 - height / layer, 0.0, 1.0);
        float pooled = fogV * sub * sub * (0.4 + 1.2 * smoothstep(0.35, 0.75, bank)) * 0.32 * pow(min(dist, 60.0), 0.8);
        fogAmt = 1.0 - exp(-(sigmaD * min(dist, 70.0) + pooled));
    }

    // ------------------------------------------------------- living light

    // The light pass (light.frag, half resolution) says how much light runs
    // along the lit traces here and how much hangs in the air; the emission
    // map, sampled at full resolution, keeps it as sharp as the traces.
    vec3 emT = em * vec3(1.0, 1.0 - falter * 0.45, 1.0 - falter * 0.6);
    vec2 p = toAspect(uv - core);
    float d = length(p);

    // Embers rising, gathered around the reactor; rain and snow damp them.
    float sparks = 0.0;
    if (embers > 0.0 && uv.y > 0.18) {
        for (int i = 0; i < 3; i++) {
            float fl = float(i);
            vec2 e = toAspect(uv);
            e.y += time * (0.020 + fl * 0.008);
            e.x += sin(e.y * 9.0 + fl * 2.0 + time * 0.3) * 0.006;
            e *= 26.0 + fl * 13.0;
            vec2 id = floor(e);
            vec2 he = hash22(id + fl * 17.0);
            if (he.x > 0.935) {
                vec2 pos = vec2(he.y, fract(he.x * 41.3)) - 0.5;
                float dd = length(fract(e) - 0.5 - pos * 0.6);
                float life = 0.5 + 0.5 * sin(time * (1.5 + he.x * 3.0) + he.x * 90.0);
                sparks += (1.0 - smoothstep(0.0, 0.075 - fl * 0.015, dd)) * life * (1.0 - fl * 0.25);
            }
        }
        sparks *= smoothstep(0.18, 0.62, uv.y) * (0.3 + 0.9 * exp(-d * 2.2)) * (1.0 - 0.85 * max(rainV, snowV));
    }

    vec3 haloCol = mix(glowColor.rgb, vec3(1.0, 0.2, 0.25), rec);
    vec3 traces = emT * lt.z;
    vec3 air = haloCol * lt.w + glowColor.rgb * sparks * embers * 0.9;
    // Fog swallows the traces' own light but spreads its halo; brownouts
    // and the lock dim all of it (dim, from Service.qml).
    vec3 light = (traces * (1.0 - fogAmt * 0.75) + air * (1.0 + fogAmt * 1.5)) * dim;

    // Notification flash: the reactor flares in that colour.
    light += flareColor.rgb * flare * (exp(-d * d / 0.02) * 0.35
           + max(em.r, max(em.g, em.b)) * 2.5 * (1.0 - smoothstep(0.0, 0.35, d)));


    // ------------------------------------------------------------ sky

    float cover = clamp(max(cloudV, max(rainV * 0.95, max(snowV * 0.95, stormV))), 0.0, 1.0);
    float cloudDens = 0.0;
    float cloudN = at.r;
    if (sky > 0.0 && cover > 0.02) {
        cloudDens = smoothstep(mix(0.70, 0.22, cover), mix(0.92, 0.62, cover), cloudN);
        // Overcast closes the gaps but keeps the texture.
        cloudDens = mix(cloudDens, 1.0, smoothstep(0.7, 1.0, cover) * 0.85);
        // Toward the horizon the deck is seen edge-on: its texture flattens
        // into an even band instead of streaking.
        float edgeOn = smoothstep(0.09, 0.165, uv.y);
        cloudDens = mix(cloudDens, cover * 0.85, edgeOn * 0.8);
        float thick = mix(smoothstep(0.35, 0.8, cloudN), 0.5, edgeOn);
        vec3 skyAmb = ambientLight(vec2(tuv.x, 0.06));
        // Sunlit tops stay bright; the rain and the storm darken the base.
        vec3 dayCloud = mix(vec3(0.97, 0.97, 0.98), mix(skyAmb, vec3(luma(skyAmb)), 0.5), 0.15) * mix(1.0, 0.84, thick);
        dayCloud = mix(dayCloud, vec3(0.40, 0.43, 0.48) * mix(1.12, 0.78, thick), max(rainV, stormV) * 0.85);
        // At night the cloud base only shows by the city's light from below:
        // most near the horizon, most under thick cloud.
        float low = smoothstep(0.0, 0.17, uv.y);
        vec3 nightCloud = vec3(0.026, 0.028, 0.036) * (0.8 + 0.5 * thick)
                        + glowColor.rgb * (0.08 + 0.16 * night) * (0.12 + 0.88 * low * low) * (0.45 + 0.9 * thick);
        vec3 cloudCol = mix(nightCloud, dayCloud, daylight);
        // Tinted by the painted sky at dawn and dusk.
        cloudCol = mix(cloudCol, cloudCol * (skyAmb / max(luma(skyAmb), 0.05)), 0.35 * (1.0 - abs(daylight * 2.0 - 1.0)));
        cloudCol *= 1.0 - stormV * 0.45;
        base = mix(base, cloudCol, cloudDens * sky);
    }

    // Clear nights: twinkling stars, now and then a meteor.
    float clearSky = (1.0 - smoothstep(0.15, 0.6, cover)) * (1.0 - smoothstep(0.1, 0.5, fogV));
    if (sky > 0.0 && night > 0.0 && clearSky > 0.0) {
        vec2 sp = toAspect(uv) * 150.0;
        vec2 id = floor(sp);
        vec2 hs = hash22(id);
        float stars = 0.0;
        if (hs.x > 0.982) {
            vec2 o = (vec2(hs.y, fract(hs.x * 31.7)) - 0.5) * 0.6;
            float d = length(fract(sp) - 0.5 - o);
            float tw = 0.55 + 0.45 * sin(time * (0.7 + 2.5 * hs.y) + hs.x * 80.0);
            stars = exp(-d * d / 0.012) * tw * (0.3 + 0.7 * (hs.x - 0.982) / 0.018);
        }
        // Meteor: at most one per 45 s window, ~half the windows.
        float slot = floor(time / 45.0);
        vec2 mr = hash22(vec2(slot, 4.2));
        float mt = time - slot * 45.0 - mr.x * 38.0;
        float meteor = 0.0;
        if (mr.y < 0.55 && mt > 0.0 && mt < 0.9) {
            vec2 m1 = hash22(vec2(slot, 1.3));
            vec2 m2 = hash22(vec2(slot, 5.1));
            vec2 m0 = vec2(0.12 + 0.76 * m1.x, 0.015 + 0.06 * m1.y);
            float ang = 0.35 + 0.3 * m2.x;
            vec2 v = vec2(m2.y > 0.5 ? cos(ang) : -cos(ang), sin(ang)) * 0.28;
            vec2 headP = m0 + v * mt;
            vec2 pa = toAspect(uv - (headP - v * 0.22));
            vec2 ba = toAspect(v * 0.22);
            float hh = clamp(dot(pa, ba) / dot(ba, ba), 0.0, 1.0);
            float sd = length(pa - ba * hh);
            meteor = exp(-sd * sd / (pix * pix * 1.8)) * hh * hh * sin(mt / 0.9 * 3.14159) * 1.3;
        }
        base += vec3(0.85, 0.9, 1.0) * (stars + meteor) * clearSky * night * sky * (1.0 - cloudDens);
    }

    // ------------------------------------------------------- the city

    // Gloom: overcast, rain and storm flatten and cool the unlit paint; the
    // lit parts (traces, windows) keep their colour.
    float gloom = clamp(max(max(cloudV - 0.45, 0.0) * 1.3, max(rainV * 0.8, max(stormV, snowV * 0.45))), 0.0, 1.0) * (1.0 - sky * cloudDens);
    if (gloom > 0.0) {
        vec3 g = mix(base, vec3(luma(base)), gloom * 0.5);
        g *= 1.0 - gloom * (0.10 + 0.32 * daylight);
        g *= mix(vec3(1.0), vec3(0.90, 0.95, 1.06), gloom);
        base = mix(g, base, litMask * (1.0 - sky));
    }

    // Cloud shadows sliding over the city on broken-cloud days.
    float broken = smoothstep(0.1, 0.35, cloudV) * (1.0 - smoothstep(0.7, 0.95, cloudV)) * (1.0 - rainV);
    if (broken > 0.0 && daylight > 0.0) {
        float sh = smoothstep(0.45, 0.7, cloudN);
        base *= 1.0 - sh * 0.38 * broken * daylight * (1.0 - sky) * (1.0 - litMask * 0.7)
              * (1.0 - smoothstep(25.0, 45.0, distG));
    }

    // Snow settling on everything that faces up (not the river).
    if (snowCover > 0.0 && up > 0.0) {
        float drifts = smoothstep(0.25, 0.65, at.b + snowCover * 0.5 - 0.25);
        vec3 snowCol = mix(vec3(0.30, 0.31, 0.35) + city * 2.0, vec3(0.92, 0.94, 0.98), daylight) * (0.85 + 0.15 * luma(amb));
        base = mix(base, snowCol, snowCover * up * (1.0 - water) * drifts * 0.85 * (1.0 - litMask * 0.8));
    }

    // Wet streets: darker, and every light smeared into a reflection on the
    // ground in front of it. Puddles hold the sky.
    if (wetV > 0.0 && up > 0.0) {
        float wetHere = wetV * up * (1.0 - water);
        base *= 1.0 - wetHere * 0.18 * (1.0 - litMask);
        float jit = sin(gq.x * 60.0 + time * 2.3) * sin(gq.x * 23.0 - time * 1.7) * 0.002;
        vec3 refl = vec3(0.0);
        for (int k = 1; k <= 4; k++) {
            float fk = float(k);
            vec2 o = vec2(jit * fk, -0.011 * fk * (1.0 + 0.4 * fk));
            refl += cityLight(tuv + o * uvScale) * exp(-fk * 0.38);
        }
        float puddle = smoothstep(0.55, 0.75, at.b) * nearG;
        float fres = smoothstep(1.5, 12.0, dist);
        base += refl * 1.25 * wetHere * (0.55 + 0.9 * puddle) * (0.4 + 0.6 * fres);
        vec3 skyRefl = ambientLight(vec2(tuv.x, 0.08)) * (0.25 + 0.75 * daylight);
        base = mix(base, skyRefl, wetHere * puddle * fres * 0.22);
    }

    // The river: glints under a clear sun, ring crests in the rain.
    if (water > 0.0) {
        if (daylight > 0.3 && cover < 0.6) {
            vec2 wq = gq * vec2(30.0, 45.0) + vec2(0.0, time * 0.6);
            vec2 id = floor(wq);
            vec2 hg = hash22(id);
            float glint = 0.0;
            if (hg.x > 0.93) {
                float d = length(fract(wq) - 0.5 - (vec2(hg.y, fract(hg.x * 17.3)) - 0.5) * 0.5);
                glint = exp(-d * d / 0.01) * pow(max(sin(time * (2.0 + 4.0 * hg.y) + hg.x * 50.0), 0.0), 6.0);
            }
            base += vec3(1.0, 0.98, 0.92) * glint * water * nearG * (daylight - 0.3) * (1.0 - cover) * 1.6;
        }
        base += (city * 1.2 + amb * 0.25 * daylight + vec3(0.03)) * rip.z * water * min(rainV * 2.0, 1.0);
    }

    // ------------------------------------------------------- the air

    // Fog: the colour of the horizon by day, of the city's light by night.
    if (haze > 0.0) {
        // Over the sky the haze thickens toward the horizon, where the line
        // of sight is longest, until it meets the hazed mountains.
        float skyFog = clamp(haze * 0.85 * (0.45 + 1.4 * smoothstep(0.0, 0.16, uv.y)), 0.0, 0.92);
        float fa = mix(fogAmt, skyFog, sky);
        vec3 horizonAmb = ambientLight(vec2(tuv.x, 0.19));
        vec3 dayFog = mix(horizonAmb, vec3(luma(horizonAmb)), 0.45) * 1.06;
        vec3 nightFog = vec3(0.055, 0.058, 0.068) + glowColor.rgb * 0.05 * (1.0 - uv.y);
        vec3 fogCol = mix(nightFog, dayFog, daylight) + mix(city, vec3(luma(city)), 0.25) * (0.75 + 0.9 * night);
        base = mix(base, fogCol, fa);
    }

    // Sun rays through the haze, shadowed by mountains and towers (atmos.a).
    // The air in front of a surface is what scatters them, so they build up
    // over the far city and the sky and stay off the near roofs.
    float hazeR = clamp(haze * 1.2 + cover * 0.2, 0.0, 1.0);
    if (sunPower > 0.0 && hazeR > 0.02) {
        float air = mix(1.0 - exp(-0.05 * min(dist, 70.0)), 1.0, sky);
        float falloff = exp(-length(toAspect(sun - uv)) * 3.2);
        vec3 sunCol = ambientLight(uvOffset + sun * uvScale) * vec3(1.05, 0.95, 0.8);
        base += sunCol * at.a * falloff * air * sunPower * hazeR * 0.75;
    }

    vec3 col = base + light;

    // ------------------------------------------------------- lightning

    // The flash: clouds near the strike light up from inside, the city is
    // lit from above. The channel itself is drawn by weather.frag.
    if (lightning > 0.0) {
        float nearX = exp(-abs(uv.x - bolt.y) * aspect * 3.5);
        float lit = cloudDens * sky * (0.3 + 0.9 * smoothstep(0.3, 0.75, cloudN));
        col += vec3(0.82, 0.88, 1.0) * lightning * lit * (0.05 + 0.5 * nearX);
        col += col * lightning * (0.12 + 0.35 * nearX) * (0.35 + 0.65 * (1.0 - smoothstep(0.1, 0.8, uv.y)));
        col += vec3(0.5, 0.55, 0.7) * lightning * 0.025;
    }

    fragColor = vec4(col * qt_Opacity, qt_Opacity);
}
