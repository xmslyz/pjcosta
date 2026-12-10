"""Mapa hexagonal de las parroquias de la Arquidiócesis de Guayaquil por vicaría episcopal.

Uso: python3 tools/parroquias_guayaquil.py ruta/ecuador-transverse_mercator-50k.json

Fuente: «Vicarías episcopales de Guayaquil» (PDF de la arquidiócesis, dic. 2023, enviado por mati):
plano general (pág. 1) y un plano por vicaría con cada parroquia numerada. Las posiciones de abajo
son el número de cada parroquia leído a ojo sobre la página de su vicaría (200 ppp). Cada página se
lleva al plano general con dos puntos de control (semejanza), y el plano general a lon/lat con la
Catedral y la iglesia de Chongón. Error esperado: unos cientos de metros, a veces 1 km.
«aprox»: parroquias cuyo número no se pudo leer o que no salen en el plano; van en un punto
aproximado de su vicaría.
"""
import json, sys, math, os, re, unicodedata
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
def slug(s):
    s = unicodedata.normalize('NFD', s.lower()); s = ''.join(c for c in s if unicodedata.category(c) != 'Mn')
    return '-'.join(re.sub(r'[^a-z0-9 ]', ' ', s).split())

def sim(a1, a2, b1, b2):
    A1, A2, B1, B2 = [complex(*p) for p in (a1, a2, b1, b2)]
    k = (B2-B1)/(A2-A1)
    return lambda p: (lambda z: (z.real, z.imag))(B1 + (complex(*p)-A1)*k)

# plano general (píxeles de la pág. 1, y hacia abajo) -> lon/lat
_g = sim((1840, -1610), (514, -2186), (-79.8837, -2.1947), (-80.069, -2.232))
geo = lambda p: _g((p[0], -p[1]))

