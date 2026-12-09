-- Pruebas de permisos. Ejecutar en una base de PRUEBA (crea y borra datos), como superusuario:
--   psql -d pjtest -v ON_ERROR_STOP=1 -f pruebas/pruebas_permisos.sql
-- Si algo falla, se detiene con "FALLO: ...". Al final imprime "TODAS LAS PRUEBAS PASARON".

\set QUIET on
begin;

-- Ayudantes ------------------------------------------------------------------
create schema prueba;
create function prueba.como(correo text) returns void language plpgsql as $$
begin
  perform set_config('app.persona_id',
    coalesce((select id::text from pj.personas where email = correo), ''), true);
  perform set_config('app.cuenta_id', '', true);
  perform set_config('role', 'pj_web', true);
end $$;
create function prueba.ok(nombre text, sentencia text) returns void language plpgsql as $$
begin execute sentencia;
exception when others then raise exception 'FALLO (debía funcionar): % → %', nombre, sqlerrm; end $$;
create function prueba.error(nombre text, sentencia text) returns void language plpgsql as $$
begin
  begin execute sentencia; exception when others then return; end;
  raise exception 'FALLO (debía dar error): %', nombre;
end $$;
-- cuántas filas toca una sentencia (RLS filtra en silencio los UPDATE/DELETE ajenos)
create function prueba.filas(nombre text, sentencia text, esperado int) returns void language plpgsql as $$
declare n int;
begin execute sentencia; get diagnostics n = row_count;
  if n <> esperado then raise exception 'FALLO: % → % filas, se esperaba %', nombre, n, esperado; end if; end $$;
create function prueba.cuenta(nombre text, consulta text, esperado bigint) returns void language plpgsql as $$
declare n bigint;
begin execute 'select count(*) from (' || consulta || ') q' into n;
  if n <> esperado then raise exception 'FALLO: % → %, se esperaba %', nombre, n, esperado; end if; end $$;
grant usage on schema prueba to pj_web;
grant execute on all functions in schema prueba to pj_web;

-- Datos de prueba (como dueño) ------------------------------------------------
insert into pj.personas (email) values
  ('super@x'), ('admin@x'), ('admin2@x'), ('mod.daule@x'), ('mod.gye@x'), ('mod.zonal@x'), ('mod.parroquial@x'), ('bloqueado@x'),
  ('mod.sinverificar@x');
update pj.personas set bloqueada = true where email = 'bloqueado@x';
insert into pj.zonas (id, diocesis_id, nombre) values
  ('00000000-0000-0000-0000-0000000000a1', 'daule', 'Zona Norte'),
  ('00000000-0000-0000-0000-0000000000a2', 'guayaquil', 'Zona Centro');
insert into pj.parroquias (id, diocesis_id, zona_id, nombre) values
  ('00000000-0000-0000-0000-0000000000b1', 'daule', '00000000-0000-0000-0000-0000000000a1', 'San José'),
  ('00000000-0000-0000-0000-0000000000b2', 'daule', null, 'Santa Lucía'),
  ('00000000-0000-0000-0000-0000000000b3', 'guayaquil', '00000000-0000-0000-0000-0000000000a2', 'Catedral');
insert into pj.permisos (persona_id, rol, diocesis_id, zona_id, parroquia_id)
select p.id, r.rol::pj.rol, r.d, r.v::uuid, r.par::uuid from pj.personas p join (values
  ('super@x', 'superadmin', null, null, null),
  ('admin@x', 'admin', null, null, null),
  ('admin2@x', 'admin', null, null, null),
  ('mod.daule@x', 'moderador_diocesano', 'daule', null, null),
  ('mod.gye@x', 'moderador_diocesano', 'guayaquil', null, null),
  ('mod.zonal@x', 'moderador_zonal', 'daule', '00000000-0000-0000-0000-0000000000a1', null),
  ('mod.parroquial@x', 'moderador_parroquial', 'daule', null, '00000000-0000-0000-0000-0000000000b1'),
  ('bloqueado@x', 'moderador_diocesano', 'daule', null, null),
  ('mod.sinverificar@x', 'moderador_diocesano', 'daule', null, null)
) r(email, rol, d, v, par) on r.email = p.email;
-- el equipo B ya verificado (salvo mod.sinverificar@x)
insert into pj.identidades (persona_id, cedula, nombres, apellidos, fecha_nacimiento, acepto_version, verificada_en)
select p.id, r.cedula, 'Equipo', p.email, date '1990-01-01', 'v1', now()
  from pj.personas p join (values
    ('mod.daule@x', '0810000000'), ('mod.gye@x', '0810001370'), ('mod.zonal@x', '0810002741'),
    ('mod.parroquial@x', '0810004119'), ('bloqueado@x', '0810005488')
  ) r(email, cedula) on r.email = p.email;
insert into pj.identidades (persona_id, cedula, nombres, apellidos, fecha_nacimiento, acepto_version)
select id, '0810006858', 'Equipo', 'pendiente', date '1992-01-01', 'v1' from pj.personas where email = 'mod.sinverificar@x';

-- 0. Un moderador sin verificar no tiene poder ---------------------------------
select prueba.como('mod.sinverificar@x');
select prueba.filas('B1 sin verificar NO edita su diócesis', $$update pj.diocesis set descripcion = 'x' where id = 'daule'$$, 0);
select prueba.error('B1 sin verificar NO publica',
  $$insert into pj.eventos (diocesis_id, titulo, inicio) values ('daule', 'x', now())$$);
reset role;
select prueba.como('mod.daule@x');
select prueba.error('otro B1 de la misma diócesis NO lo verifica',
  $$select pj.verificar_usuario((select id from pj.personas where email = 'mod.sinverificar@x'))$$);
reset role;

-- 1. Visitante anónimo -------------------------------------------------------
select prueba.como('');
select prueba.cuenta('anónimo ve 9 diócesis', 'select * from pj.diocesis', 9);
select prueba.error('anónimo no crea eventos',
  $$insert into pj.eventos (diocesis_id, titulo, inicio) values ('daule', 'x', now())$$);
select prueba.filas('anónimo no edita diócesis', $$update pj.diocesis set descripcion = 'x'$$, 0);
reset role;

-- 2. Admin de Daule ----------------------------------------------------------
select prueba.como('mod.daule@x');
select prueba.filas('moderador Daule edita su descripción',
  $$update pj.diocesis set descripcion = 'Somos la PJ de Daule' where id = 'daule'$$, 1);
select prueba.filas('moderador Daule NO edita Guayaquil',
  $$update pj.diocesis set descripcion = 'hack' where id = 'guayaquil'$$, 0);
select prueba.error('moderador Daule no cambia el color',
  $$update pj.diocesis set color = '#000' where id = 'daule'$$);
select prueba.ok('moderador Daule crea evento diocesano',
  $$insert into pj.eventos (diocesis_id, titulo, inicio) values ('daule', 'Encuentro diocesano', now())$$);
select prueba.ok('moderador Daule crea borrador',
  $$insert into pj.eventos (diocesis_id, titulo, inicio, estado) values ('daule', 'Borrador Daule', now(), 'borrador')$$);
select prueba.error('moderador Daule NO crea evento en Guayaquil',
  $$insert into pj.eventos (diocesis_id, titulo, inicio) values ('guayaquil', 'x', now())$$);
select prueba.error('moderador Daule NO crea evento de toda la Costa',
  $$insert into pj.eventos (titulo, inicio) values ('x', now())$$);
select prueba.error('moderador Daule NO crea evento en parroquia de Guayaquil',
  $$insert into pj.eventos (parroquia_id, titulo, inicio) values ('00000000-0000-0000-0000-0000000000b3', 'x', now())$$);
select prueba.ok('moderador Daule crea una zona',
  $$insert into pj.zonas (diocesis_id, nombre) values ('daule', 'Zona Sur')$$);
select prueba.error('moderador Daule NO crea zona en Guayaquil',
  $$insert into pj.zonas (diocesis_id, nombre) values ('guayaquil', 'x')$$);
select prueba.ok('moderador Daule invita a una persona',
  $$insert into pj.personas (email) values ('nuevo@x')$$);
select prueba.ok('moderador Daule nombra moderador de parroquia',
  $$insert into pj.permisos (persona_id, rol, parroquia_id)
    select id, 'moderador_parroquial', '00000000-0000-0000-0000-0000000000b2' from pj.personas where email = 'nuevo@x'$$);
select prueba.error('moderador Daule NO nombra otro admin de diócesis',
  $$insert into pj.permisos (persona_id, rol, diocesis_id)
    select id, 'moderador_diocesano', 'daule' from pj.personas where email = 'nuevo@x'$$);
select prueba.error('moderador Daule NO nombra superadmin',
  $$insert into pj.permisos (persona_id, rol) select id, 'superadmin' from pj.personas where email = 'nuevo@x'$$);
select prueba.error('moderador Daule NO nombra moderador en Guayaquil',
  $$insert into pj.permisos (persona_id, rol, parroquia_id)
    select id, 'moderador_parroquial', '00000000-0000-0000-0000-0000000000b3' from pj.personas where email = 'nuevo@x'$$);
select prueba.filas('moderador Daule NO bloquea personas',
  $$update pj.personas set bloqueada = true where email = 'mod.parroquial@x'$$, 0);
select prueba.error('moderador Daule NO se desbloquea ni cambia su email',
  $$update pj.personas set email = 'otro@x' where email = 'mod.daule@x'$$);
select prueba.filas('moderador Daule NO borra eventos de verdad', $$delete from pj.eventos$$, 0);
select prueba.cuenta('moderador Daule ve la bitácora de Daule', $$select * from pj.bitacora where diocesis_id = 'daule' and tabla = 'diocesis'$$, 2);
reset role;

-- 3. Moderador de parroquia (San José, Daule) --------------------------------
select prueba.como('mod.parroquial@x');
select prueba.ok('moderador parroquial crea evento parroquial',
  $$insert into pj.eventos (parroquia_id, titulo, inicio) values ('00000000-0000-0000-0000-0000000000b1', 'Grupo juvenil San José', now())$$);
select prueba.cuenta('el evento se completa con zona y diócesis',
  $$select * from pj.eventos where titulo = 'Grupo juvenil San José' and diocesis_id = 'daule'
      and zona_id = '00000000-0000-0000-0000-0000000000a1' and nivel = 'parroquia'$$, 1);
select prueba.error('moderador parroquial NO publica en otra parroquia',
  $$insert into pj.eventos (parroquia_id, titulo, inicio) values ('00000000-0000-0000-0000-0000000000b2', 'x', now())$$);
