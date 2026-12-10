"""Mapa hexagonal de una diócesis con zonas pastorales y coordenadas de cada iglesia.

Uso: python3 tools/parroquias_zonas.py ruta/ecuador-transverse_mercator-50k.json santo-domingo
Lee tools/parroquias-<id>.json: {"zonas": {clave: [nombre, patrón, color, corto]},
"p": [[zona, nombre, pueblo, lat, lon, nota?], ...]} y escribe data/parroquias/<id>.js.
Territorio: los cantones de la diócesis (build.py) y además las parroquias civiles del INEC donde
caiga alguna iglesia fuera de ellos. Cada casilla toma la zona de la iglesia más cercana.
"""
import json, sys, math, os, re, unicodedata
from shapely.geometry import shape, Point
from shapely.ops import unary_union
from shapely.prepared import prep

HERE = os.path.dirname(os.path.abspath(__file__))
d = json.load(open(sys.argv[1])); did = sys.argv[2]
src = json.load(open(os.path.join(HERE, f'parroquias-{did}.json'), encoding='utf-8'))
tr = d['transform']; sx, sy = tr['scale']; tx, ty = tr['translate']
arcs = []
for a in d['arcs']:
    x = y = 0; pts = []
    for dx, dy in a:
        x += dx; y += dy; pts.append((x*sx+tx, y*sy+ty))
    arcs.append(pts)
arc = lambda i: arcs[i] if i >= 0 else arcs[~i][::-1]
def ring(idx):
    pts = []
    for i in idx:
        a = arc(i); pts += a if not pts else a[1:]
    return pts
def geom(g):
    if g['type'] == 'Polygon':
        return shape({'type': 'Polygon', 'coordinates': [ring(r) for r in g['arcs']]}).buffer(0)
    return shape({'type': 'MultiPolygon', 'coordinates': [[ring(r) for r in p] for p in g['arcs']]}).buffer(0)
def slug(s):
    s = unicodedata.normalize('NFD', s.lower()); s = ''.join(c for c in s if unicodedata.category(c) != 'Mn')
    return '-'.join(re.sub(r'[^a-z0-9 ]', ' ', s).split())
def title(s):
    small = {'de', 'del', 'la', 'las', 'los', 'el', 'y'}
    w = re.sub(r'\(.*?\)', '', s).lower().split()
    return ' '.join(x if (i and x in small) else x.capitalize() for i, x in enumerate(w))
CORTO = {'San Miguel de los Bancos': 'Los Bancos', 'Pedro Vicente Maldonado': 'P. V. Maldonado', 'Manuel Cornejo Astorga': 'Tandapi', 'La Union': 'La Unión'}

bsrc = open(os.path.join(HERE, 'build.py')).read()
CANT = eval(re.search(r'CANT=(\{.*?\n\})', bsrc, re.S).group(1))
L3 = {g['id']: g for g in d['objects']['level3']['geometries'] if 'id' in g}
L4 = {g['id']: g for g in d['objects']['level4']['geometries'] if 'id' in g}
G3 = {k: geom(g) for k, g in L3.items()}
units = [(c, title(L3[c]['properties']['name']), G3[c]) for c in CANT[did]]
P0 = [{'z': r[0], 'n': r[1], 'l': r[2], 'lat': r[3], 'lon': r[4], 'nota': r[5] if len(r) > 5 else None} for r in src['p']]
for p in P0:
    q = Point(p['lon'], p['lat'])
    if not any(u[2].contains(q) for u in units):
        k = next((k for k, g in L4.items() if k[:4] not in CANT[did] and geom(g).contains(q)), None)
        if k and k not in [u[0] for u in units]:
            units.append((k, title(L4[k]['properties']['name']), geom(L4[k])))
