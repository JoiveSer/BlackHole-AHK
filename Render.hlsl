StructuredBuffer<Particle> g_Particles : register(t0);
Texture2D<float4> g_SceneTex : register(t0);
Texture2D<float4> g_BloomTex : register(t1);
SamplerState g_LinearClamp : register(s0);

struct VSQuadOut {
    float4 pos : SV_Position;
    float2 uv  : TEXCOORD0;
};

VSQuadOut VSFullscreen(uint vid : SV_VertexID) {
    VSQuadOut o;
    float2 p = float2((vid << 1) & 2, vid & 2);
    o.pos = float4(p * float2(2.0, -2.0) + float2(-1.0, 1.0), 1.0, 1.0);
    o.uv = p;
    return o;
}

float ComputeDepthFromVz(float vz) {
    float nearZ = g_SimMeta.z;
    float farZ = g_SimMeta.w;
    if (vz <= nearZ) return 0.0;
    return saturate((farZ / (farZ - nearZ)) * (1.0 - nearZ / vz));
}

float3 SampleStarfield(float3 dir) {
    dir = normalize(dir);
    float density = g_OpticsParams.z;

    float galLat = abs(dir.y * 0.82 - dir.x * 0.42 + dir.z * 0.39);
    float band = exp(-galLat * galLat * 24.0);
    float dust = saturate(0.5 + 0.5 * FBM3(dir * 3.8 + float3(1.2, 2.7, -1.9)));
    float darkLane = smoothstep(0.0, 0.08, galLat + 0.03 * FBM3(dir * 7.5));
    float3 bg = float3(0.002, 0.0025, 0.004);
    bg += band * dust * darkLane * float3(0.015, 0.014, 0.019);

    [unroll]
    for (int layer = 0; layer < 3; layer++) {
        float scale = (layer == 0) ? 145.0 : ((layer == 1) ? 280.0 : 480.0);
        float3 p = dir * scale;
        float3 cell = floor(p);
        float3 f = frac(p) - 0.5;
        float n = cell.x + cell.y * 157.0 + cell.z * 1130.0 + layer * 47.3;
        float3 jitter = Hash31(n) - 0.5;
        float d = length(f - jitter * 0.58);
        float prob = Hash11(n * 1.73 + 3.7);
        float thresh = (layer == 0) ? (0.980 - 0.01 * density) : ((layer == 1) ? 0.968 : 0.955);
        if (prob > thresh) {
            float radius = (layer == 0) ? 0.12 : 0.095;
            float bright = pow(saturate(1.0 - d / radius), 2.2) * ((prob - thresh) / (1.0 - thresh));
            float tempPick = Hash11(n * 3.1);
            float3 starCol = lerp(float3(1.0, 0.76, 0.55), float3(0.76, 0.88, 1.0), tempPick);
            bg += starCol * bright * (layer == 0 ? 5.5 : (layer == 1 ? 2.6 : 1.2));
        }
    }
    return bg;
}

float3 GeodesicAccel(float3 p, float3 v, float rs) {
    float3 c = cross(p, v);
    float r2 = dot(p, p);
    return (-1.5 * rs * dot(c, c) / max(r2 * r2 * sqrt(r2), 1e-8)) * p;
}

bool HitSegmentSphere(float3 a, float3 b, float3 center, float radius, out float3 hitPt) {
    float3 ab = b - a;
    float len2 = dot(ab, ab);
    if (len2 < 1e-8) { hitPt = a; return length(a - center) <= radius; }
    float t = saturate(dot(center - a, ab) / len2);
    float3 closest = a + ab * t;
    float d2 = dot(closest - center, closest - center);
    hitPt = closest;
    return d2 <= radius * radius;
}

float EarthTerrainHeight(float3 d, float seed) {
    float base = FBM3(d * 2.8 + float3(seed, seed * 0.37, 0.0));
    float ridge = 1.0 - abs(FBM3(d * 7.2 + float3(3.1, -1.7, seed)));
    float detail = FBM3(d * 18.0 + float3(-2.4, 4.1, seed * 0.5));
    return base + (ridge - 0.55) * 0.22 + detail * 0.10;
}

