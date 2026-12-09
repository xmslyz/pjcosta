-- Las 9 circunscripciones de la zona eclesiástica Costa (ids iguales a las rutas #id de la página)
insert into pj.diocesis (id, nombre, tipo, color) values
  ('esmeraldas',    'Esmeraldas',              'Vicariato Apostólico', '#2dbd7e'),
  ('santo-domingo', 'Santo Domingo',           'Diócesis',             '#ff8a1f'),
  ('portoviejo',    'Portoviejo',              'Arquidiócesis',        '#5b8ff9'),
  ('santa-elena',   'Santa Elena',             'Diócesis',             '#ffbf2e'),
  ('daule',         'Daule',                   'Diócesis',             '#b8dc4a'),
  ('guayaquil',     'Guayaquil',               'Arquidiócesis',        '#22c3c9'),
  ('san-jacinto',   'San Jacinto de Yaguachi', 'Diócesis',             '#ff6fae'),
  ('babahoyo',      'Babahoyo',                'Diócesis',             '#a98bff'),
  ('galapagos',     'Galápagos',               'Vicariato Apostólico', '#ff6a45')
on conflict (id) do nothing;

-- ¡Spontana!: la sala de toda la Costa y una por diócesis (las de zona y parroquia las abre su equipo)
insert into pj.salas (nombre) select 'Toda la Costa' where not exists (select 1 from pj.salas where diocesis_id is null);
insert into pj.salas (nombre, diocesis_id) select nombre, id from pj.diocesis d
 where not exists (select 1 from pj.salas s where s.diocesis_id = d.id and s.zona_id is null and s.parroquia_id is null);

-- Primer superadmin: ejecutar a mano como dueño de la base (no se guarda en el repositorio), p. ej.:
--   insert into pj.personas (email, nombre) values ('correo@ejemplo.org', 'Nombre');
--   insert into pj.permisos (persona_id, rol)
--     select id, 'superadmin' from pj.personas where email = 'correo@ejemplo.org';
