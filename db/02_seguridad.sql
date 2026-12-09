-- Pastoral Juvenil Zona Costa: permisos dentro de la base (Row Level Security)
-- Requiere PostgreSQL 14+. Se puede volver a ejecutar para aplicar cambios.
-- La base misma decide quién puede leer y escribir cada fila, venga la consulta de donde venga.
--
-- Quién es el usuario actual:
--   * servidor propio: el backend hace  SET LOCAL app.persona_id = '<uuid>'  en cada transacción
--   * Supabase / PostgREST: se lee el "sub" del JWT (request.jwt.claims)
-- Sin usuario (visitante anónimo) solo se ve el contenido publicado.

set search_path = pj, public;
set client_min_messages = warning;

-- Rol de base de datos con el que se conecta la web / el API -------------------
do $$ begin
  if not exists (select 1 from pg_roles where rolname = 'pj_web') then
    create role pj_web nologin;
  end if;
end $$;

-- Funciones de permisos (security definer: leen permisos sin pasar por RLS) ---

create or replace function pj.yo() returns uuid
language sql stable security definer set search_path = pj, public as $$
  select p.id from pj.personas p
  where not p.bloqueada
    and (p.id = nullif(current_setting('app.persona_id', true), '')::uuid
         or p.cuenta_id = (nullif(current_setting('request.jwt.claims', true), '')::json ->> 'sub')::uuid)
  limit 1
$$;

create or replace function pj.tiene_rol(r pj.rol, ambito text default null) returns boolean
language sql stable security definer set search_path = pj, public as $$
  select exists (
    select 1 from pj.permisos x
    where x.persona_id = pj.yo() and x.rol = r
      and (ambito is null
           or (r = 'admin_diocesis'      and x.diocesis_id = ambito)
           or (r = 'moderador_vicaria'   and x.vicaria_id::text = ambito)
           or (r = 'moderador_parroquia' and x.parroquia_id::text = ambito))
  )
$$;

create or replace function pj.es_superadmin() returns boolean
language sql stable security definer set search_path = pj, public as $$
  select pj.tiene_rol('superadmin')
$$;

-- superadmin o admin de esa diócesis
create or replace function pj.puede_diocesis(d text) returns boolean
language sql stable security definer set search_path = pj, public as $$
  select d is not null and (pj.es_superadmin() or pj.tiene_rol('admin_diocesis', d))
$$;

-- lo anterior, o moderador de esa vicaría
create or replace function pj.puede_vicaria(v uuid) returns boolean
language sql stable security definer set search_path = pj, public as $$
  select v is not null and (
    pj.tiene_rol('moderador_vicaria', v::text)
    or pj.puede_diocesis((select diocesis_id from pj.vicarias where id = v)))
$$;

-- lo anterior (incluido el moderador de la vicaría de la parroquia), o moderador de esa parroquia
create or replace function pj.puede_parroquia(p uuid) returns boolean
language sql stable security definer set search_path = pj, public as $$
  select p is not null and (
    pj.tiene_rol('moderador_parroquia', p::text)
    or exists (select 1 from pj.parroquias x where x.id = p
               and (pj.puede_diocesis(x.diocesis_id) or pj.puede_vicaria(x.vicaria_id))))
$$;

-- ámbito de un evento: el nivel más bajo que esté lleno
create or replace function pj.puede_ambito(d text, v uuid, p uuid) returns boolean
language sql stable security definer set search_path = pj, public as $$
  select case when p is not null then pj.puede_parroquia(p)
              when v is not null then pj.puede_vicaria(v)
              when d is not null then pj.puede_diocesis(d)
              else pj.es_superadmin() end
$$;

-- ¿puedo ver los datos de esta persona? (yo, superadmin, o admin de una diócesis donde tiene un rol)
create or replace function pj.veo_persona(persona uuid) returns boolean
language sql stable security definer set search_path = pj, public as $$
  select persona = pj.yo() or pj.es_superadmin()
      or exists (select 1 from pj.personas where id = persona and creada_por = pj.yo())
      or exists (select 1 from pj.permisos x where x.persona_id = persona and pj.puede_diocesis(x.diocesis_id))
