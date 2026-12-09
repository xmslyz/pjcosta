import json,sys,math
import topojson as tp
from shapely.geometry import shape, mapping
from shapely.ops import unary_union
src=sys.argv[1]
d=json.load(open(src))
def feats(obj):
    t=tp.Topology(d,object_name=obj,topology=True) if False else None
# decode topojson manually
tr=d['transform'];sx,sy=tr['scale'];tx,ty=tr['translate']
arcs=[]
for a in d['arcs']:
    x=y=0;pts=[]
    for dx,dy in a:
        x+=dx;y+=dy;pts.append((x*sx+tx,y*sy+ty))
    arcs.append(pts)
def arc(i):
    return arcs[i] if i>=0 else arcs[~i][::-1]
def ring(idx):
    pts=[]
    for i in idx:
        a=arc(i);pts+= a if not pts else a[1:]
    return pts
def geom(g):
    if g['type']=='Polygon':
        return {'type':'Polygon','coordinates':[ring(r) for r in g['arcs']]}
    if g['type']=='MultiPolygon':
        return {'type':'MultiPolygon','coordinates':[[ring(r) for r in p] for p in g['arcs']]}
CANT={
'esmeraldas':['0801','0802','0803','0804','0805','0806','0807'],
'santo-domingo':['2301','0808','1707','1708','1709'],
'portoviejo':[f'13{i:02d}' for i in range(1,23)],
'santa-elena':['2401','2402','2403','0921'],
'daule':['0906','0904','0905','0908','0928','0924','0925','0913','0914','0916','0918','0919'],
'san-jacinto':['0920','0907','0910','0902','0922','0912','0927','0909','0923','0911','0903'],
'babahoyo':[f'12{i:02d}' for i in range(1,14)],
'galapagos':['2001','2002','2003'],
}
PAR={'090152':'santa-elena','090153':'santa-elena','090156':'santa-elena','090157':'san-jacinto','090158':'san-jacinto','090150':'guayaquil'}
c2d={c:k for k,v in CANT.items() for c in v}
parts={}
for g in d['objects']['level4']['geometries']:
    i=g['id'];k=PAR.get(i) or c2d.get(i[:4])
    if not k: continue
    s=shape(geom(g)).buffer(0)
    parts.setdefault(k,[]).append(s)
dio={k:unary_union(v).buffer(0.002).buffer(-0.002) for k,v in parts.items()}
# context: all provinces
prov=[shape(geom(g)).buffer(0) for g in d['objects']['level2']['geometries'] if g['id']!='20']
country=unary_union(prov)
K=200
lat0=-1
def P(lon,lat,ox,oy,k=K):
    return ((lon-ox)*k*math.cos(math.radians(lat0)),(oy-lat)*k)
def path(geo,ox,oy,tol,k=K):
    geo=geo.simplify(tol,preserve_topology=True)
    out=[]
    polys=[geo] if geo.geom_type=='Polygon' else list(geo.geoms)
    for p in polys:
        if p.area<tol*tol*4: continue
        for r in [p.exterior]+list(p.interiors):
            pts=[P(x,y,ox,oy,k) for x,y in r.coords]
            out.append('M'+'L'.join(f'{x:.1f} {y:.1f}' for x,y in pts)+'Z')
    return ''.join(out)
OX,OY=-81.15,1.55
res={'paths':{},'labels':{}}
for k,g in dio.items():
    if k=='galapagos': continue
    res['paths'][k]=path(g,OX,OY,0.008)
    pt=g.representative_point() if k!='guayaquil' else dio['guayaquil'].centroid
    res['labels'][k]=[round(v,1) for v in P(pt.x,pt.y,OX,OY)]
res['country']=path(country,OX,OY,0.01)
# galapagos inset coords
g=dio['galapagos'];minx,miny,maxx,maxy=g.bounds
res['gal']=path(g,minx-0.05,maxy+0.05,0.008,K*0.55)
res['galbox']=[round((maxx-minx+0.1)*K*0.55*math.cos(math.radians(lat0)),1),round((maxy-miny+0.1)*K*0.55,1)]
# viewbox width/height
mx=P(-78.75,-3.25,OX,OY);res['vb']=[round(mx[0]),round(mx[1])]
# capitals
caps={'Esmeraldas':(-79.65,0.97),'Santo Domingo':(-79.17,-0.25),'Portoviejo':(-80.45,-1.05),'Santa Elena':(-80.86,-2.23),'Daule':(-79.98,-1.86),'Guayaquil':(-79.89,-2.19),'Yaguachi':(-79.69,-2.12),'Babahoyo':(-79.53,-1.80)}
res['caps']={n:[round(v,1) for v in P(x,y,OX,OY)] for n,(x,y) in caps.items()}
res['area']={k:round(v.area*111*111*math.cos(math.radians(lat0))) for k,v in dio.items()}
json.dump(res,open(sys.argv[2],'w'))
print(res['vb'],res['galbox'],res['area'],{k:len(v) for k,v in res['paths'].items()})