select prueba.error('moderador parroquial NO crea evento diocesano',
  $$insert into pj.eventos (diocesis_id, titulo, inicio) values ('daule', 'x', now())$$);
select prueba.filas('moderador parroquial NO edita eventos diocesanos',
  $$update pj.eventos set titulo = 'hack' where nivel = 'diocesis'$$, 0);
select prueba.filas('moderador parroquial edita la descripción de su parroquia',
  $$update pj.parroquias set descripcion = 'Nos reunimos los sábados' where id = '00000000-0000-0000-0000-0000000000b1'$$, 1);
select prueba.error('moderador parroquial NO renombra su parroquia',
  $$update pj.parroquias set nombre = 'otra' where id = '00000000-0000-0000-0000-0000000000b1'$$);
select prueba.error('moderador parroquial NO mueve su parroquia a otra zona',
  $$update pj.parroquias set zona_id = null where id = '00000000-0000-0000-0000-0000000000b1'$$);
select prueba.filas('moderador parroquial NO edita otra parroquia',
  $$update pj.parroquias set descripcion = 'x' where id = '00000000-0000-0000-0000-0000000000b2'$$, 0);
select prueba.error('moderador parroquial NO pasa su evento a Guayaquil',
  $$update pj.eventos set parroquia_id = '00000000-0000-0000-0000-0000000000b3' where titulo = 'Grupo juvenil San José'$$);
select prueba.cuenta('moderador parroquial NO ve borradores diocesanos',
  $$select * from pj.eventos where titulo = 'Borrador Daule'$$, 0);
select prueba.cuenta('moderador parroquial NO ve la bitácora', $$select * from pj.bitacora$$, 0);
reset role;

-- 4. Moderador de zona (Zona Norte, Daule) ------------------------------
select set_config('prueba.nuevo', (select id::text from pj.personas where email = 'nuevo@x'), true);
select prueba.como('mod.zonal@x');
select prueba.ok('moderador zonal crea evento de zona',
  $$insert into pj.eventos (zona_id, titulo, inicio) values ('00000000-0000-0000-0000-0000000000a1', 'Vigilia zonal', now())$$);
select prueba.filas('moderador zonal edita evento de parroquia de su zona',
  $$update pj.eventos set lugar = 'Templo' where titulo = 'Grupo juvenil San José'$$, 1);
select prueba.error('moderador zonal NO publica en parroquia fuera de su zona',
  $$insert into pj.eventos (parroquia_id, titulo, inicio) values ('00000000-0000-0000-0000-0000000000b2', 'x', now())$$);
select prueba.ok('moderador zonal (B2) nombra B3 en una parroquia de su zona',
  $$insert into pj.permisos (persona_id, rol, parroquia_id)
    values (current_setting('prueba.nuevo')::uuid, 'moderador_parroquial', '00000000-0000-0000-0000-0000000000b1')$$);
select prueba.error('moderador zonal NO nombra B3 fuera de su zona',
  $$insert into pj.permisos (persona_id, rol, parroquia_id)
    values (current_setting('prueba.nuevo')::uuid, 'moderador_parroquial', '00000000-0000-0000-0000-0000000000b3')$$);
select prueba.error('moderador zonal NO nombra otro B2',
  $$insert into pj.permisos (persona_id, rol, zona_id)
    values (current_setting('prueba.nuevo')::uuid, 'moderador_zonal', '00000000-0000-0000-0000-0000000000a1')$$);
reset role;
select prueba.como('mod.parroquial@x');
select prueba.error('moderador parroquial (B3) NO nombra a nadie',
  $$insert into pj.permisos (persona_id, rol, parroquia_id)
    values (current_setting('prueba.nuevo')::uuid, 'moderador_parroquial', '00000000-0000-0000-0000-0000000000b1')$$);
reset role;

-- 5. El admin de la diócesis oculta contenido de un moderador -----------------
select prueba.como('mod.daule@x');
select prueba.filas('moderador Daule oculta un evento parroquial',
  $$update pj.eventos set estado = 'oculto' where titulo = 'Grupo juvenil San José'$$, 1);
reset role;
select prueba.como('');
select prueba.cuenta('el evento oculto ya no es público',
  $$select * from pj.eventos where titulo = 'Grupo juvenil San José'$$, 0);
select prueba.cuenta('el borrador no es público', $$select * from pj.eventos where titulo = 'Borrador Daule'$$, 0);
reset role;

-- 6. Otra diócesis y persona bloqueada ----------------------------------------
select prueba.como('mod.gye@x');
select prueba.filas('moderador Guayaquil NO edita eventos de Daule',
  $$update pj.eventos set titulo = 'hack' where diocesis_id = 'daule'$$, 0);
select prueba.cuenta('moderador Guayaquil NO ve la bitácora de Daule',
  $$select * from pj.bitacora where diocesis_id = 'daule'$$, 0);
reset role;
select prueba.como('bloqueado@x');
select prueba.error('persona bloqueada NO publica',
  $$insert into pj.eventos (diocesis_id, titulo, inicio) values ('daule', 'x', now())$$);
reset role;

-- 7. Admin general (A2) -------------------------------------------------------
select prueba.como('admin@x');
select prueba.filas('A2 edita Guayaquil', $$update pj.diocesis set descripcion = 'PJ Guayaquil' where id = 'guayaquil'$$, 1);
select prueba.ok('A2 crea evento de toda la Costa', $$insert into pj.eventos (titulo, inicio) values ('Encuentro Costa', now())$$);
select prueba.ok('A2 cambia el color de una diócesis', $$update pj.diocesis set color = '#123456' where id = 'galapagos'$$);
select prueba.ok('A2 nombra moderador diocesano (B1)',
  $$insert into pj.permisos (persona_id, rol, diocesis_id) values (current_setting('prueba.nuevo')::uuid, 'moderador_diocesano', 'esmeraldas')$$);
select prueba.error('A2 NO nombra otro A2',
  $$insert into pj.permisos (persona_id, rol) values (current_setting('prueba.nuevo')::uuid, 'admin')$$);
select prueba.error('A2 NO nombra A1',
  $$insert into pj.permisos (persona_id, rol) values (current_setting('prueba.nuevo')::uuid, 'superadmin')$$);
select prueba.filas('A2 bloquea a un moderador', $$update pj.personas set bloqueada = true where email = 'mod.zonal@x'$$, 1);
select prueba.error('A2 NO bloquea a A1', $$update pj.personas set bloqueada = true where email = 'super@x'$$);
select prueba.filas('A2 NO borra eventos de verdad', $$delete from pj.eventos$$, 0);
select prueba.filas('A2 NO borra personas', $$delete from pj.personas where email = 'nuevo@x'$$, 0);
select prueba.filas('A2 NO quita el rango a otro A2', $$delete from pj.permisos where rol = 'admin'$$, 0);
reset role;

-- 8. Usuarios (C): registro con cédula y protección de sus datos ----------------
create function prueba.cuenta_nueva(correo text) returns void language plpgsql as $$
begin
  perform set_config('app.persona_id', '', true);
  perform set_config('app.cuenta_id', gen_random_uuid()::text, true);
  perform set_config('app.email', correo, true);
  perform set_config('role', 'pj_web', true);
end $$;
grant execute on function prueba.cuenta_nueva(text) to pj_web;

select prueba.cuenta_nueva('ana@x');
select prueba.error('cédula inválida no se acepta',
  $$select pj.registrarme('Ana', 'Pérez', '0912345670', date '2009-05-01', 'daule', '00000000-0000-0000-0000-0000000000b1', 'v1')$$);
select prueba.error('sin aceptar el aviso de privacidad no hay registro',
  $$select pj.registrarme('Ana', 'Pérez', '0912345675', date '2009-05-01', 'daule', '00000000-0000-0000-0000-0000000000b1', '')$$);
select prueba.error('parroquia de otra diócesis no se acepta',
  $$select pj.registrarme('Ana', 'Pérez', '0912345675', date '2009-05-01', 'daule', '00000000-0000-0000-0000-0000000000b3', 'v1')$$);
select prueba.ok('joven de 17 años se registra solo',
  $$select pj.registrarme('Ana', 'Pérez', '0912345675', (current_date - interval '17 years')::date, 'daule', '00000000-0000-0000-0000-0000000000b1', 'v1')$$);
select prueba.cuenta('Ana ve su propia identidad', $$select * from pj.identidades$$, 1);
select prueba.filas('Ana NO cambia su fecha de nacimiento', $$update pj.identidades set fecha_nacimiento = date '2000-01-01'$$, 0);
select prueba.error('Ana NO se registra dos veces',
  $$select pj.registrarme('Ana', 'Pérez', '0923456784', (current_date - interval '17 years')::date, 'daule', null, 'v1')$$);
reset role;

select prueba.cuenta_nueva('beto@x');
select prueba.error('menor de 15 sin representante NO se registra',
  $$select pj.registrarme('Beto', 'Ruiz', '0923456784', (current_date - interval '13 years')::date, 'guayaquil', null, 'v1')$$);
select prueba.error('la misma cédula NO abre otra cuenta',
  $$select pj.registrarme('Beto', 'Ruiz', '0912345675', (current_date - interval '16 years')::date, 'guayaquil', null, 'v1')$$);
select prueba.ok('menor de 15 con representante se registra',
  $$select pj.registrarme('Beto', 'Ruiz', '0923456784', (current_date - interval '13 years')::date, 'guayaquil', null, 'v1',
      '{"nombres": "Rosa Ruiz", "cedula": "1304567892", "parentesco": "madre"}')$$);
select prueba.cuenta('Beto NO ve datos de otros usuarios', $$select * from pj.usuarios where nombres = 'Ana'$$, 0);
reset role;

select prueba.como('mod.daule@x');
select prueba.cuenta('B1 Daule ve a Ana (nombre y edad)', $$select * from pj.usuarios where nombres = 'Ana' and edad = 17$$, 1);
select prueba.cuenta('B1 Daule NO ve a Beto (Guayaquil)', $$select * from pj.usuarios where nombres = 'Beto'$$, 0);
select prueba.cuenta('B1 Daule NO ve cédulas ni fechas de nacimiento de otros', $$select * from pj.identidades where persona_id <> pj.yo()$$, 0);
select prueba.cuenta('B1 Daule NO ve el email de Ana', $$select * from pj.personas where email = 'ana@x'$$, 0);
select prueba.cuenta('la bitácora de B1 no tiene datos personales',
  $$select * from pj.bitacora where tabla in ('personas', 'identidades')$$, 0);
