"""Minimal GoldSrc studio model (IDST v10) reader. Layouts follow engine/studio.h."""
import struct
import numpy as np

def _s(b): return b.split(b'\0')[0].decode('latin1')

class Mdl:
    def __init__(self, path):
        d = self.d = open(path, 'rb').read()
        if d[:4] != b'IDST': raise ValueError(path + ' is not a studio model')
        o = 8 + 64 + 4 + 15*4 + 4
        h = struct.unpack_from('<26i', d, o)
        (nbones, bonei, _, _, nhit, hiti, nseq, seqi, _, _, ntex, texi, _, nskinref, _, skini,
         nbp, bpi, natt, atti) = h[:20]
        self.bones = []
        for i in range(nbones):
            b = bonei + i*112
            name, parent = _s(d[b:b+32]), struct.unpack_from('<i', d, b+32)[0]
            vals = struct.unpack_from('<6f', d, b+64)
            scale = struct.unpack_from('<6f', d, b+88)
            self.bones.append((name, parent, np.array(vals), np.array(scale)))
        self.seqs = []
        for i in range(nseq):
            s = seqi + i*176
            name = _s(d[s:s+32])
            fps, flags = struct.unpack_from('<fi', d, s+32)
            nev, evi = struct.unpack_from('<2i', d, s+48)
            nframes = struct.unpack_from('<i', d, s+56)[0]
            motiontype, motionbone = struct.unpack_from('<2i', d, s+68)
            nblend, animi = struct.unpack_from('<2i', d, s+120)
            blendtype = struct.unpack_from('<2i', d, s+128)
            blendstart = struct.unpack_from('<2f', d, s+136)
            blendend = struct.unpack_from('<2f', d, s+144)
            events = []
            for e in range(nev):
                frame, ev, typ = struct.unpack_from('<3i', d, evi + e*76)
                events.append((frame, ev, _s(d[evi+e*76+12:evi+e*76+76])))
            self.seqs.append(dict(name=name, fps=fps, frames=nframes, blends=nblend, anim=animi,
                                  blendtype=blendtype, blendstart=blendstart, blendend=blendend,
                                  events=sorted(events), motiontype=motiontype, motionbone=motionbone))
        self.textures = []
        for i in range(ntex):
            t = texi + i*80
            name = _s(d[t:t+64])
            flags, w, h_, idx = struct.unpack_from('<4i', d, t+64)
            pix = np.frombuffer(d, np.uint8, w*h_, idx).reshape(h_, w)
            pal = np.frombuffer(d, np.uint8, 768, idx + w*h_).reshape(256, 3)
            rgba = np.dstack([pal[pix], np.full((h_, w), 255, np.uint8)])
            if flags & 0x40: rgba[..., 3] = np.where(pix == 255, 0, 255)
            self.textures.append(dict(name=name, flags=flags, w=w, h=h_, rgba=rgba))
        self.skin = struct.unpack_from('<%dh' % nskinref, d, skini) if nskinref else ()
        nfam = h[14]
        self.skin_families = [struct.unpack_from('<%dh' % nskinref, d, skini + f*nskinref*2) for f in range(nfam)] if nskinref else []
        self.attachments = []
        for i in range(natt):
            a = atti + i*88
            bone = struct.unpack_from('<i', d, a+36)[0]
            self.attachments.append((bone, np.array(struct.unpack_from('<3f', d, a+40))))
        self.hitboxes = []
        for i in range(nhit):
            bone, group = struct.unpack_from('<2i', d, hiti + i*32)
            lo, hi = struct.unpack_from('<3f', d, hiti+i*32+8), struct.unpack_from('<3f', d, hiti+i*32+20)
            self.hitboxes.append((bone, group, np.array(lo), np.array(hi)))
        self.bodyparts = []
        for i in range(nbp):
            p = bpi + i*76
            name = _s(d[p:p+64])
            nm, base, mi = struct.unpack_from('<3i', d, p+64)
            self.bodyparts.append((name, [self._model(mi + j*112) for j in range(nm)]))

    def _model(self, m):
        d = self.d
        name = _s(d[m:m+64])
        (_, _, nmesh, meshi, nv, vinfo, vi, nn, ninfo, ni, _, _) = struct.unpack_from('<ifiiiiiiiiii', d, m+64)
        verts = np.frombuffer(d, '<f4', nv*3, vi).reshape(-1, 3).astype(np.float64)
        vbone = np.frombuffer(d, np.uint8, nv, vinfo)
        norms = np.frombuffer(d, '<f4', nn*3, ni).reshape(-1, 3).astype(np.float64)
        nbone = np.frombuffer(d, np.uint8, nn, ninfo)
        meshes = []
        for k in range(nmesh):
            _, trii, skinref, _, _ = struct.unpack_from('<5i', d, meshi + k*20)
            tris, p = [], trii
            while True:
                n = struct.unpack_from('<h', d, p)[0]; p += 2
                if n == 0: break
                fan, n = n < 0, abs(n)
                vs = [struct.unpack_from('<4h', d, p + j*8) for j in range(n)]
                p += n*8
                for j in range(2, n):
                    if fan: tris.append((vs[0], vs[j-1], vs[j]))
                    elif j & 1: tris.append((vs[j-1], vs[j-2], vs[j]))
                    else: tris.append((vs[j-2], vs[j-1], vs[j]))
            meshes.append((skinref, np.array(tris, np.int32).reshape(-1, 3, 4)))
        return dict(name=name, verts=verts, vbone=vbone, norms=norms, nbone=nbone, meshes=meshes)

    def texture_for(self, skinref):
        return self.textures[self.skin[skinref] if self.skin else skinref]

    def seq(self, name):
        for s in self.seqs:
            if s['name'] == name: return s
        raise KeyError(name)

    # ---- animation -------------------------------------------------------------
    def _channel(self, base, offset, frame):
        d = self.d
        p = base + offset
        k = frame
        valid, total = d[p], d[p+1]
        while total <= k:
            k -= total
            p += (valid + 1)*2
            valid, total = d[p], d[p+1]
        idx = k + 1 if valid > k else valid
        return struct.unpack_from('<h', d, p + idx*2)[0]

    def channels(self, seq, frame, blend=0):
        """Per bone (pos[3], quat[4]) for one integer frame."""
        n = len(self.bones)
        pos = np.zeros((n, 3)); quat = np.zeros((n, 4))
        for i, (_, _, val, scale) in enumerate(self.bones):
            a = seq['anim'] + (blend*n + i)*12
            offs = struct.unpack_from('<6H', self.d, a)
            v = val.copy()
            for c in range(6):
                if offs[c]: v[c] += self._channel(a, offs[c], frame)*scale[c]
            pos[i] = v[:3]
            quat[i] = angle_quat(v[3:])
        return pos, quat

    def pose(self, seq, frame, blend=0):
        """Interpolated local channels at a fractional frame."""
        f0 = int(frame) % max(seq['frames'], 1)
        f1 = min(f0 + 1, seq['frames'] - 1)
        t = frame - int(frame)
        p0, q0 = self.channels(seq, f0, blend)
        if t < 1e-6 or f1 == f0: return p0, q0
        p1, q1 = self.channels(seq, f1, blend)
        return p0*(1-t) + p1*t, slerp(q0, q1, t)

    def world(self, pos, quat, merge=None):
        """Bone matrices (3x4). merge: {bone name: matrix} overrides, as in StudioMergeBones."""
        out = []
        for i, (name, parent, _, _) in enumerate(self.bones):
            if merge is not None and name in merge:
                out.append(merge[name]); continue
            m = quat_matrix(quat[i], pos[i])
            out.append(concat(out[parent], m) if parent >= 0 else m)
        return out

