"""Mapa hexagonal de parroquias para las diócesis que solo tienen la lista de Manna
(pueblo + nombre, sin zonas pastorales). Daule tiene su propio script (parroquias.py).

Uso: python3 tools/parroquias_manna.py ruta/ecuador-transverse_mercator-50k.json [id ...]
Lee tools/parroquias-manna.md y tools/parroquias-lugares.json (coordenadas de pueblos que el
INEC no nombra) y escribe data/parroquias/<id>.js. Las parroquias se agrupan por cantón
(cada cantón hace de «zona» hasta que la diócesis dé sus zonas o vicarías).
"""
import json, sys, math, os, re, unicodedata
from shapely.geometry import shape, Point
from shapely.ops import unary_union
from shapely.prepared import prep

HERE = os.path.dirname(os.path.abspath(__file__))
d = json.load(open(sys.argv[1]))
WANT = sys.argv[2:] or ['santo-domingo', 'santa-elena', 'san-jacinto']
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
def norm(s):
    s = unicodedata.normalize('NFD', s.upper()); s = ''.join(c for c in s if unicodedata.category(c) != 'Mn')
    return re.sub(r'[^A-Z0-9 ]', ' ', s).split()
def slug(s):
    return '-'.join(w.lower() for w in norm(s))
NICE = {'Juan Gomez Rendon': 'Progreso', 'Morro': 'El Morro', 'Puna': 'Puná', 'Duran': 'Durán', 'Crnel. Marcelino Maridueña': 'Marcelino Maridueña', 'Playas': 'Playas', 'San Jacinto de Yaguachi': 'Yaguachi', 'Alfredo Baquerizo Moreno': 'Alfredo Baquerizo Moreno (Jujan)', 'Simon Bolivar': 'Simón Bolívar', 'Gnral. Antonio Elizalde': 'Gral. Antonio Elizalde (Bucay)'}
CORTO = {'Alfredo Baquerizo Moreno (Jujan)': 'Jujan', 'Gral. Antonio Elizalde (Bucay)': 'Bucay', 'San Miguel de los Bancos': 'Los Bancos', 'Pedro Vicente Maldonado': 'P. V. Maldonado'}
def title(s):
    small = {'de', 'del', 'la', 'las', 'los', 'el', 'y'}
    w = s.lower().split()
    t = ' '.join(x if (i and x in small) else x.capitalize() for i, x in enumerate(w))
    return NICE.get(t, t)

# territorio de cada diócesis: lo mismo que el mapa de la costa (build.py)
src = open(os.path.join(HERE, 'build.py')).read()
CANT = eval(re.search(r'CANT=(\{.*?\n\})', src, re.S).group(1))
PAR = eval(re.search(r'PAR=(\{.*?\})', src).group(1))
NOMBRE = {'santo-domingo': 'Diócesis de Santo Domingo', 'santa-elena': 'Diócesis de Santa Elena', 'san-jacinto': 'Diócesis de San Jacinto'}
SECC = {'santo-domingo': 'Santo Domingo en Ecuador', 'santa-elena': 'Santa Elena', 'san-jacinto': 'San Jacinto de Yaguachi'}
COL = ["#3FA2E0", "#2E9A4A", "#E2472F", "#E0B43C", "#a98bff", "#ff8a1f", "#22c3c9", "#ff6fae", "#7a8b2e", "#c0563b", "#5b6ee1", "#b8860b", "#2a9d8f", "#d16ba5"]

# lista de Manna
md = open(os.path.join(HERE, 'parroquias-manna.md'), encoding='utf-8').read()
def lista(sec):
    m = re.search(r'^## [^\n]*' + re.escape(sec) + r'[^\n]*\n(.*?)(?=^## |\Z)', md, re.S | re.M)
    out, town = [], None
    for line in m.group(1).splitlines():
        t = re.match(r'\*\*(.+)\*\*', line.strip())
        if t: town = t.group(1).strip(); continue
        if line.startswith('- ') and town: out.append((town, line[2:].strip()))
    return out
extra = json.load(open(os.path.join(HERE, 'parroquias-lugares.json'), encoding='utf-8'))

L4 = {g['id']: g for g in d['objects']['level4']['geometries'] if 'id' in g}
L3 = {g['id']: g for g in d['objects']['level3']['geometries'] if 'id' in g}
NAME4 = {k: g['properties']['name'] for k, g in L4.items()}
NAME3 = {k: g['properties']['name'] for k, g in L3.items()}

