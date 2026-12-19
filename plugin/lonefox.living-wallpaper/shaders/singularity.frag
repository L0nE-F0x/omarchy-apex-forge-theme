#version 440
// Singularity City. Bake with /usr/lib/qt6/bin/qsb --qt6 -o singularity.frag.qsb singularity.frag
layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;
layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec4 horizon;
    float orbit; // 0..2pi in 120 s. Use integer harmonics for a seamless wrap.
};
layout(binding = 1) uniform sampler2D emission;

float falloff(float d) { return exp2(-d*d); }

// Bands of plasma stretched along an orbit. Phase winds with depth, so
// the crests drift inward as they circle. Offset the eddies from the bulk
// flow to keep individual hot patches from repeating on each revolution.
float plasma(float a, float depth) {
    float wave = a + 0.027 * depth + 0.08 * sin(5.0*a + 3.0*orbit);
    float eddy = sin(3.0*wave + 0.4) + 0.6*sin(7.0*wave - 4.0*orbit);
    float thread = 0.95*depth + 3.0*a + 7.0*orbit + 1.4*sin(4.0*wave - orbit);
    float wisps = sin(thread) + 0.65*sin(2.0*thread - 5.0*wave + 2.0*orbit);
    return 0.52*eddy + 0.23*wisps + 0.16*sin(17.0*wave + wisps);
}

void main() {
    vec2 p = qt_TexCoord0 * vec2(840.0, 344.0) - horizon.xy;
    float r = length(p);
    float d = r - horizon.z;
    // Roll into the disk's plane. The bright near side crosses the shadow,
    // while the far side bends up into the arcs above the photon ring.
    vec2 q = mat2(0.9958, 0.0916, -0.0916, 0.9958) * p;
    float x = abs(q.x);
    float u = x / 390.0;
    float front = q.y - (25.0 - 9.0*u*u - 7.0*u*u*u*u);
    float back = q.y - (6.0 - 138.0 / (1.0 + pow(x / 124.0, 7.0)));

    // Taper out before the spires and the metal clamps below the shadow.
    float clearance = 135.0 - 17.0*smoothstep(41.0, 68.0, abs(p.x));
    float mask = (1.0 - smoothstep(clearance-5.0, clearance, p.y))
               * (1.0 - smoothstep(347.0, 393.0, x));
    float nearSide = falloff(front/10.0);
    float farSide = falloff(back/15.0) * smoothstep(96.0, 160.0, x);
    float rim = falloff(d/10.0);
    float crown = falloff((d-14.0)/19.0) * smoothstep(8.0, 60.0, -q.y);
    if (mask * max(max(rim, crown), max(nearSide, farSide)) < 0.003) {
        fragColor = vec4(0.0);
        return;
    }

    // Gate the broad light by the actual amber emission, not the blue sky,
    // pink clouds or mountains visible between the outer strands.
    vec3 base = texture(emission, qt_TexCoord0).rgb;
    float white = smoothstep(0.8, 0.99, min(base.r, base.g));
    float heat = max(smoothstep(0.12, 0.55, base.r - base.b),
                     white * max(nearSide, 1.0 - smoothstep(8.0, 24.0, d)));
    float pulse = 0.78 * sin(11.0*orbit - 1.4*u) + 0.22 * sin(17.0*orbit + 0.7);
    float theta = atan(q.y, q.x);
    float azimuth = acos(clamp(q.x / 390.0, -1.0, 1.0));

    // Keep the silhouette fixed. Faster inner streams skim the photon ring
    // and slower, oppositely projected streams pass in front and behind it.
    float inner = plasma(theta + 9.0*orbit, d);
    float outer = plasma(theta + 6.0*orbit, d*0.73);
    float nearFlow = plasma(azimuth + 5.0*orbit, front);
    float farFlow = plasma(-azimuth + 5.0*orbit, -back*0.65);
    float arc = mix(inner, outer, smoothstep(3.0, 21.0, d));
    float disk = mix(farFlow, nearFlow, smoothstep(-12.0, -3.0, front));
    float stream = mix(arc, disk, max(nearSide, smoothstep(126.0, 179.0, x)));
    float glow = max(rim, max(0.72*crown, max(nearSide, 0.88*farSide)));
    float light = (0.18*pulse + 0.43*stream) * heat * glow;

    // A trailing spiral winds inward through the orange inner halo.
    // The foreground disk occludes that secondary image of the ring.
    float curl = 0.54*d + 2.0*theta + 30.0*orbit + 0.55*inner;
    float glint = exp2(4.0*(cos(curl)-1.0)) * smoothstep(-0.3, 0.85, inner);
    float halo = (1.0 - smoothstep(0.16, 0.58, nearSide))*falloff((d+7.0)/8.0);
    light += halo * (0.44*glint + 0.13 + 0.10*pulse + 0.08*inner);

    // Threads shear along the near edge at different orbital speeds.
    float a = azimuth + 6.0*orbit;
    float filament = front + 5.0 + 1.4*sin(4.0*a - orbit) + 0.55*nearFlow;
    light += 0.48 * falloff(filament/1.35) * smoothstep(-0.2, 0.85, nearFlow)
             * (1.0 - smoothstep(160.0, 270.0, x));

    // Premultiplied light only. The original pixels stay registered and
    // supply the texture, including the fine gaps between the disk's rings.
    vec3 gold = mix(vec3(1.0, 0.30, 0.025), vec3(1.0, 0.99, 0.82),
                    smoothstep(0.22, 1.0, base.r));
    vec3 tint = light > 0.0 ? gold : base * vec3(0.90, 0.28, 0.05);
    float alpha = min(0.60, abs(light)) * mask * horizon.w * qt_Opacity;
    fragColor = vec4(tint * alpha, alpha);
}
