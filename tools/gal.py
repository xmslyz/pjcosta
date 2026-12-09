# Recuadro de Galápagos: solo las islas principales, a escala mayor.
import json,sys,math,os
exec(open(os.path.join(os.path.dirname(__file__),'build.py')).read().split("OX,OY=-81.15,1.55")[0])
from shapely.geometry import Point
from shapely.prepared import prep
g=dio['galapagos']
polys=sorted(g.geoms,key=lambda p:-p.area)
main=[p for p in polys if p.area>0.012][:7]
print('islas',len(main),[round(p.area,3) for p in main])
G=unary_union(main)
minx,miny,maxx,maxy=G.bounds
BW=184  # ancho del recuadro en unidades del mapa
c=math.cos(math.radians(lat0))
k=BW/((maxx-minx+0.06)*c)
ox,oy=minx-0.03,maxy+0.03
BH=(maxy-miny+0.06)*k
r=4.2;w=math.sqrt(3)*r;out=[];row=0;y=r;pg=prep(G)
while y<BH:
    x=(w/2 if row%2 else 0)+w/2
    while x<BW:
        if pg.contains(Point(x/(k*c)+ox,oy-y/k)):out.append(f"{x:.1f},{y:.1f},8")
        x+=w
    y+=1.5*r;row+=1
names={'Isabela':(-91.15,-0.55),'Santa Cruz':(-90.35,-0.62),'San Cristóbal':(-89.45,-0.85),'Floreana':(-90.43,-1.29),'Santiago':(-90.75,-0.25),'Fernandina':(-91.55,-0.37)}
lab={n:[round((x-ox)*k*c,1),round((oy-y)*k,1)] for n,(x,y) in names.items()}
res=json.load(open('hex.json'))
res.update({'gal':";".join(out),'galbox':[BW,round(BH,1)],'galr':r,'gallab':lab})
json.dump(res,open('hex.json','w'))
print(len(out),BW,round(BH,1),lab)
