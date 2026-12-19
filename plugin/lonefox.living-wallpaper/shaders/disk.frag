#version 440
// /usr/lib/qt6/bin/qsb --qt6 -o disk.frag.qsb disk.frag
layout(location = 0) in vec4 flow;
layout(location = 1) in vec2 sampleUv;
layout(location = 0) out vec4 fragColor;
layout(binding = 1) uniform sampler2D emission;
layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    float turns;
    float orbit;
    float pixelScale;
    vec4 horizon;
};

void main() {
    // Emission lives on the moving gas. Long, uneven concentrations of
    // light narrow into filaments and shorten in projection at the tips.
    float a = flow.x;
    float eddy = sin(3.0*a + orbit) + 0.54*sin(7.0*a - 2.0*orbit + turns);
    float drift = a + 0.045*sin(6.0*a + orbit);
    float heat = 0.55*eddy + 0.32*sin(11.0*drift - turns) + 0.16*sin(21.0*a + orbit);
    float knot = smoothstep(-0.32, 0.93, heat);
    float y = flow.y + 0.75*sin(9.0*drift + turns) + 0.32*sin(17.0*a - orbit);
    float core = exp2(-y*y*mix(0.90, 0.35, flow.w));
    float haze = exp2(-y*y*0.113);
    float light = (0.69*core + 0.52*haze)*knot;
    vec3 color = mix(vec3(1.0, 0.29, 0.018), vec3(1.0, 1.0, 0.84), core*(0.69+0.31*knot));

    // Cooler lanes pass between the knots. Attenuate the painted gas
    // only, leaving the clouds visible through the outer disk untouched.
    vec3 base = texture(emission, sampleUv).rgb;
    float gas = smoothstep(0.08, 0.6, base.r-base.b);
    float cool = 0.35*gas*haze*smoothstep(0.03, 0.92, -heat);
    color = light > cool ? color : base * vec3(0.68,0.20,0.045);
    float alpha = min(0.96, abs(light-cool)*flow.z*horizon.w) * qt_Opacity;
    fragColor = vec4(alpha*color, alpha);
}
