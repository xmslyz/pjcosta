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
  ('super@x'), ('admin.daule@x'), ('admin.gye@x'), ('mod.vicaria@x'), ('mod.parroquia@x'), ('bloqueado@x');
update pj.personas set bloqueada = true where email = 'bloqueado@x';
insert into pj.vicarias (id, diocesis_id, nombre) values
  ('00000000-0000-0000-0000-0000000000a1', 'daule', 'Vicaría Norte'),
  ('00000000-0000-0000-0000-0000000000a2', 'guayaquil', 'Vicaría Centro');
insert into pj.parroquias (id, diocesis_id, vicaria_id, nombre) values
  ('00000000-0000-0000-0000-0000000000b1', 'daule', '00000000-0000-0000-0000-0000000000a1', 'San José'),
  ('00000000-0000-0000-0000-0000000000b2', 'daule', null, 'Santa Lucía'),
  ('00000000-0000-0000-0000-0000000000b3', 'guayaquil', '00000000-0000-0000-0000-0000000000a2', 'Catedral');
insert into pj.permisos (persona_id, rol, diocesis_id, vicaria_id, parroquia_id)
select p.id, r.rol::pj.rol, r.d, r.v::uuid, r.par::uuid from pj.personas p join (values
  ('super@x', 'superadmin', null, null, null),
  ('admin.daule@x', 'admin_diocesis', 'daule', null, null),
  ('admin.gye@x', 'admin_diocesis', 'guayaquil', null, null),
  ('mod.vicaria@x', 'moderador_vicaria', 'daule', '00000000-0000-0000-0000-0000000000a1', null),
  ('mod.parroquia@x', 'moderador_parroquia', 'daule', null, '00000000-0000-0000-0000-0000000000b1'),
  ('bloqueado@x', 'admin_diocesis', 'daule', null, null)
) r(email, rol, d, v, par) on r.email = p.email;

-- 1. Visitante anónimo -------------------------------------------------------
select prueba.como('');
select prueba.cuenta('anónimo ve 9 diócesis', 'select * from pj.diocesis', 9);
select prueba.error('anónimo no crea eventos',
  $$insert into pj.eventos (diocesis_id, titulo, inicio) values ('daule', 'x', now())$$);
select prueba.filas('anónimo no edita diócesis', $$update pj.diocesis set descripcion = 'x'$$, 0);
reset role;

-- 2. Admin de Daule ----------------------------------------------------------
select prueba.como('admin.daule@x');
select prueba.filas('admin Daule edita su descripción',
  $$update pj.diocesis set descripcion = 'Somos la PJ de Daule' where id = 'daule'$$, 1);
select prueba.filas('admin Daule NO edita Guayaquil',
  $$update pj.diocesis set descripcion = 'hack' where id = 'guayaquil'$$, 0);
select prueba.error('admin Daule no cambia el color',
  $$update pj.diocesis set color = '#000' where id = 'daule'$$);
select prueba.ok('admin Daule crea evento diocesano',
  $$insert into pj.eventos (diocesis_id, titulo, inicio) values ('daule', 'Encuentro diocesano', now())$$);
select prueba.ok('admin Daule crea borrador',
  $$insert into pj.eventos (diocesis_id, titulo, inicio, estado) values ('daule', 'Borrador Daule', now(), 'borrador')$$);
select prueba.error('admin Daule NO crea evento en Guayaquil',
  $$insert into pj.eventos (diocesis_id, titulo, inicio) values ('guayaquil', 'x', now())$$);
select prueba.error('admin Daule NO crea evento de toda la zona',
  $$insert into pj.eventos (titulo, inicio) values ('x', now())$$);
select prueba.error('admin Daule NO crea evento en parroquia de Guayaquil',
  $$insert into pj.eventos (parroquia_id, titulo, inicio) values ('00000000-0000-0000-0000-0000000000b3', 'x', now())$$);
select prueba.ok('admin Daule crea una vicaría',
  $$insert into pj.vicarias (diocesis_id, nombre) values ('daule', 'Vicaría Sur')$$);