$$;

-- ¿Se ejecuta como dueño de la base (mantenimiento o funciones internas)? Sin security definer a propósito.
create or replace function pj.es_sistema() returns boolean
language sql stable set search_path = pj, public as $$
  select current_user = (select tableowner from pg_tables where schemaname = 'pj' and tablename = 'personas')
      or (select rolsuper from pg_roles where rolname = current_user)
$$;

-- Disparadores -------------------------------------------------------------

-- Completa diócesis/vicaría a partir de la parroquia o vicaría, para que el ámbito sea coherente
create or replace function pj.completar_ambito() returns trigger
language plpgsql security definer set search_path = pj, public as $$
begin
  if new.parroquia_id is not null then
    select diocesis_id into strict new.diocesis_id from pj.parroquias where id = new.parroquia_id;
    if tg_table_name = 'eventos' then
      select vicaria_id into new.vicaria_id from pj.parroquias where id = new.parroquia_id;
    end if;
  elsif new.vicaria_id is not null then
    select diocesis_id into strict new.diocesis_id from pj.vicarias where id = new.vicaria_id;
  end if;
  return new;
end $$;

create or replace trigger completar_ambito before insert or update on pj.eventos
  for each row execute function pj.completar_ambito();
create or replace trigger completar_ambito before insert or update on pj.permisos
  for each row execute function pj.completar_ambito();

-- Parroquias y vicarías: la vicaría debe ser de la misma diócesis, y solo el admin
-- de la diócesis (o superadmin) cambia la estructura o el nombre.
create or replace function pj.proteger_estructura() returns trigger
language plpgsql security definer set search_path = pj, public as $$
begin
  if tg_table_name = 'parroquias' and new.vicaria_id is not null
     and (select diocesis_id from pj.vicarias where id = new.vicaria_id) <> new.diocesis_id then
    raise exception 'La vicaría no pertenece a la diócesis %', new.diocesis_id;
  end if;
  if tg_op = 'UPDATE' and not (pj.puede_diocesis(old.diocesis_id) and pj.puede_diocesis(new.diocesis_id)) then
    if new.diocesis_id is distinct from old.diocesis_id
       or new.nombre is distinct from old.nombre
       or (tg_table_name = 'parroquias' and (to_jsonb(new) ->> 'vicaria_id') is distinct from (to_jsonb(old) ->> 'vicaria_id')) then
      raise exception 'Solo el administrador de la diócesis puede cambiar nombre o estructura';
    end if;
  end if;
  return new;
end $$;

create or replace trigger proteger_estructura before insert or update on pj.parroquias
  for each row execute function pj.proteger_estructura();
create or replace trigger proteger_estructura before update on pj.vicarias
  for each row execute function pj.proteger_estructura();

-- Diócesis: el admin edita descripción y contacto; nombre, tipo y color solo el superadmin
create or replace function pj.proteger_diocesis() returns trigger
language plpgsql set search_path = pj, public as $$
begin
  if not pj.es_sistema() and not pj.es_superadmin() and (new.id, new.nombre, new.tipo, new.color)
       is distinct from (old.id, old.nombre, old.tipo, old.color) then
    raise exception 'Solo un superadmin cambia nombre, tipo o color de la diócesis';
  end if;
  return new;
end $$;
create or replace trigger proteger_diocesis before update on pj.diocesis
  for each row execute function pj.proteger_diocesis();

-- Personas: solo el superadmin bloquea o cambia el email
create or replace function pj.proteger_persona() returns trigger
language plpgsql set search_path = pj, public as $$
begin
  if tg_op = 'INSERT' then
    new.creada_por := pj.yo();
  elsif not pj.es_sistema() and not pj.es_superadmin() and (new.email, new.bloqueada, new.creada_por, new.cuenta_id)
          is distinct from (old.email, old.bloqueada, old.creada_por, old.cuenta_id) then
    raise exception 'Solo un superadmin bloquea personas o cambia su email';
  end if;
  return new;
