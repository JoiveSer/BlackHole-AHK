StructuredBuffer<Particle>   InputParticles  : register(t0);
StructuredBuffer<uint>       GridHeadSRV     : register(t1);
StructuredBuffer<uint>       GridNextSRV     : register(t2);

RWStructuredBuffer<Particle> OutputParticles : register(u0);
RWStructuredBuffer<uint>     GridHeadUAV     : register(u1);
RWStructuredBuffer<uint>     GridNextUAV     : register(u2);
RWStructuredBuffer<uint>     StatsUAV        : register(u3); // [0]=intact, [1]=broken, [2]=swallowed

[numthreads(256, 1, 1)]
void CSInitPlanet(uint3 tid : SV_DispatchThreadID) {
    uint idx = tid.x;
    uint count = (uint)g_SimMeta.x;
    if (idx >= count) return;

    float seed = g_SimMeta.y;
    float R = g_PlanetPosRad.w;
    float3 rnd = Hash31((float)idx + seed * 131.7);

    float fi = (float)idx + 0.5;
    float fracN = fi / (float)count;
    float phi = 2.39996323 * fi;
    float cosTheta = 1.0 - 2.0 * rnd.x;
    float sinTheta = sqrt(max(0.0, 1.0 - cosTheta * cosTheta));
    float3 dir = normalize(float3(sinTheta * cos(phi), cosTheta, sinTheta * sin(phi)));

    float layer = 2.0;
    float rNorm = 1.0;
    float mass = 1.0;
    float temp = 290.0;
    float3 col = float3(0.2, 0.5, 0.9);

    if (fracN < 0.10) {
        // Core
        layer = 0.0;
        cosTheta = 1.0 - 2.0 * rnd.x;
        sinTheta = sqrt(max(0.0, 1.0 - cosTheta * cosTheta));
        phi = 6.2831853 * rnd.y;
        dir = float3(sinTheta * cos(phi), cosTheta, sinTheta * sin(phi));
        rNorm = 0.05 + 0.28 * pow(rnd.z, 0.3333);
        mass = 3.5;
        temp = 1750.0;
        col = lerp(float3(0.85, 0.52, 0.18), float3(0.55, 0.22, 0.08), rnd.z);
    } else if (fracN < 0.36) {
        // Mantle
        layer = 1.0;
        cosTheta = 1.0 - 2.0 * rnd.x;
        sinTheta = sqrt(max(0.0, 1.0 - cosTheta * cosTheta));
        phi = 6.2831853 * rnd.y;
        dir = float3(sinTheta * cos(phi), cosTheta, sinTheta * sin(phi));
        rNorm = pow(lerp(0.34*0.34*0.34, 0.89*0.89*0.89, rnd.z), 0.3333);
        mass = 1.5;
        temp = 440.0;
        col = lerp(float3(0.20, 0.12, 0.09), float3(0.38, 0.15, 0.08), rnd.x);
    } else if (fracN < 0.92) {
        // Crust & oceans
        float u = (fracN - 0.36) / (0.92 - 0.36);
        cosTheta = clamp(1.0 - 2.0 * u, -1.0, 1.0);
        sinTheta = sqrt(max(0.0, 1.0 - cosTheta * cosTheta));
        dir = float3(sinTheta * cos(phi), cosTheta, sinTheta * sin(phi));

        float h = FBM3(dir * 3.1 + float3(seed, seed * 0.37, 0.0));
        float detail = FBM3(dir * 10.5 + float3(2.1, -3.4, seed));
        float hTotal = h + detail * 0.16;
        float lat = abs(dir.y);

        if (lat + hTotal * 0.15 > 0.80) {
            layer = 2.0;
            rNorm = 0.996 + 0.005 * rnd.z;
            mass = 0.95;
            temp = 245.0;
            col = float3(0.78, 0.85, 0.92);
        } else if (hTotal > 0.015) {
            layer = 2.0;
            rNorm = 0.990 + 0.018 * saturate(hTotal * 1.8);
            mass = 1.05;
            temp = 295.0;
            float3 rock = float3(0.22, 0.20, 0.17);
            float3 earth = float3(0.14, 0.30, 0.15);
            float3 arid = float3(0.45, 0.36, 0.22);
            col = lerp(earth, arid, smoothstep(0.12, 0.42, hTotal + lat * 0.2));
            col = lerp(col, rock, smoothstep(0.35, 0.62, hTotal));
        } else {
            layer = 3.0;
            rNorm = 0.985;
            mass = 0.78;
            temp = 288.0;
            float shelf = saturate(1.0 + hTotal * 10.0);
            col = lerp(float3(0.04, 0.16, 0.38), float3(0.12, 0.46, 0.68), shelf * shelf);
        }
    } else {
        // Atmosphere
        float u = (fracN - 0.92) / 0.08;
        cosTheta = clamp(1.0 - 2.0 * u, -1.0, 1.0);
        sinTheta = sqrt(max(0.0, 1.0 - cosTheta * cosTheta));
        dir = float3(sinTheta * cos(phi), cosTheta, sinTheta * sin(phi));
        layer = 4.0;
        rNorm = 1.015 + 0.02 * rnd.z;
        mass = 0.22;
        temp = 260.0;
        col = float3(0.32, 0.65, 0.96);
    }

    float3 localPos = dir * (R * rNorm);
    float3 worldPos = g_PlanetPosRad.xyz + RotateAxisAngle(localPos, normalize(g_PlanetAxisMass.xyz), g_PlanetVelSpin.w);
    float3 spinVel = cross(normalize(g_PlanetAxisMass.xyz) * 0.45, worldPos - g_PlanetPosRad.xyz);

    Particle p;
    p.posMass = float4(worldPos, mass);
    p.velTemp = float4(g_PlanetVelSpin.xyz + spinVel, temp);
    p.restLayer = float4(localPos, layer);
    p.colorBond = float4(col, 1.0);
    OutputParticles[idx] = p;
}