void ShadeAnalyticPlanet(float3 camPos, float3 rayDir, inout float3 col, inout float minDepth) {
    float intactFrac = g_SimExtras.w;
    if (intactFrac <= 0.66) return;
    float sphereFade = smoothstep(0.66, 0.96, intactFrac);

    float3 pPos = g_PlanetPosRad.xyz;
    float rCore = g_PlanetPosRad.w;
    if (rCore < 0.3) return;

    // Tidal ellipsoid basis oriented toward Black Hole
    float3 e1 = (g_BH1.w > 0.0) ? normalize(g_BH1.xyz - pPos) : float3(1.0, 0.0, 0.0);
    float3 refUp = (abs(e1.y) < 0.9) ? float3(0.0, 1.0, 0.0) : float3(1.0, 0.0, 0.0);
    float3 e2 = normalize(cross(refUp, e1));
    float3 e3 = cross(e1, e2);

    float bhDist = (g_BH1.w > 0.0) ? length(g_BH1.xyz - pPos) : 1000.0;
    // 1/r^3 tidal elongation toward BH
    float tidalFactor = (g_BH1.w > 0.0) ? saturate(pow(16.0 / max(bhDist, 6.0), 3.0)) : 0.0;
    float stretch = 1.0 + clamp(tidalFactor * 0.25, 0.0, 0.35);
    float squeeze = rsqrt(stretch);

    float3 invScale = float3(1.0 / (rCore * stretch), 1.0 / (rCore * squeeze), 1.0 / (rCore * squeeze));
    float3 ocW = camPos - pPos;
    float3 ocL = float3(dot(ocW, e1), dot(ocW, e2), dot(ocW, e3)) * invScale;
    float3 rdL = float3(dot(rayDir, e1), dot(rayDir, e2), dot(rayDir, e3)) * invScale;

    float A = dot(rdL, rdL);
    float B = dot(ocL, rdL);
    float C = dot(ocL, ocL) - 1.0;
    float disc = B * B - A * C;

    // Grazing atmosphere shell
    float3 atmoScale = invScale / 1.055;
    float3 ocA = float3(dot(ocW, e1), dot(ocW, e2), dot(ocW, e3)) * atmoScale;
    float3 rdA = float3(dot(rayDir, e1), dot(rayDir, e2), dot(rayDir, e3)) * atmoScale;
    float Aa = dot(rdA, rdA), Ba = dot(ocA, rdA), Ca = dot(ocA, ocA) - 1.0;
    float discA = Ba * Ba - Aa * Ca;

    float3 lightDir = (g_StarPosMass.w > 0.0)
        ? normalize(g_StarPosMass.xyz - pPos)
        : ((g_BH1.w > 0.0) ? normalize(g_BH1.xyz - pPos) : normalize(float3(0.7, 0.45, -0.55)));

    if (disc > 0.0) {
        float tHit = (-B - sqrt(disc)) / A;
        if (tHit > 0.0) {
            float vz = dot((camPos + rayDir * tHit) - camPos, g_CamFwdAspect.xyz);
            float zVal = ComputeDepthFromVz(vz);
            if (zVal < minDepth) {
                float3 surfP = camPos + rayDir * tHit;
                float3 hitL = ocL + rdL * tHit;
                float3 nL = hitL * invScale;
                float3 nW = normalize(e1 * nL.x + e2 * nL.y + e3 * nL.z);
                float3 hitW = normalize(e1 * hitL.x + e2 * hitL.y + e3 * hitL.z);

                float3 axis = normalize(g_PlanetAxisMass.xyz);
                float3 localDir = normalize(RotateAxisAngle(hitW, axis, -g_PlanetVelSpin.w));
                float seed = g_SimMeta.y;
                float h = EarthTerrainHeight(localDir, seed);
                float lat = abs(localDir.y);
                float iceMask = smoothstep(0.76, 0.84, lat + h * 0.18);

                // Finite-difference terrain bump normal in rotating planet frame
                float3 tangL = normalize(cross(localDir, float3(0.0, 1.0, 0.01)));
                float3 bitangL = cross(localDir, tangL);
                float eps = 0.015;
                float hx = EarthTerrainHeight(normalize(localDir + tangL * eps), seed) - h;
                float hy = EarthTerrainHeight(normalize(localDir + bitangL * eps), seed) - h;
                float3 bumpW = RotateAxisAngle(tangL * hx + bitangL * hy, axis, g_PlanetVelSpin.w);

                float3 surfAlbedo;
                float3 surfNormal = nW;
                float specPower = 0.0;
                float specAmt = 0.0;

                if (h > 0.02) {
                    surfNormal = normalize(nW - bumpW * 5.5);
                    float3 lowland = float3(0.08, 0.24, 0.11);
                    float3 steppe = float3(0.28, 0.29, 0.14);
                    float3 arid = float3(0.46, 0.35, 0.21);
                    float3 highland = float3(0.29, 0.25, 0.23);
                    surfAlbedo = lerp(lowland, steppe, smoothstep(0.02, 0.22, h));
                    surfAlbedo = lerp(surfAlbedo, arid, smoothstep(0.16, 0.42, h + lat * 0.25));
                    surfAlbedo = lerp(surfAlbedo, highland, smoothstep(0.32, 0.58, h));
                    surfAlbedo = lerp(surfAlbedo, float3(0.76, 0.82, 0.88), iceMask);
                    specAmt = 0.04; specPower = 12.0;
                } else {
                    float shelf = saturate(1.0 + h * 14.0);
                    surfAlbedo = lerp(float3(0.012, 0.045, 0.15), float3(0.04, 0.26, 0.45), shelf * shelf);
                    surfAlbedo = lerp(surfAlbedo, float3(0.72, 0.80, 0.88), iceMask * 0.85);
                    specAmt = 0.55 * (1.0 - iceMask); specPower = 52.0;
                }

                // Cloud layer + projected cloud shadow
                float3 cloudDir = RotateAxisAngle(localDir, float3(0.0, 1.0, 0.0), g_CamPosTime.w * 0.025 + localDir.y * 1.1);
                float cld1 = FBM3(cloudDir * 4.2 + float3(4.2, -2.1, seed * 0.7));
                float cld2 = FBM3(cloudDir * 11.5 - float3(1.3, 3.7, seed));
                float cloud = smoothstep(0.20, 0.64, cld1 + cld2 * 0.25);

                float3 shadowDir = normalize(localDir + lightDir * 0.035);
                float cldShad = smoothstep(0.22, 0.66, FBM3(shadowDir * 4.2 + float3(4.2, -2.1, seed * 0.7)));
                float shadowMask = 1.0 - cldShad * 0.38;

                float ndotl = dot(surfNormal, lightDir);
                float diffuse = smoothstep(-0.08, 0.95, ndotl) * shadowMask + 0.04;
                float3 viewDir = -rayDir;
                float3 halfV = normalize(lightDir + viewDir);
                float spec = pow(saturate(dot(surfNormal, halfV)), specPower) * specAmt * saturate(ndotl * 2.0);

                float fresnel = pow(1.0 - saturate(dot(nW, viewDir)), 3.2);
                float terminator = exp(-ndotl * ndotl * 18.0) * saturate(ndotl + 0.35);

                float3 litSurf = surfAlbedo * diffuse + float3(0.85, 0.92, 1.0) * spec * (1.0 - cloud * 0.8);
                float cloudDiff = smoothstep(-0.12, 0.92, dot(nW, lightDir)) + 0.05;
                litSurf = lerp(litSurf, float3(0.86, 0.90, 0.96) * cloudDiff, cloud * 0.78);
                litSurf += float3(0.18, 0.48, 0.95) * fresnel * (0.25 + 0.75 * saturate(ndotl + 0.2));
                litSurf += float3(0.85, 0.38, 0.14) * terminator * 0.18;

                float tidalFacing = saturate(dot(normalize(nL), float3(1.0, 0.0, 0.0)) * 0.5 + 0.5);
                float localKeep = saturate(sphereFade * 1.15 - (1.0 - sphereFade) * tidalFacing * 0.45);
                if (localKeep > 0.55)
                    minDepth = zVal;
                col = lerp(col, litSurf, localKeep);
            }
        }
    } else if (discA > 0.0) {
        // Outer Rayleigh halo
        float tA1 = (-Ba - sqrt(discA)) / Aa;
        float tA2 = (-Ba + sqrt(discA)) / Aa;
        if (tA2 > 0.0) {
            float vz = dot((camPos + rayDir * max(tA1, 0.1)) - camPos, g_CamFwdAspect.xyz);
            if (ComputeDepthFromVz(vz) < minDepth) {
                float3 midL = ocA + rdA * (0.5 * (max(tA1, 0.0) + tA2));
                float edgeDist = saturate(1.0 - length(midL));
                float3 nApprox = normalize(e1 * midL.x + e2 * midL.y + e3 * midL.z);
                float sunVis = saturate(dot(nApprox, lightDir) * 0.8 + 0.3);
                col += float3(0.18, 0.50, 0.98) * pow(edgeDist, 0.8) * sunVis * 0.55 * sphereFade;
            }
        }
    }
}

