#pragma header
uniform sampler2D mapTex;
uniform sampler2D modelDataTex;
uniform sampler2D playerSkinTex;
uniform sampler2D weaponSkinTex;
uniform vec4 uCam;    // x, y (tiles), yaw, pitch
uniform vec4 uSt;     // time, eye height, recoil kick, weapon (0 pistol,1 rifle,2 shotgun,3 sniper)
uniform vec4 uView;   // gun bob side, gun bob up, view team (0 raiders, 1 defenders), GoldSrc meshes enabled
uniform vec4 uFx;     // damage flash, muzzle flash, dead (0/1), bomb pulse
uniform vec4 uBomb;   // x, y, active, 0
uniform vec4 uSite;   // ax, ay, bx, by
uniform vec4 uPlayerInfo0; uniform vec4 uPlayerInfo1;
uniform vec4 uWeaponMeshInfo0; uniform vec4 uWeaponMeshInfo1;
uniform vec4 uWeaponMeshInfo2; uniform vec4 uWeaponMeshInfo3;
uniform vec4 uWeaponFrameBase;
uniform vec4 uWeaponAnim; // frame A, frame B, blend, unused
uniform vec4 uWeaponScreenBounds; // min/max screen-right and screen-up slopes
uniform vec4 uP0a; uniform vec4 uP0b;
uniform vec4 uP1a; uniform vec4 uP1b;
uniform vec4 uP2a; uniform vec4 uP2b;
uniform vec4 uP3a; uniform vec4 uP3b;
uniform vec4 uP4a; uniform vec4 uP4b;
uniform vec4 uP5a; uniform vec4 uP5b;
uniform vec4 uP6a; uniform vec4 uP6b;
uniform vec4 uP7a; uniform vec4 uP7b;
uniform vec4 uP8a; uniform vec4 uP8b;
uniform vec4 uP9a; uniform vec4 uP9b;
uniform vec4 uP10a; uniform vec4 uP10b;
uniform vec4 uP11a; uniform vec4 uP11b;
uniform vec4 uB0;
uniform vec4 uB1;
uniform vec4 uB2;
uniform vec4 uB3;
uniform vec4 uB4;
uniform vec4 uB5;
uniform vec4 uB6;
uniform vec4 uB7;
uniform vec4 uB8;
uniform vec4 uB9;
uniform vec4 uB10;
uniform vec4 uB11;
uniform vec4 uB12;
uniform vec4 uB13;
uniform vec4 uB14;
uniform vec4 uB15;
uniform vec4 uB16;
uniform vec4 uB17;
uniform vec4 uB18;
uniform vec4 uB19;


#define MAPW 88.0
#define MAPH 64.0
#define MAXD 70.0
#define TANH 0.85

const vec3 toSun = vec3(-0.58, -0.42, 0.69);
const vec3 sunCol = vec3(1.0, 0.84, 0.62);
const vec3 ambCol = vec3(0.40, 0.45, 0.58);
const vec3 hazeCol = vec3(0.66, 0.56, 0.50);