# clave: [nombre, patrón, color, corto, página->plano general, {número: (nombre, x, y)}]
V = {
 'viadaule': ['Vicaría Vía a Daule', 'Santa Narcisa de Jesús', '#7a8b2e', 'Vía a Daule',
   sim((750, 750), (1360, 2211), (892, 408), (1308, 1033)), {
   1: ('Santa Teresa de Jesús', 1473, 3098), 2: ('Nuestra Señora de la Nube', 1456, 2977),
   3: ('San Francisco de Javier', 1610, 2961), 4: ('San Pedro de Alcántara', 1618, 2889),
   5: ('San Ignacio de Loyola', 1747, 2921), 6: ('San Juan Diego de Guadalupe', 1408, 2598),
   7: ('Santa Catalina de Siena', 1440, 2695), 8: ('Santo Tomás de Aquino', 1303, 2558),
   9: ('Nuestra Señora de los Remedios', 1400, 2824), 10: ('Santos Joaquín y Ana', 1650, 2848),
   11: ('Madre Admirable', 1747, 2784), 12: ('Corpus Christi', 1553, 2590),
   13: ('María Inmaculada Eucaristía', 1618, 1881), 14: ('Beato Esteban Sandor', 1513, 2074),
   15: ('El Bastión de María', 1618, 2123), 16: ('Nuestra Señora de Montebello', 1360, 2211),
   17: ('San Juan Bautista de Pascuales', 1537, 1671), 18: ('Jesucristo Pan de Vida', 935, 1353),
   19: ('San Felipe Apóstol', 750, 750), 20: ('María Madre de los Huérfanos', 1545, 1760),
   21: ('San Lucas Evangelista', 1698, 2026), 22: ('Jesús el Buen Pastor', 1795, 1953),
   23: ('Santo Tomás Moro', 1779, 1848), 24: ('Santuario Santa María Madre de Guayaquil', 1803, 2074)}],
 'norte': ['Vicaría Norte', 'San Juan Pablo II', '#3FA2E0', 'Norte',
   sim((28, 1514), (2305, 1194), (1373, 1091), (2327, 727)), {
   1: ('Nuestra Señora de la Alborada', 600, 1700, 1), 2: ('Nuestra Señora de Czestochowa', 775, 1944),
   3: ('Santa Teresita del Niño Jesús – Entre Ríos', 1111, 1819), 4: ('Beata Mercedes de Jesús Molina', 550, 1860, 1),
   5: ('Nuestra Señora de Loreto', 663, 1819, 1), 6: ('Niña María', 840, 2281),
   7: ('Ángel de la Guarda', 206, 1538), 8: ('María Guardiana de la Fe', 338, 2281),
   9: ('Santa Isabel Madre del Precursor', 400, 1781, 1), 10: ('San Miguel Arcángel', 706, 2138),
   11: ('San Juan Apóstol Evangelista', 644, 1650), 12: ('María Rosa Mística', 520, 2010, 1),
   13: ('Padre Eterno', 300, 1906), 14: ('Santa Cena', 419, 1575), 15: ('San Mateo Apóstol', 819, 1725),
   16: ('Padre Misericordioso', 513, 2156), 17: ('San Miguel Febres Cordero', 1694, 819),
   18: ('Santiago Apóstol Menor', 325, 1650), 19: ('Santa Isabel de la Trinidad', 950, 1181),
   20: ('Nuestra Señora del Rosario de Chiquinquirá', 625, 1250), 21: ('Divino Niño', 644, 708),
   22: ('San Pío X', 278, 792),
   23: ('Iglesia Rectoral San José María Escrivá de Balaguer', 480, 1900, 1),
   24: ('Santuario de Schoenstatt', 760, 1500, 1)}],
 'centro': ['Vicaría Centro', 'Sagrado Corazón de Jesús', '#E0B43C', 'Centro',
   sim((1820, 1110), (1592, 2983), (1885, 1495), (1900, 1960)), {
   1: ('El Sagrario (Catedral Metropolitana)', 1567, 1542), 2: ('San Alejo', 1500, 1717),
   3: ('Sagrado Corazón de Jesús', 1408, 1958), 4: ('Nuestra Señora de la Merced', 1583, 1358),
   5: ('Nuestra Señora del Carmen (Iglesia La Victoria)', 1283, 1475), 6: ('Santuario María Auxiliadora', 1333, 2300),
   7: ('San Agustín', 1440, 1300), 8: ('Santo Domingo de Guzmán', 1690, 1170),
   9: ('Santísimo Sacramento', 1292, 1667), 10: ('Jesús Obrero', 875, 1492),
   11: ('La Asunción', 1133, 1617), 12: ('Sagrada Familia', 1042, 2233),
   13: ('Nuestra Señora del Perpetuo Socorro', 1083, 1850), 14: ('San Juan Bosco', 1150, 1383),
   15: ('Santiago Apóstol de las Praderas', 1317, 2900), 16: ('Santa Gema', 1110, 950),
   17: ('Santísimo Rosario', 1267, 1900), 18: ('Inmaculada Concepción', 1183, 2008),
   19: ('Nuestra Señora de Monserrat', 1258, 2700), 20: ('Señor de la Buena Esperanza', 1640, 940),
   21: ('San Pablo Apóstol', 1200, 2542), 22: ('San Juan María Vianney', 1610, 660),
   23: ('San Leonardo Murialdo (Iglesia Las Almas)', 900, 1633), 24: ('Cristo Redentor', 1167, 2308),
   25: ('Nuestra Señora de los Ángeles (Iglesia San Francisco)', 1550, 1450),
   26: ('San Gabriel de la Dolorosa', 1120, 520),
   27: ('Iglesia Rectoral San José', 1450, 1620, 1)}],
 'sur': ['Vicaría Sur', 'Stella Maris', '#E2472F', 'Sur',
   sim((143, 1824), (2298, 1907), (1606, 2175), (2081, 2050)), {
   1: ('Nuestra Señora de la Paz', 1071, 1026), 2: ('San Bernardino de Siena', 1952, 1740),
   3: ('Santa Marianita de Jesús', 1874, 2174), 4: ('Santo Hermano Miguel', 1952, 2610),
   5: ('Nuestra Madre de Nazareth', 1095, 1145), 6: ('San Luis Rey de Francia', 1405, 1764),
   7: ('Corazón Inmaculado de María', 1571, 2562), 8: ('Santa Cruz', 1190, 1400),
   9: ('San Juan de la Cruz', 1381, 1955), 10: ('Verbo Divino', 1667, 2419),
   11: ('Santa María Madre de Dios', 1726, 1450), 12: ('La Dolorosa del Colegio', 1726, 1860),
   13: ('Santa Isabel Reina de Hungría', 1095, 1717), 14: ('María Stella Maris', 1238, 2145),
   15: ('San Juan Bautista', 1036, 1424), 16: ('San Vicente Ferrer', 1660, 2098),
   17: ('Nuestra Señora del Rosario de Pompeya', 881, 1419), 18: ('Nuestra Señora de la Presentación', 1369, 1455),
   19: ('Santa María Magdalena', 1602, 1669), 20: ('Nuestra Señora de la Salud', 726, 852),
   21: ('Santa Faz', 833, 1586), 22: ('San Luis Gonzaga', 762, 1193),
   23: ('Nuestra Señora del Quinche', 1476, 2193), 24: ('San José de las Malvinas', 888, 1074),
   25: ('Jesús El Buen Pastor', 745, 1010), 26: ('San Pío de Pietrelcina', 1369, 2352),
   27: ('San Daniel Comboni', 2052, 1979), 28: ('Jesús del Gran Poder', 1107, 1883),
   29: ('Nuestra Señora de las Lajas', 1940, 2431), 30: ('Nuestra Señora de la Encarnación', 1731, 2300),
   31: ('San Eduardo', 1536, 1450), 32: ('Santísima Trinidad de las Acacias', 1000, 729),
   33: ('San Esteban Diácono', 1126, 883), 34: ('San Pascual Bailón', 936, 871)}],
 'suroeste': ['Vicaría Suroeste', 'Cristo del Consuelo', '#a98bff', 'Suroeste',
   sim((225, 713), (1150, 2625), (1425, 1756), (1675, 2019)), {
   1: ('Santa Ana', 1563, 450), 2: ('Espíritu Santo', 1713, 850), 3: ('Nuestra Señora de Fátima', 1375, 738),
   4: ('Santo Domingo Savio', 1950, 1013), 5: ('San Martín de Porres', 913, 450),
   6: ('Nuestra Señora del Cisne', 888, 975), 7: ('Santuario Cristo del Consuelo', 1725, 1225),
   8: ('Cristo Rey', 813, 663), 9: ('Nuestra Señora de la Elevación', 1338, 963),
   10: ('Sagrados Corazones', 588, 1263), 11: ('Nuestra Señora de la Caridad del Cobre', 450, 963),
   12: ('San Vicente de Paúl', 1280, 1275), 13: ('Santa Martha', 450, 1655),
   14: ('Nuestra Señora del Sagrado Corazón', 463, 800), 15: ('Santísima Virgen, Salud de los Enfermos', 1725, 700),
   16: ('Santa Rosa de Lima', 1288, 2275), 17: ('Nuestra Señora de Lourdes', 270, 1425),
   18: ('Nuestra Señora de Guadalupe', 1550, 1225),
   19: ('Santa Teresita del Niño Jesús – Isla Trinitaria', 1275, 2025),
   20: ('Natividad del Señor – Isla Trinitaria', 945, 2238), 21: ('San Jerónimo Emiliani', 738, 2025),
   22: ('San José Carpintero', 675, 1725), 23: ('La Ascensión del Señor', 1370, 350),
   24: ('Sagrado Corazón de Matovelle', 900, 1625), 25: ('San Simón Apóstol', 1020, 688),
   26: ('San Francisco de Sales', 1163, 1825), 27: ('Virgen del Soto', 1563, 1450),
   28: ('Nuestra Señora del Divino Amor', 1295, 1425)}],
 'costa': ['Vicaría Vía a la Costa', 'San Pablo VI', '#22c3c9', 'Vía a la Costa',
   sim((405, 343), (1060, 2110), (1511, 1541), (514, 2186)), {
   1: ('Cristo Liberador', 210, 370), 2: ('Nuestra Señora de Altötting y de la Unidad', 405, 343),
   3: ('San Antonio María Claret (Iglesia La Redonda)', 257, 190), 4: ('San Antonio de Padua', 217, 163),
   5: ('Santa María del Paraíso', 305, 343), 6: ('San Judas Tadeo', 290, 283),
   7: ('María Madre de la Iglesia', 293, 563), 8: ('San Marcos Evangelista', 330, 527, 1),
   9: ('María Reina', 565, 690), 10: ('San Andrés Apóstol', 465, 1300),
   11: ('San Jerónimo de Chongón', 1060, 2110),
   12: ('Santuario del Señor de la Divina Misericordia', 470, 1000, 1)}],
 'noroeste': ['Vicaría Noroeste', 'San Juan XXIII', '#2E9A4A', 'Noroeste',
   sim((375, 1420), (1983, 1220), (770, 1242), (1242, 1092)), {
   1: ('San Arnoldo Janssen', 963, 775), 2: ('La Transfiguración del Señor', 375, 1420),
   3: ('El Señor de la Justicia', 1880, 1563), 4: ('Beata Madre Teresa de Calcuta', 1063, 1188),
   5: ('Nuestra Señora de la Consolata', 1913, 1413), 6: ('Santa María Reina del Carmen', 1863, 1738),
   7: ('Beato Álvaro del Portillo', 1455, 1750), 8: ('Preciosísima Sangre de Nuestro Señor Jesucristo', 1493, 1575),
   9: ('Madre Dolorosa', 1983, 1220), 10: ('El Bautismo de Jesús', 950, 1650),
   11: ('San José Obrero', 1430, 1263), 12: ('Nuestra Señora de la Fuente Santa', 1788, 780),
   13: ('Santa Narcisa de Jesús', 1955, 930), 14: ('San Juan Pablo II', 1405, 1050),
   15: ('San Corbiniano', 1495, 750), 16: ('Santa Laura Montoya', 1620, 1220)}],
}
ORDEN = ['viadaule', 'norte', 'centro', 'sur', 'suroeste', 'costa', 'noroeste']  # para el círculo: de norte, en sentido horario
NOTA = {'El Sagrario (Catedral Metropolitana)': 'Catedral'}