def angle_quat(a):
    sy, cy = np.sin(a[2]*.5), np.cos(a[2]*.5)
    sp, cp = np.sin(a[1]*.5), np.cos(a[1]*.5)
    sr, cr = np.sin(a[0]*.5), np.cos(a[0]*.5)
    return np.array([sr*cp*cy - cr*sp*sy, cr*sp*cy + sr*cp*sy, cr*cp*sy - sr*sp*cy, cr*cp*cy + sr*sp*sy])

def nlerp(a, b, t):
    b = np.where((a*b).sum(-1, keepdims=True) < 0, -b, b)
    q = a*(1-t) + b*t
    return q / np.linalg.norm(q, axis=-1, keepdims=True)

def slerp(a, b, t):
    """GoldSrc-style shortest-arc quaternion interpolation, vectorized over bones."""
    dot = (a*b).sum(-1, keepdims=True)
    b = np.where(dot < 0, -b, b)
    dot = np.clip(np.abs(dot), 0.0, 1.0)
    theta = np.arccos(dot)
    sin_theta = np.sin(theta)
    den = np.where(np.abs(sin_theta) < 1e-8, 1.0, sin_theta)
    q = (np.sin((1.0-t)*theta)*a + np.sin(t*theta)*b) / den
    q = np.where(dot > 0.9995, nlerp(a, b, t), q)
    return q / np.maximum(np.linalg.norm(q, axis=-1, keepdims=True), 1e-12)

def quat_matrix(q, p):
    x, y, z, w = q
    return np.array([
        [1-2*y*y-2*z*z, 2*x*y-2*w*z, 2*x*z+2*w*y, p[0]],
        [2*x*y+2*w*z, 1-2*x*x-2*z*z, 2*y*z-2*w*x, p[1]],
        [2*x*z-2*w*y, 2*y*z+2*w*x, 1-2*x*x-2*y*y, p[2]]])

def concat(a, b):
    r = np.empty((3, 4))
    r[:, :3] = a[:, :3] @ b[:, :3]
    r[:, 3] = a[:, :3] @ b[:, 3] + a[:, 3]
    return r