end $$;
create or replace trigger proteger_persona before insert or update on pj.personas
  for each row execute function pj.proteger_persona();

-- Eventos y permisos: autor / quién otorga lo pone la base, no el cliente
create or replace function pj.poner_autor() returns trigger
language plpgsql security definer set search_path = pj, public as $$
begin
  if tg_table_name = 'eventos' then
    if tg_op = 'INSERT' then new.autor_id := pj.yo(); else new.autor_id := old.autor_id; new.creado := old.creado; end if;
  else
    new.otorgado_por := pj.yo();
  end if;
  return new;
end $$;
create or replace trigger poner_autor before insert or update on pj.eventos
  for each row execute function pj.poner_autor();
create or replace trigger poner_autor before insert on pj.permisos
  for each row execute function pj.poner_autor();

create or replace function pj.tocar_actualizado() returns trigger
language plpgsql as $$ begin new.actualizado := now(); return new; end $$;
create or replace trigger tocar before update on pj.diocesis   for each row execute function pj.tocar_actualizado();
create or replace trigger tocar before update on pj.vicarias   for each row execute function pj.tocar_actualizado();
create or replace trigger tocar before update on pj.parroquias for each row execute function pj.tocar_actualizado();
create or replace trigger tocar before update on pj.eventos    for each row execute function pj.tocar_actualizado();

-- Bitácora de todos los cambios
create or replace function pj.anotar() returns trigger
language plpgsql security definer set search_path = pj, public as $$
declare
  fila jsonb := to_jsonb(coalesce(new, old));
begin
  insert into pj.bitacora (persona_id, tabla, registro_id, accion, diocesis_id, antes, despues)
  values (pj.yo(), tg_table_name, fila ->> 'id', tg_op,
          case when tg_table_name = 'diocesis' then fila ->> 'id' else fila ->> 'diocesis_id' end,
          case when tg_op <> 'INSERT' then to_jsonb(old) end,
          case when tg_op <> 'DELETE' then to_jsonb(new) end);
  return coalesce(new, old);
end $$;
create or replace trigger anotar after insert or update or delete on pj.diocesis   for each row execute function pj.anotar();
create or replace trigger anotar after insert or update or delete on pj.vicarias   for each row execute function pj.anotar();
create or replace trigger anotar after insert or update or delete on pj.parroquias for each row execute function pj.anotar();
create or replace trigger anotar after insert or update or delete on pj.eventos    for each row execute function pj.anotar();
create or replace trigger anotar after insert or update or delete on pj.personas   for each row execute function pj.anotar();
create or replace trigger anotar after insert or update or delete on pj.permisos   for each row execute function pj.anotar();

-- Políticas RLS ------------------------------------------------------------

alter table pj.diocesis   enable row level security;
alter table pj.vicarias   enable row level security;
alter table pj.parroquias enable row level security;
alter table pj.personas   enable row level security;
alter table pj.permisos   enable row level security;
alter table pj.eventos    enable row level security;
alter table pj.bitacora   enable row level security;

-- Territorio: todos leen; cada uno edita lo suyo
drop policy if exists leer on pj.diocesis;
create policy leer on pj.diocesis for select using (true);
drop policy if exists editar on pj.diocesis;
create policy editar on pj.diocesis for update using (pj.puede_diocesis(id)) with check (pj.puede_diocesis(id));

drop policy if exists leer on pj.vicarias;
create policy leer on pj.vicarias for select using (true);
drop policy if exists crear on pj.vicarias;
create policy crear on pj.vicarias for insert with check (pj.puede_diocesis(diocesis_id));
drop policy if exists editar on pj.vicarias;
create policy editar on pj.vicarias for update
  using (pj.puede_diocesis(diocesis_id) or pj.tiene_rol('moderador_vicaria', id::text))
  with check (pj.puede_diocesis(diocesis_id) or pj.tiene_rol('moderador_vicaria', id::text));
drop policy if exists borrar on pj.vicarias;
create policy borrar on pj.vicarias for delete using (pj.puede_diocesis(diocesis_id));

