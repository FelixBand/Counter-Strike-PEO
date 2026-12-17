"""Tiny perspective-correct software rasterizer for GoldSrc studio meshes."""
import numpy as np

LIGHT = np.array([-0.45, 0.25, 0.86]); LIGHT /= np.linalg.norm(LIGHT)   # view space: fwd, left, up

def mesh_triangles(mdl, bones, ambient=0.50, shade=0.62, light=LIGHT):
    """Yield (positions 3x3, uv 3x2 in texels, per-vertex light 3, texture) for body 0 of every bodypart."""
    for _, models in mdl.bodyparts:
        m = models[0]
        if not len(m['verts']): continue
        B = np.array(bones)
        v = np.einsum('nij,nj->ni', B[m['vbone']][:, :, :3], m['verts']) + B[m['vbone']][:, :, 3]
        n = np.einsum('nij,nj->ni', B[m['nbone']][:, :, :3], m['norms'])
        n /= np.maximum(np.linalg.norm(n, axis=1, keepdims=True), 1e-9)
        lit = np.clip(ambient + shade*np.clip(n @ light, 0, 1) + 0.08*n[:, 2], 0, 1.25)
        for skinref, tris in m['meshes']:
            tex = mdl.texture_for(skinref)
            for t in tris:
                uv = t[:, 2:4].astype(float)
                if tex['flags'] & 2:       # chrome: coordinates follow the normal
                    uv = np.stack([(n[t[:, 1], 1]*0.5+0.5)*tex['w'], (0.5-n[t[:, 1], 2]*0.5)*tex['h']], 1)
                yield v[t[:, 0]], uv, lit[t[:, 1]], tex

class Canvas:
    def __init__(self, w, h):
        self.w, self.h = w, h
        self.rgb = np.zeros((h, w, 3), np.float32)
        self.a = np.zeros((h, w), bool)
        self.iz = np.zeros((h, w), np.float32)

    def draw(self, screen, depth, uv, lit, tex):
        """screen 3x2 pixels, depth 3 (positive distance)."""
        x0, y0 = np.floor(screen.min(0)).astype(int); x1, y1 = np.ceil(screen.max(0)).astype(int)
        x0, y0, x1, y1 = max(x0, 0), max(y0, 0), min(x1, self.w), min(y1, self.h)
        if x0 >= x1 or y0 >= y1: return
        (ax, ay), (bx, by), (cx, cy) = screen
        den = (by-cy)*(ax-cx) + (cx-bx)*(ay-cy)
        if abs(den) < 1e-9: return
        X = np.arange(x0, x1)+0.5; Y = (np.arange(y0, y1)+0.5)[:, None]
        l0 = ((by-cy)*(X-cx) + (cx-bx)*(Y-cy))/den
        l1 = ((cy-ay)*(X-cx) + (ax-cx)*(Y-cy))/den
        l2 = 1-l0-l1
        inside = (l0 >= -1e-6) & (l1 >= -1e-6) & (l2 >= -1e-6)
        if not inside.any(): return
        iz = l0/depth[0] + l1/depth[1] + l2/depth[2]
        ys, xs = np.nonzero(inside & (iz > self.iz[y0:y1, x0:x1]))
        if not len(ys): return
        L = np.stack([l0[ys, xs]/depth[0], l1[ys, xs]/depth[1], l2[ys, xs]/depth[2]], 1)
        z = iz[ys, xs]
        L /= z[:, None]
        st = L @ uv; lv = L @ lit
        T = tex['rgba']; th, tw = T.shape[:2]
        tx = np.clip(st[:, 0], 0, tw-1); ty = np.clip(st[:, 1], 0, th-1)
        ix, iy = tx.astype(int), ty.astype(int)
        jx, jy = np.minimum(ix+1, tw-1), np.minimum(iy+1, th-1)
        fx, fy = (tx-ix)[:, None], (ty-iy)[:, None]
        c = (T[iy, ix]*(1-fx)*(1-fy) + T[iy, jx]*fx*(1-fy) + T[jy, ix]*(1-fx)*fy + T[jy, jx]*fx*fy)
        keep = c[:, 3] > 127
        ys, xs, z, c, lv = ys[keep]+y0, xs[keep]+x0, z[keep], c[keep], lv[keep]
        self.rgb[ys, xs] = c[:, :3]*lv[:, None]
        self.a[ys, xs] = True
        self.iz[ys, xs] = z

    def resolve(self, ss):
        """Box-filter down by ss, returns uint8 RGBA with straight alpha."""
        h, w = self.h//ss, self.w//ss
        a = self.a[:h*ss, :w*ss].reshape(h, ss, w, ss).astype(np.float32)
        rgb = (self.rgb[:h*ss, :w*ss].reshape(h, ss, w, ss, 3)*a[..., None]).sum((1, 3))
        cov = a.sum((1, 3))
        out = np.zeros((h, w, 4), np.uint8)
        out[..., :3] = np.clip(rgb/np.maximum(cov, 1)[..., None], 0, 255)
        out[..., 3] = np.round(cov*255/(ss*ss))
        return out

def clip_near(p, uv, lit, near):
    """Clip a view-space triangle (x = depth) against x >= near; yields triangles."""
    d = p[:, 0] - near
    if (d >= 0).all(): yield p, uv, lit; return
    if (d < 0).all(): return
    V = np.column_stack([p, uv, lit]); out = []
    for i in range(3):
        a, b, da, db = V[i], V[(i+1) % 3], d[i], d[(i+1) % 3]
        if da >= 0: out.append(a)
        if (da >= 0) != (db >= 0): out.append(a + (b-a)*(da/(da-db)))
    for i in range(2, len(out)):
        T = np.array([out[0], out[i-1], out[i]])
        yield T[:, :3], T[:, 3:5], T[:, 5]