reset role;

select set_config('prueba.ana', (select id::text from pj.personas where email = 'ana@x'), true);
select prueba.como('mod.parroquial@x');
select prueba.cuenta('B3 de San José ve a Ana', $$select * from pj.usuarios where nombres = 'Ana' and not verificada$$, 1);
select prueba.cuenta('Ana aún no puede participar (sin verificar)',
  $$select 1 where pj.puede_participar(current_setting('prueba.ana')::uuid)$$, 0);
select prueba.ok('B3 de San José verifica a Ana en persona',
  $$select pj.verificar_usuario(current_setting('prueba.ana')::uuid)$$);
select prueba.cuenta('Ana ya puede participar',
  $$select 1 where pj.puede_participar(current_setting('prueba.ana')::uuid)$$, 1);
reset role;
select prueba.como('mod.gye@x');
select prueba.error('B1 de otra diócesis NO verifica a Ana',
  $$select pj.verificar_usuario(current_setting('prueba.ana')::uuid)$$);
reset role;
-- Beto (13 años, Guayaquil): sin escaneo de la autorización no se verifica
select set_config('prueba.beto', (select id::text from pj.personas where email = 'beto@x'), true);
select prueba.como('mod.gye@x');
select prueba.cuenta('B1 Guayaquil ve a Beto como menor sin verificar',
  $$select * from pj.usuarios where nombres = 'Beto' and edad = 13 and not verificada$$, 1);
select prueba.error('sin escaneo de la autorización Beto NO se verifica',
  $$select pj.verificar_usuario(current_setting('prueba.beto')::uuid)$$);
select prueba.error('un archivo que no es PDF/JPG/PNG NO se acepta',
  $$insert into pj.documentos (persona_id, archivo, formato) values (current_setting('prueba.beto')::uuid, '\x00', 'text/plain')$$);
select prueba.ok('B1 Guayaquil sube el escaneo firmado',
  $$insert into pj.documentos (persona_id, archivo, formato) values (current_setting('prueba.beto')::uuid, '\x255044462d', 'application/pdf')$$);
select prueba.ok('con el escaneo, Beto se verifica', $$select pj.verificar_usuario(current_setting('prueba.beto')::uuid)$$);
select prueba.cuenta('quien lo subió ve el escaneo', $$select * from pj.documentos$$, 1);
reset role;
select prueba.como('mod.daule@x');
select prueba.error('B1 Daule NO sube documentos de un joven de Guayaquil',
  $$insert into pj.documentos (persona_id, archivo, formato) values (current_setting('prueba.beto')::uuid, '\x00', 'image/png')$$);
select prueba.cuenta('B1 Daule NO ve escaneos ajenos', $$select * from pj.documentos$$, 0);
reset role;
select prueba.como('beto@x');
select prueba.cuenta('Beto NO ve el escaneo (solo equipo)', $$select * from pj.documentos$$, 0);
reset role;

select prueba.como('admin@x');
select prueba.cuenta('A2 ve la identidad completa de los usuarios', $$select * from pj.identidades where nombres in ('Ana', 'Beto')$$, 2);
select prueba.cuenta('A2 ve todos los escaneos', $$select * from pj.documentos$$, 1);
select prueba.ok('A2 verifica al B1 pendiente',
  $$select pj.verificar_usuario((select id from pj.personas where email = 'mod.sinverificar@x'))$$);
select prueba.filas('A2 bloquea a un usuario', $$update pj.personas set bloqueada = true where email = 'ana@x'$$, 1);
reset role;
select prueba.cuenta('un usuario bloqueado ya no puede participar',
  $$select 1 where pj.puede_participar(current_setting('prueba.ana')::uuid)$$, 0);

select prueba.como('mod.sinverificar@x');
select prueba.filas('tras la verificación el B1 ya edita su diócesis', $$update pj.diocesis set descripcion = 'ok' where id = 'daule'$$, 1);
reset role;

-- 9. Visitante (D): formularios ---------------------------------------------------
select prueba.como('');
select prueba.ok('visitante envía un formulario a su parroquia',
  $$insert into pj.formularios (parroquia_id, nombre, contacto, mensaje, acepto_privacidad)
    values ('00000000-0000-0000-0000-0000000000b1', 'Luis', '0991234567', 'Quiero unirme al grupo', true)$$);
select prueba.error('sin aceptar la privacidad NO se envía',
  $$insert into pj.formularios (diocesis_id, nombre, contacto, acepto_privacidad) values ('daule', 'Luis', '0991234567', false)$$);
select prueba.cuenta('el visitante NO puede leer formularios', $$select * from pj.formularios$$, 0);
reset role;
select prueba.como('mod.parroquial@x');
select prueba.cuenta('B3 de la parroquia lee el formulario (diócesis completada)',
  $$select * from pj.formularios where diocesis_id = 'daule'$$, 1);
select prueba.filas('B3 lo marca atendido', $$update pj.formularios set mensaje = 'cambiado'$$, 1);
select prueba.cuenta('el mensaje original no cambia y queda atendido',
  $$select * from pj.formularios where mensaje = 'Quiero unirme al grupo' and atendido_por is not null$$, 1);
reset role;
select prueba.como('mod.gye@x');
select prueba.cuenta('B1 de otra diócesis NO lo lee', $$select * from pj.formularios$$, 0);
reset role;
select prueba.como('ana@x');
select prueba.cuenta('un usuario C NO lee formularios', $$select * from pj.formularios$$, 0);
reset role;

-- 10. Parroquias, grupos PJ y solicitudes -----------------------------------------
select prueba.como('mod.daule@x');
select prueba.error('B1 NO da de alta parroquias (lo hace A)',
  $$insert into pj.parroquias (diocesis_id, nombre) values ('daule', 'Parroquia nueva')$$);
select prueba.error('B1 NO renombra una parroquia',
  $$update pj.parroquias set nombre = 'Otro nombre' where id = '00000000-0000-0000-0000-0000000000b2'$$);
select prueba.filas('B1 asigna una parroquia a una zona',
  $$update pj.parroquias set zona_id = '00000000-0000-0000-0000-0000000000a1' where id = '00000000-0000-0000-0000-0000000000b2'$$, 1);
select prueba.ok('B1 pide a A una parroquia nueva',
  $$insert into pj.solicitudes (tipo, diocesis_id, texto, datos)
    values ('nueva_parroquia', 'daule', 'Falta la parroquia de Pedro Carbo', '{"nombre": "San Pedro", "ciudad": "Pedro Carbo"}')$$);
select prueba.error('B1 NO envía solicitudes en nombre de otra diócesis',
  $$insert into pj.solicitudes (tipo, diocesis_id, texto) values ('otro', 'guayaquil', 'hola')$$);
select prueba.filas('B1 NO responde su propia solicitud', $$update pj.solicitudes set estado = 'hecha'$$, 0);
select prueba.ok('B1 crea un grupo PJ en una parroquia',
  $$insert into pj.grupos (parroquia_id, nombre, horario) values ('00000000-0000-0000-0000-0000000000b2', 'Jóvenes Santa Lucía', 'Sábados 16:00')$$);
reset role;
select prueba.como('mod.parroquial@x');
select prueba.ok('B3 crea un grupo en su parroquia',
  $$insert into pj.grupos (parroquia_id, nombre) values ('00000000-0000-0000-0000-0000000000b1', 'Grupo de confirmación')$$);
select prueba.cuenta('el grupo se completa con diócesis y zona',
  $$select * from pj.grupos where nombre = 'Grupo de confirmación' and diocesis_id = 'daule' and zona_id is not null$$, 1);
select prueba.error('B3 NO crea grupos en otra parroquia',
  $$insert into pj.grupos (parroquia_id, nombre) values ('00000000-0000-0000-0000-0000000000b3', 'x')$$);
select prueba.ok('B3 también puede enviar una solicitud a A',
  $$insert into pj.solicitudes (tipo, diocesis_id, texto) values ('corregir_datos', 'daule', 'El horario de misa cambió')$$);
reset role;
select prueba.como('');
select prueba.cuenta('el público ve los grupos activos', $$select * from pj.grupos$$, 2);
select prueba.error('un visitante NO envía solicitudes', $$insert into pj.solicitudes (tipo, diocesis_id, texto) values ('otro', 'daule', 'hola')$$);
reset role;
select prueba.como('admin@x');
select prueba.ok('A2 da de alta la parroquia pedida',
  $$insert into pj.parroquias (diocesis_id, nombre, ciudad) values ('daule', 'San Pedro', 'Pedro Carbo')$$);
select prueba.filas('A2 marca la solicitud como hecha',
  $$update pj.solicitudes set estado = 'hecha', respuesta = 'Añadida', texto = 'cambiado' where tipo = 'nueva_parroquia'$$, 1);
select prueba.cuenta('la respuesta queda registrada y el texto original no cambia',
  $$select * from pj.solicitudes where estado = 'hecha' and texto like 'Falta%' and respondida_por = pj.yo()$$, 1);
reset role;

-- 11. Retos ---------------------------------------------------------------------------
select prueba.como('admin@x');
update pj.personas set bloqueada = false where email = 'mod.zonal@x';
reset role;
select prueba.como('mod.parroquial@x');
select prueba.ok('B3 escribe un reto parroquial programado',
  $$insert into pj.retos (texto, fecha, tiempo, parroquia_id)
    values ('Visita a un vecino mayor y escúchalo diez minutos.', current_date + 3, 'adviento', '00000000-0000-0000-0000-0000000000b1')$$);
select prueba.cuenta('la firma la pone la base', $$select * from pj.retos where firma like 'Parroquia San José%'$$, 1);
select prueba.error('B3 NO escribe retos de la diócesis',
  $$insert into pj.retos (texto, diocesis_id) values ('Reto diocesano falso', 'daule')$$);
select prueba.error('B3 NO escribe retos generales', $$insert into pj.retos (texto) values ('Reto general falso')$$);
select prueba.filas('B3 NO cambia la firma a mano',
  $$update pj.retos set firma = 'Papa Francisco' where texto like 'Visita%'$$, 1);
select prueba.cuenta('la firma sigue igual', $$select * from pj.retos where firma like 'Parroquia San José%'$$, 1);
select prueba.error('B3 NO se aprueba solo (sin proponer)',
  $$select pj.decidir_reto((select id from pj.retos where texto like 'Visita%'), true)$$);
select prueba.ok('B3 propone su reto a la zona',
  $$select pj.proponer_reto((select id from pj.retos where texto like 'Visita%'), 'zona')$$);
