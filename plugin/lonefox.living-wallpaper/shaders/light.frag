#version 440
// Living wallpaper, light pass: everything that lights the painting's own
// glowing parts, at half resolution — energy fronts, the reactor's
// heartbeat, flaring lights, the cursor, and desktop events (shockwaves,
// window packets, surges) with the ripple they push through the picture.
// living.frag multiplies the result by the full-resolution emission map, so
// the light stays as sharp as the traces it runs along while this pass,
// soft by nature, costs a quarter of the pixels.
//
//   rg  warp of the sample position, screen uv: 0.5 + warp * 60
//   b   light along lit traces / 8   (multiplies emission)
//   a   light in the air / 0.25      (multiplies the halo colour)
//
// Rebuild after editing:  /usr/lib/qt6/bin/qsb --qt6 -o light.frag.qsb light.frag

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    float time;        // ambient clock, seconds (wraps hourly)
    float aspect;
    float pulse;       // strengths from living.json x intensity
    float breath;
    float twinkle;
    float flowPhase;   // integrated travel of the energy fronts
    float inward;      // 0 = fronts flow out, 1 = in (charging)
    float beat;        // music beat envelope
    float level;       // music loudness
    float heart;       // heartbeat envelope incl. flicker (Service.qml)
    float rec;         // screen recording: 0..1
    float cursorOn;
    vec2 core;         // reactor centre, screen uv
    vec2 cursor;
    vec4 ev0;          // events: (x, y, age s, kind), packed from ev0
    vec4 ev1;
    vec4 ev2;
    vec4 ev3;
    vec4 ev4;
    vec4 ev5;
    vec4 ev6;
    vec4 ev7;
    vec4 evs0;         // event strengths 0..3
    vec4 evs1;         // event strengths 4..7
};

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

vec2 toAspect(vec2 v) { return v * vec2(aspect, 1.0); }

// ---------------------------------------------------------------- events

// One event's light. x = light along lit traces (multiplies emission),
// y = free light in the air (multiplies glowColor).
//   kind 1  shockwave from (x, y)          workspace switch, click, notification
//   kind 2  packet reactor -> (x, y)       window opened there
//   kind 3  packet (x, y) -> reactor       window closed there, lightning caught
//   kind 4  surge from the reactor         login, unlock, lightning on the reactor
vec2 eventLight(vec4 ev, float s, vec2 uv) {
    float kind = ev.w;
    float age = ev.z;

    if (kind < 1.5) {
        float dur = 2.6;
        if (age > dur) return vec2(0.0);
        float dist = length(toAspect(uv - ev.xy));
        float k = (dist - age * 0.55) / 0.035;
        float ring = exp(-k * k) * pow(1.0 - age / dur, 2.0);
        return vec2(ring * 3.2, ring * 0.035) * s;
    }

    if (kind < 3.5) {
        float dur = 1.5;
        if (age > dur + 0.8) return vec2(0.0);
        vec2 a = kind < 2.5 ? core : ev.xy;
        vec2 b = kind < 2.5 ? ev.xy : core;
        float tt = clamp(age / dur, 0.0, 1.0);
        tt = tt * tt * (3.0 - 2.0 * tt);
        vec2 head = mix(a, b, tt);
        vec2 pa = toAspect(uv - a);
        vec2 ba = toAspect(head - a);
        float h = clamp(dot(pa, ba) / max(dot(ba, ba), 1e-5), 0.0, 1.0);
        float sd = length(pa - ba * h);
        float fade = 1.0 - smoothstep(dur - 0.2, dur + 0.8, age);
        float trail = exp(-sd * sd / 0.0016) * h * h * fade;
        float hd = length(toAspect(uv - head));
        float live = age < dur ? 1.0 : 0.0;
        float blob = exp(-hd * hd / 0.004) * live;
        float arr = max(age - dur, 0.0);
        float bk = (length(toAspect(uv - b)) - arr * 0.35) / 0.03;
        float burst = age > dur ? exp(-bk * bk) * (1.0 - arr / 0.8) : 0.0;
        return vec2(blob * 3.0 + trail * 1.2 + burst * 2.5, blob * 0.08 + burst * 0.02) * s;
    }

    float dur = 4.0;
    if (age > dur) return vec2(0.0);
    float dist = length(toAspect(uv - core));
    float k = (dist - age * 0.5) / 0.09;
    float ring = exp(-k * k) * (1.0 - age / dur);
    float glow = exp(-age * 1.2);
    return vec2(ring * 5.0 + glow * 1.4, ring * 0.05 + glow * 0.1 * exp(-dist * dist / 0.03)) * s;
}

