# Generar el mapa

Los datos del mapa (`const MAP=` en `index.html`) salen de estos scripts:

1. `npm pack ec-atlas` y descomprimir: trae los límites del INEC 2015 (provincias, cantones y parroquias) en TopoJSON.
2. `pip install shapely`
3. `python3 hex.py ruta/ecuador-transverse_mercator-50k.json /tmp/map.json` (usa `build.py`) genera `hex.json`; después `python3 gal.py ruta/ecuador-transverse_mercator-50k.json` rehace el recuadro de Galápagos solo con las islas principales.

`build.py` define qué cantones y parroquias van en cada diócesis (`CANT` y `PAR`).
`hex.py` arma la rejilla de hexágonos; el radio `R` controla el tamaño. Como los datos llegan hasta el nivel de parroquia, después se puede hacer zoom por diócesis y parroquia.

# Generar los calendarios litúrgicos

`data/calendario/<código>-AAAA.js` (Ecuador `ec` y diócesis `ec-xxx`, códigos de LitCal) + `data/calendario/index.json`.

1. En LitCal (`LitCalCore`), una vez por código (`MANNA_EXPORT_DIOCESE=""` para el calendario general de Ecuador):
   `MANNA_EXPORT=1 MANNA_EXPORT_COUNTRY=ec MANNA_EXPORT_DIOCESE=ec-gye MANNA_EXPORT_EDITION=es-ES MANNA_EXPORT_FROM=2026-01-01 MANNA_EXPORT_TO=2036-12-31 MANNA_EXPORT_PREFIX=ec-gye MANNA_EXPORT_OUT=<carpeta>/ec-gye swift test --filter CalendarExportTests`
2. `python3 tools/calendario_js.py <carpeta>`

Formato igual que `daule-AAAA.js`; además `"propio": "ec"` (calendario de Ecuador) o `"propio": "ec-xxx"` (de la diócesis).
Daule (ec-dau) se escribe como `daule-AAAA.js`, el nombre que carga `index.html`.
