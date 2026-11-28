struct Particle {
    float4 posMass;    // xyz pos, w mass (0 = swallowed)
    float4 velTemp;    // xyz vel, w temp (K)
    float4 restLayer;  // xyz rest offset, w layer (0..4)
    float4 colorBond;  // xyz albedo, w bond (1 intact .. 0 broken)
};

cbuffer FrameConstants : register(b0) {
    float4 g_CamPosTime;      // xyz = camPos, w = time
    float4 g_CamRightDt;      // xyz = camRight, w = dt
    float4 g_CamUpFov;        // xyz = camUp, w = fovTan
    float4 g_CamFwdAspect;    // xyz = camForward, w = aspect
    float4 g_BH1;             // xyz = bh1Pos, w = bh1Mass
    float4 g_BH2;             // xyz = bh2Pos, w = bh2Mass
    float4 g_PlanetPosRad;    // xyz = planetPos, w = planetRadius
    float4 g_PlanetVelSpin;   // xyz = planetVel, w = planetSpin
    float4 g_PlanetAxisMass;  // xyz = planetSpinAxis, w = planetMass
    float4 g_SimMeta;         // x = particleCount, y = seed, z = nearZ, w = farZ
    float4 g_PhysParams0;     // x = rsScale, y = gravityG, z = softeningEps, w = cohesionStrength
    float4 g_PhysParams1;     // x = rocheSensitivity, y = diskSwirl, z = heatRate, w = coolRate
    float4 g_VisualParams;    // x = exposure, y = bloomIntensity, z = particleScale, w = modeFlags
    float4 g_ScreenDisk;      // x = resX, y = resY, z = diskInnerMul, w = diskOuterMul
    float4 g_OpticsParams;    // x = dopplerStrength, y = bhSpinDir, z = starDensity, w = planetTilt
    float4 g_StarPosMass;     // xyz = starPos, w = starMass (0 = off)
    float4 g_StarMeta;        // x = starRadius, y = bhKerrSpin (0..0.95), z = showJets, w = jetPower
    float4 g_SimExtras;       // x = collisionsOn (0/1), y = collisionStiff, z = gridCellSize, w = intactFrac (0..1)
    float4 g_Extra[14];
};

static const uint GRID_BUCKETS = 262144u;

uint HashGridCell(int3 cell) {
    uint h = (uint)(cell.x * 73856093) ^ (uint)(cell.y * 19349663) ^ (uint)(cell.z * 83492791);
    return h & (GRID_BUCKETS - 1u);
}

float3 RotateAxisAngle(float3 v, float3 axis, float angle) {
    float s = sin(angle);
    float c = cos(angle);
    return v * c + cross(axis, v) * s + axis * dot(axis, v) * (1.0 - c);
}

float Hash11(float p) {
    p = frac(p * 0.1031);
    p *= p + 33.33;
    p *= p + p;
    return frac(p);
}

float3 Hash31(float p) {
    float3 p3 = frac(float3(p, p, p) * float3(0.1031, 0.1030, 0.0973));
    p3 += dot(p3, p3.yzx + 33.33);
    return frac((p3.xxy + p3.yzz) * p3.zyx);
}

float Noise3D(float3 p) {
    float3 i = floor(p);
    float3 f = frac(p);
    f = f * f * (3.0 - 2.0 * f);

    float n = i.x + i.y * 157.0 + 113.0 * i.z;
    float a = lerp(lerp(Hash11(n + 0.0), Hash11(n + 1.0), f.x),
                   lerp(Hash11(n + 157.0), Hash11(n + 158.0), f.x), f.y);
    float b = lerp(lerp(Hash11(n + 113.0), Hash11(n + 114.0), f.x),
                   lerp(Hash11(n + 270.0), Hash11(n + 271.0), f.x), f.y);
    return lerp(a, b, f.z);
}

float FBM3(float3 p) {
    float v = 0.0;
    float amp = 0.5;
    [loop]
    for (int i = 0; i < 4; i++) {
        v += amp * (Noise3D(p) * 2.0 - 1.0);
        p = p * 2.07 + float3(13.1, 7.7, 19.3);
        amp *= 0.5;
    }
    return v;
}

// Normalized CIE blackbody chromaticity (avoids HDR clipping at high T)
float3 BlackbodyChromaticity(float tempK) {
    float T = clamp(tempK, 900.0, 11000.0);
    float U = (0.860117757 + 1.54118254e-4 * T + 1.28641212e-7 * T * T) /
              (1.0 + 8.42420235e-4 * T + 7.08145163e-7 * T * T);
    float V = (0.317398726 + 4.22806245e-5 * T + 4.20481691e-8 * T * T) /
              (1.0 - 2.89741816e-5 * T + 1.61456053e-7 * T * T);
    float X = 3.0 * U / (2.0 * U - 8.0 * V + 4.0);
    float Y = 2.0 * V / (2.0 * U - 8.0 * V + 4.0);
    float3 XYZ = float3(X / Y, 1.0, (1.0 - X - Y) / Y);
    float3 RGB = float3(
         3.2404542 * XYZ.x - 1.5371385 * XYZ.y - 0.4985314 * XYZ.z,
        -0.9692660 * XYZ.x + 1.8760108 * XYZ.y + 0.0415560 * XYZ.z,
         0.0556434 * XYZ.x - 0.2040259 * XYZ.y + 1.0572252 * XYZ.z);
    RGB = max(RGB, 0.0);
    float m = max(RGB.r, max(RGB.g, RGB.b));
    return (m > 1e-5) ? (RGB / m) : float3(1.0, 0.5, 0.2);
}