for did in WANT:
    # unidades: cantones de la diócesis (sin las parroquias civiles que van a otra) + parroquias civiles sueltas
    units = []
    for c in CANT[did]:
        g = unary_union([geom(L4[k]) for k in L4 if k[:4] == c and PAR.get(k, did) == did]) if any(k[:4] == c for k in L4) else geom(L3[c])
        units.append((c, title(NAME3[c]), g))
    for k, v in PAR.items():
        if v == did and k[:4] not in CANT[did]:
            units.append((k, title(re.sub(r'\(.*?\)', '', NAME4[k]).strip()), geom(L4[k])))
    dio = unary_union([u[2] for u in units])
    minx, miny, maxx, maxy = dio.bounds
    pad = 0.02; minx -= pad; maxx += pad; miny -= pad; maxy += pad
    lat0 = (miny+maxy)/2; c = math.cos(math.radians(lat0))
    W = 560; K = W/((maxx-minx)*c); H = round((maxy-miny)*K)
    if H > 900:  # diócesis alargadas: limitar la altura
        K = 900/(maxy-miny); W = round((maxx-minx)*c*K); H = 900
    P = lambda lon, lat: ((lon-minx)*K*c, (maxy-lat)*K)
    inv = lambda x, y: (x/(K*c)+minx, maxy-y/K)
    box = shape({'type': 'Polygon', 'coordinates': [[(minx, miny), (maxx, miny), (maxx, maxy), (minx, maxy), (minx, miny)]]})
    pu = [prep(u[2]) for u in units]
    ctx = prep(unary_union([geom(g) for k, g in L3.items() if geom(g).intersects(box)]))
    R = 8.0; w = math.sqrt(3)*R; h = 1.5*R
    cells = []; row = 0; y = R
    while y < H:
        x = (w/2 if row % 2 else 0) + w/2
        while x < W:
            p = Point(*inv(x, y)); hit = next((i for i, g in enumerate(pu) if g.contains(p)), None)
            if hit is not None: cells.append([round(x, 1), round(y, 1), hit])
            elif ctx.contains(p): cells.append([round(x, 1), round(y, 1), -1])
            x += w
        y += h; row += 1

    # pueblos: nombre del INEC (parroquia civil) o coordenadas a mano
    def lugar(town):
        if town in extra and not town.startswith('_'): return extra[town], None
        n = norm(town)
        best = None
        for k, nm in NAME4.items():
            words = norm(nm)
            core = norm(re.sub(r'\(.*?\)', '', nm))
            par = norm(' '.join(re.findall(r'\((.*?)\)', nm)))
            if n == core or n == par or (len(n) > 1 and ' '.join(n) in ' '.join(words)):
                score = (0 if n in (core, par) else 1, 0 if any(u[2].intersects(geom(L4[k])) for u in units) else 1)
                if best is None or score < best[0]: best = (score, k)
        if not best: return None, None
        pt = geom(L4[best[1]]).representative_point(); return [pt.x, pt.y], best[1]
    items = lista(SECC[did])
    taken = set(); out = []; faltan = []
    unit_of = lambda lon, lat: next((i for i, u in enumerate(units) if u[2].contains(Point(lon, lat))), min(range(len(units)), key=lambda i: units[i][2].distance(Point(lon, lat))))
    for town, name in items:
        loc, code = lugar(town)
        if loc is None: faltan.append(town); continue
        px, py = P(*loc)
        cand = min((i for i, cl in enumerate(cells) if cl[2] >= 0 and i not in taken), key=lambda i: (cells[i][0]-px)**2+(cells[i][1]-py)**2)
        taken.add(cand)
        ui = unit_of(*loc)
        out.append({'id': slug(name+' '+town), 'n': name, 'l': town, 'c': units[ui][1], 'z': units[ui][0],
                    'x': cells[cand][0], 'y': cells[cand][1], 'll': [round(loc[0], 3), round(loc[1], 3)]})
    if faltan: print(did, 'SIN UBICAR:', sorted(set(faltan)))
    # «zonas» = cantones con parroquias, de norte a sur
    used = sorted({p['z'] for p in out}, key=lambda z: -units[[u[0] for u in units].index(z)][2].representative_point().y)
    zonas = {z: ['Cantón ' + units[[u[0] for u in units].index(z)][1] if len(z) == 4 else units[[u[0] for u in units].index(z)][1], '', COL[i % len(COL)], CORTO.get(units[[u[0] for u in units].index(z)][1], units[[u[0] for u in units].index(z)][1])] for i, z in enumerate(used)}
    lineas = {}
    for z in used:
        ts = []
        for p in sorted([p for p in out if p['z'] == z], key=lambda p: (-p['ll'][1], p['ll'][0])):
            if p['l'] not in ts: ts.append(p['l'])
        lineas[z] = ts
    cant = []
    for i, u in enumerate(units):
        pt = u[2].representative_point(); cant.append([CORTO.get(u[1], u[1]), u[0] if u[0] in zonas else '', *[round(v, 1) for v in P(pt.x, pt.y)]])
    hexs = ';'.join(f"{x},{y},{i}" for x, y, i in cells)
    res = {'r': R, 'vb': [round(W), H], 'hex': hexs, 'cant': cant, 'zonas': zonas, 'p': out, 'lineas': lineas,
           'vecinos': [], 'unidad': 'cantones', 'fuente': 'Manna'}
    os.makedirs(os.path.join(HERE, '..', 'data', 'parroquias'), exist_ok=True)
    with open(os.path.join(HERE, '..', 'data', 'parroquias', did + '.js'), 'w', encoding='utf-8') as f:
        f.write(f'/* {NOMBRE[did]}: mapa de hexágonos y {len(out)} parroquias (lista de Manna). Generado por tools/parroquias_manna.py */\n')
        f.write(f'window.PARR=window.PARR||{{}};window.PARR["{did}"]=' + json.dumps(res, ensure_ascii=False, separators=(',', ':')) + ';\n')
    print(did, round(W), H, len(cells), 'parroquias', len(out), 'de', len(items), 'grupos', len(zonas))
    for p in out:
        pass