[numthreads(256, 1, 1)]
void CSClearGrid(uint3 tid : SV_DispatchThreadID) {
    if (tid.x < GRID_BUCKETS)
        GridHeadUAV[tid.x] = 0xFFFFFFFFu;
    if (tid.x < 4u)
        StatsUAV[tid.x] = 0u;
}

[numthreads(256, 1, 1)]
void CSBuildGrid(uint3 tid : SV_DispatchThreadID) {
    uint idx = tid.x;
    uint count = (uint)g_SimMeta.x;
    if (idx >= count) return;

    Particle p = InputParticles[idx];
    if (p.posMass.w <= 0.0 || p.colorBond.w > 0.25) {
        GridNextUAV[idx] = 0xFFFFFFFFu;
        return;
    }

    float cellSize = max(g_SimExtras.z, 0.25);
    int3 cell = int3(floor(p.posMass.xyz / cellSize));
    uint bucket = HashGridCell(cell);
    uint prev;
    InterlockedExchange(GridHeadUAV[bucket], idx, prev);
    GridNextUAV[idx] = prev;
}

float3 ComputeGravityAccel(float3 pos, out float swallowed, out float minDistNorm, out float starHeat) {
    float3 acc = 0.0;
    swallowed = 0.0;
    minDistNorm = 1e6;
    starHeat = 0.0;

    float G = g_PhysParams0.y;
    float eps2 = g_PhysParams0.z * g_PhysParams0.z;
    float rsScale = g_PhysParams0.x;
    uint flags = (uint)g_VisualParams.w;
    bool physMode = (flags & 8u) != 0u;

    if (g_BH1.w > 0.0) {
        float3 d = g_BH1.xyz - pos;
        float r2 = dot(d, d);
        float r = sqrt(max(r2, 1e-8));
        float rs = g_BH1.w * rsScale;
        if (r <= rs * 1.03) swallowed = 1.0;
        minDistNorm = min(minDistNorm, r / max(rs, 0.01));
        float denom = pow(r2 + eps2, 1.5);
        float pw = physMode ? (r * r / max((r - rs) * (r - rs), 0.12 * rs * rs)) * (r2 + eps2) / max(r2, 1e-5) : 1.0;
        acc += (G * g_BH1.w / max(denom, 1e-8)) * pw * d;
    }
    if (g_BH2.w > 0.0) {
        float3 d = g_BH2.xyz - pos;
        float r2 = dot(d, d);
        float r = sqrt(max(r2, 1e-8));
        float rs = g_BH2.w * rsScale;
        if (r <= rs * 1.03) swallowed = 1.0;
        minDistNorm = min(minDistNorm, r / max(rs, 0.01));
        float denom = pow(r2 + eps2, 1.5);
        acc += (G * g_BH2.w / max(denom, 1e-8)) * d;
    }
    if (g_StarPosMass.w > 0.0) {
        float3 d = g_StarPosMass.xyz - pos;
        float r2 = dot(d, d);
        float r = sqrt(max(r2, 1e-8));
        float sr = max(g_StarMeta.x, 0.5);
        if (r <= sr * 0.98) swallowed = 1.0;
        float denom = pow(r2 + eps2, 1.5);
        acc += (G * g_StarPosMass.w / max(denom, 1e-8)) * d;
        starHeat = 480.0 * exp(-max(r - sr, 0.0) / (sr * 1.8));
    }
    return acc;
}