select prueba.error('B3 NO aprueba su propia propuesta',
  $$select pj.decidir_reto((select id from pj.retos where texto like 'Visita%'), true)$$);
reset role;
select prueba.como('mod.gye@x');
select prueba.error('B1 de otra diócesis NO aprueba', $$select pj.decidir_reto((select id from pj.retos where texto like 'Visita%'), true)$$);
reset role;
select prueba.como('mod.zonal@x');
select prueba.ok('B2 de la zona aprueba el reto', $$select pj.decidir_reto((select id from pj.retos where texto like 'Visita%'), true)$$);
select prueba.cuenta('el reto sube a la zona y conserva la firma',
  $$select * from pj.retos where nivel = 'zona' and firma like 'Parroquia San José%' and propuesta = 'aprobada'$$, 1);
select prueba.ok('B2 lo propone a toda la Costa',
  $$select pj.proponer_reto((select id from pj.retos where texto like 'Visita%'), 'general')$$);
reset role;
select prueba.como('mod.parroquial@x');
select prueba.filas('B3 ya NO edita el reto que subió de nivel', $$update pj.retos set texto = 'otro texto largo' where texto like 'Visita%'$$, 0);
reset role;
select prueba.como('mod.daule@x');
select prueba.error('B1 NO aprueba una propuesta para toda la Costa',
  $$select pj.decidir_reto((select id from pj.retos where texto like 'Visita%'), true)$$);
select prueba.ok('B1 escribe un reto diocesano', $$insert into pj.retos (texto, diocesis_id) values ('Reza un misterio del rosario por tu diócesis.', 'daule')$$);
reset role;
select prueba.como('admin@x');
select prueba.ok('A2 aprueba el reto como general', $$select pj.decidir_reto((select id from pj.retos where texto like 'Visita%'), true)$$);
select prueba.cuenta('ahora es general y sigue firmado por la parroquia',
  $$select * from pj.retos where nivel = 'general' and firma like 'Parroquia San José%'$$, 1);
select prueba.ok('A2 escribe un reto general', $$insert into pj.retos (texto) values ('Apaga el celular una hora y conversa con tu familia.')$$);
select prueba.cuenta('el reto general lo firma la Zona Costa', $$select * from pj.retos where firma = 'Pastoral Juvenil Zona Costa'$$, 1);
reset role;
select prueba.como('mod.daule@x');
select prueba.ok('B1 propone su reto a la Costa', $$select pj.proponer_reto((select id from pj.retos where texto like 'Reza%'), 'general')$$);
reset role;
select prueba.como('admin@x');
select prueba.ok('A2 rechaza con un motivo', $$select pj.decidir_reto((select id from pj.retos where texto like 'Reza%'), false, 'Ya hay uno parecido esta semana')$$);
reset role;
select prueba.como('');
select prueba.cuenta('el público ve los tres retos publicados', $$select * from pj.retos$$, 3);
reset role;
select prueba.como('mod.daule@x');
select prueba.cuenta('B1 ve el motivo del rechazo', $$select * from pj.retos where propuesta = 'rechazada' and motivo like 'Ya hay%'$$, 1);
reset role;

-- 12. Formación (materiales) ----------------------------------------------------------
-- una joven (C) verificada de la parroquia San José (zona Norte, Daule)
insert into pj.personas (email, diocesis_id, parroquia_id) values ('carla@x', 'daule', '00000000-0000-0000-0000-0000000000b1');
insert into pj.identidades (persona_id, cedula, nombres, apellidos, fecha_nacimiento, acepto_version, verificada_en)
select id, '0810008227', 'Carla', 'Joven', date '2008-03-03', 'v1', now() from pj.personas where email = 'carla@x';

select prueba.como('mod.zonal@x');
select prueba.ok('B2 sube un video de Navidad para B2-B3 de su zona',
  $$insert into pj.materiales (titulo, tipo, url, tiempo, audiencia, zona_id)
    values ('Preparar la Navidad con tu grupo', 'video', 'https://www.youtube.com/watch?v=abc', 'adviento', array['B2', 'B3'], '00000000-0000-0000-0000-0000000000a1')$$);
select prueba.error('B2 NO publica para B1 (nivel superior)',
  $$insert into pj.materiales (titulo, tipo, url, audiencia, zona_id)
    values ('Para los de arriba', 'enlace', 'https://ejemplo.org', array['B1'], '00000000-0000-0000-0000-0000000000a1')$$);
select prueba.error('B2 NO publica para visitantes',
  $$insert into pj.materiales (titulo, tipo, url, audiencia, zona_id)
    values ('Público', 'enlace', 'https://ejemplo.org/p', array['D'], '00000000-0000-0000-0000-0000000000a1')$$);
select prueba.error('B2 NO publica en otra diócesis',
  $$insert into pj.materiales (titulo, tipo, url, audiencia, diocesis_id) values ('x x x', 'enlace', 'https://ejemplo.org', array['B3'], 'guayaquil')$$);
select prueba.ok('B2 sube una canción para los jóvenes (C) de su zona',
  $$insert into pj.materiales (titulo, tipo, url, audiencia, zona_id)
    values ('Lista de Adviento', 'audio', 'https://open.spotify.com/playlist/xyz', array['C'], '00000000-0000-0000-0000-0000000000a1')$$);
select prueba.error('un material necesita enlace o archivo, no los dos',
  $$insert into pj.materiales (titulo, tipo, url, archivo, audiencia, zona_id)
    values ('Doble', 'pdf', 'https://ejemplo.org', '\x25504446', array['B3'], '00000000-0000-0000-0000-0000000000a1')$$);
reset role;
select prueba.como('mod.parroquial@x');
select prueba.cuenta('B3 de la zona ve el video para B2-B3', $$select * from pj.materiales where titulo like 'Preparar%'$$, 1);
select prueba.cuenta('B3 NO ve lo que es solo para jóvenes', $$select * from pj.materiales where titulo like 'Lista%'$$, 0);
select prueba.ok('B3 sube un PDF para su parroquia (B3 y jóvenes)',
  $$insert into pj.materiales (titulo, tipo, archivo, formato, nombre_archivo, audiencia, parroquia_id)
    values ('Guion de la novena', 'pdf', '\x255044462d', 'application/pdf', 'novena.pdf', array['B3', 'C'], '00000000-0000-0000-0000-0000000000b1')$$);
select prueba.ok('B3 publica algo solo para los jóvenes (sin B3)',
  $$insert into pj.materiales (titulo, tipo, url, audiencia, parroquia_id)
    values ('Solo para jóvenes', 'enlace', 'https://ejemplo.org/j', array['C'], '00000000-0000-0000-0000-0000000000b1')$$);
select prueba.cuenta('el propio nivel no lo ve como destinatario, pero B3 sí lo gestiona',
  $$select * from pj.materiales where titulo = 'Solo para jóvenes' and not pj.veo_material(materiales)$$, 1);
select prueba.error('B3 NO publica para visitantes (solo desde diocesano)',
  $$insert into pj.materiales (titulo, tipo, url, audiencia, parroquia_id)
    values ('Público', 'enlace', 'https://ejemplo.org/p', array['D'], '00000000-0000-0000-0000-0000000000b1')$$);
select prueba.error('B3 NO publica para B2',
  $$insert into pj.materiales (titulo, tipo, url, audiencia, parroquia_id)
    values ('Para la zona', 'enlace', 'https://ejemplo.org', array['B2'], '00000000-0000-0000-0000-0000000000b1')$$);
select prueba.ok('B3 propone su PDF al nivel de arriba', $$select pj.proponer_material((select id from pj.materiales where titulo like 'Guion%'))$$);
select prueba.error('no se propone dos veces', $$select pj.proponer_material((select id from pj.materiales where titulo like 'Guion%'))$$);
select prueba.error('B3 NO aprueba lo suyo', $$select pj.decidir_material((select id from pj.materiales where titulo like 'Guion%'), true)$$);
reset role;
select prueba.como('carla@x');
select prueba.cuenta('la joven ve lo que es para C en su zona y parroquia',
  $$select * from pj.materiales where titulo in ('Lista de Adviento', 'Guion de la novena', 'Solo para jóvenes')$$, 3);
select prueba.cuenta('la joven NO ve lo que es solo para moderadores', $$select * from pj.materiales where titulo like 'Preparar%'$$, 0);
reset role;
select prueba.como('mod.gye@x');
select prueba.cuenta('B1 de otra diócesis NO ve materiales de Daule', $$select * from pj.materiales$$, 0);
select prueba.error('B1 de otra diócesis NO aprueba', $$select pj.decidir_material((select id from pj.materiales where titulo like 'Guion%'), true)$$);
reset role;
select prueba.como('');
select prueba.cuenta('el público NO ve nada de esto', $$select * from pj.materiales$$, 0);
reset role;
select prueba.como('mod.zonal@x');
select prueba.ok('B2 aprueba el PDF: sube a la zona', $$select pj.decidir_material((select id from pj.materiales where titulo like 'Guion%'), true)$$);
select prueba.cuenta('ahora es de la zona y sigue firmado por la parroquia',
  $$select * from pj.materiales where titulo like 'Guion%' and nivel = 'zona' and firma like 'Parroquia San José%'$$, 1);
select prueba.filas('B2 amplía la audiencia a toda la zona', $$update pj.materiales set audiencia = array['B2', 'B3', 'C'] where titulo like 'Guion%'$$, 1);
reset role;
select prueba.como('mod.daule@x');
select prueba.ok('B1 publica una guía para el público de la diócesis',
  $$insert into pj.materiales (titulo, tipo, url, audiencia, diocesis_id) values ('Qué es la Pastoral Juvenil', 'enlace', 'https://ejemplo.org/pj', array['D'], 'daule')$$);
select prueba.ok('B1 publica algo solo para los zonales',
  $$insert into pj.materiales (titulo, tipo, url, audiencia, diocesis_id) values ('Solo zonales', 'enlace', 'https://ejemplo.org/z', array['B2'], 'daule')$$);
select prueba.ok('B1 la propone a nivel general', $$select pj.proponer_material((select id from pj.materiales where titulo like 'Qué es%'))$$);
select prueba.error('B1 NO aprueba la propuesta general', $$select pj.decidir_material((select id from pj.materiales where titulo like 'Qué es%'), true)$$);
reset role;
select prueba.como('');
select prueba.cuenta('el público ve lo que es para D', $$select * from pj.materiales$$, 1);
reset role;
select prueba.como('admin@x');
select prueba.ok('A2 la aprueba como general', $$select pj.decidir_material((select id from pj.materiales where titulo like 'Qué es%'), true)$$);
select prueba.cuenta('ya es general', $$select * from pj.materiales where titulo like 'Qué es%' and nivel = 'general'$$, 1);
select prueba.cuenta('A2 ve todos los materiales', $$select * from pj.materiales$$, 6);
reset role;