float3 ShadeStarSurface(float3 normal, float3 viewDir, float time) {
    float gran1 = FBM3(normal * 6.5 + float3(0.0, time * 0.18, 0.0));
    float gran2 = FBM3(normal * 18.0 - float3(time * 0.12, 0.0, 0.0));
    float spots = smoothstep(-0.35, -0.15, FBM3(normal * 3.8 + float3(2.1, time * 0.04, -1.4)));
    float cell = saturate(0.65 + 0.28 * gran1 + 0.15 * gran2) * lerp(0.35, 1.0, spots);
    float mu = saturate(dot(normal, viewDir));
    float limb = pow(mu, 0.48);
    float tempK = lerp(3100.0, 5600.0, limb * cell);
    float3 chroma = BlackbodyChromaticity(tempK);
    return chroma * (0.65 + 1.85 * limb * cell);
}

struct BHOut {
    float4 color : SV_Target;
    float  depth : SV_Depth;
};

BHOut PSBlackHole(VSQuadOut i) {
    BHOut o;
    float2 ndc = float2(i.uv.x * 2.0 - 1.0, 1.0 - i.uv.y * 2.0);
    float3 camPos = g_CamPosTime.xyz;
    float3 rayDir = normalize(
        g_CamFwdAspect.xyz +
        g_CamRightDt.xyz * (ndc.x * g_CamUpFov.w * g_CamFwdAspect.w) +
        g_CamUpFov.xyz * (ndc.y * g_CamUpFov.w)
    );

    uint flags = (uint)g_VisualParams.w;
    bool showDisk = (flags & 2u) != 0u;
    bool showLens = (flags & 4u) != 0u;
    bool hasStar = g_StarPosMass.w > 0.0;
    float starR = max(g_StarMeta.x, 0.5);
    float kerrSpin = g_StarMeta.y;
    bool showJets = g_StarMeta.z > 0.5;
    float jetPow = g_StarMeta.w;
    float time = g_CamPosTime.w;

    float pxJitter = Hash11(dot(i.pos.xy, float2(12.9898, 78.233)) + frac(time * 7.13));

    if (g_BH1.w <= 0.0 || !showLens) {
        float3 col = SampleStarfield(rayDir);
        float depth = 1.0;
        if (hasStar) {
            float3 oc = camPos - g_StarPosMass.xyz;
            float bTerm = dot(oc, rayDir);
            float cTerm = dot(oc, oc) - starR * starR;
            float disc = bTerm * bTerm - cTerm;
            if (disc > 0.0) {
                float tHit = -bTerm - sqrt(disc);
                if (tHit > 0.0) {
                    float3 hp = camPos + rayDir * tHit;
                    col = ShadeStarSurface(normalize(hp - g_StarPosMass.xyz), -rayDir, time);
                    depth = ComputeDepthFromVz(dot(hp - camPos, g_CamFwdAspect.xyz));
                }
            } else if (bTerm < 0.0) {
                float dClosest = length(cross(oc, rayDir));
                float coronaFade = 1.0 - smoothstep(starR * 1.05, starR * 6.5, dClosest);
                col += BlackbodyChromaticity(3600.0) * exp(-max(dClosest - starR, 0.0) / (starR * 0.75)) * coronaFade * 0.55;
            }
        }
        ShadeAnalyticPlanet(camPos, rayDir, col, depth);
        o.color = float4(col, 1.0);
        o.depth = depth;
        return o;
    }

    float3 bhPos = g_BH1.xyz;
    float rs = g_BH1.w * g_PhysParams0.x;
    float diskIn = rs * g_ScreenDisk.z * lerp(1.0, 0.72, kerrSpin);
    float diskOut = rs * g_ScreenDisk.w;
    float diskH = rs * 0.14;

    float3 pRaw = camPos - bhPos;
    float3 vRaw = rayDir;
    float3 tiltAxis = normalize(float3(0.3, 0.0, 1.0));
    float3 p = RotateAxisAngle(pRaw, tiltAxis, 0.22);
    float3 v = RotateAxisAngle(vRaw, tiltAxis, 0.22);
    float3 starLocal = RotateAxisAngle(g_StarPosMass.xyz - bhPos, tiltAxis, 0.22);

    float b = length(cross(p, v));
    float maxInfluence = max(diskOut * 2.6, rs * 14.0);
    if (hasStar) maxInfluence = max(maxInfluence, length(starLocal) + starR * 3.0);

    float camDist = length(p);
    if (camDist > maxInfluence * 1.4 && dot(p, v) < 0.0) {
        float approach = -dot(p, v) - sqrt(max(0.0, maxInfluence * maxInfluence * 1.9 - b * b));
        if (approach > 0.0) p += v * approach;
    }

    float3 accum = 0.0;
    float trans = 1.0;
    bool captured = false;
    bool hitStar = false;
    float hitDist = 1e9;
    float minR = 1e9;
    float minStarDist = 1e9;

    [loop]
    for (int step = 0; step < 104; step++) {
        float r = length(p);
        minR = min(minR, r);
        if (r <= rs * (1.005 - 0.12 * kerrSpin)) {
            captured = true;
            float3 worldP = bhPos + RotateAxisAngle(p, tiltAxis, -0.22);
            hitDist = min(hitDist, dot(worldP - camPos, g_CamFwdAspect.xyz));
            break;
        }
        if (r > maxInfluence * 1.8 && dot(p, v) > 0.0) {
            break;
        }

        float stepSize = clamp(r * 0.12, rs * 0.06, rs * 2.6);
        if (r < diskOut * 1.1 && abs(p.y) < diskH * 2.8) {
            stepSize = min(stepSize, rs * 0.10);
        }
        if (hasStar) {
            float ds = length(p - starLocal);
            minStarDist = min(minStarDist, ds);
            if (ds < starR * 2.2) stepSize = min(stepSize, starR * 0.25);
        }
        stepSize *= (0.96 + 0.08 * pxJitter);

        float3 pPrev = p;
        v += GeodesicAccel(p, v, rs) * (stepSize * 0.5);
        if (kerrSpin > 0.01 && r < rs * 5.0) {
            float3 spinAxis = float3(0.0, g_OpticsParams.y, 0.0);
            float drag = kerrSpin * (rs * rs * rs) / max(r * r * r, 0.2 * rs * rs * rs);
            v = normalize(v + cross(spinAxis, p / max(r, 0.01)) * drag * stepSize * 0.65);
        }
        p += v * stepSize;
        v += GeodesicAccel(p, v, rs) * (stepSize * 0.5);
        v = normalize(v);

        if (hasStar) {
            float3 sHit;
            if (HitSegmentSphere(pPrev, p, starLocal, starR, sHit)) {
                accum += trans * ShadeStarSurface(normalize(sHit - starLocal), -v, time);
                trans = 0.0;
                hitStar = true;
                float3 worldS = bhPos + RotateAxisAngle(sHit, tiltAxis, -0.22);
                hitDist = min(hitDist, dot(worldS - camPos, g_CamFwdAspect.xyz));
                break;
            }
        }

        if (showJets && abs(p.y) > rs * 1.2 && abs(p.y) < rs * 18.0) {
            float rho = length(p.xz);
            float coneR = rs * (0.24 + 0.11 * abs(p.y) / rs);
            if (rho < coneR) {
                float radialFade = pow(1.0 - rho / coneR, 2.0);
                float axialFade = smoothstep(rs * 1.2, rs * 3.0, abs(p.y)) * (1.0 - smoothstep(rs * 7.0, rs * 18.0, abs(p.y)));
                float jetNoise = 0.55 + 0.45 * FBM3(float3(p.x * 1.2, abs(p.y) * 0.45 - time * 5.5, p.z * 1.2));
                float3 jetCol = lerp(float3(0.35, 0.62, 1.0), float3(0.85, 0.92, 1.0), radialFade);
                accum += trans * jetCol * radialFade * axialFade * jetNoise * stepSize * 0.14 * jetPow;
            }
        }

        if (showDisk) {
            float rho = length(p.xz);
            float effH = max(diskH, stepSize * 0.45);
            if (rho > diskIn && rho < diskOut && abs(p.y) < effH) {
                float uRad = (rho - diskIn) / max(diskOut - diskIn, 0.01);
                float vertMask = pow(saturate(1.0 - abs(p.y) / effH), 2.2);
                float radMask = smoothstep(0.0, 0.10, uRad) * pow(1.0 - uRad, 1.65);

                // Log-spiral disk turbulence
                float angle = atan2(p.z, p.x);
                float omega = sqrt(rs / max(rho, rs)) * 3.2 * g_OpticsParams.y;
                float logR = log(max(rho / rs, 1.02));
                float swirlA = angle + time * omega + logR * 4.8;
                float3 c0 = float3(cos(swirlA) * (1.0 + uRad * 3.2), p.y * 2.0, sin(swirlA) * (1.0 + uRad * 3.2));
                float warp = FBM3(c0 * 1.15);
                float turb = FBM3(c0 * 2.4 + float3(warp * 1.3, 0.0, -warp * 1.3));
                float wisps = pow(saturate(0.42 + 0.68 * turb) * saturate(0.55 + 0.55 * warp), 1.45);

                float density = vertMask * radMask * wisps * 1.45;
                if (density > 0.004) {
                    float2 tang = float2(-p.z, p.x) / max(rho, 1e-4) * g_OpticsParams.y;
                    float beta = min((g_OpticsParams.x + 0.18 * kerrSpin) * sqrt(0.5 * rs / max(rho - rs * 0.7, 0.05 * rs)), 0.75);
                    float gamma = 1.0 / sqrt(1.0 - beta * beta);
                    float doppler = 1.0 / (gamma * (1.0 + beta * dot(tang, v.xz)));
                    float gravRed = sqrt(max(1.0 - rs / max(rho, rs * 1.02), 0.05));
                    float gShift = doppler * lerp(1.0, gravRed, g_OpticsParams.x);

                    float tempK = lerp(6800.0, 1350.0, pow(uRad, 0.7)) * gShift;
                    float3 bb = BlackbodyChromaticity(tempK);
                    float beam = pow(clamp(gShift, 0.25, 2.2), 2.5);

                    float stepTrans = exp(-density * stepSize * 1.25);
                    float w = trans * (1.0 - stepTrans);
                    accum += bb * beam * w * 1.85;
                    trans *= stepTrans;

                    if (trans < 0.68) {
                        float3 worldP = bhPos + RotateAxisAngle(p, tiltAxis, -0.22);
                        hitDist = min(hitDist, dot(worldP - camPos, g_CamFwdAspect.xyz));
                    }
                    if (trans < 0.02) break;
                }
            }
        }
    }

    if (!captured && !hitStar && minR < 2.3 * rs) {
        float ring = exp(-abs(minR - 1.52 * rs) / (0.042 * rs));
        accum += trans * ring * float3(1.0, 0.78, 0.48) * 1.05;
    }

    if (hasStar && !hitStar && minStarDist < starR * 6.5) {
        float coronaFade = 1.0 - smoothstep(starR * 1.05, starR * 6.5, minStarDist);
        accum += trans * BlackbodyChromaticity(3600.0) * exp(-max(minStarDist - starR, 0.0) / (starR * 0.75)) * coronaFade * 0.55;
    }

    float3 bentDir = RotateAxisAngle(v, tiltAxis, -0.22);
    float3 sky = (captured || hitStar) ? float3(0.0, 0.0, 0.0) : SampleStarfield(bentDir);
    float3 outCol = accum + trans * sky;
    float outDepth = (hitDist < 1e8) ? ComputeDepthFromVz(hitDist) : 1.0;

    ShadeAnalyticPlanet(camPos, rayDir, outCol, outDepth);

    o.color = float4(outCol, 1.0);
    o.depth = outDepth;
    return o;
}