L3 = {g['id']: g for g in d['objects']['level3']['geometries'] if 'id' in g}
L4 = {g['id']: g for g in d['objects']['level4']['geometries'] if 'id' in g}
gye = geom(L4['090150']); sam = geom(L3['0916'])

pts = []
for z in ORDEN:
    for num, it in V[z][5].items():
        lon, lat = geo(V[z][4]((it[1], it[2])))
        pts.append({'z': z, 'num': num, 'n': it[0], 'lon': lon, 'lat': lat, 'aprox': len(it) > 3})
lons = [p['lon'] for p in pts]; lats = [p['lat'] for p in pts]
minx, maxx, miny, maxy = min(lons)-.03, max(lons)+.03, min(lats)-.03, max(lats)+.03
c = math.cos(math.radians((miny+maxy)/2))
W = 560; K = W/((maxx-minx)*c); H = round((maxy-miny)*K)
P = lambda lon, lat: ((lon-minx)*K*c, (maxy-lat)*K)
inv = lambda x, y: (x/(K*c)+minx, maxy-y/K)
box = shape({'type': 'Polygon', 'coordinates': [[(minx, miny), (maxx, miny), (maxx, maxy), (minx, maxy), (minx, miny)]]})
ctx = prep(unary_union([geom(g) for g in L3.values() if geom(g).intersects(box)]))
pg, ps = prep(gye), prep(sam)
R = 6.0; w = math.sqrt(3)*R; h = 1.5*R
km = lambda a, b: math.hypot((a[0]-b[0])*111.32*c, (a[1]-b[1])*110.57)
# casillas: tierra de Guayaquil (y de Samborondón junto a las parroquias de la Norte) -> vicaría de la parroquia más cercana
U = ORDEN + ['']  # índice de unidad = vicaría; la última, tierra sin parroquias cerca
cells = []; row = 0; y = R
while y < H:
    x = (w/2 if row % 2 else 0) + w/2
    while x < W:
        lon, lat = inv(x, y); q = Point(lon, lat)
        near = min(pts, key=lambda p: km((p['lon'], p['lat']), (lon, lat)))
        dk = km((near['lon'], near['lat']), (lon, lat))
        if pg.contains(q) or (ps.contains(q) and near['z'] == 'norte' and dk < 2.2):
            cells.append([round(x, 1), round(y, 1), U.index(near['z']) if dk < 3.0 else len(U)-1])
        elif ctx.contains(q):
            cells.append([round(x, 1), round(y, 1), -1])
        x += w
    y += h; row += 1