-- 12b. Pedir el nivel de arriba y propuestas de jóvenes ---------------------------------
select prueba.como('mod.zonal@x');
select prueba.ok('B2 crea un material sin audiencia propia (solo quiere a los diocesanos)',
  $$insert into pj.materiales (titulo, tipo, url, audiencia, zona_id)
    values ('Informe de la zona', 'enlace', 'https://ejemplo.org/inf', '{}', '00000000-0000-0000-0000-0000000000a1')$$);
select prueba.error('B2 NO pide un rango que no es el inmediato superior',
  $$select pj.proponer_material((select id from pj.materiales where titulo like 'Informe%'), array['C'])$$);
select prueba.ok('B2 pide que lo vean los diocesanos', $$select pj.proponer_material((select id from pj.materiales where titulo like 'Informe%'), array['B1'])$$);
reset role;
select prueba.como('mod.daule@x');
select prueba.ok('B1 lo aprueba', $$select pj.decidir_material((select id from pj.materiales where titulo like 'Informe%'), true)$$);
select prueba.cuenta('ahora es diocesano y lo ven los B1', $$select * from pj.materiales where titulo like 'Informe%' and nivel = 'diocesis' and audiencia = array['B1'] and pj.veo_material(materiales)$$, 1);
reset role;
select prueba.como('mod.parroquial@x');
select prueba.ok('B3 crea un material para su parroquia', $$insert into pj.materiales (titulo, tipo, url, audiencia, parroquia_id) values ('Para pedir B1', 'enlace', 'https://ejemplo.org/b', array['B3'], '00000000-0000-0000-0000-0000000000b1')$$);
select prueba.error('B3 NO salta la zona pidiendo B1', $$select pj.proponer_material((select id from pj.materiales where titulo = 'Para pedir B1'), array['B1'])$$);
reset role;

select prueba.como('carla@x');
select prueba.ok('una joven propone un enlace a su parroquia',
  $$insert into pj.materiales (titulo, tipo, url, audiencia, parroquia_id) values ('Canción que me ayudó', 'audio', 'https://open.spotify.com/track/1', array['C'], '00000000-0000-0000-0000-0000000000b1')$$);
select prueba.cuenta('queda pendiente y ella lo ve', $$select * from pj.materiales where titulo like 'Canción%' and estado = 'borrador' and propuesta = 'pendiente' and de_joven$$, 1);
select prueba.cuenta('la firma no muestra su nombre', $$select * from pj.materiales where titulo like 'Canción%' and firma = 'Propuesto por jóvenes de Parroquia San José'$$, 1);
select prueba.error('una joven NO publica para moderadores',
  $$insert into pj.materiales (titulo, tipo, url, audiencia, parroquia_id) values ('xxx', 'enlace', 'https://ejemplo.org', array['B3'], '00000000-0000-0000-0000-0000000000b1')$$);
select prueba.error('una joven NO propone en otra parroquia',
  $$insert into pj.materiales (titulo, tipo, url, audiencia, parroquia_id) values ('xxx', 'enlace', 'https://ejemplo.org', array['C'], '00000000-0000-0000-0000-0000000000b2')$$);
select prueba.filas('una joven NO edita lo que envió', $$update pj.materiales set titulo = 'cambiado' where titulo like 'Canción%'$$, 0);
reset role;
select prueba.como('');
select prueba.cuenta('el público NO ve la propuesta pendiente', $$select * from pj.materiales where titulo like 'Canción%'$$, 0);
reset role;
select prueba.como('mod.parroquial@x');
select prueba.ok('B3 aprueba la propuesta de la joven', $$select pj.decidir_material((select id from pj.materiales where titulo like 'Canción%'), true)$$);
select prueba.cuenta('queda publicada en la misma parroquia', $$select * from pj.materiales where titulo like 'Canción%' and estado = 'publicado' and nivel = 'parroquia'$$, 1);
reset role;

-- 12c. Etiquetas ----------------------------------------------------------------------
select prueba.como('mod.parroquial@x');
select prueba.ok('B3 sube un video con etiquetas desordenadas',
  $$insert into pj.materiales (titulo, tipo, url, audiencia, parroquia_id, etiquetas)
    values ('Video de Adviento', 'enlace', 'https://www.youtube.com/watch?v=abc', array['C'], '00000000-0000-0000-0000-0000000000b1',
            array['#Adviento', 'adviento ', 'Navidad', ''])$$);
select prueba.cuenta('YouTube se reconoce solo y el tipo pasa a video',
  $$select * from pj.materiales where titulo = 'Video de Adviento' and etiqueta_auto = 'youtube' and tipo = 'video'$$, 1);
select prueba.cuenta('las etiquetas quedan limpias: sin #, en minúsculas, sin repetir',
  $$select * from pj.materiales where titulo = 'Video de Adviento' and etiquetas = array['adviento', 'navidad']$$, 1);
select prueba.ok('B3 sube un mp3', $$insert into pj.materiales (titulo, tipo, url, audiencia, parroquia_id)
    values ('Canto', 'enlace', 'https://ejemplo.org/canto.mp3', array['C'], '00000000-0000-0000-0000-0000000000b1')$$);
select prueba.cuenta('mp3 reconocido', $$select * from pj.materiales where titulo = 'Canto' and etiqueta_auto = 'mp3' and tipo = 'audio'$$, 1);
select prueba.ok('B3 sube un enlace normal', $$insert into pj.materiales (titulo, tipo, url, audiencia, parroquia_id)
    values ('Web', 'pdf', 'https://ejemplo.org/pagina', array['C'], '00000000-0000-0000-0000-0000000000b1')$$);
select prueba.cuenta('enlace reconocido aunque dijera pdf', $$select * from pj.materiales where titulo = 'Web' and etiqueta_auto = 'enlace' and tipo = 'enlace'$$, 1);
select prueba.error('no más de 10 etiquetas', $$insert into pj.materiales (titulo, tipo, url, audiencia, parroquia_id, etiquetas)
    values ('Muchas', 'enlace', 'https://ejemplo.org', array['C'], '00000000-0000-0000-0000-0000000000b1',
            array['a','b','c','d','e','f','g','h','i','j','k'])$$);
select prueba.cuenta('se busca por etiqueta', $$select * from pj.materiales where etiquetas @> array['navidad']$$, 1);
reset role;

-- 13. Superadmin (A1) -------------------------------------------------------------
select prueba.como('super@x');
select prueba.ok('superadmin crea evento de toda la Costa',
  $$insert into pj.eventos (titulo, inicio) values ('JNJ Babahoyo', now())$$);
select prueba.filas('superadmin edita Guayaquil', $$update pj.diocesis set descripcion = 'x' where id = 'guayaquil'$$, 1);
select prueba.filas('superadmin bloquea a una persona', $$update pj.personas set bloqueada = true where email = 'nuevo@x'$$, 1);
select prueba.filas('superadmin borra de verdad', $$delete from pj.eventos where titulo = 'Vigilia zonal'$$, 1);
select prueba.ok('superadmin nombra admin de diócesis',
  $$insert into pj.permisos (persona_id, rol, diocesis_id) select id, 'moderador_diocesano', 'babahoyo' from pj.personas where email = 'nuevo@x'$$);
reset role;

-- 13b. Mensaje destacado de la diócesis con botón -------------------------------------
select prueba.como('mod.daule@x');
select prueba.filas('B1 pone un aviso con botón a un enlace',
  $$update pj.diocesis set aviso = 'Inscripciones abiertas para el retiro', aviso_url = 'https://ejemplo.org/retiro', aviso_boton = 'Inscríbete' where id = 'daule'$$, 1);
select prueba.error('el enlace del botón debe ser https', $$update pj.diocesis set aviso_url = 'http://ejemplo.org' where id = 'daule'$$);
select prueba.error('no hay botón sin enlace', $$update pj.diocesis set aviso_url = null where id = 'daule'$$);
select prueba.filas('B1 quita el botón y deja solo el aviso', $$update pj.diocesis set aviso_url = null, aviso_boton = null where id = 'daule'$$, 1);
select prueba.filas('B1 NO pone aviso en otra diócesis', $$update pj.diocesis set aviso = 'x' where id = 'guayaquil'$$, 0);
reset role;

-- 14. Mensajes internos (máximo dos niveles hacia arriba) ---------------------------
-- un joven menor de edad (16) verificado de San José
insert into pj.personas (email, diocesis_id, parroquia_id) values ('dani@x', 'daule', '00000000-0000-0000-0000-0000000000b1');
insert into pj.identidades (persona_id, cedula, nombres, apellidos, fecha_nacimiento, acepto_version, verificada_en)
select id, '0911111110', 'Dani', 'Menor', (current_date - interval '16 years')::date, 'v1', now() from pj.personas where email = 'dani@x';

select prueba.como('dani@x');
select prueba.ok('un joven escribe a los moderadores de su parroquia',
  $$insert into pj.conversaciones (asunto, para, parroquia_id) values ('Quiero ayudar en la misa', 'B3', '00000000-0000-0000-0000-0000000000b1')$$);
select prueba.ok('y escribe al equipo de su zona',
  $$insert into pj.conversaciones (asunto, para, zona_id) values ('Encuentro zonal', 'B2', '00000000-0000-0000-0000-0000000000a1')$$);
select prueba.error('un joven NO escribe a la diócesis (tres niveles)',
  $$insert into pj.conversaciones (asunto, para, diocesis_id) values ('Hola obispo', 'B1', 'daule')$$);
select prueba.error('un joven NO escribe a otra parroquia',
  $$insert into pj.conversaciones (asunto, para, parroquia_id) values ('Hola', 'B3', '00000000-0000-0000-0000-0000000000b2')$$);
select prueba.error('un joven NO escribe a otra zona',
  $$insert into pj.conversaciones (asunto, para, zona_id) values ('Hola', 'B2', '00000000-0000-0000-0000-0000000000a2')$$);
select prueba.cuenta('queda marcada como de un joven menor, firmada sin apellido',
  $$select * from pj.conversaciones where asunto like 'Quiero%' and de_joven and de_menor and firma = 'Joven de Parroquia San José'$$, 1);
