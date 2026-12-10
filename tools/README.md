# Generar el mapa

Los datos del mapa (`const MAP=` en `index.html`) salen de estos scripts:

1. `npm pack ec-atlas` y descomprimir: trae los límites del INEC 2015 (provincias, cantones y parroquias) en TopoJSON.
2. `pip install shapely`
3. `python3 hex.py ruta/ecuador-transverse_mercator-50k.json /tmp/map.json` (usa `build.py`) genera `hex.json`; después `python3 gal.py ruta/ecuador-transverse_mercator-50k.json` rehace el recuadro de Galápagos solo con las islas principales.

`build.py` define qué cantones y parroquias van en cada diócesis (`CANT` y `PAR`).
`hex.py` arma la rejilla de hexágonos; el radio `R` controla el tamaño. Como los datos llegan hasta el nivel de parroquia, después se puede hacer zoom por diócesis y parroquia.

# Parroquias de una diócesis (segundo nivel del mapa)

Por ahora solo Daule: `data/parroquias/daule.js` (hexágonos de la diócesis por cantón y zona pastoral + las 30 parroquias).

- `parroquias-daule-lista.json`: las parroquias, copiadas de `xmslyz/diocesisdedaule` (`data/parroquias.json`).
- `parroquias-daule.json`: colores de las zonas y coordenadas (lon, lat) de cada pueblo. Un código INEC (p. ej. `"091651"`) usa el centro de esa parroquia civil. Si una parroquia queda en el sitio equivocado, se corrige aquí.
- `python3 tools/parroquias.py ruta/ecuador-transverse_mercator-50k.json` vuelve a generar el archivo.

La página carga el archivo al entrar en `#daule` (lista `PARR_DIO` en `index.html`). Para otra diócesis: sus dos JSON, añadirla en el script y en `PARR_DIO`, y `parr:N` en su entrada de `D`.

# Generar los calendarios litúrgicos

`data/calendario/<código>-AAAA.js` (Ecuador `ec` y diócesis `ec-xxx`, códigos de LitCal) + `data/calendario/index.json`.

1. En LitCal (`LitCalCore`), una vez por código (`MANNA_EXPORT_DIOCESE=""` para el calendario general de Ecuador):
   `MANNA_EXPORT=1 MANNA_EXPORT_COUNTRY=ec MANNA_EXPORT_DIOCESE=ec-gye MANNA_EXPORT_EDITION=es-ES MANNA_EXPORT_FROM=2026-01-01 MANNA_EXPORT_TO=2036-12-31 MANNA_EXPORT_PREFIX=ec-gye MANNA_EXPORT_OUT=<carpeta>/ec-gye swift test --filter CalendarExportTests`
2. `python3 tools/calendario_js.py <carpeta>`

Formato igual que `daule-AAAA.js`; además `"propio": "ec"` (calendario de Ecuador) o `"propio": "ec-xxx"` (de la diócesis).
Daule (ec-dau) se escribe como `daule-AAAA.js`, el nombre que carga `index.html`.

## Parroquias de las demás diócesis (lista de Manna)

`python3 tools/parroquias_manna.py ruta/ecuador-transverse_mercator-50k.json [santo-domingo santa-elena san-jacinto]`
escribe `data/parroquias/<id>.js` desde `tools/parroquias-manna.md`. Sin zonas pastorales, cada cantón
(o parroquia civil con parroquias propias, p. ej. Posorja, Puná) hace de «zona» (`unidad:"cantones"`).
Los pueblos que el INEC no nombra tienen coordenadas en `tools/parroquias-lugares.json`.
Cuando la diócesis dé sus zonas o vicarías, cambiar el agrupamiento.

## Guayaquil (vicarías)

`python3 tools/parroquias_guayaquil.py ruta/ecuador-transverse_mercator-50k.json` escribe `data/parroquias/guayaquil.js`.
Posiciones leídas del PDF «Vicarías episcopales de Guayaquil» (dic. 2023): cada número de parroquia sobre la página
de su vicaría, llevado al plano general y de ahí a lon/lat (detalles en el propio script). `aprox:1` = sin número legible.

## Diócesis con zonas y coordenadas (Santo Domingo)

`python3 tools/parroquias_zonas.py ruta/ecuador-transverse_mercator-50k.json santo-domingo` lee
`tools/parroquias-santo-domingo.json` (zonas pastorales de diocesisdestodgo.org y coordenadas de cada iglesia
del mapa de la diócesis en Google My Maps). Sirve para cualquier diócesis con el mismo formato.