dio = unary_union([u[2] for u in units])
minx, miny, maxx, maxy = dio.bounds
pad = .02; minx -= pad; maxx += pad; miny -= pad; maxy += pad
c = math.cos(math.radians((miny+maxy)/2))
W = 560; K = W/((maxx-minx)*c); H = round((maxy-miny)*K)
if H > 900: K = 900/(maxy-miny); W = round((maxx-minx)*c*K); H = 900
P = lambda lon, lat: ((lon-minx)*K*c, (maxy-lat)*K)
inv = lambda x, y: (x/(K*c)+minx, maxy-y/K)
box = shape({'type': 'Polygon', 'coordinates': [[(minx, miny), (maxx, miny), (maxx, maxy), (minx, maxy), (minx, miny)]]})
ctx = prep(unary_union([g for g in G3.values() if g.intersects(box)]))
pu = [prep(u[2]) for u in units]
km = lambda a, b: math.hypot((a[0]-b[0])*111.32*c, (a[1]-b[1])*110.57)
R = 8.0; w = math.sqrt(3)*R; h = 1.5*R
cells = []; row = 0; y = R
while y < H:
    x = (w/2 if row % 2 else 0) + w/2
    while x < W:
        lon, lat = inv(x, y); q = Point(lon, lat)
        hit = next((i for i, g in enumerate(pu) if g.contains(q)), None)
        if hit is not None:
            near = min(P0, key=lambda p: km((p['lon'], p['lat']), (lon, lat)))
            cells.append([round(x, 1), round(y, 1), hit, near['z']])
        elif ctx.contains(q):
            cells.append([round(x, 1), round(y, 1), -1, ''])
        x += w
    y += h; row += 1
taken = set(); out = []
for p in P0:
    px, py = P(p['lon'], p['lat'])
    # la casilla libre más cercana (en la ciudad hay más iglesias que casillas: la casilla toma su zona)
    cand = min((i for i, cl in enumerate(cells) if cl[2] >= 0 and i not in taken),
               key=lambda i: (cells[i][0]-px)**2+(cells[i][1]-py)**2 + (0 if cells[i][3] == p['z'] else 150))
    taken.add(cand); cells[cand][3] = p['z']
    q = Point(p['lon'], p['lat'])
    ui = next((i for i, u in enumerate(units) if u[2].contains(q)), min(range(len(units)), key=lambda i: units[i][2].distance(q)))
    o = {'id': slug(p['n']+' '+p['l']), 'n': p['n'], 'l': p['l'], 'c': units[ui][1], 'z': p['z'],
         'x': cells[cand][0], 'y': cells[cand][1], 'll': [round(p['lon'], 4), round(p['lat'], 4)]}
    if p['nota']: o['nota'] = p['nota']
    out.append(o)
# líneas: los pueblos de cada zona, en camino de vecino en vecino desde el más al norte
lineas = {}
for z in src['zonas']:
    T = {}
    for o in out:
        if o['z'] == z: T.setdefault(o['l'], []).append(o['ll'])
    C = {t: (sum(a[0] for a in v)/len(v), sum(a[1] for a in v)/len(v)) for t, v in T.items()}
    cur = max(C, key=lambda t: C[t][1]); path = [cur]
    while len(path) < len(C):
        cur = min((t for t in C if t not in path), key=lambda t: km(C[t], C[path[-1]])); path.append(cur)
    lineas[z] = path
cant = []
for i, u in enumerate(units):
    pt = u[2].representative_point(); x, y = P(pt.x, pt.y)
    cant.append([CORTO.get(u[1], u[1]), '', round(x, 1), round(y, 1)])
res = {'r': R, 'vb': [round(W), H], 'hex': ';'.join(f'{x},{y},{i}' + (f',{z}' if i >= 0 else '') for x, y, i, z in cells),
       'cant': cant, 'ncant': len(CANT[did]), 'zonas': src['zonas'], 'p': out, 'lineas': lineas, 'vecinos': [], 'fuente': src['_nota'][:120]}
with open(os.path.join(HERE, '..', 'data', 'parroquias', did + '.js'), 'w', encoding='utf-8') as f:
    f.write(f'/* {did}: zonas pastorales y {len(out)} parroquias. Generado por tools/parroquias_zonas.py */\n')
    f.write(f'window.PARR=window.PARR||{{}};window.PARR["{did}"]=' + json.dumps(res, ensure_ascii=False, separators=(',', ':')) + ';\n')
print(did, round(W), H, len(cells), 'parroquias', len(out), 'unidades', [u[1] for u in units],
      {z: sum(o['z'] == z for o in out) for z in src['zonas']})