struct VSParticleOut {
    float4 pos       : SV_Position;
    float2 quadUV    : TEXCOORD0;
    float3 worldPos  : TEXCOORD1;
    float3 color     : COLOR0;
    float4 meta      : TEXCOORD2; // x=temp, y=layer, z=radius, w=vz
    float4 extra     : TEXCOORD3; // x=bondHealth, y=seedRand, z=passType (0=rock, 1=gas), w=0
};

VSParticleOut VSParticleCommon(uint vertID, uint instID, float passType) {
    VSParticleOut o;
    o.pos = float4(0.0, 0.0, -2.0, 1.0);
    o.quadUV = 0.0;
    o.worldPos = 0.0;
    o.color = 0.0;
    o.meta = 0.0;
    o.extra = 0.0;

    if (instID >= (uint)g_SimMeta.x) return o;
    Particle p = g_Particles[instID];
    if (p.posMass.w <= 0.0) return o;

    float layer = p.restLayer.w;
    bool isGas = (layer >= 2.8);
    if ((passType < 0.5 && isGas) || (passType >= 0.5 && !isGas)) return o;

    float bond = p.colorBond.w;
    float intactFrac = g_SimExtras.w;
    float popIn = max(1.0 - smoothstep(0.45, 0.95, bond), 1.0 - smoothstep(0.70, 0.98, intactFrac));
    if (popIn <= 0.02) return o;

    float3 center = p.posMass.xyz;
    float3 rel = center - g_CamPosTime.xyz;
    float vz = dot(rel, g_CamFwdAspect.xyz);
    if (vz <= g_SimMeta.z * 1.1 || vz >= g_SimMeta.w * 0.98) return o;

    float sizeRand = 0.60 + 0.90 * Hash11((float)instID * 1.73 + 5.1);
    float baseMul = (layer < 0.5) ? 1.40 : (isGas ? 1.45 : 1.18);
    float worldR = g_VisualParams.z * baseMul * sizeRand * popIn;

    float minWorldR = vz * 0.0020;
    float maxWorldR = vz * (isGas ? 0.026 : 0.016);
    float pRadius = clamp(worldR, minWorldR, maxWorldR);

    float2 corner = float2((vertID & 2) ? 1.0 : -1.0, (vertID & 1) ? 1.0 : -1.0);
    float3 cornerWorld = center + (g_CamRightDt.xyz * corner.x + g_CamUpFov.xyz * corner.y) * pRadius;
    float3 cRel = cornerWorld - g_CamPosTime.xyz;

    float cvx = dot(cRel, g_CamRightDt.xyz);
    float cvy = dot(cRel, g_CamUpFov.xyz);
    float cvz = dot(cRel, g_CamFwdAspect.xyz);

    float ndcX = cvx / (cvz * g_CamUpFov.w * g_CamFwdAspect.w);
    float ndcY = cvy / (cvz * g_CamUpFov.w);

    o.pos = float4(ndcX, ndcY, ComputeDepthFromVz(cvz), 1.0);
    o.quadUV = corner;
    o.worldPos = center;
    o.color = p.colorBond.xyz;
    o.meta = float4(p.velTemp.w, layer, pRadius, vz);
    o.extra = float4(bond, sizeRand, passType, 0.0);
    return o;
}