// Shockwaves and surges also bend the picture a little as they pass, like
// heat over a road: a radial push on the sample position, screen uv.
vec2 eventWarp(vec4 ev, float s, vec2 uv) {
    float kind = ev.w;
    if (kind > 1.5 && kind < 3.5) return vec2(0.0);
    float age = ev.z;
    float dur = kind < 1.5 ? 1.6 : 2.4;
    if (age > dur) return vec2(0.0);
    vec2 c = kind < 1.5 ? ev.xy : core;
    vec2 d = toAspect(uv - c);
    float dist = length(d);
    float k = (dist - age * (kind < 1.5 ? 0.55 : 0.5)) / 0.03;
    float w = k * exp(-k * k) * pow(1.0 - age / dur, 2.0);
    return d / max(dist, 1e-4) * w * 0.0035 * s / vec2(aspect, 1.0);
}

// Both of one event's effects at once: warp (xy) and light (zw).
// An empty slot (kind 0) costs one uniform branch.
vec4 eventFx(vec4 ev, float s, vec2 uv) {
    if (ev.w < 0.5 || s <= 0.0) return vec4(0.0);
    return vec4(eventWarp(ev, s, uv), eventLight(ev, s, uv));
}

void main() {
    vec2 uv = qt_TexCoord0;
    vec2 p = toAspect(uv - core);
    float d = length(p);
    vec2 dir = p / max(d, 1e-4);

    // Energy fronts. Each is a comet — bright edge, tail behind it — and the
    // tail flips side when the flow reverses. Angular noise (on the direction
    // vector, so it has no seam) decides which traces fire on each front.
    float wobble = (vnoise(dir * 1.7 + time * 0.07) - 0.5) * 0.05;
    float phase = (d + wobble) * 3.2 - flowPhase;
    float fo = fract(phase);
    float fi = 1.0 - fo;
    float outF = pow(fo, 9.0) * (1.0 - smoothstep(0.955, 1.0, fo));
    float inF = pow(fi, 9.0) * (1.0 - smoothstep(0.955, 1.0, fi));
    float ringId = floor(phase);
    float gate = smoothstep(0.42, 0.72, vnoise(dir * 2.3 + vec2(ringId * 3.1, ringId * 1.7)));
    float energy = mix(outF, inF, inward) * gate * exp(-d * 1.1) * 2.6
                 * smoothstep(0.05, 0.12, d) * (1.0 + level * 0.8 + beat * 2.5);

    // Reactor heartbeat (envelope from Service.qml): the core lights up and
    // a halo breathes around it; recording adds a red pulse.
    float coreLit = heart * (1.0 - smoothstep(0.04, 0.17, d)) * 1.4;
    float halo = heart * exp(-d * d / 0.010) * 0.16;
    float recHalo = rec * (0.5 + 0.5 * sin(time * 4.0)) * exp(-d * d / 0.006) * 0.22;

    // Lights flaring: soft round cells on their own slow clocks.
    vec2 q = toAspect(uv) * 120.0;
    vec2 cell = floor(q);
    vec2 hc = hash22(cell);
    float spot = 1.0 - smoothstep(0.15, 0.5, length(fract(q) - 0.5));
    float flareCell = smoothstep(0.93, 1.0, sin(time * (0.35 + hc.x * 1.1) + hc.x * 60.0));
    float tw = flareCell * spot * step(0.6, hc.y) * 1.6 * smoothstep(0.14, 0.24, d) * (1.0 + beat * 1.5);

    // Cursor: nearby traces wake up, with a faint glow in the air.
    vec2 cp = toAspect(uv - cursor);
    float cd2 = dot(cp, cp);
    float cursorLight = exp(-cd2 / 0.0035) * 1.6 * cursorOn;
    float cursorHalo = exp(-cd2 / 0.0010) * 0.05 * cursorOn;

    vec4 e = eventFx(ev0, evs0.x, uv) + eventFx(ev1, evs0.y, uv)
           + eventFx(ev2, evs0.z, uv) + eventFx(ev3, evs0.w, uv)
           + eventFx(ev4, evs1.x, uv) + eventFx(ev5, evs1.y, uv)
           + eventFx(ev6, evs1.z, uv) + eventFx(ev7, evs1.w, uv);

    float traces = energy * pulse + coreLit * breath + tw * twinkle + cursorLight + e.z;
    float air = halo * breath + recHalo + cursorHalo + e.w;
    fragColor = clamp(vec4(0.5 + e.xy * 60.0, traces / 8.0, air / 0.25), 0.0, 1.0);
}