select prueba.ok('el joven escribe el primer mensaje',
  $$insert into pj.mensajes (conversacion_id, texto) select id, 'Puedo leer las lecturas' from pj.conversaciones where asunto like 'Quiero%'$$);
select prueba.cuenta('su nombre sale sin apellido', $$select * from pj.mensajes where autor_nombre = 'Dani'$$, 1);
select prueba.error('el joven NO edita su mensaje', $$update pj.mensajes set texto = 'x'$$);
select prueba.filas('el joven NO cierra la conversación', $$update pj.conversaciones set estado = 'cerrada' where asunto like 'Quiero%'$$, 0);
reset role;
select prueba.como('carla@x');
select prueba.cuenta('otra joven de la misma parroquia NO la ve', $$select * from pj.conversaciones$$, 0);
select prueba.cuenta('ni sus mensajes', $$select * from pj.mensajes$$, 0);
reset role;
select prueba.como('mod.parroquial@x');
select prueba.cuenta('el equipo de la parroquia la ve', $$select * from pj.conversaciones where asunto like 'Quiero%'$$, 1);
select prueba.ok('el moderador parroquial responde dentro de la conversación',
  $$insert into pj.mensajes (conversacion_id, texto) select id, '¡Claro! Te esperamos el domingo' from pj.conversaciones where asunto like 'Quiero%'$$);
select prueba.error('el moderador NO cambia el asunto', $$update pj.conversaciones set asunto = 'otro' where asunto like 'Quiero%'$$);
select prueba.ok('B3 escribe a su zona', $$insert into pj.conversaciones (asunto, para, zona_id) values ('Necesitamos ayuda con el retiro', 'B2', '00000000-0000-0000-0000-0000000000a1')$$);
select prueba.ok('B3 escribe a su diócesis (dos niveles)', $$insert into pj.conversaciones (asunto, para, diocesis_id) values ('Propuesta para la diócesis', 'B1', 'daule')$$);
select prueba.error('B3 NO escribe a la administración (tres niveles)', $$insert into pj.conversaciones (asunto, para) values ('Hola', 'A')$$);
select prueba.error('B3 NO escribe a otra diócesis', $$insert into pj.conversaciones (asunto, para, diocesis_id) values ('Hola', 'B1', 'guayaquil')$$);
reset role;
select prueba.como('mod.zonal@x');
select prueba.cuenta('el zonal ve lo de su zona y lo de las parroquias de su zona',
  $$select * from pj.conversaciones where asunto in ('Quiero ayudar en la misa', 'Encuentro zonal', 'Necesitamos ayuda con el retiro')$$, 3);
select prueba.cuenta('el zonal NO ve lo que B3 mandó a la diócesis', $$select * from pj.conversaciones where para = 'B1'$$, 0);
select prueba.ok('B2 escribe a la administración (dos niveles)', $$insert into pj.conversaciones (asunto, para) values ('Pregunta para la Costa', 'A')$$);
select prueba.filas('B2 cierra la conversación con el joven', $$update pj.conversaciones set estado = 'cerrada' where asunto = 'Encuentro zonal'$$, 1);
reset role;
select prueba.como('dani@x');
select prueba.error('en una conversación cerrada ya no se escribe',
  $$insert into pj.mensajes (conversacion_id, texto) select id, 'hola' from pj.conversaciones where asunto = 'Encuentro zonal'$$);
select prueba.cuenta('el joven ve la respuesta del moderador', $$select * from pj.mensajes$$, 2);
reset role;
select prueba.como('mod.daule@x');
select prueba.cuenta('el diocesano ve todo lo de su diócesis (supervisión)', $$select * from pj.conversaciones where diocesis_id = 'daule' and para <> 'A'$$, 4);
select prueba.error('B1 NO abre una conversación con un joven', $$insert into pj.conversaciones (asunto, para) values ('x', 'C')$$);
select prueba.ok('B1 escribe a la administración', $$insert into pj.conversaciones (asunto, para) values ('Informe de Daule', 'A')$$);
reset role;
select prueba.como('mod.gye@x');
select prueba.cuenta('otra diócesis NO ve nada de Daule', $$select * from pj.conversaciones where diocesis_id = 'daule'$$, 0);
reset role;
select prueba.como('');
select prueba.error('el público NO escribe', $$insert into pj.conversaciones (asunto, para, parroquia_id) values ('Hola', 'B3', '00000000-0000-0000-0000-0000000000b1')$$);
select prueba.cuenta('el público NO lee', $$select * from pj.conversaciones$$, 0);
reset role;
select prueba.como('admin@x');
select prueba.cuenta('la administración ve lo que le escriben', $$select * from pj.conversaciones where para = 'A'$$, 2);
select prueba.error('nadie borra mensajes', $$delete from pj.mensajes$$);
reset role;

-- 15. ¡Spontana! (un solo chat para toda la Costa) y comentarios --------------------------------------
select prueba.como('mod.parroquial@x');
select prueba.error('el chat de los jóvenes es uno: NO hay salas de jóvenes por parroquia',
  $$insert into pj.salas (nombre, solo_equipo, parroquia_id) values ('San José', false, '00000000-0000-0000-0000-0000000000b1')$$);
select prueba.ok('B3 abre una sala de equipo de su parroquia', $$insert into pj.salas (nombre, parroquia_id) values ('Equipo San José', '00000000-0000-0000-0000-0000000000b1')$$);
select prueba.error('B3 NO abre sala en otra parroquia', $$insert into pj.salas (nombre, parroquia_id) values ('Santa Lucía', '00000000-0000-0000-0000-0000000000b2')$$);
select prueba.ok('B3 escribe en ¡Spontana!', $$insert into pj.chat (sala_id, texto) values ((select id from pj.salas where not solo_equipo), 'Bienvenidos al chat de San José')$$);
select prueba.cuenta('con insignia MP', $$select * from pj.chat where texto like 'Bienvenidos%' and insignia = 'MP'$$, 1);
reset role;
select set_config('prueba.sala_eq', (select id::text from pj.salas where nombre = 'Equipo San José'), false);
select prueba.como('dani@x');
select prueba.cuenta('un joven ve solo el chat de todos (no las salas de moderadores)', $$select * from pj.salas$$, 1);
select prueba.error('y NO escribe en una sala de equipo', $$insert into pj.chat (sala_id, texto) values (current_setting('prueba.sala_eq')::uuid, 'hola')$$);
select prueba.ok('un joven escribe en ¡Spontana!', $$insert into pj.chat (sala_id, texto) values ((select id from pj.salas where not solo_equipo), 'Hola a todos')$$);
select prueba.cuenta('menor: nombre e inicial, parroquia y diócesis, sin insignia',
  $$select * from pj.chat where texto = 'Hola a todos' and firma = 'Dani M. – San José – Daule' and insignia is null$$, 1);
select prueba.ok('sin indicar sala, va al chat de todos', $$insert into pj.chat (texto) values ('¿Alguien de Daule?')$$);
select prueba.error('sin números de teléfono', $$insert into pj.chat (texto) values ('escríbeme al 099 123 4567')$$);
select prueba.error('un menor NO comparte enlaces', $$insert into pj.chat (texto) values ('mira www.ejemplo.com')$$);
select prueba.error('máximo 1000 caracteres', $$insert into pj.chat (sala_id, texto) values ((select id from pj.salas where not solo_equipo), repeat('a', 1001))$$);
select prueba.ok('3', $$insert into pj.chat (sala_id, texto) values ((select id from pj.salas where not solo_equipo), '¿Hola?')$$);
select prueba.ok('4', $$insert into pj.chat (sala_id, texto) values ((select id from pj.salas where not solo_equipo), '¿Nadie?')$$);
select prueba.ok('5', $$insert into pj.chat (sala_id, texto) values ((select id from pj.salas where not solo_equipo), 'Ok')$$);
select prueba.error('antispam: no más de 5 seguidos si nadie responde', $$insert into pj.chat (sala_id, texto) values ((select id from pj.salas where not solo_equipo), 'Otro más')$$);
select prueba.filas('un joven NO oculta mensajes', $$update pj.chat set oculto = true$$, 0);
select prueba.error('un joven NO añade palabras', $$insert into pj.palabras (palabra, diocesis_id) values ('hola', 'daule')$$);
reset role;
select prueba.como('carla@x');
select prueba.ok('alguien responde', $$insert into pj.chat (sala_id, texto) values ((select id from pj.salas where not solo_equipo), '¡Hola Dani!')$$);
select prueba.ok('una adulta sí comparte un enlace', $$insert into pj.chat (texto) values ('La lectura: https://www.vatican.va')$$);
select prueba.cuenta('adulta: nombre y apellido completos', $$select * from pj.chat where firma = 'Carla Joven – San José – Daule'$$, 2);
reset role;
select prueba.como('dani@x');
select prueba.ok('después de una respuesta puede seguir', $$insert into pj.chat (sala_id, texto) values ((select id from pj.salas where not solo_equipo), '¡Gracias!')$$);
reset role;