# cada parroquia, a la casilla libre más cercana de su vicaría
taken = set(); out = []
for p in sorted(pts, key=lambda p: (p['aprox'], ORDEN.index(p['z']), p['num'])):
    px, py = P(p['lon'], p['lat']); zi = U.index(p['z'])
    cand = min((i for i, cl in enumerate(cells) if cl[2] == zi and i not in taken),
               key=lambda i: (cells[i][0]-px)**2+(cells[i][1]-py)**2)
    taken.add(cand)
    town = 'Samborondón' if sam.contains(Point(p['lon'], p['lat'])) else 'Guayaquil'
    o = {'id': slug(p['n']+' '+p['z']), 'n': p['n'], 'l': town, 'c': town, 'z': p['z'],
         'x': cells[cand][0], 'y': cells[cand][1], 'll': [round(p['lon'], 4), round(p['lat'], 4)], 'num': p['num']}
    if p['n'] in NOTA: o['nota'] = NOTA[p['n']]
    if p['aprox']: o['aprox'] = 1
    out.append(o)

# orden de cada «línea»: un camino que va de parroquia en parroquia (la más cercana), desde la más al norte
lineas = {}; orden = []
for z in ORDEN:
    L = [o for o in out if o['z'] == z]
    cur = max(L, key=lambda o: o['ll'][1]); path = [cur]; L.remove(cur)
    while L:
        cur = min(L, key=lambda o: km(o['ll'], path[-1]['ll'])); path.append(cur); L.remove(cur)
    orden += path
    lineas[z] = sorted({o['l'] for o in path}, key=lambda t: t != 'Guayaquil')