select prueba.error('admin Daule NO crea vicaría en Guayaquil',
  $$insert into pj.vicarias (diocesis_id, nombre) values ('guayaquil', 'x')$$);
select prueba.ok('admin Daule invita a una persona',
  $$insert into pj.personas (email) values ('nuevo@x')$$);
select prueba.ok('admin Daule nombra moderador de parroquia',
  $$insert into pj.permisos (persona_id, rol, parroquia_id)
    select id, 'moderador_parroquia', '00000000-0000-0000-0000-0000000000b2' from pj.personas where email = 'nuevo@x'$$);
select prueba.error('admin Daule NO nombra otro admin de diócesis',
  $$insert into pj.permisos (persona_id, rol, diocesis_id)
    select id, 'admin_diocesis', 'daule' from pj.personas where email = 'nuevo@x'$$);
select prueba.error('admin Daule NO nombra superadmin',
  $$insert into pj.permisos (persona_id, rol) select id, 'superadmin' from pj.personas where email = 'nuevo@x'$$);
select prueba.error('admin Daule NO nombra moderador en Guayaquil',
  $$insert into pj.permisos (persona_id, rol, parroquia_id)
    select id, 'moderador_parroquia', '00000000-0000-0000-0000-0000000000b3' from pj.personas where email = 'nuevo@x'$$);
select prueba.filas('admin Daule NO bloquea personas',
  $$update pj.personas set bloqueada = true where email = 'mod.parroquia@x'$$, 0);
select prueba.error('admin Daule NO se desbloquea ni cambia su email',
  $$update pj.personas set email = 'otro@x' where email = 'admin.daule@x'$$);
select prueba.filas('admin Daule NO borra eventos de verdad', $$delete from pj.eventos$$, 0);
select prueba.cuenta('admin Daule ve la bitácora de Daule', $$select * from pj.bitacora where diocesis_id = 'daule' and tabla = 'diocesis'$$, 2);
reset role;

-- 3. Moderador de parroquia (San José, Daule) --------------------------------
select prueba.como('mod.parroquia@x');
select prueba.ok('moderador parroquia crea evento parroquial',
  $$insert into pj.eventos (parroquia_id, titulo, inicio) values ('00000000-0000-0000-0000-0000000000b1', 'Grupo juvenil San José', now())$$);
select prueba.cuenta('el evento se completa con vicaría y diócesis',
  $$select * from pj.eventos where titulo = 'Grupo juvenil San José' and diocesis_id = 'daule'
      and vicaria_id = '00000000-0000-0000-0000-0000000000a1' and nivel = 'parroquia'$$, 1);
select prueba.error('moderador parroquia NO publica en otra parroquia',
  $$insert into pj.eventos (parroquia_id, titulo, inicio) values ('00000000-0000-0000-0000-0000000000b2', 'x', now())$$);
select prueba.error('moderador parroquia NO crea evento diocesano',
  $$insert into pj.eventos (diocesis_id, titulo, inicio) values ('daule', 'x', now())$$);
select prueba.filas('moderador parroquia NO edita eventos diocesanos',
  $$update pj.eventos set titulo = 'hack' where nivel = 'diocesis'$$, 0);
select prueba.filas('moderador parroquia edita la descripción de su parroquia',
  $$update pj.parroquias set descripcion = 'Nos reunimos los sábados' where id = '00000000-0000-0000-0000-0000000000b1'$$, 1);
select prueba.error('moderador parroquia NO renombra su parroquia',
  $$update pj.parroquias set nombre = 'otra' where id = '00000000-0000-0000-0000-0000000000b1'$$);
select prueba.error('moderador parroquia NO mueve su parroquia a otra vicaría',
  $$update pj.parroquias set vicaria_id = null where id = '00000000-0000-0000-0000-0000000000b1'$$);
select prueba.filas('moderador parroquia NO edita otra parroquia',
  $$update pj.parroquias set descripcion = 'x' where id = '00000000-0000-0000-0000-0000000000b2'$$, 0);