void AccumulateCellCollisions(int3 cell, uint idx, uint count, float3 pos, float3 vel, float minSep, inout float3 colAcc, inout float colHeat) {
    uint cur = GridHeadSRV[HashGridCell(cell)];
    [loop]
    for (int k = 0; k < 16 && cur != 0xFFFFFFFFu; k++) {
        if (cur != idx && cur < count) {
            Particle other = InputParticles[cur];
            float3 diff = pos - other.posMass.xyz;
            float d2 = dot(diff, diff);
            if (d2 > 1e-6 && d2 < minSep * minSep) {
                float d = sqrt(d2);
                float pen = (minSep - d) / minSep;
                float3 relV = vel - other.velTemp.xyz;
                colAcc += (diff / d) * (pen * g_SimExtras.y) - relV * (0.25 * pen);
                colHeat += pen * length(relV) * 4.0;
            }
        }
        cur = GridNextSRV[cur];
    }
}

[numthreads(256, 1, 1)]
void CSPhysics(uint3 tid : SV_DispatchThreadID) {
    uint idx = tid.x;
    uint count = (uint)g_SimMeta.x;
    if (idx >= count) return;

    Particle p = InputParticles[idx];
    if (p.posMass.w <= 0.0) {
        InterlockedAdd(StatsUAV[2], 1u);
        OutputParticles[idx] = p;
        return;
    }

    float dt = g_CamRightDt.w;
    if (dt <= 0.0) {
        if (p.colorBond.w > 0.85) InterlockedAdd(StatsUAV[0], 1u);
        else InterlockedAdd(StatsUAV[1], 1u);
        OutputParticles[idx] = p;
        return;
    }

    float3 pos = p.posMass.xyz;
    float3 vel = p.velTemp.xyz;
    float temp = p.velTemp.w;
    float layer = p.restLayer.w;
    float bond = p.colorBond.w;

    float3 axis = normalize(g_PlanetAxisMass.xyz);
    float3 targetPos = g_PlanetPosRad.xyz + RotateAxisAngle(p.restLayer.xyz, axis, g_PlanetVelSpin.w);
    float3 targetVel = g_PlanetVelSpin.xyz + cross(axis * 0.45, targetPos - g_PlanetPosRad.xyz);

    float3 restDir = normalize(p.restLayer.xyz + 1e-5);
    float ridge = abs(FBM3(restDir * 4.2 + float3(g_SimMeta.y, 1.3, 2.7)));
    float faultWeakness = lerp(0.58, 1.32, smoothstep(0.02, 0.26, ridge));

    float layerStrength = 0.85;
    float layerStiff = 1.0;
    if (layer < 0.5)      { layerStrength = 2.85; layerStiff = 1.95; }
    else if (layer < 1.5) { layerStrength = 1.50; layerStiff = 1.30; }
    else if (layer < 2.5) { layerStrength = 0.88 * faultWeakness; layerStiff = 1.05; }
    else if (layer < 3.5) { layerStrength = 0.52 * faultWeakness; layerStiff = 0.82; }
    else                  { layerStrength = 0.26; layerStiff = 0.50; }

    float swCenter = 0.0, dCenter = 0.0, shCenter = 0.0;
    float3 aCenter = ComputeGravityAccel(g_PlanetPosRad.xyz, swCenter, dCenter, shCenter);

    float3 colAcc = 0.0;
    float colHeat = 0.0;
    if (g_SimExtras.x > 0.5 && bond <= 0.25) {
        float cellSize = max(g_SimExtras.z, 0.25);
        float3 scaled = pos / cellSize;
        int3 cell = int3(floor(scaled));
        float3 fracPos = frac(scaled) * cellSize;
        float minSep = g_VisualParams.z * 0.85;
        int ox = (fracPos.x < minSep) ? -1 : ((fracPos.x > cellSize - minSep) ? 1 : 0);
        int oy = (fracPos.y < minSep) ? -1 : ((fracPos.y > cellSize - minSep) ? 1 : 0);
        int oz = (fracPos.z < minSep) ? -1 : ((fracPos.z > cellSize - minSep) ? 1 : 0);
        int x0 = min(0, ox), x1 = max(0, ox);
        int y0 = min(0, oy), y1 = max(0, oy);
        int z0 = min(0, oz), z1 = max(0, oz);
        [loop]
        for (int dz = z0; dz <= z1; dz++) {
            for (int dy = y0; dy <= y1; dy++) {
                for (int dx = x0; dx <= x1; dx++) {
                    AccumulateCellCollisions(cell + int3(dx, dy, dz), idx, count, pos, vel, minSep, colAcc, colHeat);
                }
            }
        }

        float colLen = length(colAcc);
        if (colLen > 8.0) colAcc *= (8.0 / colLen);
    }

    float subDt = dt * 0.5;
    [unroll]
    for (int s = 0; s < 2; s++) {
        float swallowed = 0.0, distInRs = 1e6, starHeat = 0.0;
        float3 aExt = ComputeGravityAccel(pos, swallowed, distInRs, starHeat);
        if (swallowed > 0.5) {
            p.posMass.w = 0.0;
            InterlockedAdd(StatsUAV[2], 1u);
            OutputParticles[idx] = p;
            return;
        }

        float3 aTidal = aExt - aCenter;
        float3 disp = targetPos - pos;
        float distDisp = length(disp);
        float3 acc = aExt + colAcc;

        if (bond > 0.0) {
            float tidalStrain = (length(aTidal) * g_PhysParams1.x + distDisp * 0.35) / layerStrength;
            if (tidalStrain > 1.0) {
                float excess = tidalStrain - 1.0;
                bond = max(0.0, bond - excess * subDt * 1.15);
                temp += excess * g_PhysParams1.z * subDt * (ridge < 0.14 ? 1.5 : 0.85);
            }
            if (bond > 0.08) {
                acc += disp * (g_PhysParams0.w * bond * layerStiff) + (targetVel - vel) * (2.6 * bond);
            } else {
                bond = 0.0;
            }
        } else {
            // Frame-dragging swirl close to horizon
            if (g_BH1.w > 0.0 && distInRs < 5.2) {
                float3 rel = pos - g_BH1.xyz;
                float rXZ = length(rel.xz) + 1e-4;
                float3 tang = float3(-rel.z / rXZ, 0.0, rel.x / rXZ) * g_OpticsParams.y;
                float swirl = g_PhysParams1.y / max(distInRs, 1.5);
                acc += tang * swirl - rel.y * float3(0.0, swirl * 0.4, 0.0);
                temp += (swirl * 42.0) * subDt;
            }
            temp += starHeat * subDt;
        }

        vel += acc * subDt;
        pos += vel * subDt;
    }

    temp = clamp(temp + colHeat - g_PhysParams1.w * dt, 240.0, 3400.0);
    if (bond > 0.85) InterlockedAdd(StatsUAV[0], 1u);
    else InterlockedAdd(StatsUAV[1], 1u);

    p.posMass.xyz = pos;
    p.velTemp = float4(vel, temp);
    p.colorBond.w = bond;
    OutputParticles[idx] = p;
}
