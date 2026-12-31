#!/usr/bin/env python3
"""
Makes a small Counter-Strike: Source test folder, without any files of the real games:

    Counter-Strike/hl2/cstrike/cstrike_pak_dir.vpk (+ _000.vpk)   materials in a VPK (v2): DXT1, DXT5, RGB888 and a `patch` material, six sides of a sky box
    Counter-Strike/hl2/materials/...                              a loose material (BGRA8888, VTF 7.3)
    Counter-Strike/hl2/cstrike/maps/de_synth.bsp                  the test map of make_source_test_map.py, with a material inside its own pakfile (lump 40)
    Counter-Strike/hl2/cstrike/maps/de_synth.nav                  a Source nav mesh (version 16, three areas)

The map then shows up in Freeplay as `de_synth_source`. Run from the root of the repository:

    python3 dev-tools/make_source_test_files.py [folder, default Counter-Strike/hl2]

(An existing folder of that name is replaced: do not point it at your real hl2 folder.)
"""
import struct, sys, os, io, zipfile, math, shutil
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import make_source_test_map as M


def rgb565(r,g,b): return ((r>>3)<<11)|((g>>2)<<5)|(b>>3)
def dxt1_blocks(pix,w,h):
    out=bytearray()
    for by in range(max(1,(h+3)//4)):
        for bx in range(max(1,(w+3)//4)):
            blk=[]
            for j in range(4):
                for i in range(4):
                    x=min(w-1,bx*4+i); y=min(h-1,by*4+j); blk.append(pix[y*w+x])
            lum=lambda c:c[0]*3+c[1]*6+c[2]
            lo=min(blk,key=lum); hi=max(blk,key=lum)
            c0=rgb565(*hi[:3]); c1=rgb565(*lo[:3])
            if c0<c1: c0,c1=c1,c0; hi,lo=lo,hi
            if c0==c1: out+=struct.pack('<HHI',c0,c1,0); continue
            def exp(c): return ((c>>11)*255//31,((c>>5)&63)*255//63,(c&31)*255//31)
            p=[exp(c0),exp(c1)]; p.append(tuple((2*a+b)//3 for a,b in zip(p[0],p[1]))); p.append(tuple((a+2*b)//3 for a,b in zip(p[0],p[1])))
            idx=0
            for k,c in enumerate(blk):
                best=min(range(4),key=lambda q:sum((c[t]-p[q][t])**2 for t in range(3)))
                idx|=best<<(2*k)
            out+=struct.pack('<HHI',c0,c1,idx)
    return bytes(out)
def dxt5_blocks(pix,w,h):
    out=bytearray()
    for by in range(max(1,(h+3)//4)):
        for bx in range(max(1,(w+3)//4)):
            blk=[]
            for j in range(4):
                for i in range(4):
                    x=min(w-1,bx*4+i); y=min(h-1,by*4+j); blk.append(pix[y*w+x])
            a=[c[3] for c in blk]; a0,a1=max(a),min(a)
            if a0==a1: out+=bytes([a0,a1])+b'\0'*6
            else:
                pal=[a0,a1]+[ (( (7-i)*a0+i*a1)//7) for i in range(1,7)]
                bits=0
                for k,v in enumerate(a):
                    q=min(range(8),key=lambda t:abs(pal[t]-v)); bits|=q<<(3*k)
                out+=bytes([a0,a1])+bits.to_bytes(6,'little')
            out+=dxt1_blocks(blk,4,4)
    return bytes(out)
def mips(pix,w,h):
    levels=[(pix,w,h)]
    while w>1 or h>1:
        nw,nh=max(1,w//2),max(1,h//2); np=[]
        for y in range(nh):
            for x in range(nw):
                s=[pix[min(h-1,y*2+j)*w+min(w-1,x*2+i)] for j in range(2) for i in range(2)]
                np.append(tuple(sum(c[t] for c in s)//4 for t in range(4)))
        pix,w,h=np,nw,nh; levels.append((pix,w,h))
    return levels
def vtf(pix,w,h,fmt='DXT1',minor=2,flags=0):
    codes={'DXT1':13,'DXT5':15,'BGRA8888':12,'RGB888':2}
    lv=mips(pix,w,h)
    body=bytearray()
    for p,lw,lh in reversed(lv):
        if fmt=='DXT1': body+=dxt1_blocks(p,lw,lh)
        elif fmt=='DXT5': body+=dxt5_blocks(p,lw,lh)
        elif fmt=='BGRA8888': body+=b''.join(bytes((c[2],c[1],c[0],c[3])) for c in p)
        elif fmt=='RGB888': body+=b''.join(bytes(c[:3]) for c in p)
    hs=80 if minor<3 else 80+8*2
    h_=bytearray(b'VTF\0'+struct.pack('<II',7,minor)+struct.pack('<I',hs)+struct.pack('<HHIHH',w,h,flags,1,0)+b'\0'*4+struct.pack('<3f',.5,.5,.5)+b'\0'*4+struct.pack('<f',1.0)+struct.pack('<i',codes[fmt])+bytes([len(lv)])+struct.pack('<i',-1)+bytes([0,0]))
    if minor>=2: h_+=struct.pack('<H',1)
    if minor<3:
        while len(h_)<80: h_+=b"\0"
        return bytes(h_)+bytes(body)
    h_+=b'\0'*3+struct.pack('<I',2)+b'\0'*4
    while len(h_)<80: h_+=b'\0'
    h_+=bytes([1,0,0,0])+struct.pack('<I',0)   # low res (unused)
    h_+=bytes([0x30,0,0,0])+struct.pack('<I',hs)
    return bytes(h_)+bytes(body)
def vpk(base,files,version=2):
    tree={}
    arch=bytearray()
    for p,data in files.items():
        d,n=p.rsplit('/',1); name,ext=n.rsplit('.',1)
        tree.setdefault(ext,{}).setdefault(d,[]).append((name,data))
    t=bytearray()
    for ext,dirs in tree.items():
        t+=ext.encode()+b'\0'
        for d,fl in dirs.items():
            t+=d.encode()+b'\0'
            for name,data in fl:
                pre,rest=data[:8],data[8:]
                off=len(arch); arch+=rest
                t+=name.encode()+b'\0'+struct.pack('<IHHII',0,len(pre),0,off,len(rest))+b'\xff\xff'+pre
            t+=b'\0'
        t+=b'\0'
    t+=b'\0'
    head=struct.pack('<II',0x55AA1234,version)+struct.pack('<I',len(t))
    if version==2: head+=struct.pack('<IIII',0,0,0,0)
    open(base+'_dir.vpk','wb').write(head+bytes(t))
    open(base+'_000.vpk','wb').write(bytes(arch))

def nav_v16(areas, places=('', 'BombsiteA'), version=16):
    """areas: list of (id, flags, x0,y0,z0,x1,y1,z1, nez, swz, [links per dir 4 lists], place)"""
    o=bytearray(struct.pack('<II',0xFEEDFACE,version))
    if version>=10: o+=struct.pack('<I',0)
    o+=struct.pack('<I',12345)
    if version>=14: o+=b'\1'
    o+=struct.pack('<H',len(places)-1)
    for p in places[1:]: o+=struct.pack('<H',len(p)+1)+p.encode()+b'\0'
    if version>=11: o+=b'\0'
    o+=struct.pack('<I',len(areas))
    for (i,fl,x0,y0,z0,x1,y1,z1,nez,swz,links,pl) in areas:
        o+=struct.pack('<I',i)
        o+=struct.pack('<I',fl) if version>12 else struct.pack('<H',fl)
        o+=struct.pack('<8f',x0,y0,z0,x1,y1,z1,nez,swz)
        for d in range(4):
            o+=struct.pack('<I',len(links[d]))
            for t in links[d]: o+=struct.pack('<I',t)
        o+=b'\1'+struct.pack('<I3fB',77,x0,y0,z0,1)          # a hiding spot
        if version<15: o+=b'\0'
        o+=struct.pack('<I',1)+struct.pack('<IBIBB',i,0,i,1,1)+struct.pack('<IB',5,3)   # an encounter path with one spot
        o+=struct.pack('<H',pl)
        o+=struct.pack('<II',0,0) if version>=6 else b''
        o+=struct.pack('<2f',0,0) if version>=8 else b''
        o+=struct.pack('<4f',1,1,1,1) if version>=11 else b''
        if version>=16: o+=struct.pack('<I',1)+struct.pack('<IB',i,1)+struct.pack('<I',0)
    return bytes(o)

root = sys.argv[1] if len(sys.argv) > 1 else 'Counter-Strike/hl2'
shutil.rmtree(root, ignore_errors=True)
os.makedirs(root+'/cstrike/maps'); os.makedirs(root+'/materials/concrete')
def pat(w,h,c1,c2,n=8): return [c1 if ((x//n)+(y//n))%2==0 else c2 for y in range(h) for x in range(w)]
vmt=lambda bt,extra='':('"LightmappedGeneric"\n{\n\t"$basetexture" "%s"\n%s}\n'%(bt,extra)).encode()
files={
 'materials/skybox/sky_dustrt.vtf':vtf(pat(64,64,(60,120,200,255),(50,100,180,255),8),64,64,'BGRA8888'),
 'materials/skybox/sky_dustbk.vtf':vtf(pat(64,64,(90,120,180,255),(80,100,160,255),8),64,64,'BGRA8888'),
 'materials/skybox/sky_dustlf.vtf':vtf(pat(64,64,(120,120,160,255),(110,100,140,255),8),64,64,'BGRA8888'),
 'materials/skybox/sky_dustft.vtf':vtf(pat(64,64,(150,120,140,255),(140,100,120,255),8),64,64,'BGRA8888'),
 'materials/skybox/sky_dustup.vtf':vtf(pat(64,64,(180,120,120,255),(170,100,100,255),8),64,64,'BGRA8888'),
 'materials/skybox/sky_dustdn.vtf':vtf(pat(64,64,(210,120,100,255),(200,100,80,255),8),64,64,'BGRA8888'),
 'materials/de_dust/dustfloor1.vmt':vmt('de_dust/dustfloor1'),
 'materials/de_dust/dustfloor1.vtf':vtf(pat(256,256,(210,180,120,255),(190,160,100,255),16),256,256,'DXT1'),
 'materials/concrete/concretefloor001a.vmt':b'"patch"\n{\n\t"include" "materials/concrete/concretebase.vmt"\n\t"replace"\n\t{\n\t\t"$surfaceprop" "concrete"\n\t}\n}\n',
 'materials/concrete/concretebase.vmt':vmt('concrete/concretefloor001a'),
 'materials/concrete/concretefloor001a.vtf':vtf(pat(128,128,(150,150,150,255),(120,120,125,255),8),128,128,'RGB888'),
 'materials/glass/glasswindow001a.vmt':b'"LightmappedGeneric"\n{\n\t"$basetexture" "glass/glasswindow001a"\n\t"$translucent" "1"\n}\n',
 'materials/glass/glasswindow001a.vtf':vtf([(180,220,255,60)]*(64*64),64,64,'DXT5'),
 'materials/nature/water_dx70.vmt':b'"Water"\n{\n\t"$normalmap" "dev/water_normal"\n}\n',
}
vpk(root+'/cstrike/cstrike_pak',files)
open(root+'/materials/concrete/metaldoor001a.vmt','wb').write(vmt('concrete/metaldoor001a'))
open(root+'/materials/concrete/metaldoor001a.vtf','wb').write(vtf(pat(64,64,(80,90,110,255),(60,70,90,255),4),64,64,'BGRA8888',minor=3))
# the map, and a zip with its own material
M.make(root+'/cstrike/maps/de_synth.bsp')
z=io.BytesIO()
with zipfile.ZipFile(z,'w',zipfile.ZIP_DEFLATED) as zf:
    zf.writestr('materials/de_dust/dustwall1.vmt',vmt('de_dust/dustwall1'))
    zf.writestr('materials/de_dust/dustwall1.vtf',vtf(pat(128,128,(200,170,130,255),(170,140,100,255),32),128,128,'DXT1'))
data=bytearray(open(root+'/cstrike/maps/de_synth.bsp','rb').read())
zd=z.getvalue()
while len(data)%4: data+=b'\0'
off=len(data); data+=zd
struct.pack_into('<iiii',data,8+40*16,off,len(zd),0,0)
open(root+'/cstrike/maps/de_synth.bsp','wb').write(data)

open(root+'/cstrike/maps/de_synth.nav','wb').write(nav_v16([
    (1,0,0,0,0,100,100,0,0,0,[[2],[],[],[]],1),
    (2,2,100,0,0,200,100,0,0,0,[[],[],[1],[]],0),
]))
print('made', root)