select prueba.error('moderador parroquia NO pasa su evento a Guayaquil',
  $$update pj.eventos set parroquia_id = '00000000-0000-0000-0000-0000000000b3' where titulo = 'Grupo juvenil San José'$$);
select prueba.cuenta('moderador parroquia NO ve borradores diocesanos',
  $$select * from pj.eventos where titulo = 'Borrador Daule'$$, 0);
select prueba.cuenta('moderador parroquia NO ve la bitácora', $$select * from pj.bitacora$$, 0);
reset role;

-- 4. Moderador de vicaría (Vicaría Norte, Daule) ------------------------------
select set_config('prueba.nuevo', (select id::text from pj.personas where email = 'nuevo@x'), true);
select prueba.como('mod.vicaria@x');
select prueba.ok('moderador vicaría crea evento de vicaría',
  $$insert into pj.eventos (vicaria_id, titulo, inicio) values ('00000000-0000-0000-0000-0000000000a1', 'Vigilia vicarial', now())$$);
select prueba.filas('moderador vicaría edita evento de parroquia de su vicaría',
  $$update pj.eventos set lugar = 'Templo' where titulo = 'Grupo juvenil San José'$$, 1);
select prueba.error('moderador vicaría NO publica en parroquia fuera de su vicaría',
  $$insert into pj.eventos (parroquia_id, titulo, inicio) values ('00000000-0000-0000-0000-0000000000b2', 'x', now())$$);
select prueba.error('moderador vicaría NO nombra moderadores',
  $$insert into pj.permisos (persona_id, rol, parroquia_id)
    values (current_setting('prueba.nuevo')::uuid, 'moderador_parroquia', '00000000-0000-0000-0000-0000000000b1')$$);
reset role;

-- 5. El admin de la diócesis oculta contenido de un moderador -----------------
select prueba.como('admin.daule@x');
select prueba.filas('admin Daule oculta un evento parroquial',
  $$update pj.eventos set estado = 'oculto' where titulo = 'Grupo juvenil San José'$$, 1);
reset role;
select prueba.como('');
select prueba.cuenta('el evento oculto ya no es público',
  $$select * from pj.eventos where titulo = 'Grupo juvenil San José'$$, 0);
select prueba.cuenta('el borrador no es público', $$select * from pj.eventos where titulo = 'Borrador Daule'$$, 0);
reset role;

-- 6. Otra diócesis y persona bloqueada ----------------------------------------
select prueba.como('admin.gye@x');
select prueba.filas('admin Guayaquil NO edita eventos de Daule',
  $$update pj.eventos set titulo = 'hack' where diocesis_id = 'daule'$$, 0);
select prueba.cuenta('admin Guayaquil NO ve la bitácora de Daule',
  $$select * from pj.bitacora where diocesis_id = 'daule'$$, 0);
reset role;
select prueba.como('bloqueado@x');
select prueba.error('persona bloqueada NO publica',
  $$insert into pj.eventos (diocesis_id, titulo, inicio) values ('daule', 'x', now())$$);
reset role;

-- 7. Superadmin ---------------------------------------------------------------
select prueba.como('super@x');
select prueba.ok('superadmin crea evento de toda la zona',
  $$insert into pj.eventos (titulo, inicio) values ('JNJ Babahoyo', now())$$);
select prueba.filas('superadmin edita Guayaquil', $$update pj.diocesis set descripcion = 'x' where id = 'guayaquil'$$, 1);
select prueba.filas('superadmin bloquea a una persona', $$update pj.personas set bloqueada = true where email = 'nuevo@x'$$, 1);
select prueba.filas('superadmin borra de verdad', $$delete from pj.eventos where titulo = 'Vigilia vicarial'$$, 1);
select prueba.ok('superadmin nombra admin de diócesis',
  $$insert into pj.permisos (persona_id, rol, diocesis_id) select id, 'admin_diocesis', 'babahoyo' from pj.personas where email = 'nuevo@x'$$);
reset role;

select 'TODAS LAS PRUEBAS PASARON' as resultado;
rollback;
