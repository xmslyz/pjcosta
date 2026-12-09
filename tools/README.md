# Generar el mapa

Los datos del mapa (`const MAP=` en `index.html`) salen de estos scripts:

1. `npm pack ec-atlas` y descomprimir: trae los límites del INEC 2015 (provincias, cantones y parroquias) en TopoJSON.
2. `pip install shapely`
3. `python3 hex.py ruta/ecuador-transverse_mercator-50k.json /tmp/map.json` (usa `build.py`) genera `hex.json`; después `python3 gal.py ruta/ecuador-transverse_mercator-50k.json` rehace el recuadro de Galápagos solo con las islas principales.

`build.py` define qué cantones y parroquias van en cada diócesis (`CANT` y `PAR`).
`hex.py` arma la rejilla de hexágonos; el radio `R` controla el tamaño. Como los datos llegan hasta el nivel de parroquia, después se puede hacer zoom por diócesis y parroquia.