cant = []
for i, z in enumerate(ORDEN):
    hs = [cl for cl in cells if cl[2] == i]
    cx = sum(cl[0] for cl in hs)/len(hs); cy = sum(cl[1] for cl in hs)/len(hs)
    best = min(hs, key=lambda cl: (cl[0]-cx)**2+(cl[1]-cy)**2)
    cant.append([V[z][3], z, best[0], best[1]-R*2.2])
cant.append(['', '', -999, -999])
zonas = {z: [V[z][0], V[z][1], V[z][2], V[z][3]] for z in ORDEN}
res = {'r': R, 'vb': [W, H], 'hex': ';'.join(f'{x},{y},{i}' for x, y, i in cells), 'cant': cant, 'zonas': zonas,
       'p': orden, 'lineas': lineas, 'vecinos': [], 'unidad': 'vicarias', 'orden': 1,
       'fuente': 'Vicarías episcopales de Guayaquil (arquidiócesis, dic. 2023)'}
with open(os.path.join(HERE, '..', 'data', 'parroquias', 'guayaquil.js'), 'w', encoding='utf-8') as f:
    f.write('/* Arquidiócesis de Guayaquil: 7 vicarías y sus parroquias. Generado por tools/parroquias_guayaquil.py */\n')
    f.write('window.PARR=window.PARR||{};window.PARR["guayaquil"]=' + json.dumps(res, ensure_ascii=False, separators=(',', ':')) + ';\n')
print('guayaquil', W, H, len(cells), 'parroquias', len(out), {z: sum(o['z'] == z for o in out) for z in ORDEN},
      'en Samborondón', [o['n'] for o in out if o['l'] != 'Guayaquil'],
      'fuera de la tierra', [o['n'] for o in out if not (gye.contains(Point(*o['ll'])) or sam.contains(Point(*o['ll'])))])
