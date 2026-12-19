#version 440
// /usr/lib/qt6/bin/qsb --qt6 -b -o disk.vert.qsb disk.vert
layout(location = 0) in vec4 qt_Vertex;
layout(location = 1) in vec2 qt_MultiTexCoord0;
layout(location = 0) out vec4 flow;
layout(location = 1) out vec2 sampleUv;
layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    float turns;
    float orbit;
    float pixelScale;
    vec4 horizon;
};

// Project a thin disk at a grazing angle. The far side is lifted into
// the painted lensing arcs. Fit a softened circular limb to each arc,
// with vanishing deflection where the orbit turns back toward us.
vec2 projectDisk(float phi, float radius) {
    float x = radius*cos(phi);
    float z = radius*sin(phi);
    float y = 7.0 + 0.056*z;
    if (z < 0.0) {
        float h = 135.0 + 0.19*(radius-156.0);
        float u = abs(x)/h;
        float gap = 1.0-u*u;
        float soft = 0.265*exp(-2.0*max(0.0, u-1.0));
        float bend = sqrt(0.5*(gap + length(vec2(gap,soft)))) / 1.0086;
        y += (h+7.0-0.056*radius) * bend * z/radius * (1.0 + 0.4*cos(phi)*cos(phi));
    }
    // Round the projected tangent at the ends of the disk. Finite
    // thickness keeps the strip from folding over itself at grazing angles.
    y += 38.0*sin(phi)/(1.0 + 51.0*sin(phi)*sin(phi));
    x -= 3.2*pow(radius/384.0,3.0);
    return mat2(0.9958, -0.0916, 0.0916, 0.9958)*vec2(x,y);
}

void main() {
    // Kepler's third law: period squared is proportional to radius cubed.
    // Pick the radius from the number of turns, not a common spin rate.
    float radius = 384.0 * pow(3.0/turns, 2.0/3.0);
    float phi = 6.2831853*qt_MultiTexCoord0.x;
    float parcel = phi + turns*orbit;
    float phase = parcel + 2.4*turns;
    radius += 1.7*sin(3.0*phase + orbit) + 0.8*sin(7.0*phase - 2.0*orbit);
    vec2 point = projectDisk(phi, radius);
    // Extend the strip radially, compressing its width in perspective.
    // Screen-space normals would intersect around the tight hairpins.
    vec2 radial = vec2(1.45*cos(phi), 1.33*sin(phi)/(0.39+abs(sin(phi))));
    radial = mat2(0.9958,-0.0916,0.0916,0.9958)*radial;
    float across = (qt_MultiTexCoord0.y-0.5)*13.0;
    // The approaching side is a little brighter. Let the painted inner
    // disk own the foreground crossing and the stationary black shadow.
    float gain = (1.0-0.16*cos(phi)) * smoothstep(123.0, 171.0, length(point));
    flow = vec4(phase, across, gain, smoothstep(114.0, 235.0, abs(point.x)));
    vec2 pos = horizon.xy + point - radial*across;
    sampleUv = pos/vec2(840.0,344.0);
    gl_Position = qt_Matrix * vec4(pos * pixelScale, qt_Vertex.zw);
}