select prueba.como('admin@x');
select prueba.ok('A2 añade una palabra bloqueada para toda la Costa', $$insert into pj.palabras (palabra) values ('  Tonto ')$$);
select prueba.cuenta('se guarda limpia', $$select * from pj.palabras where palabra = 'tonto'$$, 1);
select prueba.ok('A2 añade una palabra a revisar solo para Daule', $$insert into pj.palabras (palabra, accion, diocesis_id) values ('fiesta loca', 'revisar', 'daule')$$);
reset role;
select prueba.como('mod.daule@x');
select prueba.error('la lista la decide solo la administración: B1 NO añade palabras', $$insert into pj.palabras (palabra, accion, diocesis_id) values ('feo', 'revisar', 'daule')$$);
select prueba.error('B1 NO añade palabras para toda la Costa', $$insert into pj.palabras (palabra) values ('feo')$$);
select prueba.error('B1 NO añade palabras en otra diócesis', $$insert into pj.palabras (palabra, diocesis_id) values ('feo', 'guayaquil')$$);
select prueba.cuenta('B1 ve la lista de la Costa y la suya', $$select * from pj.palabras$$, 2);
reset role;
select prueba.como('mod.parroquial@x');
select prueba.error('B3 NO añade palabras', $$insert into pj.palabras (palabra, diocesis_id) values ('feo', 'daule')$$);
reset role;
select prueba.como('carla@x');
select prueba.error('palabra bloqueada, también escrita con trucos', $$insert into pj.chat (sala_id, texto) values ((select id from pj.salas where not solo_equipo), 'Eres un T0NT0!')$$);
select prueba.ok('una palabra parecida sí pasa', $$insert into pj.chat (sala_id, texto) values ((select id from pj.salas where not solo_equipo), 'Qué tontería, jaja')$$);
select prueba.ok('palabra a revisar: se guarda', $$insert into pj.chat (sala_id, texto) values ((select id from pj.salas where not solo_equipo), 'Vamos a una fiesta loca')$$);
select prueba.cuenta('pero oculta; la autora sí la ve', $$select * from pj.chat where texto like 'Vamos%' and oculto and en_revision$$, 1);
reset role;
select prueba.como('dani@x');
select prueba.cuenta('los demás NO la ven', $$select * from pj.chat where texto like 'Vamos%'$$, 0);
reset role;
select prueba.como('mod.gye@x');
select prueba.filas('B1 de otra diócesis NO modera a jóvenes de Daule', $$update pj.chat set oculto = false where texto like 'Vamos%'$$, 0);
reset role;
select prueba.como('mod.daule@x');
select prueba.filas('B1 la revisa y la muestra', $$update pj.chat set oculto = false where texto like 'Vamos%'$$, 1);
select prueba.error('B1 NO cambia el texto de nadie', $$update pj.chat set texto = 'otro' where texto like 'Vamos%'$$);
select prueba.ok('B1 escribe con insignia MD', $$insert into pj.chat (sala_id, texto) values ((select id from pj.salas where not solo_equipo), 'Recuerden la Pascua Juvenil')$$);
select prueba.cuenta('insignia MD', $$select * from pj.chat where texto like 'Recuerden%' and insignia = 'MD'$$, 1);
select prueba.filas('B1 NO desactiva palabras', $$update pj.palabras set activa = false where palabra = 'fiesta loca'$$, 0);
reset role;
select prueba.como('dani@x');
select prueba.cuenta('ya la ven todos', $$select * from pj.chat where texto like 'Vamos%'$$, 1);
reset role;

select prueba.como('carla@x');
select prueba.ok('un mensaje molesto', $$insert into pj.chat (sala_id, texto) values ((select id from pj.salas where not solo_equipo), 'Mensaje molesto')$$);
reset role;
select prueba.como('dani@x');
select prueba.ok('reporte 1', $$insert into pj.reportes (chat_id, motivo) select id, 'Me molesta' from pj.chat where texto = 'Mensaje molesto'$$);
select prueba.error('no se reporta dos veces', $$insert into pj.reportes (chat_id) select id from pj.chat where texto = 'Mensaje molesto'$$);
reset role;
select prueba.como('mod.parroquial@x');
select prueba.ok('reporte 2', $$insert into pj.reportes (chat_id) select id from pj.chat where texto = 'Mensaje molesto'$$);
reset role;
select prueba.como('mod.zonal@x');
select prueba.ok('reporte 3', $$insert into pj.reportes (chat_id) select id from pj.chat where texto = 'Mensaje molesto'$$);
reset role;
select prueba.como('dani@x');
select prueba.cuenta('con 3 reportes se oculta solo', $$select * from pj.chat where texto = 'Mensaje molesto'$$, 0);
reset role;
select prueba.como('mod.daule@x');
select prueba.cuenta('B1 ve los reportes de sus jóvenes', $$select * from pj.reportes$$, 3);
select prueba.cuenta('y el mensaje oculto, en revisión', $$select * from pj.chat where texto = 'Mensaje molesto' and oculto and en_revision$$, 1);
reset role;
select prueba.como('mod.gye@x');
select prueba.cuenta('el chat es uno: también lo leen en Guayaquil', $$select * from pj.chat where texto = 'Hola a todos'$$, 1);
select prueba.cuenta('pero NO ve lo oculto de jóvenes de Daule', $$select * from pj.chat where texto = 'Mensaje molesto'$$, 0);
reset role;
insert into pj.personas (email, diocesis_id, parroquia_id) values ('eva@x', 'daule', '00000000-0000-0000-0000-0000000000b1');
insert into pj.identidades (persona_id, cedula, nombres, apellidos, fecha_nacimiento, acepto_version)
select id, '0922222229', 'Eva', 'Nueva', date '2000-01-01', 'v1' from pj.personas where email = 'eva@x';
select prueba.como('eva@x');
select prueba.error('sin verificar NO escribe', $$insert into pj.chat (sala_id, texto) values ((select id from pj.salas where not solo_equipo), 'Hola')$$);
reset role;
select prueba.como('');
select prueba.cuenta('el público NO ve el chat', $$select * from pj.chat$$, 0);
select prueba.error('el público NO escribe', $$insert into pj.chat (sala_id, texto) values ((select id from pj.salas where not solo_equipo), 'Hola')$$);
reset role;

select set_config('prueba.mat', (select id::text from pj.materiales where titulo = 'Solo zonales'), false);
select prueba.como('dani@x');
select prueba.ok('un joven comenta un material que ve', $$insert into pj.comentarios (material_id, texto) select id, '¡Me sirvió mucho!' from pj.materiales where titulo = 'Solo para jóvenes'$$);
select prueba.cuenta('con su nombre de cuenta', $$select * from pj.comentarios where firma = 'Dani M. – San José – Daule'$$, 1);
select prueba.error('NO comenta lo que no ve', $$insert into pj.comentarios (material_id, texto) values (current_setting('prueba.mat')::uuid, 'x')$$);
select prueba.error('el filtro de palabras vale también aquí', $$insert into pj.comentarios (material_id, texto) select id, 'qué tonto' from pj.materiales where titulo = 'Solo para jóvenes'$$);
reset role;
select prueba.como('mod.parroquial@x');
select prueba.filas('B3 oculta un comentario de su parroquia', $$update pj.comentarios set oculto = true, motivo = 'Prueba' where firma like 'Dani%'$$, 1);
reset role;
select prueba.como('carla@x');
select prueba.cuenta('ya no se ve', $$select * from pj.comentarios$$, 0);
reset role;

-- salas de equipo
select prueba.como('mod.daule@x');
select prueba.ok('B1 abre la sala de moderadores de Daule', $$insert into pj.salas (nombre, diocesis_id) values ('Equipo Daule', 'daule')$$);
reset role;
select prueba.como('mod.zonal@x');
select prueba.ok('B2 de Daule escribe en la sala de Daule', $$insert into pj.chat (sala_id, texto) select id, 'Reunión el lunes' from pj.salas where nombre = 'Equipo Daule'$$);
select prueba.ok('y en la de moderadores de la Costa', $$insert into pj.chat (sala_id, texto) select id, 'Saludos de la Zona Norte' from pj.salas where nombre = 'Moderadores de la Costa'$$);
reset role;
select prueba.como('mod.gye@x');
select prueba.cuenta('B1 de Guayaquil NO ve la sala de Daule', $$select * from pj.salas where nombre = 'Equipo Daule'$$, 0);
reset role;
select prueba.como('carla@x');
select prueba.cuenta('una joven NO ve lo que se habla en las salas de equipo', $$select * from pj.chat where texto in ('Reunión el lunes', 'Saludos de la Zona Norte')$$, 0);
reset role;

-- enlaces en salas de equipo: desde la zona hacia arriba, registrados y verificados por el nivel de arriba
select prueba.como('mod.parroquial@x');
select prueba.error('en la sala de parroquia NO se comparten enlaces', $$insert into pj.chat (sala_id, texto) select id, 'https://zoom.us/j/1' from pj.salas where nombre = 'Equipo San José'$$);
reset role;
select prueba.como('mod.zonal@x');
select prueba.ok('B2 abre la sala de su zona', $$insert into pj.salas (nombre, zona_id) values ('Equipo Zona Norte', '00000000-0000-0000-0000-0000000000a1')$$);
select prueba.ok('B2 comparte un Zoom en la sala de zona', $$insert into pj.chat (sala_id, texto) select id, 'Reunión: https://zoom.us/j/123 y el video www.youtube.com/watch?v=x' from pj.salas where nombre = 'Equipo Zona Norte'$$);
select prueba.cuenta('quedan registrados los dos enlaces', $$select * from pj.enlaces where sala_id = (select id from pj.salas where nombre = 'Equipo Zona Norte')$$, 2);
select prueba.filas('B2 NO verifica sus propios enlaces', $$update pj.enlaces set estado = 'correcto' where url like '%zoom%'$$, 0);
select prueba.cuenta('el enlace de una joven adulta en el chat lo ve su moderador zonal', $$select * from pj.enlaces where url like '%vatican%'$$, 1);
reset role;
select prueba.como('mod.parroquial@x');
select prueba.cuenta('B3 NO ve el registro de la sala de zona', $$select * from pj.enlaces where url like '%zoom%'$$, 0);
reset role;
select prueba.como('mod.daule@x');
select prueba.cuenta('el diocesano ve los enlaces de la sala de zona', $$select * from pj.enlaces where url like 'https://zoom.us%'$$, 1);
select prueba.filas('y los verifica', $$update pj.enlaces set estado = 'correcto' where url like 'https://zoom.us%'$$, 1);
select prueba.cuenta('queda quién y cuándo', $$select * from pj.enlaces where estado = 'correcto' and verificado_por is not null and verificado_en is not null$$, 1);
select prueba.error('el enlace registrado no se cambia', $$update pj.enlaces set url = 'https://otro.org' where url like '%zoom%'$$);
select prueba.ok('B1 comparte un enlace en la sala de su diócesis', $$insert into pj.chat (sala_id, texto) select id, 'Video: https://youtu.be/abc' from pj.salas where nombre = 'Equipo Daule'$$);
select prueba.ok('y en la de la Costa', $$insert into pj.chat (sala_id, texto) select id, 'Material: https://ejemplo.org/guia' from pj.salas where nombre = 'Moderadores de la Costa'$$);
reset role;
select prueba.como('mod.gye@x');
select prueba.cuenta('otra diócesis NO ve esos enlaces', $$select * from pj.enlaces$$, 0);
reset role;
select prueba.como('admin@x');
select prueba.filas('A2 verifica los enlaces de la sala diocesana', $$update pj.enlaces set estado = 'sospechoso', nota = 'Revisar' where url = 'https://youtu.be/abc'$$, 1);
select prueba.cuenta('A2 NO verifica los de la sala de la Costa (eso es de A1)', $$select * from pj.enlaces where url like 'https://ejemplo.org%'$$, 0);
reset role;
select prueba.como('super@x');
select prueba.cuenta('A1 ve los de la sala de la Costa', $$select * from pj.enlaces where url like 'https://ejemplo.org%'$$, 1);
reset role;


