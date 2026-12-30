"""A small synthetic Source map (VBSP 20, boxes only), to try the Source reader without a real map: python make_source_test_map.py de_synth.bsp
It has a room, a pillar, a step, a pool, a glass window, a func_door and a buyzone. Put the result in cstrike/maps/."""
import struct, math, sys
INF=1e9
class Map:
    def __init__(s):
        s.planes=[]; s.verts=[]; s.vertmap={}; s.edges=[(0,0)]; s.edgemap={}; s.surfedges=[]; s.faces=[]; s.texinfo=[]; s.texdata=[]
        s.light=bytearray(); s.brushes=[]; s.sides=[]; s.nodes=[]; s.leafs=[]; s.leafbrush=[]; s.models=[]; s.box={}
    def plane(s,n,d):
        for i,(pn,pd) in enumerate(s.planes):
            if pn==tuple(n) and abs(pd-d)<1e-3: return i
        s.planes.append((tuple(n),d)); return len(s.planes)-1
    def vert(s,v):
        k=tuple(float(round(c,3)) for c in v)
        if k not in s.vertmap: s.vertmap[k]=len(s.verts); s.verts.append(k)
        return s.vertmap[k]
    def edge(s,a,b):
        if (a,b) in s.edgemap: return s.edgemap[(a,b)]
        if (b,a) in s.edgemap: return -s.edgemap[(b,a)]
        s.edges.append((a,b)); s.edgemap[(a,b)]=len(s.edges)-1; return len(s.edges)-1
    def tex(s,name,w,h):
        names=[t[0] for t in s.texdata]
        if name not in names: s.texdata.append((name,w,h))
        return [t[0] for t in s.texdata].index(name)
    def texinfo_for(s,name,normal,flags=0,scale=4.0,lscale=1/16.0,w=256,h=256):
        n=[abs(c) for c in normal]; ax=n.index(max(n))
        sv,tv=[(0,1,0),(1,0,0),(1,0,0)][ax],[(0,0,-1),(0,0,-1),(0,-1,0)][ax]
        row=lambda v,k:(v[0]*k,v[1]*k,v[2]*k,0.0)
        ti=(row(sv,scale),row(tv,scale),row(sv,lscale),row(tv,lscale),flags,s.tex(name,w,h))
        if ti not in s.texinfo: s.texinfo.append(ti)
        return s.texinfo.index(ti)
DIRS=[(-1,0,0),(1,0,0),(0,-1,0),(0,1,0),(0,0,-1),(0,0,1)]
def box_brush(m,lo,hi,contents,names,flags=None):
    first=len(m.sides)
    for k,dn in enumerate(DIRS):
        ax=[i for i in range(3) if dn[i]][0]; sign=dn[ax]
        d=hi[ax] if sign>0 else -lo[ax]
        p=m.plane(dn,d)
        nm=names[k]
        ti=m.texinfo_for(nm,dn,(flags or {}).get(k,0)) if nm else m.texinfo_for('TOOLS/TOOLSNODRAW',dn,0x80,w=32,h=32)
        m.sides.append((p,ti,-1,0))
    m.brushes.append((first,6,contents)); b=len(m.brushes)-1; m.box[b]=(lo,hi)
    return b
def side_poly(lo,hi,k):
    x0,y0,z0=lo; x1,y1,z1=hi
    return [[(x0,y1,z0),(x0,y1,z1),(x0,y0,z1),(x0,y0,z0)],[(x1,y0,z0),(x1,y0,z1),(x1,y1,z1),(x1,y1,z0)],
            [(x0,y0,z0),(x0,y0,z1),(x1,y0,z1),(x1,y0,z0)],[(x1,y1,z0),(x1,y1,z1),(x0,y1,z1),(x0,y1,z0)],
            [(x0,y0,z0),(x1,y0,z0),(x1,y1,z0),(x0,y1,z0)],[(x0,y1,z1),(x1,y1,z1),(x1,y0,z1),(x0,y0,z1)]][k]
def make_face(m,brush,k,color):
    lo,hi=m.box[brush]; first,n,c=m.brushes[brush]
    pl,ti,_,_=m.sides[first+k]
    poly=side_poly(lo,hi,k); nrm=m.planes[pl][0]
    a,b,c2=poly[0],poly[1],poly[2]
    u=[b[i]-a[i] for i in range(3)]; v=[c2[i]-a[i] for i in range(3)]
    cr=(u[1]*v[2]-u[2]*v[1],u[2]*v[0]-u[0]*v[2],u[0]*v[1]-u[1]*v[0])
    # clockwise seen from the front means the cross product points against the normal
    if sum(x*y for x,y in zip(cr,nrm))>0: poly=poly[::-1]
    fe=len(m.surfedges); vs=[m.vert(p) for p in poly]
    for i in range(len(vs)): m.surfedges.append(m.edge(vs[i],vs[(i+1)%len(vs)]))
    t=m.texinfo[ti]
    ss=[sum(p[j]*t[2][j] for j in range(3))+t[2][3] for p in poly]; ts=[sum(p[j]*t[3][j] for j in range(3))+t[3][3] for p in poly]
    mins=(math.floor(min(ss)),math.floor(min(ts))); size=(math.ceil(max(ss))-mins[0],math.ceil(max(ts))-mins[1])
    lofs=len(m.light)
    for j in range(size[1]+1):
        for i in range(size[0]+1):
            r,g,b2=color(i,j,size); m.light+=bytes((r,g,b2,0))
    m.faces.append(dict(plane=pl,first=fe,n=len(vs),ti=ti,lofs=lofs,mins=mins,size=size))