float hash21(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
float vnoise(vec2 p) {
    vec2 i = floor(p), f = fract(p);
    f = f * f * (3.0 - 2.0 * f);
    return mix(mix(hash21(i), hash21(i + vec2(1.0, 0.0)), f.x), mix(hash21(i + vec2(0.0, 1.0)), hash21(i + vec2(1.0, 1.0)), f.x), f.y);
}

vec4 cellAt(vec2 c) {
    if (c.x < 0.0 || c.y < 0.0 || c.x >= MAPW || c.y >= MAPH) return vec4(0.7059, 0.0, 1.0, 1.0);
    return texture2D(mapTex, (c + 0.5) / vec2(MAPW, MAPH));
}

float sdSeg(vec2 p, vec2 a, vec2 b) {
    vec2 pa = p - a, ba = b - a;
    float h = clamp(dot(pa, ba) / dot(ba, ba), 0.0, 1.0);
    return length(pa - ba * h);
}

vec3 wallColor(float mat, vec2 cid, float u, float z) {
    float n = vnoise(vec2(u * 7.0, z * 7.0) + cid * 7.3);
    vec3 c;
    if (mat < 0.5) {                       // concrete panels
        c = vec3(0.60, 0.58, 0.54) * (0.84 + 0.32 * n);
        float seam = step(fract(u * 0.5), 0.02) + step(fract(z / 1.2), 0.015);
        c *= 1.0 - 0.35 * min(seam, 1.0);
        c *= 0.78 + 0.22 * vnoise(vec2(u * 3.0, z * 0.6) + cid);
    } else if (mat < 1.5) {                // brick
        float row = floor(z / 0.22);
        float off = mod(row, 2.0) * 0.5;
        float bu = fract(u / 0.55 + off);
        float bv = fract(z / 0.22);
        float mortar = min(step(bu, 0.07) + step(bv, 0.13), 1.0);
        vec3 b = vec3(0.56, 0.27, 0.20) * (0.78 + 0.44 * hash21(vec2(floor(u / 0.55 + off), row) + cid));
        c = mix(b, vec3(0.50, 0.48, 0.45), mortar) * (0.85 + 0.25 * n);
    } else if (mat < 2.5) {                // steel plate
        c = vec3(0.34, 0.39, 0.45) * (0.88 + 0.24 * n);
        float seam = min(step(fract(u), 0.03) + step(fract(z), 0.03), 1.0);
        c *= 1.0 - 0.4 * seam;
        c += 0.10 * smoothstep(0.07, 0.03, length(vec2(fract(u), fract(z)) - vec2(0.12)));
    } else if (mat < 3.5) {                // hazard band
        float s = step(0.5, fract((u + z) * 1.6));
        if (z < 0.9) c = mix(vec3(0.95, 0.74, 0.10), vec3(0.07), s);
        else c = vec3(0.50, 0.49, 0.47) * (0.84 + 0.3 * n);
    } else if (mat < 4.5) {                // wooden crate
        float fu = fract(u), fz = fract(z);
        vec3 wood = vec3(0.60, 0.42, 0.22) * (0.78 + 0.45 * vnoise(vec2(u * 24.0, z * 3.0) + cid));
        float frame = max(max(step(fu, 0.1), step(0.9, fu)), max(step(fz, 0.1), step(0.9, fz)));
        float brace = step(abs(fu - fz), 0.05);
        c = wood * (1.0 - 0.28 * frame - 0.22 * brace);
        c = mix(c, vec3(0.1, 0.07, 0.04), step(abs(fu - 0.5), 0.012) * (1.0 - frame) * 0.7);
    } else {                               // steel container
        float h = hash21(cid);
        vec3 base = h < 0.25 ? vec3(0.13, 0.46, 0.50) : (h < 0.5 ? vec3(0.58, 0.22, 0.16) : (h < 0.75 ? vec3(0.72, 0.56, 0.14) : vec3(0.24, 0.32, 0.45)));
        float rib = 0.82 + 0.18 * sin(u * 38.0);
        c = base * rib * (0.86 + 0.22 * n);
        c *= 1.0 - 0.45 * (step(z, 0.12) + step(2.48, z));
    }
    return c;
}

vec3 floorColor(float mat, vec2 p) {
    float n = vnoise(p * 9.0);
    if (mat < 6.5) {                       // concrete tiles
        vec2 g = fract(p * 0.5);
        float line = step(g.x, 0.02) + step(g.y, 0.02);
        return vec3(0.50, 0.49, 0.47) * (0.82 + 0.3 * n) * (1.0 - 0.3 * min(line, 1.0));
    } else if (mat < 7.5) {                // steel grating
        vec2 g = fract(p * 3.0);
        float hole = step(0.25, g.x) * step(g.x, 0.75) * step(0.25, g.y) * step(g.y, 0.75);
        return mix(vec3(0.30, 0.33, 0.37), vec3(0.08, 0.09, 0.10), hole) * (0.85 + 0.2 * n);
    }
    return vec3(0.22, 0.22, 0.24) * (0.8 + 0.4 * n);   // asphalt
}

vec3 skyColor(vec3 rd) {
    float h = clamp(rd.z, 0.0, 1.0);
    vec3 c = mix(hazeCol, vec3(0.22, 0.33, 0.58), pow(h, 0.55));
    float s = max(dot(rd, normalize(toSun)), 0.0);
    c += sunCol * (pow(s, 24.0) * 0.45 + pow(s, 400.0) * 3.0);
    float cl = vnoise(rd.xy / (rd.z + 0.35) * 2.5 + 3.0);
    c = mix(c, vec3(0.85, 0.72, 0.66), smoothstep(0.55, 0.9, cl) * 0.35 * smoothstep(0.0, 0.3, h));
    return c;
}

bool boxHit(vec3 lo, vec3 ld, vec3 mn, vec3 mx, inout float tb, inout vec3 nrm) {
    vec3 sd = mix(ld, vec3(1e-6), step(abs(ld), vec3(1e-6)));
    vec3 inv = 1.0 / sd;
    vec3 t0 = (mn - lo) * inv, t1 = (mx - lo) * inv;
    vec3 tmin = min(t0, t1), tmax = max(t0, t1);
    float tn = max(max(tmin.x, tmin.y), tmin.z);
    float tf = min(min(tmax.x, tmax.y), tmax.z);
    if (tn > tf || tn < 0.0 || tn >= tb) return false;
    tb = tn;
    if (tmin.x >= tmin.y && tmin.x >= tmin.z) nrm = vec3(-sign(sd.x), 0.0, 0.0);
    else if (tmin.y >= tmin.z) nrm = vec3(0.0, -sign(sd.y), 0.0);
    else nrm = vec3(0.0, 0.0, -sign(sd.z));
    return true;
}

vec2 readModelPair(float pairIndex) {
    vec2 p = vec2(mod(pairIndex, 1024.0), floor(pairIndex / 1024.0));
    vec3 c = floor(texture2D(modelDataTex, (p + 0.5) / 1024.0).rgb * 255.0 + 0.5);
    return vec2(c.r * 16.0 + floor(c.g / 16.0), mod(c.g, 16.0) * 256.0 + c.b);
}

vec3 decodeModelPosition3(vec3 value) {
    return value * (8.0 / 4095.0) - 4.0;
}

bool modelBoundsHit(vec3 ro, vec3 rd, vec3 mn, vec3 mx, float maxT) {
    vec3 safeRd = vec3(
        abs(rd.x) < 1e-6 ? (rd.x < 0.0 ? -1e-6 : 1e-6) : rd.x,
        abs(rd.y) < 1e-6 ? (rd.y < 0.0 ? -1e-6 : 1e-6) : rd.y,
        abs(rd.z) < 1e-6 ? (rd.z < 0.0 ? -1e-6 : 1e-6) : rd.z
    );
    vec3 inv = 1.0 / safeRd;
    vec3 t0 = (mn - ro) * inv, t1 = (mx - ro) * inv;
    vec3 tmin = min(t0, t1), tmax = max(t0, t1);
    float tn = max(max(tmin.x, tmin.y), tmin.z);
    float tf = min(min(tmax.x, tmax.y), tmax.z);
    return tf >= max(tn, 0.0) && tn < maxT;
}

bool modelTriangleHit(vec3 ro, vec3 rd, vec3 v0, vec3 v1, vec3 v2, float maxT,
    out float hitT, out vec3 barycentric, out vec3 normal) {
    vec3 e1 = v1 - v0, e2 = v2 - v0;
    vec3 p = cross(rd, e2);
    float det = dot(e1, p);
    if (abs(det) < 1e-7) return false;
    float invDet = 1.0 / det;
    vec3 fromV0 = ro - v0;
    float u = dot(fromV0, p) * invDet;
    if (u < 0.0 || u > 1.0) return false;
    vec3 q = cross(fromV0, e1);
    float v = dot(rd, q) * invDet;
    if (v < 0.0 || u + v > 1.0) return false;
    float t = dot(e2, q) * invDet;
    if (t <= 0.0 || t >= maxT) return false;
    hitT = t;
    barycentric = vec3(1.0 - u - v, u, v);
    normal = normalize(cross(e1, e2));
    if (dot(normal, rd) > 0.0) normal = -normal;
    return true;
}

bool traceGoldSrcMesh(vec3 ro, vec3 rd, vec4 info, float maxT,
    out float hitT, out vec2 hitUv, out vec3 hitNormal) {
    hitT = maxT;
    hitUv = vec2(0.0);
    hitNormal = vec3(0.0, 0.0, 1.0);
    float node = 0.0;
    bool found = false;
    for (int visit = 0; visit < 512; visit++) {
        if (node >= info.y) break;
        float record = info.x + node * 5.0;
        vec2 p0 = readModelPair(record);
        vec2 p1 = readModelPair(record + 1.0);
        vec2 p2 = readModelPair(record + 2.0);
        vec2 boundsMeta = readModelPair(record + 3.0);
        float escape = readModelPair(record + 4.0).x;
        vec3 mn = decodeModelPosition3(vec3(p0.x, p0.y, p1.x));
        vec3 mx = decodeModelPosition3(vec3(p1.y, p2.x, p2.y));
        if (!modelBoundsHit(ro, rd, mn, mx, hitT)) {
            node = escape;
            continue;
        }
        float firstTriangle = boundsMeta.x;
        float triangleCount = boundsMeta.y;
        if (triangleCount < 0.5) {
            node += 1.0;
            continue;
        }
        for (int leafTriangle = 0; leafTriangle < 8; leafTriangle++) {
            if (float(leafTriangle) >= triangleCount) break;
            float tri = info.z + (firstTriangle + float(leafTriangle)) * 8.0;
            vec2 t0 = readModelPair(tri);
            vec2 t1 = readModelPair(tri + 1.0);
            vec2 t2 = readModelPair(tri + 2.0);
            vec2 t3 = readModelPair(tri + 3.0);
            vec2 t4 = readModelPair(tri + 4.0);
            vec2 t5 = readModelPair(tri + 5.0);
            vec2 t6 = readModelPair(tri + 6.0);
            vec2 t7 = readModelPair(tri + 7.0);
            vec3 v0 = decodeModelPosition3(vec3(t0.x, t0.y, t1.x));
            vec3 v1 = decodeModelPosition3(vec3(t2.y, t3.x, t3.y));
            vec3 v2 = decodeModelPosition3(vec3(t5.x, t5.y, t6.x));
            float triangleT;
            vec3 barycentric, normal;
            if (modelTriangleHit(ro, rd, v0, v1, v2, hitT, triangleT, barycentric, normal)) {
                vec2 uv0 = vec2(t1.y, t2.x) / 4095.0;
                vec2 uv1 = t4 / 4095.0;
                vec2 uv2 = vec2(t6.y, t7.x) / 4095.0;
                hitT = triangleT;
                hitUv = uv0 * barycentric.x + uv1 * barycentric.y + uv2 * barycentric.z;
                hitNormal = normal;
                found = true;
            }
        }
        node = escape;
    }
    return found;
}

bool traceGoldSrcAnimatedMesh(vec3 ro, vec3 rd, vec4 info, float frameBase, vec4 animation,
    float maxT, out float hitT, out vec2 hitUv, out vec3 hitNormal) {
    hitT = maxT;
    hitUv = vec2(0.0);
    hitNormal = vec3(0.0, 0.0, 1.0);
    float node = 0.0;
    bool found = false;
    for (int visit = 0; visit < 512; visit++) {
        if (node >= info.y) break;
        float record = info.x + node * 5.0;
        vec2 p0 = readModelPair(record);
        vec2 p1 = readModelPair(record + 1.0);
        vec2 p2 = readModelPair(record + 2.0);
        vec2 boundsMeta = readModelPair(record + 3.0);
        float escape = readModelPair(record + 4.0).x;
        vec3 mn = decodeModelPosition3(vec3(p0.x, p0.y, p1.x));
        vec3 mx = decodeModelPosition3(vec3(p1.y, p2.x, p2.y));
        if (!modelBoundsHit(ro, rd, mn, mx, hitT)) {
            node = escape;
            continue;
        }
        float firstTriangle = boundsMeta.x;
        float triangleCount = boundsMeta.y;
        if (triangleCount < 0.5) {
            node += 1.0;
            continue;
        }
        for (int leafTriangle = 0; leafTriangle < 8; leafTriangle++) {
            if (float(leafTriangle) >= triangleCount) break;
            float triangleIndex = firstTriangle + float(leafTriangle);
            float frameA = frameBase + animation.x * info.w * 5.0 + triangleIndex * 5.0;
            float frameB = frameBase + animation.y * info.w * 5.0 + triangleIndex * 5.0;
            vec2 a0 = readModelPair(frameA);
            vec2 a1 = readModelPair(frameA + 1.0);
            vec2 a2 = readModelPair(frameA + 2.0);
            vec2 a3 = readModelPair(frameA + 3.0);
            vec2 a4 = readModelPair(frameA + 4.0);
            vec3 v0a = decodeModelPosition3(vec3(a0.x, a0.y, a1.x));
            vec3 v1a = decodeModelPosition3(vec3(a1.y, a2.x, a2.y));
            vec3 v2a = decodeModelPosition3(vec3(a3.x, a3.y, a4.x));
            vec3 v0 = v0a, v1 = v1a, v2 = v2a;
            if (uView.w >= 1.5) {
                vec2 b0 = readModelPair(frameB);
                vec2 b1 = readModelPair(frameB + 1.0);
                vec2 b2 = readModelPair(frameB + 2.0);
                vec2 b3 = readModelPair(frameB + 3.0);
                vec2 b4 = readModelPair(frameB + 4.0);
                vec3 v0b = decodeModelPosition3(vec3(b0.x, b0.y, b1.x));
                vec3 v1b = decodeModelPosition3(vec3(b1.y, b2.x, b2.y));
                vec3 v2b = decodeModelPosition3(vec3(b3.x, b3.y, b4.x));
                v0 = mix(v0a, v0b, animation.z);
                v1 = mix(v1a, v1b, animation.z);
                v2 = mix(v2a, v2b, animation.z);
            }
            float triangleT;
            vec3 barycentric, normal;
            if (modelTriangleHit(ro, rd, v0, v1, v2, hitT, triangleT, barycentric, normal)) {
                float uvRecord = info.z + triangleIndex * 3.0;
                vec2 uv0 = readModelPair(uvRecord) / 4095.0;
                vec2 uv1 = readModelPair(uvRecord + 1.0) / 4095.0;
                vec2 uv2 = readModelPair(uvRecord + 2.0) / 4095.0;
                hitT = triangleT;
                hitUv = uv0 * barycentric.x + uv1 * barycentric.y + uv2 * barycentric.z;
                hitNormal = normal;
                found = true;
            }
        }
        node = escape;
    }
    return found;
}

void tracePlayer(vec4 a, vec4 b, vec3 ro, vec3 rd, inout float tBest, inout vec3 col) {
    if (b.x < -0.5) return;
    vec2 rel = ro.xy - a.xy;
    float d2 = dot(rel, rel);
    // cheap reject: ray's closest horizontal approach to the player
    vec2 dh = rd.xy;
    float tc = -dot(rel, dh) / max(dot(dh, dh), 1e-6);
    if (tc > 0.0) { vec2 cp = rel + dh * tc; if (dot(cp, cp) > 0.62 && d2 > 0.62) return; }
    vec2 f = vec2(cos(a.z), sin(a.z));
    vec2 r = vec2(-f.y, f.x);
    if (uView.w > 0.5) {
        float meshRange = uView.w < 1.5 ? 10.0 : (uView.w < 2.5 ? 24.0 : 70.0);
        if (d2 < meshRange * meshRange) {
            vec3 localRo = vec3(dot(rel, f), dot(rel, r), ro.z - b.w);
            vec3 localRd = vec3(dot(rd.xy, f), dot(rd.xy, r), rd.z);
            vec4 modelInfo = b.x > 0.5 ? uPlayerInfo1 : uPlayerInfo0;
            float modelT;
            vec2 modelUv;
            vec3 modelNormal;
            if (traceGoldSrcMesh(localRo, localRd, modelInfo, tBest, modelT, modelUv, modelNormal)) {
                vec4 texel = texture2D(playerSkinTex, modelUv);
                vec3 normalWorld = vec3(f * modelNormal.x + r * modelNormal.y, modelNormal.z);
                float lighting = 0.60 + 0.40 * max(dot(normalWorld, normalize(toSun)), 0.0);
                col = texel.rgb * lighting;
                if (b.z > 0.5) col = mix(col, vec3(1.0), 0.8);
                tBest = modelT;
            }
            return;
        }
    }

    vec3 lo = vec3(dot(rel, f), dot(rel, r), ro.z - b.w);
    vec3 ld = vec3(dot(rd.xy, f), dot(rd.xy, r), rd.z);
    float tb = tBest;
    vec3 n = vec3(0.0), nn = vec3(0.0);
    vec3 pc = vec3(0.0);
    vec3 teamC = b.x > 0.5 ? vec3(0.22, 0.48, 0.95) : vec3(0.95, 0.48, 0.14);
    vec3 teamD = teamC * 0.55;
    vec3 skin = vec3(0.86, 0.66, 0.52);
    vec3 pants = vec3(0.18, 0.20, 0.24);
    float sw = sin(a.w) * 0.11 * b.y;           // walk swing (b.y = speed 0..1)
    if (boxHit(lo, ld, vec3(-0.26, -0.36, 0.0), vec3(0.70, 0.36, 1.80), tb, nn)) {
        tb = tBest;
        if (boxHit(lo, ld, vec3(-0.13 + sw, -0.20, 0.0), vec3(0.09 + sw, -0.03, 0.80), tb, n)) { pc = pants; nn = n; }
        if (boxHit(lo, ld, vec3(-0.13 - sw, 0.03, 0.0), vec3(0.09 - sw, 0.20, 0.80), tb, n)) { pc = pants; nn = n; }
        if (boxHit(lo, ld, vec3(-0.14, -0.24, 0.80), vec3(0.14, 0.24, 1.46), tb, n)) { pc = teamC; nn = n; }
        if (boxHit(lo, ld, vec3(-0.15, -0.25, 0.80), vec3(0.15, 0.25, 0.92), tb, n)) { pc = teamD; nn = n; }
        if (boxHit(lo, ld, vec3(-0.12, -0.12, 1.48), vec3(0.12, 0.12, 1.72), tb, n)) { pc = skin; nn = n; }
        if (boxHit(lo, ld, vec3(-0.14, -0.14, 1.64), vec3(0.14, 0.14, 1.78), tb, n)) { pc = teamD; nn = n; }
        if (boxHit(lo, ld, vec3(-0.06, -0.32, 0.95), vec3(0.14, -0.24, 1.40), tb, n)) { pc = teamC; nn = n; }
        if (boxHit(lo, ld, vec3(0.00, 0.24, 1.05), vec3(0.36, 0.32, 1.38), tb, n)) { pc = teamC; nn = n; }
        if (boxHit(lo, ld, vec3(0.12, 0.12, 1.06), vec3(0.66, 0.22, 1.18), tb, n)) { pc = vec3(0.09, 0.09, 0.11); nn = n; }
        if (tb < tBest) {
            vec3 nw = vec3(f * nn.x + r * nn.y, nn.z);
            float L = texture2D(mapTex, a.xy / vec2(MAPW, MAPH)).b;
            float sh = 0.42 + 0.58 * max(dot(nw, toSun), 0.0) * (0.5 + 0.5 * L);
            col = pc * (ambCol * 0.7 + sunCol * 0.6 * (sh - 0.42) + 0.15) * 1.25;
            col = mix(col, vec3(1.0), clamp(b.z, 0.0, 1.0) * 0.8);
            tBest = tb;
        }
    }
}

float contactShadow(vec4 a, vec4 b, vec2 p) {
    if (b.x < -0.5) return 1.0;
    vec2 d = p - a.xy;
    return 1.0 - 0.5 * exp(-dot(d, d) * 7.0);
}

void traceBullet(vec4 B, vec3 ro, vec3 rd, float tBest, inout vec3 add) {
    vec3 start = vec3(B.xy, 1.25);
    vec3 segment = vec3(B.zw, 1.25) - start;
    float segmentLength2 = dot(segment, segment);
    if (segmentLength2 < 1e-6) return;
    vec3 fromStart = ro - start;
    float raySegment = dot(rd, segment);
    float rayFromStart = dot(rd, fromStart);
    float segmentFromStart = dot(segment, fromStart);
    float denominator = segmentLength2 - raySegment * raySegment;
    float segmentT = abs(denominator) < 1e-6
        ? clamp(-segmentFromStart / segmentLength2, 0.0, 1.0)
        : clamp((segmentFromStart - raySegment * rayFromStart) / denominator, 0.0, 1.0);
    vec3 closestOnSegment = start + segment * segmentT;
    float rayT = dot(closestOnSegment - ro, rd);
    if (rayT < 0.05 || rayT > tBest) return;
    vec3 delta = ro + rd * rayT - closestOnSegment;
    float distance2 = dot(delta, delta);
    add += vec3(1.0, 0.82, 0.42) * (0.24 * exp(-distance2 * 4200.0) + 0.035 * exp(-distance2 * 380.0));
}

vec3 weaponView(vec3 rv, float wid, vec3 teamC, out float hit, out float depth) {
    hit = 0.0;
    float kick = uSt.z;
    vec3 off = vec3(0.30 - kick * 0.08, 0.07 + uView.x, -0.04 + uView.y + kick * 0.03);
    vec3 lo = -off;
    float tb = 99.0;
    vec3 n = vec3(0.0), nn = vec3(0.0);
    vec3 pc = vec3(0.0);
    vec3 steel = vec3(0.13, 0.14, 0.16);
    vec3 grip = vec3(0.07, 0.07, 0.08);
    if (wid < 0.5) {
        if (boxHit(lo, rv, vec3(0.40, 0.09, -0.19), vec3(0.82, 0.20, -0.12), tb, n)) { pc = steel; nn = n; }
        if (boxHit(lo, rv, vec3(0.38, 0.10, -0.32), vec3(0.54, 0.19, -0.19), tb, n)) { pc = grip; nn = n; }
        if (boxHit(lo, rv, vec3(0.28, 0.05, -0.46), vec3(0.62, 0.25, -0.24), tb, n)) { pc = teamC * 0.6; nn = n; }
    } else if (wid < 1.5) {
        if (boxHit(lo, rv, vec3(0.34, 0.08, -0.23), vec3(0.98, 0.20, -0.11), tb, n)) { pc = steel; nn = n; }
        if (boxHit(lo, rv, vec3(0.98, 0.12, -0.19), vec3(1.34, 0.16, -0.15), tb, n)) { pc = grip; nn = n; }
        if (boxHit(lo, rv, vec3(0.58, 0.10, -0.36), vec3(0.68, 0.17, -0.23), tb, n)) { pc = grip; nn = n; }
        if (boxHit(lo, rv, vec3(0.24, 0.10, -0.22), vec3(0.36, 0.19, -0.10), tb, n)) { pc = grip; nn = n; }
        if (boxHit(lo, rv, vec3(0.30, 0.04, -0.50), vec3(0.64, 0.26, -0.26), tb, n)) { pc = teamC * 0.6; nn = n; }
    } else if (wid < 2.5) {
        if (boxHit(lo, rv, vec3(0.34, 0.07, -0.22), vec3(1.10, 0.13, -0.16), tb, n)) { pc = steel; nn = n; }
        if (boxHit(lo, rv, vec3(0.34, 0.14, -0.22), vec3(1.10, 0.20, -0.16), tb, n)) { pc = steel; nn = n; }
        if (boxHit(lo, rv, vec3(0.30, 0.07, -0.30), vec3(0.70, 0.20, -0.22), tb, n)) { pc = vec3(0.35, 0.22, 0.12); nn = n; }
        if (boxHit(lo, rv, vec3(0.28, 0.04, -0.50), vec3(0.66, 0.26, -0.28), tb, n)) { pc = teamC * 0.6; nn = n; }
    } else {
        if (boxHit(lo, rv, vec3(0.34, 0.10, -0.21), vec3(1.14, 0.17, -0.14), tb, n)) { pc = steel; nn = n; }
        if (boxHit(lo, rv, vec3(1.14, 0.12, -0.19), vec3(1.40, 0.15, -0.16), tb, n)) { pc = grip; nn = n; }
        if (boxHit(lo, rv, vec3(0.62, 0.105, -0.13), vec3(0.92, 0.165, -0.06), tb, n)) { pc = vec3(0.05); nn = n; }
        if (boxHit(lo, rv, vec3(0.26, 0.09, -0.22), vec3(0.40, 0.18, -0.10), tb, n)) { pc = grip; nn = n; }
        if (boxHit(lo, rv, vec3(0.30, 0.04, -0.50), vec3(0.64, 0.26, -0.26), tb, n)) { pc = teamC * 0.6; nn = n; }
    }
    depth = tb;
    if (tb < 90.0) {
        hit = 1.0;
        float l = 0.55 + 0.45 * max(dot(nn, normalize(vec3(-0.3, -0.5, 0.8))), 0.0);
        return pc * l * 1.5 + 0.03;
    }
    return vec3(0.0);
}

void main() {
    vec2 uv = openfl_TextureCoordv;
    float aspect = 16.0 / 9.0;
    vec2 sc = vec2((uv.x - 0.5) * 2.0 * TANH, -(uv.y - 0.5) * 2.0 * TANH / aspect);
    float yaw = uCam.z, pitch = uCam.w;
    vec2 f = vec2(cos(yaw), sin(yaw));
    vec2 r = vec2(-f.y, f.x);
    float cp = cos(pitch), sp = sin(pitch);
    vec3 fwd3 = vec3(f * cp, sp);
    vec3 up3 = vec3(-f * sp, cp);
    vec3 rd = normalize(fwd3 + vec3(r, 0.0) * sc.x + up3 * sc.y);
    vec3 ro = vec3(uCam.xy, uSt.y);

    // ---- walls / floor: DDA over the tile grid with per-tile heights -----------------------------------------------
    vec2 dh = rd.xy;
    vec2 cell = floor(ro.xy);
    vec2 stp = vec2(rd.x > 0.0 ? 1.0 : -1.0, rd.y > 0.0 ? 1.0 : -1.0);
    vec2 invd = 1.0 / max(abs(dh), vec2(1e-5));
    vec2 tmax = vec2(rd.x > 0.0 ? cell.x + 1.0 - ro.x : ro.x - cell.x, rd.y > 0.0 ? cell.y + 1.0 - ro.y : ro.y - cell.y) * invd;
    float tFloor = rd.z < -1e-4 ? -ro.z / rd.z : 1e9;
    float kind = 0.0;               // 0 sky, 1 wall, 2 top, 3 floor
    float tHit = MAXD;
    float side = 0.0;
    float tEnter = 0.0;
    vec4 hc = vec4(0.0);
    vec2 hcell = vec2(0.0);
    float hh = 0.0;
    for (int i = 0; i < 90; i++) {
        if (tmax.x < tmax.y) { tEnter = tmax.x; cell.x += stp.x; tmax.x += invd.x; side = 0.0; }
        else { tEnter = tmax.y; cell.y += stp.y; tmax.y += invd.y; side = 1.0; }
        if (tEnter >= tFloor || tEnter >= MAXD) break;
        float zE = ro.z + rd.z * tEnter;
        if (rd.z > 0.0 && zE > 3.7) break;
        vec4 c = cellAt(cell);
        float h = c.r * 5.1;
        if (h > 0.01) {
            if (zE < h) { kind = 1.0; tHit = tEnter; hc = c; hcell = cell; hh = h; break; }
            if (rd.z < 0.0) {
                float tt = (h - ro.z) / rd.z;
                if (tt <= min(tmax.x, tmax.y) && tt < tFloor) { kind = 2.0; tHit = tt; hc = c; hcell = cell; hh = h; break; }
            }
        }
    }
    if (kind < 0.5 && tFloor < MAXD) { kind = 3.0; tHit = tFloor; }

    vec3 col;
    vec3 hp = ro + rd * tHit;
    if (kind > 2.5) {
        vec4 fc = cellAt(floor(hp.xy));
        float L = texture2D(mapTex, hp.xy / vec2(MAPW, MAPH)).b;
        vec3 alb = floorColor(floor(fc.g * 255.0 + 0.5), hp.xy);
        // site markings
        vec2 sa = uSite.xy + 0.5, sb = uSite.zw + 0.5;
        float da = length(hp.xy - sa), db = length(hp.xy - sb);
        float ring = 0.0;
        float rda = abs(da - 5.6), rdb = abs(db - 5.6);
        float dash = step(0.5, fract((atan(hp.y - sa.y, hp.x - sa.x) + (db < da ? 0.0 : 0.0)) * 2.4));
        if (da < 6.4) ring = max(ring, step(rda, 0.16) * dash);
        if (db < 6.4) ring = max(ring, step(rdb, 0.16) * step(0.5, fract(atan(hp.y - sb.y, hp.x - sb.x) * 2.4)));
        alb = mix(alb, vec3(0.92, 0.70, 0.10), ring);
        float tint = step(da, 5.6) + step(db, 5.6);
        alb = mix(alb, alb * vec3(1.0, 0.82, 0.78), min(tint, 1.0) * 0.6);
        vec2 qa = (hp.xy - sa) / 1.9, qb = (hp.xy - sb) / 1.9;
        float la = min(min(sdSeg(qa, vec2(-0.7, 0.9), vec2(0.0, -0.9)), sdSeg(qa, vec2(0.7, 0.9), vec2(0.0, -0.9))), sdSeg(qa, vec2(-0.35, 0.25), vec2(0.35, 0.25)));
        float bar = sdSeg(qb, vec2(-0.5, -0.9), vec2(-0.5, 0.9));
        float bt = abs(length(qb - vec2(-0.5, -0.45)) - 0.45);
        float bb = abs(length(qb - vec2(-0.5, 0.45)) - 0.45);
        float lb = min(bar, min(qb.x > -0.5 ? bt : 9.0, qb.x > -0.5 ? bb : 9.0));
        float letter = max(step(la, 0.11) * step(da, 2.2), step(lb, 0.11) * step(db, 2.2));
        alb = mix(alb, vec3(0.95, 0.36, 0.14), letter);
        float shadow = 1.0;
                shadow *= contactShadow(uP0a, uP0b, hp.xy);
        shadow *= contactShadow(uP1a, uP1b, hp.xy);
        shadow *= contactShadow(uP2a, uP2b, hp.xy);
        shadow *= contactShadow(uP3a, uP3b, hp.xy);
        shadow *= contactShadow(uP4a, uP4b, hp.xy);
        shadow *= contactShadow(uP5a, uP5b, hp.xy);
        shadow *= contactShadow(uP6a, uP6b, hp.xy);
        shadow *= contactShadow(uP7a, uP7b, hp.xy);
        shadow *= contactShadow(uP8a, uP8b, hp.xy);
        shadow *= contactShadow(uP9a, uP9b, hp.xy);
        shadow *= contactShadow(uP10a, uP10b, hp.xy);
        shadow *= contactShadow(uP11a, uP11b, hp.xy);

        col = alb * (ambCol * 0.9 + sunCol * 0.85 * L) * (0.5 + 0.5 * L) * shadow * 1.5;
    } else if (kind > 1.5) {
        col = vec3(0.30, 0.29, 0.28) * (ambCol + sunCol * 0.4);
    } else if (kind > 0.5) {
        float sgn = side < 0.5 ? stp.x : stp.y;
        vec3 nrm = side < 0.5 ? vec3(-sgn, 0.0, 0.0) : vec3(0.0, -sgn, 0.0);
        float u = side < 0.5 ? hp.y : hp.x;
        float mat = floor(hc.g * 255.0 + 0.5);
        vec3 alb = wallColor(mat, hcell, u, hp.z);
        float lam = max(dot(nrm, toSun), 0.0);
        float dirt = 0.72 + 0.28 * smoothstep(0.0, 1.4, hp.z);
        col = alb * (ambCol * 0.9 + sunCol * 0.95 * lam) * dirt * 1.5;
    } else {
        col = skyColor(rd);
        tHit = 400.0;
    }

    // ---- soldiers, bullets, bomb ---------------------------------------------------------------------------------------
    float tBest = tHit;
        tracePlayer(uP0a, uP0b, ro, rd, tBest, col);
    tracePlayer(uP1a, uP1b, ro, rd, tBest, col);
    tracePlayer(uP2a, uP2b, ro, rd, tBest, col);
    tracePlayer(uP3a, uP3b, ro, rd, tBest, col);
    tracePlayer(uP4a, uP4b, ro, rd, tBest, col);
    tracePlayer(uP5a, uP5b, ro, rd, tBest, col);
    tracePlayer(uP6a, uP6b, ro, rd, tBest, col);
    tracePlayer(uP7a, uP7b, ro, rd, tBest, col);
    tracePlayer(uP8a, uP8b, ro, rd, tBest, col);
    tracePlayer(uP9a, uP9b, ro, rd, tBest, col);
    tracePlayer(uP10a, uP10b, ro, rd, tBest, col);
    tracePlayer(uP11a, uP11b, ro, rd, tBest, col);

    if (uBomb.z > 0.5) {
        vec3 nb = vec3(0.0);
        float tb = tBest;
        vec3 bo = ro - vec3(uBomb.xy, 0.0);
        if (boxHit(bo, rd, vec3(-0.26, -0.17, 0.0), vec3(0.26, 0.17, 0.26), tb, nb)) {
            tBest = tb;
            col = vec3(0.24, 0.27, 0.20) * (0.5 + 0.5 * max(dot(nb, toSun), 0.0)) * 1.4;
            vec3 pb = bo + rd * tb;
            col = mix(col, vec3(1.0, 0.1, 0.05), step(abs(pb.x), 0.12) * step(0.255, pb.z) * (0.5 + 0.5 * uFx.w));
        }
    }
    vec3 add = vec3(0.0);
        traceBullet(uB0, ro, rd, tBest, add);
    traceBullet(uB1, ro, rd, tBest, add);
    traceBullet(uB2, ro, rd, tBest, add);
    traceBullet(uB3, ro, rd, tBest, add);
    traceBullet(uB4, ro, rd, tBest, add);
    traceBullet(uB5, ro, rd, tBest, add);
    traceBullet(uB6, ro, rd, tBest, add);
    traceBullet(uB7, ro, rd, tBest, add);
    traceBullet(uB8, ro, rd, tBest, add);
    traceBullet(uB9, ro, rd, tBest, add);
    traceBullet(uB10, ro, rd, tBest, add);
    traceBullet(uB11, ro, rd, tBest, add);
    traceBullet(uB12, ro, rd, tBest, add);
    traceBullet(uB13, ro, rd, tBest, add);
    traceBullet(uB14, ro, rd, tBest, add);
    traceBullet(uB15, ro, rd, tBest, add);
    traceBullet(uB16, ro, rd, tBest, add);
    traceBullet(uB17, ro, rd, tBest, add);
    traceBullet(uB18, ro, rd, tBest, add);
    traceBullet(uB19, ro, rd, tBest, add);

    if (uBomb.z > 0.5) {
        vec3 oc = vec3(uBomb.xy, 0.32) - ro;
        float tcb = dot(oc, rd);
        if (tcb > 0.05 && tcb < tBest + 0.3) {
            float d2 = dot(oc, oc) - tcb * tcb;
            add += vec3(1.0, 0.12, 0.05) * uFx.w * (0.02 / (d2 + 0.012));
        }
    }
    col += add;

    // ---- fog -----------------------------------------------------------------------------------------------------------
    float fog = 1.0 - exp(-min(tBest, 120.0) * 0.022);
    col = mix(col, hazeCol * 0.95, fog * (kind < 0.5 ? 0.0 : 1.0));

    // ---- first person weapon -------------------------------------------------------------------------------------------
    vec3 rv = normalize(vec3(1.0, sc.x, sc.y));
    if (uView.w > 0.5) {
        vec4 weaponInfo = uSt.w < 0.5 ? uWeaponMeshInfo0 : (uSt.w < 1.5 ? uWeaponMeshInfo1 :
            (uSt.w < 2.5 ? uWeaponMeshInfo2 : uWeaponMeshInfo3));
        float frameBase = uSt.w < 0.5 ? uWeaponFrameBase.x : (uSt.w < 1.5 ? uWeaponFrameBase.y :
            (uSt.w < 2.5 ? uWeaponFrameBase.z : uWeaponFrameBase.w));
        float weaponT;
        vec2 weaponUv;
        vec3 weaponNormal;
        if (uFx.z < 0.5 && sc.x >= uWeaponScreenBounds.x && sc.x <= uWeaponScreenBounds.y &&
            sc.y >= uWeaponScreenBounds.z && sc.y <= uWeaponScreenBounds.w) {
            if (traceGoldSrcAnimatedMesh(vec3(0.0), rv, weaponInfo, frameBase,
                uWeaponAnim, 99.0, weaponT, weaponUv, weaponNormal)) {
                vec4 texel = texture2D(weaponSkinTex, weaponUv);
                float lighting = 0.72 + 0.28 * max(dot(weaponNormal, normalize(vec3(-0.3, -0.5, 0.8))), 0.0);
                col = texel.rgb * lighting;
            }
        }
    } else {
        vec3 teamV = uView.z > 0.5 ? vec3(0.22, 0.48, 0.95) : vec3(0.95, 0.48, 0.14);
        float whit, wdepth;
        vec3 wc = weaponView(rv, uSt.w, teamV, whit, wdepth);
        if (whit > 0.5 && uFx.z < 0.5) col = wc;
    }
    // muzzle flash
    if (uFx.y > 0.01 && uFx.z < 0.5) {
        float mzx = uSt.w < 0.5 ? 0.86 : (uSt.w < 1.5 ? 1.38 : (uSt.w < 2.5 ? 1.14 : 1.44));
        vec3 mp = vec3(mzx + 0.30 - uSt.z * 0.08, 0.21 + uView.x, -0.20 + uView.y + uSt.z * 0.03);
        float tcm = dot(mp, rv);
        vec3 pd = mp - rv * tcm;
        col += vec3(1.0, 0.82, 0.4) * uFx.y * exp(-dot(pd, pd) * 160.0) * 1.3;
    }

    // ---- post ------------------------------------------------------------------------------------------------------------
    vec2 vq = uv - 0.5;
    col *= 1.0 - 0.55 * dot(vq, vq);
    col = pow(max(col, vec3(0.0)), vec3(0.85));
    col = mix(col, vec3(1.0, 0.05, 0.05) * dot(col, vec3(0.5)) + vec3(0.35, 0.0, 0.0), uFx.x * 0.8 * smoothstep(0.25, 0.95, length(vq) * 1.7));
    if (uFx.z > 0.5) col = vec3(dot(col, vec3(0.33))) * 0.55;
    gl_FragColor = vec4(col, 1.0);
}
