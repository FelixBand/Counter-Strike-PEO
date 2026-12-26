#pragma header
// The circular, scrolling minimap (GTA III style). The sprite is just a blank square; this samples the big radar picture around the
// player, turned so the way you look is up, and cuts it to a circle with a rim and a faint view cone.
uniform sampler2D radarTex;
uniform vec4 uA;    // centre u, centre v (the player on the radar picture), half the window in u, half the window in v
uniform vec4 uB;    // cos, sin of the rotation that puts your view direction at the top; z = 1: the spectator's overview (square, no cone)

void main() {
    vec2 q = (openfl_TextureCoordv - vec2(0.5)) * 2.0;           // -1..1 across the window, y down
    float r = uB.z > 0.5 ? 0.95 * max(abs(q.x), abs(q.y)) : length(q);
    float edge = 1.0 - smoothstep(0.985, 1.0, r);
    if (edge <= 0.0) {
        gl_FragColor = vec4(0.0);
        return;
    }
    vec2 d = vec2(q.x * uB.x + q.y * uB.y, -q.x * uB.y + q.y * uB.x);      // screen offset -> offset on the map
    vec2 uv = uA.xy + d * uA.zw;
    vec4 base = vec4(vec3(0.02, 0.09, 0.03) * 0.72, 0.72);                // premultiplied: where the map has nothing
    vec4 col = base;
    if (uv.x >= 0.0 && uv.x <= 1.0 && uv.y >= 0.0 && uv.y <= 1.0) {
        vec4 t = texture2D(radarTex, uv);
        col = t + base * (1.0 - t.a);
    }
    float ang = atan(q.x, -q.y);                                           // 0 = straight up
    float cone = uB.z > 0.5 ? 0.0 : (1.0 - smoothstep(0.55, 0.85, abs(ang))) * (1.0 - smoothstep(0.1, 0.8, r));
    col.rgb += vec3(0.11) * cone * col.a;
    float rim = smoothstep(0.945, 0.96, r);                                // a light ring around it
    col = mix(col, vec4(0.20, 0.22, 0.20, 1.0), rim); // dark charcoal minimap border
    gl_FragColor = col * edge;
}