def build_tree(m,brushes):
    """a tree with cells: every leaf is wholly inside the brushes it lists, or has none"""
    def leaf(bs):
        c=0
        for b in bs: c|=m.brushes[b][2]
        m.leafs.append(dict(contents=c,fb=len(m.leafbrush),nb=len(bs))); m.leafbrush.extend(bs); return -len(m.leafs)
    def rec(bs,cell):
        lo,hi=cell
        bs=[b for b in bs if all(m.box[b][0][i]<hi[i] and m.box[b][1][i]>lo[i] for i in range(3))]
        for b in bs:
            for ax in range(3):
                for val in (m.box[b][0][ax],m.box[b][1][ax]):
                    if lo[ax]<val<hi[ax]:
                        n=[0,0,0]; n[ax]=1; pl=m.plane(n,val)
                        idx=len(m.nodes); m.nodes.append(None)
                        hi1=list(hi); hi1[ax]=val; lo2=list(lo); lo2[ax]=val
                        back=rec(bs,(lo,tuple(hi1))); front=rec(bs,(tuple(lo2),hi))
                        m.nodes[idx]=dict(plane=pl,c=(front,back)); return idx
        return leaf(bs)
    return rec(list(brushes),((-INF,)*3,(INF,)*3))
def pack(m,ents,version=20):
    def bb(lo,hi): return struct.pack('<3f3f3f',*lo,*hi,*[(a+b)/2 for a,b in zip(lo,hi)])
    L={}
    L[0]=ents.encode()+b'\0'
    L[1]=b''.join(struct.pack('<4fi',*n,d,0) for n,d in m.planes)
    L[2]=b''.join(struct.pack('<3f5i',0.5,0.5,0.5,i,w,h,w,h) for i,(n,w,h) in enumerate(m.texdata))
    L[3]=b''.join(struct.pack('<3f',*v) for v in m.verts)
    L[5]=b''.join(struct.pack('<i2i6hHHhh',n['plane'],n['c'][0],n['c'][1],-512,-512,-512,512,512,512,0,0,-1,0) for n in m.nodes)
    L[6]=b''.join(struct.pack('<16f2i',*t[0],*t[1],*t[2],*t[3],t[4],t[5]) for t in m.texinfo)
    fb=bytearray()
    for f in m.faces:
        fb+=struct.pack('<HBBihhhh4BifiiiiiHHI',f['plane'],0,1,f['first'],f['n'],f['ti'],-1,0,0,255,255,255,f['lofs'],1.0,f['mins'][0],f['mins'][1],f['size'][0],f['size'][1],0,0,0,0)
    L[7]=bytes(fb)
    L[8]=bytes(m.light)
    L[10]=b''.join(struct.pack('<ihH6hHHHHhh',l['contents'],0,0,-512,-512,-512,512,512,512,0,0,l['fb'],l['nb'],-1,0) for l in m.leafs)
    L[12]=b''.join(struct.pack('<2H',*e) for e in m.edges)
    L[13]=b''.join(struct.pack('<i',e) for e in m.surfedges)
    L[14]=b''.join(struct.pack('<9fiii',*mm['lo'],*mm['hi'],*[(a+b)/2 for a,b in zip(mm['lo'],mm['hi'])],mm['head'],mm['ff'],mm['nf']) for mm in m.models)
    L[17]=b''.join(struct.pack('<H',b) for b in m.leafbrush)
    L[18]=b''.join(struct.pack('<3i',*b) for b in m.brushes)
    L[19]=b''.join(struct.pack('<Hhhh',*s) for s in m.sides)
    L[43]=b''.join(n.encode()+b'\0' for n,_,_ in m.texdata)
    tab=[];o=0
    for n,_,_ in m.texdata: tab.append(o); o+=len(n)+1
    L[44]=b''.join(struct.pack('<i',t) for t in tab)
    L[35]=struct.pack('<i',0)
    L[40]=b''
    lumpver={10:1,8:1,7:1}
    out=bytearray(b'VBSP'+struct.pack('<i',version)); hdr=len(out)+64*16+4
    body=bytearray(); table=[]
    for i in range(64):
        d=L.get(i,b'')
        while (hdr+len(body))%4: body+=b'\0'
        table.append((hdr+len(body) if d else 0,len(d),lumpver.get(i,0))); body+=d
    for o,l,v in table: out+=struct.pack('<iiii',o,l,v,0)
    out+=struct.pack('<i',1)
    return bytes(out+body)
