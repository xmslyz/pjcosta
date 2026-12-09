import json,sys,math
sys.argv=[sys.argv[0]]+sys.argv[1:]
exec(open(__import__('os').path.join(__import__('os').path.dirname(__file__),'build.py')).read().split("OX,OY=-81.15,1.55")[0])
from shapely.geometry import Point
from shapely.prepared import prep
OX,OY=-81.15,1.55
ORDER=['esmeraldas','santo-domingo','portoviejo','santa-elena','daule','guayaquil','san-jacinto','babahoyo','galapagos']
def grid(geoms,ox,oy,k,r,W,H,ctx=None):
    c=math.cos(math.radians(lat0))
    inv=lambda x,y:(x/(k*c)+ox, oy-y/k)
    pg=[(i,prep(g)) for i,g in geoms]
    pc=prep(ctx) if ctx is not None else None
    w=math.sqrt(3)*r; h=1.5*r; out=[]
    row=0;y=r
    while y<H:
        x=(w/2 if row%2 else 0)+w/2
        while x<W:
            lon,lat=inv(x,y);p=Point(lon,lat);hit=None
            for i,g in pg:
                if g.contains(p): hit=i;break
            if hit is None and pc and pc.contains(p): hit=-1
            if hit is not None: out.append(f"{x:.1f},{y:.1f},{hit}")
            x+=w
        y+=h;row+=1
    return ";".join(out)
geoms=[(ORDER.index(k),dio[k]) for k in ORDER if k!='galapagos']
R=7.5
res={'r':R,'vb':[560,940]}
res['hex']=grid(geoms,OX,OY,K,R,560,940,country)
g=dio['galapagos'];minx,miny,maxx,maxy=g.bounds
GK=K*0.55*0.58
gw=(maxx-minx+0.1)*GK*math.cos(math.radians(lat0));gh=(maxy-miny+0.1)*GK
res['gal']=grid([(8,g)],minx-0.05,maxy+0.05,GK,R*0.6,gw,gh)
res['galbox']=[round(gw,1),round(gh,1)]
L={}
for k in ORDER[:-1]:
    pt=dio[k].representative_point() if k!='guayaquil' else dio[k].centroid
    L[k]=[round(v,1) for v in P(pt.x,pt.y,OX,OY)]
res['labels']=L
caps={'Esmeraldas':(-79.65,0.97),'Santo Domingo':(-79.17,-0.25),'Portoviejo':(-80.45,-1.05),'Santa Elena':(-80.86,-2.23),'Daule':(-79.98,-1.86),'Guayaquil':(-79.89,-2.19),'Yaguachi':(-79.69,-2.12),'Babahoyo':(-79.53,-1.80)}
res['caps']={n:[round(v,1) for v in P(x,y,OX,OY)] for n,(x,y) in caps.items()}
res['area']={k:round(v.area*111*111*math.cos(math.radians(lat0))) for k,v in dio.items()}
json.dump(res,open('hex.json','w'))
from collections import Counter
print(Counter(e.split(',')[2] for e in res['hex'].split(';')), len(res['gal'].split(';')), res['galbox'])
