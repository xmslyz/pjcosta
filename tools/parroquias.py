"""Mapa hexagonal de una diócesis a nivel de parroquias (por ahora Daule).

Uso: python3 tools/parroquias.py ruta/ecuador-transverse_mercator-50k.json
Lee tools/parroquias-daule.json (zonas y coordenadas) y tools/parroquias-daule-lista.json
(las 30 parroquias, copiadas de xmslyz/diocesisdedaule data/parroquias.json)
y escribe data/parroquias/daule.js.
"""
import json, sys, math, os, unicodedata
from shapely.geometry import shape, Point
from shapely.ops import unary_union
from shapely.prepared import prep

HERE = os.path.dirname(os.path.abspath(__file__))
d = json.load(open(sys.argv[1]))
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

# cantones de la diócesis -> zona pastoral (según diocesisdedaule)
CANT = {'0908': ('El Empalme', 'norte'), '0904': ('Balzar', 'norte'), '0905': ('Colimes', 'centro'),
        '0913': ('Palestina', 'centro'), '0918': ('Santa Lucía', 'centro'), '0906': ('Daule', 'centro'),
        '0925': ('Nobol', 'centro'), '0916': ('Samborondón', 'este'), '0919': ('Salitre', 'este'),
        '0914': ('Pedro Carbo', 'oeste'), '0928': ('Isidro Ayora', 'oeste'), '0924': ('Lomas de Sargentillo', 'oeste')}
# La Aurora y Los Lojas son de Daule, pero pastoralmente zona Este: se pinta por parroquia civil
PZONA = {'090656': 'este'}
cfg = json.load(open(os.path.join(HERE, 'parroquias-daule.json')))
lista = json.load(open(os.path.join(HERE, 'parroquias-daule-lista.json')))

L4 = {g['id']: g for g in d['objects']['level4']['geometries'] if 'id' in g}
L3 = {g['id']: g for g in d['objects']['level3']['geometries'] if 'id' in g}
cant = {c: geom(L3[c]) for c in CANT}
civ = {k: geom(g) for k, g in L4.items() if k[:4] in CANT}
dio = unary_union(list(cant.values()))
minx, miny, maxx, maxy = dio.bounds
pad = 0.018
minx -= pad; maxx += pad; miny -= pad; maxy += pad
lat0 = (miny+maxy)/2
c = math.cos(math.radians(lat0))
W = 560
K = W/((maxx-minx)*c)
H = round((maxy-miny)*K)
P = lambda lon, lat: ((lon-minx)*K*c, (maxy-lat)*K)
inv = lambda x, y: (x/(K*c)+minx, maxy-y/K)
# contexto: cantones vecinos (tierra gris)
box = shape({'type': 'Polygon', 'coordinates': [[(minx, miny), (maxx, miny), (maxx, maxy), (minx, maxy), (minx, miny)]]})
ctx = unary_union([geom(g) for k, g in L3.items() if k not in CANT and geom(g).intersects(box)])

R = 8.0
w = math.sqrt(3)*R; h = 1.5*R
pc = {k: prep(v) for k, v in cant.items()}
pciv = {k: prep(v) for k, v in civ.items() if k in PZONA}
pctx = prep(ctx)
keys = list(CANT)
cells = []
row = 0; y = R
while y < H:
    x = (w/2 if row % 2 else 0) + w/2
    while x < W:
        p = Point(*inv(x, y)); hit = None
        for i, k in enumerate(keys):
            if pc[k].contains(p): hit = i; break
        if hit is not None:
            z = next((PZONA[q] for q in pciv if pciv[q].contains(p)), None)
            # punta sur del cantón Daule (junto a La Aurora): también zona Este (mati 2026-12-10)
            if z is None and keys[hit] == '0906' and y >= 700: z = 'este'
            cells.append([round(x, 1), round(y, 1), hit, z])
        elif pctx.contains(p):
            cells.append([round(x, 1), round(y, 1), -1, None])
        x += w
    y += h; row += 1

# parroquias -> celda más cercana libre dentro de la diócesis
taken = set()
out = []
def slug(s):
    s = unicodedata.normalize('NFD', s.lower()); s = ''.join(ch for ch in s if unicodedata.category(ch) != 'Mn')
    return ''.join(ch if ch.isalnum() else '-' for ch in s).strip('-')
for p in sorted(lista, key=lambda q: (q['nombre']+'|'+q['lugar']) not in cfg.get('puntos', {})):
    loc = cfg.get('puntos', {}).get(p['nombre']+'|'+p['lugar']) or cfg['lugares'][p['lugar']]
    if isinstance(loc, str):
        pt = civ[loc].representative_point(); loc = [pt.x, pt.y]
    px, py = P(*loc)
    cand = sorted((i for i, cl in enumerate(cells) if cl[2] >= 0 and i not in taken),
                  key=lambda i: (cells[i][0]-px)**2+(cells[i][1]-py)**2)
    i = cand[0]; taken.add(i)
    sl = slug(p['nombre']+'-'+p['lugar'].split(',')[0])
    e = {'id': sl, 'n': p['nombre'], 'l': p['lugar'], 'c': p['canton'], 'z': p['zona'], 'x': cells[i][0], 'y': cells[i][1], 'll': [round(loc[0], 3), round(loc[1], 3)]}
    if p.get('facebook'): e['fb'] = p['facebook']
    if p.get('nota'): e['nota'] = p['nota']
    out.append(e)
    inside = cant[[k for k in CANT if CANT[k][0] == p['canton']][0]].contains(Point(*loc))
    if not inside: print('OJO fuera de su cantón:', p['nombre'], p['lugar'])

zc = lambda i, z: z or CANT[keys[i]][1]
hexs = ';'.join(f"{x},{y},{i}" + (f",{z}" if z else '') for x, y, i, z in cells)
labs = []
for k in keys:
    pt = cant[k].representative_point()
    labs.append([CANT[k][0], CANT[k][1]] + [round(v, 1) for v in P(pt.x, pt.y)])
res = {'r': R, 'vb': [W, H], 'hex': hexs, 'cant': labs, 'zonas': cfg['zonas'], 'p': out, 'lineas': cfg.get('lineas', {}),
       'vecinos': [[n]+[round(v, 1) for v in P(*xy)] for n, xy in
                   [('Guayaquil', (-79.93, -2.13)), ('Manabí', (-80.33, -1.25)), ('Los Ríos', (-79.55, -1.55))]]}
os.makedirs(os.path.join(HERE, '..', 'data', 'parroquias'), exist_ok=True)
with open(os.path.join(HERE, '..', 'data', 'parroquias', 'daule.js'), 'w') as f:
    f.write('/* Diócesis de Daule: mapa de hexágonos y 30 parroquias. Generado por tools/parroquias.py */\n')
    f.write('window.PARR=window.PARR||{};window.PARR.daule=' + json.dumps(res, ensure_ascii=False, separators=(',', ':')) + ';\n')
from collections import Counter
print(W, H, len(cells), Counter(c[2] for c in cells), len(out))