VSParticleOut VSParticleRock(uint vertID : SV_VertexID, uint instID : SV_InstanceID) {
    return VSParticleCommon(vertID, instID, 0.0);
}

VSParticleOut VSParticleGas(uint vertID : SV_VertexID, uint instID : SV_InstanceID) {
    return VSParticleCommon(vertID, instID, 1.0);
}

struct PSPartOut {
    float4 color : SV_Target;
    float  depth : SV_Depth;
};

// Solid debris pass
PSPartOut PSParticleRock(VSParticleOut i) {
    float r2 = dot(i.quadUV, i.quadUV);
    if (r2 > 0.92) discard;

    float nz = sqrt(max(0.0, 1.0 - r2));
    float3 sphereN = normalize(i.quadUV.x * g_CamRightDt.xyz + i.quadUV.y * g_CamUpFov.xyz - nz * g_CamFwdAspect.xyz);

    float3 lightDir = (g_StarPosMass.w > 0.0)
        ? normalize(g_StarPosMass.xyz - i.worldPos)
        : ((g_BH1.w > 0.0) ? normalize(g_BH1.xyz - i.worldPos) : normalize(float3(0.7, 0.45, -0.55)));

    float ndotl = smoothstep(-0.15, 0.95, dot(sphereN, lightDir)) * 0.86 + 0.14;
    float temp = i.meta.x;

    float heatFactor = smoothstep(720.0, 2600.0, temp);
    float3 ember = BlackbodyChromaticity(max(temp, 1100.0)) * heatFactor * 1.45;
    float3 baseCol = i.color * ndotl;
    float3 finalCol = lerp(baseCol, ember, saturate(heatFactor * 0.72)) + ember * 0.25;

    finalCol *= 1.0 - smoothstep(0.62, 0.92, r2);

    PSPartOut o;
    o.color = float4(finalCol, 1.0);
    o.depth = ComputeDepthFromVz(i.meta.w - nz * i.meta.z);
    return o;
}