def make(path):
    m=Map()
    SOLID=1; WINDOW=2; WATER=0x20
    N=None; T='DE_DUST/DUSTFLOOR1'; W='DE_DUST/DUSTWALL1'; C='CONCRETE/CONCRETEFLOOR001A'; SKY='TOOLS/TOOLSSKYBOX'
    def tint(r,g,b): return lambda i,j,size:(min(255,r+i*6),min(255,g+j*6),b)
    # the room: x -512..512, y -512..512, z 0..256 ; slabs 16 thick
    room=[]
    room.append(box_brush(m,(-528,-528,-16),(528,528,0),SOLID,[N,N,N,N,N,T],{}))                     # floor (only the top is seen)
    room.append(box_brush(m,(-528,-528,256),(528,528,272),SOLID,[N,N,N,N,C,N]))                       # ceiling
    room.append(box_brush(m,(-528,-528,0),(-512,528,256),SOLID,[N,W,N,N,N,N]))                        # walls
    room.append(box_brush(m,(512,-528,0),(528,528,256),SOLID,[W,N,N,N,N,N]))
    room.append(box_brush(m,(-512,-528,0),(512,-512,256),SOLID,[N,N,N,W,N,N]))
    room.append(box_brush(m,(-512,512,0),(512,528,256),SOLID,[N,N,W,N,N,N]))
    pillar=box_brush(m,(-64,-64,0),(64,64,128),SOLID,[W,W,W,W,N,C])                                   # a pillar to walk round
    step=box_brush(m,(200,-100,0),(300,100,18),SOLID,[C,C,C,C,N,C])                                   # a step
    water=box_brush(m,(-400,200,0),(-200,400,40),WATER,[N,N,N,N,N,'NATURE/WATER_DX70'],{5:8})         # a pool (volume)
    glass=box_brush(m,(-400,-300,0),(-396,-100,100),WINDOW,['GLASS/GLASSWINDOW001A','GLASS/GLASSWINDOW001A',N,N,N,N])
    world=room+[pillar,step,water,glass]
    ff=len(m.faces)
    for b in world:
        first,n,c=m.brushes[b]
        for k in range(6):
            if m.texinfo[m.sides[first+k][1]][4]&0x80: continue
            make_face(m,b,k,tint(120,110,90) if k%2 else tint(90,100,120))
    nf=len(m.faces)-ff
    head=build_tree(m,world)
    m.models.append(dict(lo=(-528,-528,-16),hi=(528,528,272),head=head,ff=ff,nf=nf))
    # model 1: a door  (x 300..320, y -32..32, z 0..100)
    door=box_brush(m,(300,-32,0),(316,32,100),SOLID,['CONCRETE/METALDOOR001A','CONCRETE/METALDOOR001A',N,N,N,N])
    ff=len(m.faces)
    for k in range(2): make_face(m,door,k,tint(150,150,150))
    head=build_tree(m,[door]); m.models.append(dict(lo=(300,-32,0),hi=(316,32,100),head=head,ff=ff,nf=2))
    # model 2: a buy zone (a trigger brush)
    bz=box_brush(m,(-480,-480,0),(-300,-300,100),0x40000000|0x1,[N]*6) if False else box_brush(m,(-480,-480,0),(-300,-300,100),0,['TOOLS/TOOLSTRIGGER']*6,{k:0x40 for k in range(6)})
    head=build_tree(m,[bz]); m.models.append(dict(lo=(-480,-480,0),hi=(-300,-300,100),head=head,ff=len(m.faces),nf=0))
    ents='''{
"classname" "worldspawn"
"skyname" "sky_dust"
"maxpropscreenwidth" "-1"
}
{
"classname" "info_player_terrorist"
"origin" "-300 -300 1"
"angles" "0 45 0"
}
{
"classname" "info_player_terrorist"
"origin" "-300 -340 1"
"angles" "0 45 0"
}
{
"classname" "info_player_counterterrorist"
"origin" "400 300 1"
"angles" "0 180 0"
}
{
"classname" "info_player_counterterrorist"
"origin" "400 340 1"
"angles" "0 180 0"
}
{
"classname" "func_door"
"model" "*1"
"targetname" "d1"
"movedir" "-90 0 0"
"speed" "100"
"lip" "4"
"spawnflags" "0"
}
{
"classname" "func_buyzone"
"model" "*2"
"TeamNum" "2"
}
{
"classname" "light"
"origin" "0 0 200"
"_light" "255 255 255 200"
}
'''
    open(path,'wb').write(pack(m,ents))
    return m
if __name__=='__main__':
    m=make(sys.argv[1]); print(len(m.planes),'planes',len(m.faces),'faces',len(m.brushes),'brushes',len(m.nodes),'nodes',len(m.leafs),'leafs')
