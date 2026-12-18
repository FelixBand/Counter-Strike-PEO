#pragma header
// World renderer: tile-map raycaster plus animated player billboards.
// First-person weapons are ordinary sprites drawn over this (see script.lua), so nothing here traces meshes.
uniform sampler2D mapTex;
uniform sampler2D ctTex;       // baked GIGN poses
uniform sampler2D tTex;        // baked guerilla poses
uniform vec4 uCam;    // x, y (tiles), yaw, pitch
uniform vec4 uSt;     // time, eye height (tiles), tan(half horizontal fov), scoped (0/1)
uniform vec4 uFx;     // damage flash, tracer count, dead (0/1), bomb pulse
uniform vec4 uBomb;   // x, y, active, 0
uniform vec4 uSite;   // ax, ay, bx, by
uniform vec4 uP0a; uniform vec4 uP0b; uniform vec4 uP0c;
uniform vec4 uP1a; uniform vec4 uP1b; uniform vec4 uP1c;
uniform vec4 uP2a; uniform vec4 uP2b; uniform vec4 uP2c;
uniform vec4 uP3a; uniform vec4 uP3b; uniform vec4 uP3c;
uniform vec4 uP4a; uniform vec4 uP4b; uniform vec4 uP4c;
uniform vec4 uP5a; uniform vec4 uP5b; uniform vec4 uP5c;
uniform vec4 uP6a; uniform vec4 uP6b; uniform vec4 uP6c;
uniform vec4 uP7a; uniform vec4 uP7b; uniform vec4 uP7c;
uniform vec4 uP8a; uniform vec4 uP8b; uniform vec4 uP8c;
uniform vec4 uP9a; uniform vec4 uP9b; uniform vec4 uP9c;
uniform vec4 uP10a; uniform vec4 uP10b; uniform vec4 uP10c;
uniform vec4 uP11a; uniform vec4 uP11b; uniform vec4 uP11c;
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
#define UNITS 40.0             // GoldSrc units per map tile
#define DIRS 12.0
#define CELL vec2(160.0, 128.0)
#define COLS 25.0
#define ATLAS 4096.0
#define PXU 1.6666667          // cell pixels per unit
#define DEATH_POSE 52.0
#define DEATH_SCALE 0.68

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

// ---- soldiers -----------------------------------------------------------------------------------------------------------
// Each soldier is a camera-facing vertical plane. The atlas holds every pose from 12 view angles; legs and torso are
// separate layers (GoldSrc "gait" blending), so someone can strafe one way while aiming another.
vec4 cellTexel(float team, float pose, float dir, vec2 px) {
    if (px.x < 1.0 || px.y < 1.0 || px.x > CELL.x - 1.0 || px.y > CELL.y - 1.0) return vec4(0.0);
    float index = pose * DIRS + dir;
    vec2 cell = vec2(mod(index, COLS), floor((index + 0.5) / COLS));
    vec2 uv = (cell * CELL + px) / ATLAS;
    if (team > 0.5) return texture2D(ctTex, uv);
    return texture2D(tTex, uv);
}

float viewDir(vec2 toCam, float yaw) {
    vec2 f = vec2(cos(yaw), sin(yaw));
    float phi = atan(dot(toCam, vec2(-f.y, f.x)), dot(toCam, f));
    return mod(floor(phi / (6.2831853 / DIRS) + 0.5), DIRS);
}