-- 16. Retos aceptados y logrados ------------------------------------------------------
select prueba.como('mod.daule@x');
select prueba.ok('B1 publica un reto', $$insert into pj.retos (texto, diocesis_id) values ('Reza un misterio del rosario por tu familia', 'daule')$$);
select prueba.ok('B1 deja otro en borrador', $$insert into pj.retos (texto, diocesis_id, estado) values ('Borrador de reto', 'daule', 'borrador')$$);
reset role;
select set_config('prueba.borr', (select id::text from pj.retos where texto = 'Borrador de reto'), false);
select prueba.como('dani@x');
select prueba.ok('un joven acepta el reto', $$insert into pj.retos_hechos (reto_id) values ((select id from pj.retos where texto = 'Reza un misterio del rosario por tu familia'))$$);
select prueba.error('no lo acepta dos veces', $$insert into pj.retos_hechos (reto_id) values ((select id from pj.retos where texto = 'Reza un misterio del rosario por tu familia'))$$);
select prueba.error('no acepta un borrador', $$insert into pj.retos_hechos (reto_id) values (current_setting('prueba.borr')::uuid)$$);
select prueba.filas('marca que lo logró', $$update pj.retos_hechos set logrado = true$$, 1);
select prueba.cuenta('queda la hora en que lo marcó', $$select * from pj.retos_hechos where marcado is not null$$, 1);
reset role;
select prueba.como('carla@x');
select prueba.cuenta('otra persona NO ve quién lo aceptó', $$select * from pj.retos_hechos$$, 0);
select prueba.ok('acepta el reto', $$insert into pj.retos_hechos (reto_id) values ((select id from pj.retos where texto = 'Reza un misterio del rosario por tu familia'))$$);
select prueba.filas('esta vez no lo logró', $$update pj.retos_hechos set logrado = false$$, 1);
select prueba.cuenta('todos ven el total, sin nombres', $$select * from pj.total_reto((select id from pj.retos where texto = 'Reza un misterio del rosario por tu familia')) where aceptaron = 2 and lograron = 1$$, 1);
select prueba.cuenta('un joven NO ve el detalle del equipo', $$select * from pj.resumen_reto((select id from pj.retos where texto = 'Reza un misterio del rosario por tu familia')) where aceptaron = 0$$, 1);
reset role;
select prueba.como('eva@x');
select prueba.ok('una cuenta aún sin verificar también puede aceptar', $$insert into pj.retos_hechos (reto_id) values ((select id from pj.retos where texto = 'Reza un misterio del rosario por tu familia'))$$);
reset role;
select prueba.como('mod.parroquial@x');
select prueba.cuenta('B3 ve cuántos de su parroquia', $$select * from pj.resumen_reto((select id from pj.retos where texto = 'Reza un misterio del rosario por tu familia')) where aceptaron = 3 and lograron = 1 and no_lograron = 1 and en_camino = 1$$, 1);
select prueba.cuenta('pero NO quiénes', $$select * from pj.retos_hechos$$, 0);
reset role;
select prueba.como('mod.gye@x');
select prueba.cuenta('otra diócesis cuenta 0 de los suyos', $$select * from pj.resumen_reto((select id from pj.retos where texto = 'Reza un misterio del rosario por tu familia')) where aceptaron = 0$$, 1);
reset role;
select prueba.como('');
select prueba.error('el público NO acepta retos (necesita cuenta)', $$insert into pj.retos_hechos (reto_id) values ((select id from pj.retos where texto = 'Reza un misterio del rosario por tu familia'))$$);
reset role;

-- 17. Afiche y enlace del evento --------------------------------------------------------
select prueba.como('mod.parroquial@x');
select prueba.ok('B3 sube un evento con afiche PNG y su post de Instagram',
  $$insert into pj.eventos (parroquia_id, titulo, inicio, afiche, afiche_formato, afiche_nombre, enlace_url)
    values ('00000000-0000-0000-0000-0000000000b1', 'Noche de alabanza', now() + interval '3 days', '\x89504e47', 'image/png', 'afiche.png', 'https://www.instagram.com/p/abc123/')$$);
select prueba.cuenta('el enlace se reconoce como Instagram', $$select * from pj.eventos where titulo = 'Noche de alabanza' and enlace_red = 'instagram'$$, 1);
select prueba.error('solo PDF, PNG o JPG', $$insert into pj.eventos (parroquia_id, titulo, inicio, afiche, afiche_formato) values ('00000000-0000-0000-0000-0000000000b1', 'x', now(), '\x00', 'image/gif')$$);
select prueba.error('afiche de hasta 5 MB', $$insert into pj.eventos (parroquia_id, titulo, inicio, afiche, afiche_formato) values ('00000000-0000-0000-0000-0000000000b1', 'x', now(), decode(repeat('00', 5 * 1024 * 1024 + 1), 'hex'), 'image/png')$$);
select prueba.error('el enlace debe ser https', $$insert into pj.eventos (parroquia_id, titulo, inicio, enlace_url) values ('00000000-0000-0000-0000-0000000000b1', 'x', now(), 'http://instagram.com/p/1')$$);
select prueba.filas('B3 cambia el afiche por un PDF', $$update pj.eventos set afiche = '\x25504446', afiche_formato = 'application/pdf', afiche_nombre = 'programa.pdf' where titulo = 'Noche de alabanza'$$, 1);
reset role;
select prueba.como('');
select prueba.cuenta('el público ve el afiche y el enlace', $$select * from pj.eventos where titulo = 'Noche de alabanza' and afiche is not null and enlace_url is not null$$, 1);
reset role;

-- 18. 👍 en el chat y en comentarios ---------------------------------------------------
select prueba.como('carla@x');
select prueba.ok('Carla escribe', $$insert into pj.chat (texto) values ('Mañana hay misa juvenil')$$);
select prueba.error('nadie da 👍 a lo suyo', $$insert into pj.me_gusta (chat_id) select id from pj.chat where texto = 'Mañana hay misa juvenil'$$);
select prueba.error('el contador NO se escribe a mano', $$insert into pj.chat (texto, me_gusta) values ('trampa', 99)$$);
reset role;
select set_config('prueba.misa', (select id::text from pj.chat where texto = 'Mañana hay misa juvenil'), false);
select prueba.como('dani@x');
select prueba.ok('un joven da 👍', $$insert into pj.me_gusta (chat_id) values (current_setting('prueba.misa')::uuid)$$);
select prueba.error('solo un 👍 por persona', $$insert into pj.me_gusta (chat_id) values (current_setting('prueba.misa')::uuid)$$);
select prueba.error('el contador NO se cambia a mano', $$update pj.chat set me_gusta = 50 where texto = 'Mañana hay misa juvenil'$$);
reset role;
select prueba.como('mod.parroquial@x');
select prueba.ok('otra persona da 👍', $$insert into pj.me_gusta (chat_id) values (current_setting('prueba.misa')::uuid)$$);
select prueba.cuenta('ve solo su 👍, no quién más', $$select * from pj.me_gusta$$, 1);
reset role;
select prueba.como('dani@x');
select prueba.cuenta('todos ven el número: 2 👍', $$select * from pj.chat where texto = 'Mañana hay misa juvenil' and me_gusta = 2 and no_me_gusta = 0$$, 1);
select prueba.filas('quita su 👍', $$delete from pj.me_gusta where chat_id = current_setting('prueba.misa')::uuid$$, 1);
select prueba.cuenta('queda 1 👍', $$select * from pj.chat where texto = 'Mañana hay misa juvenil' and me_gusta = 1$$, 1);
select prueba.ok('lo vuelve a dar', $$insert into pj.me_gusta (chat_id) values (current_setting('prueba.misa')::uuid)$$);
reset role;
select prueba.como('mod.parroquial@x');
select prueba.filas('NO quita el 👍 de otro', $$delete from pj.me_gusta where persona_id <> pj.yo()$$, 0);
select prueba.ok('cambia su 👍 por 👎', $$insert into pj.reportes (chat_id) values (current_setting('prueba.misa')::uuid)$$);
select prueba.cuenta('el 👍 se va y cuenta el 👎', $$select * from pj.chat where texto = 'Mañana hay misa juvenil' and me_gusta = 1 and no_me_gusta = 1$$, 1);
select prueba.error('con 👎 no da 👍 a la vez', $$insert into pj.me_gusta (chat_id) values (current_setting('prueba.misa')::uuid)$$);
reset role;
select prueba.como('');
select prueba.error('el público NO da 👍 (necesita cuenta)', $$insert into pj.me_gusta (chat_id) values (current_setting('prueba.misa')::uuid)$$);
reset role;
select set_config('prueba.oculto', (select id::text from pj.chat where texto = 'Mensaje molesto'), false);
select prueba.como('dani@x');
select prueba.error('NO se da 👍 a un mensaje oculto', $$insert into pj.me_gusta (chat_id) values (current_setting('prueba.oculto')::uuid)$$);
reset role;
select set_config('prueba.video', (select id::text from pj.chat where texto like 'Video: https://youtu.be%'), false);
select prueba.como('mod.gye@x');
select prueba.error('quien no está en la sala NO da 👍', $$insert into pj.me_gusta (chat_id) values (current_setting('prueba.video')::uuid)$$);
reset role;
select prueba.como('mod.daule@x');
select prueba.filas('B1 resuelve el 👎', $$update pj.reportes set resuelto_en = now() where chat_id = current_setting('prueba.misa')::uuid$$, 1);
select prueba.cuenta('el 👎 resuelto ya no cuenta', $$select * from pj.chat where texto = 'Mañana hay misa juvenil' and no_me_gusta = 0$$, 1);
reset role;
select prueba.cuenta('los 👍 no llenan la bitácora', $$select * from pj.bitacora where tabla = 'chat' and (antes->>'me_gusta') is distinct from (despues->>'me_gusta') and (antes->>'oculto') = (despues->>'oculto')$$, 0);
select prueba.como('dani@x');
select prueba.ok('Dani comenta otro material', $$insert into pj.comentarios (material_id, texto) select id, 'Lo comparto con mi grupo' from pj.materiales where titulo = 'Solo para jóvenes'$$);
reset role;
select prueba.como('carla@x');
select prueba.ok('👍 a un comentario', $$insert into pj.me_gusta (comentario_id) select id from pj.comentarios where texto = 'Lo comparto con mi grupo'$$);
select prueba.cuenta('el comentario cuenta 1 👍', $$select * from pj.comentarios where texto = 'Lo comparto con mi grupo' and me_gusta = 1$$, 1);
reset role;

select 'TODAS LAS PRUEBAS PASARON' as resultado;
rollback;