drop policy if exists leer on pj.parroquias;
create policy leer on pj.parroquias for select using (true);
drop policy if exists crear on pj.parroquias;
create policy crear on pj.parroquias for insert with check (pj.puede_diocesis(diocesis_id));
drop policy if exists editar on pj.parroquias;
create policy editar on pj.parroquias for update
  using (pj.puede_diocesis(diocesis_id) or pj.puede_vicaria(vicaria_id) or pj.tiene_rol('moderador_parroquia', id::text))
  with check (pj.puede_diocesis(diocesis_id) or pj.puede_vicaria(vicaria_id) or pj.tiene_rol('moderador_parroquia', id::text));
drop policy if exists borrar on pj.parroquias;
create policy borrar on pj.parroquias for delete using (pj.puede_diocesis(diocesis_id));

-- Personas: se invita a alguien (superadmin o admin de diócesis), cada uno ve a "los suyos"
drop policy if exists leer on pj.personas;
create policy leer on pj.personas for select using (pj.veo_persona(id));
drop policy if exists invitar on pj.personas;
create policy invitar on pj.personas for insert
  with check (pj.es_superadmin() or pj.tiene_rol('admin_diocesis'));
drop policy if exists editar on pj.personas;
create policy editar on pj.personas for update
  using (id = pj.yo() or pj.es_superadmin()) with check (id = pj.yo() or pj.es_superadmin());
drop policy if exists borrar on pj.personas;
create policy borrar on pj.personas for delete using (pj.es_superadmin());

-- Permisos: el superadmin nombra a cualquiera; el admin de diócesis solo moderadores de su diócesis
drop policy if exists leer on pj.permisos;
create policy leer on pj.permisos for select
  using (persona_id = pj.yo() or pj.es_superadmin() or pj.puede_diocesis(diocesis_id));
drop policy if exists otorgar on pj.permisos;
create policy otorgar on pj.permisos for insert with check (
  pj.es_superadmin()
  or (rol in ('moderador_vicaria', 'moderador_parroquia') and pj.tiene_rol('admin_diocesis', diocesis_id)));
drop policy if exists quitar on pj.permisos;
create policy quitar on pj.permisos for delete using (
  pj.es_superadmin()
  or (rol in ('moderador_vicaria', 'moderador_parroquia') and pj.tiene_rol('admin_diocesis', diocesis_id)));

-- Eventos: el público ve lo publicado; cada uno gestiona su ámbito y los ámbitos de abajo.
-- Borrar de verdad solo el superadmin; los demás marcan "eliminado" u "oculto".
drop policy if exists leer on pj.eventos;
create policy leer on pj.eventos for select using (
  (estado = 'publicado' and eliminado is null)
  or pj.puede_ambito(diocesis_id, vicaria_id, parroquia_id));
drop policy if exists crear on pj.eventos;
create policy crear on pj.eventos for insert
  with check (pj.puede_ambito(diocesis_id, vicaria_id, parroquia_id));
drop policy if exists editar on pj.eventos;
create policy editar on pj.eventos for update
  using (pj.puede_ambito(diocesis_id, vicaria_id, parroquia_id))
  with check (pj.puede_ambito(diocesis_id, vicaria_id, parroquia_id));
drop policy if exists borrar on pj.eventos;
create policy borrar on pj.eventos for delete using (pj.es_superadmin());

-- Bitácora: superadmin todo, admin de diócesis lo de su diócesis
drop policy if exists leer on pj.bitacora;
create policy leer on pj.bitacora for select using (pj.es_superadmin() or pj.puede_diocesis(diocesis_id));

-- Privilegios del rol web ------------------------------------------------------
grant usage on schema pj to pj_web;
grant select on all tables in schema pj to pj_web;
grant update on pj.diocesis to pj_web;
grant insert, update, delete on pj.vicarias, pj.parroquias, pj.personas, pj.eventos to pj_web;
grant insert, delete on pj.permisos to pj_web;
grant execute on all functions in schema pj to pj_web;