// a: x, y, aim yaw, feet height   b: team (-1 = empty), leg pose (-1 = whole body), torso pose, leg yaw
// c: torso height offset (units), hit flash
void tracePlayer(vec4 a, vec4 b, vec4 c, vec3 ro, vec3 rd, inout float tBest, inout vec3 col) {
    if (b.x < -0.5) return;
    vec2 toCam = ro.xy - a.xy;
    float dist = length(toCam);
    if (dist < 0.05) return;
    vec2 n = toCam / dist;
    float denom = dot(rd.xy, n);
    if (denom > -1e-4) return;
    float t = -dist / denom;
    if (t <= 0.05 || t >= tBest) return;
    vec3 h = ro + rd * t;
    float side = dot(h.xy - a.xy, vec2(n.y, -n.x)) * UNITS;
    float z = (h.z - a.w) * UNITS;
    float scale = (b.z >= DEATH_POSE && b.z < DEATH_POSE + 10.0) ? DEATH_SCALE : 1.0;
    if (abs(side) > 48.0 / scale || z < -6.0 || z > 112.0) return;

    vec2 px = vec2(CELL.x * 0.5 + side * PXU * scale, CELL.y - 4.0 * PXU - z * PXU * scale);
    float dir = viewDir(n, a.z);
    vec4 texel;                                                   // premultiplied alpha
    if (b.y > -0.5) {
        // the torso follows the pelvis of the gait pose
        vec4 top = cellTexel(b.x, b.z, dir, vec2(px.x, px.y + c.x * PXU));
        vec4 legs = cellTexel(b.x, b.y, viewDir(n, b.w), px);
        texel = top + legs * (1.0 - top.a);
    } else {
        texel = cellTexel(b.x, b.z, dir, px);
    }
    if (texel.a < 0.02) return;
    // models pick up the baked floor light under their feet, like GoldSrc's lightmap sampling
    float light = 0.72 + 0.55 * texture2D(mapTex, a.xy / vec2(MAPW, MAPH)).b;
    vec3 body = texel.rgb * light;
    body = mix(body, vec3(texel.a), c.y * 0.6);
    col = body + col * (1.0 - texel.a);
    if (texel.a > 0.5) tBest = t;
}

float contactShadow(vec4 a, vec4 b, vec2 p) {
    if (b.x < -0.5) return 1.0;
    vec2 d = p - a.xy;
    return 1.0 - 0.5 * exp(-dot(d, d) * 7.0);
}