// Translucent gas/vapor pass
float4 PSParticleGas(VSParticleOut i) : SV_Target {
    float r2 = dot(i.quadUV, i.quadUV);
    if (r2 > 1.0) discard;

    float gauss = exp(-r2 * 4.2) * (1.0 - smoothstep(0.25, 1.0, r2));
    float temp = i.meta.x;
    float heatFactor = smoothstep(700.0, 2500.0, temp);
    float3 coolCol = i.color * 0.75;
    float3 hotCol = BlackbodyChromaticity(max(temp, 1200.0)) * 0.95;
    float3 col = lerp(coolCol, hotCol, heatFactor);
    float alpha = gauss * lerp(0.14, 0.22, heatFactor);
    return float4(col, alpha);
}

float4 PSBloom(VSQuadOut i) : SV_Target {
    float2 texel = float2(1.0 / g_ScreenDisk.x, 1.0 / g_ScreenDisk.y) * 2.0;
    float3 sum = 0.0;
    static const float2 offsets[9] = {
        float2(-1,-1), float2(0,-1), float2(1,-1),
        float2(-1, 0), float2(0, 0), float2(1, 0),
        float2(-1, 1), float2(0, 1), float2(1, 1)
    };
    [unroll]
    for (int k = 0; k < 9; k++) {
        float3 c = g_SceneTex.Sample(g_LinearClamp, i.uv + offsets[k] * texel).rgb;
        float lum = dot(c, float3(0.2126, 0.7152, 0.0722));
        sum += max(0.0, c * smoothstep(1.05, 2.4, lum));
    }
    return float4(sum / 9.0, 1.0);
}

float3 ACESFilm(float3 x) {
    float a = 2.51, b = 0.03, c = 2.43, d = 0.59, e = 0.14;
    return saturate((x * (a * x + b)) / (x * (c * x + d) + e));
}

float4 PSComposite(VSQuadOut i) : SV_Target {
    float3 hdr = g_SceneTex.Sample(g_LinearClamp, i.uv).rgb;
    float3 bloom = g_BloomTex.Sample(g_LinearClamp, i.uv).rgb;
    float3 col = (hdr + bloom * g_VisualParams.y) * g_VisualParams.x;
    col = ACESFilm(col);
    col = pow(saturate(col), 1.0 / 2.2);
    return float4(col, 1.0);
}