void traceBullet(vec4 B, vec3 ro, vec3 rd, float tBest, inout vec3 add) {
    vec3 start = vec3(B.xy, 1.1);
    vec3 segment = vec3(B.zw, 1.1) - start;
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

void main() {
    vec2 uv = openfl_TextureCoordv;
    float aspect = 16.0 / 9.0;
    float tanH = uSt.z;
    vec2 sc = vec2((uv.x - 0.5) * 2.0 * tanH, -(uv.y - 0.5) * 2.0 * tanH / aspect);
    float yaw = uCam.z, pitch = uCam.w;
    vec2 f = vec2(cos(yaw), sin(yaw));
    vec2 r = vec2(-f.y, f.x);
    float cp = cos(pitch), sp = sin(pitch);
    vec3 fwd3 = vec3(f * cp, sp);
    vec3 up3 = vec3(-f * sp, cp);
    vec3 rd = normalize(fwd3 + vec3(r, 0.0) * sc.x + up3 * sc.y);
    vec3 ro = vec3(uCam.xy, uSt.y);

    // outside the scope circle nothing else needs computing
    vec2 lens = (uv - 0.5) * vec2(aspect, 1.0) * 2.0;
    if (uSt.w > 0.5 && dot(lens, lens) > 0.96) { gl_FragColor = vec4(0.0, 0.0, 0.0, 1.0); return; }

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

    // ---- soldiers, bullets, bomb --------------------------------------------------------------------------------------
    float tBest = tHit;
    tracePlayer(uP0a, uP0b, uP0c, ro, rd, tBest, col);
    tracePlayer(uP1a, uP1b, uP1c, ro, rd, tBest, col);
    tracePlayer(uP2a, uP2b, uP2c, ro, rd, tBest, col);
    tracePlayer(uP3a, uP3b, uP3c, ro, rd, tBest, col);
    tracePlayer(uP4a, uP4b, uP4c, ro, rd, tBest, col);
    tracePlayer(uP5a, uP5b, uP5c, ro, rd, tBest, col);
    tracePlayer(uP6a, uP6b, uP6c, ro, rd, tBest, col);
    tracePlayer(uP7a, uP7b, uP7c, ro, rd, tBest, col);
    tracePlayer(uP8a, uP8b, uP8c, ro, rd, tBest, col);
    tracePlayer(uP9a, uP9b, uP9c, ro, rd, tBest, col);
    tracePlayer(uP10a, uP10b, uP10c, ro, rd, tBest, col);
    tracePlayer(uP11a, uP11b, uP11c, ro, rd, tBest, col);

    if (uBomb.z > 0.5) {
        vec3 nb = vec3(0.0);
        float tb = tBest;
        vec3 bo = ro - vec3(uBomb.xy, 0.0);
        if (boxHit(bo, rd, vec3(-0.17, -0.12, 0.0), vec3(0.17, 0.12, 0.14), tb, nb)) {
            tBest = tb;
            col = vec3(0.24, 0.27, 0.20) * (0.5 + 0.5 * max(dot(nb, toSun), 0.0)) * 1.4;
            vec3 pb = bo + rd * tb;
            col = mix(col, vec3(1.0, 0.1, 0.05), step(abs(pb.x), 0.08) * step(0.135, pb.z) * uFx.w);
        }
    }
    // ---- fog ----------------------------------------------------------------------------------------------------------
    float fog = 1.0 - exp(-min(tBest, 120.0) * 0.014);
    col = mix(col, hazeCol * 0.95, fog * (kind < 0.5 ? 0.0 : 1.0));

    vec3 add = vec3(0.0);
    if (uFx.y > 0.5) traceBullet(uB0, ro, rd, tBest, add);
    if (uFx.y > 1.5) traceBullet(uB1, ro, rd, tBest, add);
    if (uFx.y > 2.5) traceBullet(uB2, ro, rd, tBest, add);
    if (uFx.y > 3.5) traceBullet(uB3, ro, rd, tBest, add);
    if (uFx.y > 4.5) traceBullet(uB4, ro, rd, tBest, add);
    if (uFx.y > 5.5) traceBullet(uB5, ro, rd, tBest, add);
    if (uFx.y > 6.5) traceBullet(uB6, ro, rd, tBest, add);
    if (uFx.y > 7.5) traceBullet(uB7, ro, rd, tBest, add);
    if (uFx.y > 8.5) traceBullet(uB8, ro, rd, tBest, add);
    if (uFx.y > 9.5) traceBullet(uB9, ro, rd, tBest, add);
    if (uFx.y > 10.5) traceBullet(uB10, ro, rd, tBest, add);
    if (uFx.y > 11.5) traceBullet(uB11, ro, rd, tBest, add);
    if (uFx.y > 12.5) traceBullet(uB12, ro, rd, tBest, add);
    if (uFx.y > 13.5) traceBullet(uB13, ro, rd, tBest, add);
    if (uFx.y > 14.5) traceBullet(uB14, ro, rd, tBest, add);
    if (uFx.y > 15.5) traceBullet(uB15, ro, rd, tBest, add);
    if (uFx.y > 16.5) traceBullet(uB16, ro, rd, tBest, add);
    if (uFx.y > 17.5) traceBullet(uB17, ro, rd, tBest, add);
    if (uFx.y > 18.5) traceBullet(uB18, ro, rd, tBest, add);
    if (uFx.y > 19.5) traceBullet(uB19, ro, rd, tBest, add);
    if (uBomb.z > 0.5) {
        vec3 oc = vec3(uBomb.xy, 0.2) - ro;
        float tcb = dot(oc, rd);
        if (tcb > 0.05 && tcb < tBest + 0.3) {
            float d2 = dot(oc, oc) - tcb * tcb;
            add += vec3(1.0, 0.12, 0.05) * uFx.w * (0.006 / (d2 + 0.004));
        }
    }
    col += add;

    // ---- post ---------------------------------------------------------------------------------------------------------
    vec2 vq = uv - 0.5;
    col *= 1.0 - 0.35 * dot(vq, vq);
    col = pow(max(col, vec3(0.0)), vec3(0.85));
    col = mix(col, vec3(1.0, 0.05, 0.05) * dot(col, vec3(0.5)) + vec3(0.35, 0.0, 0.0), uFx.x * 0.8 * smoothstep(0.25, 0.95, length(vq) * 1.7));
    if (uFx.z > 0.5) col = vec3(dot(col, vec3(0.33))) * 0.6;
    if (uSt.w > 0.5) {                     // sniper scope: thin black cross inside a soft-edged lens
        vec2 px = abs(uv - 0.5) * vec2(1280.0, 720.0);
        if (px.x < 1.0 || px.y < 1.0) col *= 0.0;
        col *= 1.0 - smoothstep(0.86, 0.96, dot(lens, lens));
    }
    gl_FragColor = vec4(col, 1.0);
}
