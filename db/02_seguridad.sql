-- Pastoral Juvenil Zona Costa: permisos dentro de la base (Row Level Security)
-- Requiere PostgreSQL 14+. Se puede volver a ejecutar para aplicar cambios.
-- La base misma decide quién puede leer y escribir cada fila, venga la consulta de donde venga.
--
-- Quién es el usuario actual:
--   * servidor propio: el backend hace  SET LOCAL app.cuenta_id = '<id de la cuenta>'  (y app.email
--     para registrarse) o directamente  SET LOCAL app.persona_id = '<uuid>'  en cada transacción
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
  -- app.persona_id manda; si no está, la cuenta (app.cuenta_id o el "sub" del JWT)
  select p.id from pj.personas p
  where not p.bloqueada
    and case when nullif(current_setting('app.persona_id', true), '') is not null
             then p.id = current_setting('app.persona_id', true)::uuid
             else p.cuenta_id = coalesce(nullif(current_setting('app.cuenta_id', true), ''),
                                         nullif(current_setting('request.jwt.claims', true), '')::json ->> 'sub')::uuid end
$$;

-- Los rangos B solo cuentan cuando la persona está verificada (identidad confirmada).
-- Los rangos A (superadmin, admin) no necesitan verificación.
create or replace function pj.tiene_rol(r pj.rol, ambito text default null) returns boolean
language sql stable security definer set search_path = pj, public as $$
  select exists (
    select 1 from pj.permisos x
    where x.persona_id = pj.yo() and x.rol = r
      and (r in ('superadmin', 'admin')
           or exists (select 1 from pj.identidades i where i.persona_id = x.persona_id and i.verificada_en is not null))
      and (ambito is null
           or (r = 'moderador_diocesano'      and x.diocesis_id = ambito)
           or (r = 'moderador_zonal'   and x.zona_id::text = ambito)
           or (r = 'moderador_parroquial' and x.parroquia_id::text = ambito))
  )
$$;

create or replace function pj.es_superadmin() returns boolean
language sql stable security definer set search_path = pj, public as $$
  select pj.tiene_rol('superadmin')
$$;

-- A1 o A2: poder general sobre el contenido de toda la Costa
create or replace function pj.es_admin() returns boolean
language sql stable security definer set search_path = pj, public as $$
  select pj.tiene_rol('superadmin') or pj.tiene_rol('admin')
$$;

-- A1, A2 o moderador diocesano (B1) de esa diócesis
create or replace function pj.puede_diocesis(d text) returns boolean
language sql stable security definer set search_path = pj, public as $$
  select d is not null and (pj.es_admin() or pj.tiene_rol('moderador_diocesano', d))
$$;

-- lo anterior, o moderador de esa zona
create or replace function pj.puede_zona(v uuid) returns boolean
language sql stable security definer set search_path = pj, public as $$
  select v is not null and (
    pj.tiene_rol('moderador_zonal', v::text)
    or pj.puede_diocesis((select diocesis_id from pj.zonas where id = v)))
$$;

-- lo anterior (incluido el moderador de la zona de la parroquia), o moderador de esa parroquia
create or replace function pj.puede_parroquia(p uuid) returns boolean
language sql stable security definer set search_path = pj, public as $$
  select p is not null and (
    pj.tiene_rol('moderador_parroquial', p::text)
    or exists (select 1 from pj.parroquias x where x.id = p
               and (pj.puede_diocesis(x.diocesis_id) or pj.puede_zona(x.zona_id))))
$$;

-- ámbito de un evento: el nivel más bajo que esté lleno
create or replace function pj.puede_ambito(d text, v uuid, p uuid) returns boolean
language sql stable security definer set search_path = pj, public as $$
  select case when p is not null then pj.puede_parroquia(p)
              when v is not null then pj.puede_zona(v)
              when d is not null then pj.puede_diocesis(d)
              else pj.es_admin() end
$$;

-- ¿Puedo nombrar (o quitar) este rango aquí?
--   A1 nombra a todos; A2 nombra B1, B2, B3; B1 nombra B2 y B3 en su diócesis; B2 nombra B3 en su zona.
create or replace function pj.puede_otorgar(r pj.rol, d text, z uuid, p uuid) returns boolean
language sql stable security definer set search_path = pj, public as $$
  select case r
    when 'superadmin'           then pj.es_superadmin()
    when 'admin'                then pj.es_superadmin()
    when 'moderador_diocesano'  then pj.es_admin()
    when 'moderador_zonal'      then pj.es_admin() or pj.tiene_rol('moderador_diocesano', d)
    when 'moderador_parroquial' then pj.es_admin() or pj.tiene_rol('moderador_diocesano', d)
                                     or pj.tiene_rol('moderador_zonal', (select zona_id::text from pj.parroquias where id = p))
  end
$$;

-- ¿Soy del equipo con derecho a invitar personas? (A1, A2, B1, B2)
create or replace function pj.puede_invitar() returns boolean
language sql stable security definer set search_path = pj, public as $$
  select pj.es_admin() or pj.tiene_rol('moderador_diocesano') or pj.tiene_rol('moderador_zonal')
$$;

-- ¿Puedo ver la ficha (email) de esta persona? Yo, A1/A2, quien la invitó, o quien manda en el ámbito
-- de su rango. Los usuarios (C) NO aparecen aquí para los moderadores: ellos usan la vista pj.usuarios.
create or replace function pj.veo_persona(persona uuid) returns boolean
language sql stable security definer set search_path = pj, public as $$
  select persona = pj.yo() or pj.es_admin()
      or exists (select 1 from pj.personas where id = persona and creada_por = pj.yo())
      or exists (select 1 from pj.permisos x where x.persona_id = persona
                 and pj.puede_ambito(x.diocesis_id, x.zona_id, x.parroquia_id))
$$;

-- ¿Esta persona está en mi ámbito? A1/A2 siempre; un moderador, si es un usuario (C) de su
-- diócesis/zona/parroquia o alguien del equipo con un rango que él mismo podría otorgar.
create or replace function pj.usuario_en_mi_ambito(persona uuid) returns boolean
language sql stable security definer set search_path = pj, public as $$
  select pj.es_admin() or case
    when exists (select 1 from pj.permisos x where x.persona_id = persona)
      -- miembro del equipo: solo quien puede otorgar su rango
      then exists (select 1 from pj.permisos x where x.persona_id = persona
                   and pj.puede_otorgar(x.rol, x.diocesis_id, x.zona_id, x.parroquia_id))
    else exists (select 1 from pj.personas u where u.id = persona
                 and (pj.puede_diocesis(u.diocesis_id) or pj.puede_parroquia(u.parroquia_id)))
  end
$$;

-- Cédula ecuatoriana: 10 dígitos, provincia 01-24 o 30, tercer dígito < 6, dígito verificador módulo 10
create or replace function pj.cedula_valida(c text) returns boolean
language plpgsql immutable as $$
declare suma int := 0; d int;
begin
  if c !~ '^[0-9]{10}$' then return false; end if;
  if not (substr(c, 1, 2)::int between 1 and 24 or substr(c, 1, 2) = '30') then return false; end if;
  if substr(c, 3, 1)::int >= 6 then return false; end if;
  for i in 1..9 loop
    d := substr(c, i, 1)::int * case when i % 2 = 1 then 2 else 1 end;
    suma := suma + case when d > 9 then d - 9 else d end;
  end loop;
  return (10 - suma % 10) % 10 = substr(c, 10, 1)::int;
end $$;

create or replace function pj.edad(nacimiento date) returns int
language sql stable as $$ select extract(year from age(current_date, nacimiento))::int $$;

-- ¿Se ejecuta como dueño de la base (mantenimiento o funciones internas)? Sin security definer a propósito.
create or replace function pj.es_sistema() returns boolean
language sql stable set search_path = pj, public as $$
  select current_user = (select tableowner from pg_tables where schemaname = 'pj' and tablename = 'personas')
      or (select rolsuper from pg_roles where rolname = current_user)
$$;

-- Disparadores -------------------------------------------------------------

-- Completa diócesis/zona a partir de la parroquia o zona, para que el ámbito sea coherente
create or replace function pj.completar_ambito() returns trigger
language plpgsql security definer set search_path = pj, public as $$
begin
  if new.parroquia_id is not null then
    select diocesis_id into strict new.diocesis_id from pj.parroquias where id = new.parroquia_id;
    if tg_table_name in ('eventos', 'grupos') then
      select zona_id into new.zona_id from pj.parroquias where id = new.parroquia_id;
    end if;
  elsif new.zona_id is not null then
    select diocesis_id into strict new.diocesis_id from pj.zonas where id = new.zona_id;
  end if;
  return new;
end $$;

create or replace trigger completar_ambito before insert or update on pj.eventos
  for each row execute function pj.completar_ambito();
create or replace trigger completar_ambito before insert or update on pj.permisos
  for each row execute function pj.completar_ambito();
create or replace trigger completar_ambito before insert or update on pj.grupos
  for each row execute function pj.completar_ambito();

-- Parroquias y zonas: la zona debe ser de la misma diócesis, y solo el admin
-- de la diócesis (o superadmin) cambia la estructura o el nombre.
create or replace function pj.proteger_estructura() returns trigger
language plpgsql set search_path = pj, public as $$
begin
  if tg_table_name = 'parroquias' and new.zona_id is not null
     and (select diocesis_id from pj.zonas where id = new.zona_id) <> new.diocesis_id then
    raise exception 'La zona no pertenece a la diócesis %', new.diocesis_id;
  end if;
  if tg_op = 'UPDATE' and not pj.es_sistema() then
    -- nombre y diócesis de una parroquia: solo A1/A2 (las parroquias las da de alta A)
    if tg_table_name = 'parroquias' and not pj.es_admin()
       and (new.diocesis_id is distinct from old.diocesis_id or new.nombre is distinct from old.nombre) then
      raise exception 'El nombre de la parroquia lo cambia A1/A2: envía una solicitud';
    end if;
    -- asignar la parroquia a otra zona, o renombrar una zona: B1 de la diócesis
    if not (pj.puede_diocesis(old.diocesis_id) and pj.puede_diocesis(new.diocesis_id))
       and (new.diocesis_id is distinct from old.diocesis_id
            or new.nombre is distinct from old.nombre
            or (to_jsonb(new) ->> 'zona_id') is distinct from (to_jsonb(old) ->> 'zona_id')) then
      raise exception 'Solo el moderador diocesano puede cambiar nombre o estructura';
    end if;
  end if;
  return new;
end $$;

create or replace trigger proteger_estructura before insert or update on pj.parroquias
  for each row execute function pj.proteger_estructura();
create or replace trigger proteger_estructura before update on pj.zonas
  for each row execute function pj.proteger_estructura();

-- Diócesis: B1 edita descripción y contacto; nombre, tipo y color solo A1/A2
create or replace function pj.proteger_diocesis() returns trigger
language plpgsql set search_path = pj, public as $$
begin
  if not pj.es_sistema() and not pj.es_admin() and (new.id, new.nombre, new.tipo, new.color)
       is distinct from (old.id, old.nombre, old.tipo, old.color) then
    raise exception 'Solo A1/A2 cambian nombre, tipo o color de la diócesis';
  end if;
  return new;
end $$;
create or replace trigger proteger_diocesis before update on pj.diocesis
  for each row execute function pj.proteger_diocesis();

-- Personas: solo A1/A2 bloquean o cambian el email; a un A1 solo lo toca otro A1
create or replace function pj.proteger_persona() returns trigger
language plpgsql set search_path = pj, public as $$
begin
  if tg_op = 'INSERT' then
    new.creada_por := pj.yo();
  elsif not pj.es_sistema() then
    if not pj.es_admin() and (new.email, new.bloqueada, new.creada_por, new.cuenta_id)
          is distinct from (old.email, old.bloqueada, old.creada_por, old.cuenta_id) then
      raise exception 'Solo A1/A2 bloquean personas o cambian su email';
    end if;
    if old.id <> pj.yo() and not pj.es_superadmin()
       and exists (select 1 from pj.permisos where persona_id = old.id and rol = 'superadmin') then
      raise exception 'A un superadmin solo lo modifica otro superadmin';
    end if;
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
create or replace trigger tocar before update on pj.zonas   for each row execute function pj.tocar_actualizado();
create or replace trigger tocar before update on pj.parroquias for each row execute function pj.tocar_actualizado();
create or replace trigger tocar before update on pj.eventos    for each row execute function pj.tocar_actualizado();

-- Bitácora de todos los cambios
create or replace function pj.anotar() returns trigger
language plpgsql security definer set search_path = pj, public as $$
declare
  fila jsonb := to_jsonb(coalesce(new, old));
begin
  insert into pj.bitacora (persona_id, tabla, registro_id, accion, diocesis_id, antes, despues)
  values (pj.yo(), tg_table_name, coalesce(fila ->> 'id', fila ->> 'persona_id'), tg_op,
          case when tg_table_name = 'diocesis' then fila ->> 'id'
               when tg_table_name in ('personas', 'identidades') then null  -- datos personales: solo A1/A2
               else fila ->> 'diocesis_id' end,
          -- sin los archivos (afiches, PDF): ocuparían demasiado en el historial
          case when tg_op <> 'INSERT' then to_jsonb(old) - array['afiche', 'archivo'] end,
          case when tg_op <> 'DELETE' then to_jsonb(new) - array['afiche', 'archivo'] end);
  return coalesce(new, old);
end $$;
create or replace trigger anotar after insert or update or delete on pj.diocesis   for each row execute function pj.anotar();
create or replace trigger anotar after insert or update or delete on pj.zonas   for each row execute function pj.anotar();
create or replace trigger anotar after insert or update or delete on pj.parroquias for each row execute function pj.anotar();
create or replace trigger anotar after insert or update or delete on pj.eventos    for each row execute function pj.anotar();
create or replace trigger anotar after insert or update or delete on pj.personas   for each row execute function pj.anotar();
create or replace trigger anotar after insert or update or delete on pj.permisos   for each row execute function pj.anotar();
create or replace trigger anotar after insert or update or delete on pj.identidades for each row execute function pj.anotar();

-- Políticas RLS ------------------------------------------------------------

alter table pj.diocesis   enable row level security;
alter table pj.zonas   enable row level security;
alter table pj.parroquias enable row level security;
alter table pj.personas   enable row level security;
alter table pj.permisos   enable row level security;
alter table pj.eventos    enable row level security;
alter table pj.bitacora   enable row level security;
alter table pj.identidades enable row level security;

-- Territorio: todos leen; cada uno edita lo suyo
drop policy if exists leer on pj.diocesis;
create policy leer on pj.diocesis for select using (true);
drop policy if exists editar on pj.diocesis;
create policy editar on pj.diocesis for update using (pj.puede_diocesis(id)) with check (pj.puede_diocesis(id));

drop policy if exists leer on pj.zonas;
create policy leer on pj.zonas for select using (true);
drop policy if exists crear on pj.zonas;
create policy crear on pj.zonas for insert with check (pj.puede_diocesis(diocesis_id));
drop policy if exists editar on pj.zonas;
create policy editar on pj.zonas for update
  using (pj.puede_diocesis(diocesis_id) or pj.tiene_rol('moderador_zonal', id::text))
  with check (pj.puede_diocesis(diocesis_id) or pj.tiene_rol('moderador_zonal', id::text));
drop policy if exists borrar on pj.zonas;
create policy borrar on pj.zonas for delete using (pj.puede_diocesis(diocesis_id));

drop policy if exists leer on pj.parroquias;
create policy leer on pj.parroquias for select using (true);
-- Las parroquias las da de alta A1/A2 (los datos oficiales están publicados); B1 pide una nueva con una solicitud
drop policy if exists crear on pj.parroquias;
create policy crear on pj.parroquias for insert with check (pj.es_admin());
drop policy if exists editar on pj.parroquias;
create policy editar on pj.parroquias for update
  using (pj.puede_diocesis(diocesis_id) or pj.puede_zona(zona_id) or pj.tiene_rol('moderador_parroquial', id::text))
  with check (pj.puede_diocesis(diocesis_id) or pj.puede_zona(zona_id) or pj.tiene_rol('moderador_parroquial', id::text));
drop policy if exists borrar on pj.parroquias;
create policy borrar on pj.parroquias for delete using (pj.es_admin());

-- Personas del equipo: invitan A1, A2, B1 y B2; los usuarios (C) se registran con pj.registrarme()
drop policy if exists leer on pj.personas;
create policy leer on pj.personas for select using (pj.veo_persona(id));
drop policy if exists invitar on pj.personas;
create policy invitar on pj.personas for insert with check (pj.puede_invitar());
drop policy if exists editar on pj.personas;
create policy editar on pj.personas for update
  using (id = pj.yo() or pj.es_admin()) with check (id = pj.yo() or pj.es_admin());
drop policy if exists borrar on pj.personas;
create policy borrar on pj.personas for delete using (pj.es_superadmin());

-- Permisos: cada rango nombra solo al de abajo (ver pj.puede_otorgar)
drop policy if exists leer on pj.permisos;
create policy leer on pj.permisos for select
  using (persona_id = pj.yo() or pj.es_admin() or pj.puede_ambito(diocesis_id, zona_id, parroquia_id));
drop policy if exists otorgar on pj.permisos;
create policy otorgar on pj.permisos for insert
  with check (pj.puede_otorgar(rol, diocesis_id, zona_id, parroquia_id));
drop policy if exists quitar on pj.permisos;
create policy quitar on pj.permisos for delete
  using (pj.puede_otorgar(rol, diocesis_id, zona_id, parroquia_id));

-- Identidades (cédula, fecha de nacimiento): solo la propia persona y A1/A2.
-- Se crean con pj.registrarme() y se verifican con pj.verificar_usuario().
drop policy if exists leer on pj.identidades;
create policy leer on pj.identidades for select using (persona_id = pj.yo() or pj.es_admin());
drop policy if exists corregir on pj.identidades;
create policy corregir on pj.identidades for update using (pj.es_admin()) with check (pj.es_admin());

-- Eventos: el público ve lo publicado; cada uno gestiona su ámbito y los ámbitos de abajo.
-- Borrar de verdad solo A1; los demás (también A2) marcan "eliminado" u "oculto".
drop policy if exists leer on pj.eventos;
create policy leer on pj.eventos for select using (
  (estado = 'publicado' and eliminado is null)
  or pj.puede_ambito(diocesis_id, zona_id, parroquia_id));
drop policy if exists crear on pj.eventos;
create policy crear on pj.eventos for insert
  with check (pj.puede_ambito(diocesis_id, zona_id, parroquia_id));
drop policy if exists editar on pj.eventos;
create policy editar on pj.eventos for update
  using (pj.puede_ambito(diocesis_id, zona_id, parroquia_id))
  with check (pj.puede_ambito(diocesis_id, zona_id, parroquia_id));
drop policy if exists borrar on pj.eventos;
create policy borrar on pj.eventos for delete using (pj.es_superadmin());

-- Bitácora: A1/A2 todo, B1 lo de su diócesis (sin datos personales)
drop policy if exists leer on pj.bitacora;
create policy leer on pj.bitacora for select using (pj.es_admin() or pj.puede_diocesis(diocesis_id));

-- Documentos (escaneos de autorizaciones) ---------------------------------------
-- Los sube un moderador del ámbito de la persona; después solo los ven quien los subió y A1/A2.
create or replace function pj.poner_subido_por() returns trigger
language plpgsql security definer set search_path = pj, public as $$
begin new.subido_por := pj.yo(); new.subido_en := now(); return new; end $$;
create or replace trigger poner_subido_por before insert on pj.documentos
  for each row execute function pj.poner_subido_por();

alter table pj.documentos enable row level security;
drop policy if exists leer on pj.documentos;
create policy leer on pj.documentos for select using (pj.es_admin() or subido_por = pj.yo());
drop policy if exists subir on pj.documentos;
create policy subir on pj.documentos for insert
  with check (persona_id <> pj.yo() and pj.usuario_en_mi_ambito(persona_id));
drop policy if exists borrar on pj.documentos;
create policy borrar on pj.documentos for delete using (pj.es_admin());

-- Formularios de visitantes (D) ---------------------------------------------------
-- Cualquiera (también sin cuenta) envía; nadie de fuera lo puede leer.
-- Lo leen A1/A2 y los moderadores de la diócesis/parroquia elegida; ellos lo marcan atendido.
create or replace function pj.limpiar_formulario() returns trigger
language plpgsql security definer set search_path = pj, public as $$
begin
  if tg_op = 'INSERT' then
    new.enviado := now(); new.atendido_por := null; new.atendido_en := null;
    if new.parroquia_id is not null then
      select diocesis_id into strict new.diocesis_id from pj.parroquias where id = new.parroquia_id;
    end if;
  else
    -- al atender solo cambia el estado; el contenido enviado no se edita
    new := old; new.atendido_por := pj.yo(); new.atendido_en := now();
  end if;
  return new;
end $$;
create or replace trigger limpiar_formulario before insert or update on pj.formularios
  for each row execute function pj.limpiar_formulario();

alter table pj.formularios enable row level security;
drop policy if exists enviar on pj.formularios;
create policy enviar on pj.formularios for insert with check (true);
drop policy if exists leer on pj.formularios;
create policy leer on pj.formularios for select
  using (pj.es_admin() or pj.puede_diocesis(diocesis_id) or pj.puede_parroquia(parroquia_id));
drop policy if exists atender on pj.formularios;
create policy atender on pj.formularios for update
  using (pj.es_admin() or pj.puede_diocesis(diocesis_id) or pj.puede_parroquia(parroquia_id));
drop policy if exists borrar on pj.formularios;
create policy borrar on pj.formularios for delete using (pj.es_admin());

-- Grupos PJ parroquiales -------------------------------------------------------------
create or replace trigger tocar before update on pj.grupos for each row execute function pj.tocar_actualizado();
create or replace trigger anotar after insert or update or delete on pj.grupos for each row execute function pj.anotar();
alter table pj.grupos enable row level security;
drop policy if exists leer on pj.grupos;
create policy leer on pj.grupos for select using (activo or pj.puede_parroquia(parroquia_id));
drop policy if exists crear on pj.grupos;
create policy crear on pj.grupos for insert with check (pj.puede_parroquia(parroquia_id));
drop policy if exists editar on pj.grupos;
create policy editar on pj.grupos for update
  using (pj.puede_parroquia(parroquia_id)) with check (pj.puede_parroquia(parroquia_id));
drop policy if exists borrar on pj.grupos;
create policy borrar on pj.grupos for delete using (pj.puede_diocesis(diocesis_id));

-- Solicitudes a A1/A2 ----------------------------------------------------------------
-- ¿Tengo algún rango B verificado en esta diócesis?
create or replace function pj.soy_equipo_de(d text) returns boolean
language sql stable security definer set search_path = pj, public as $$
  select pj.es_admin() or pj.puede_diocesis(d)
      or exists (select 1 from pj.permisos x where x.persona_id = pj.yo() and x.diocesis_id = d
                 and pj.tiene_rol(x.rol, case x.rol when 'moderador_zonal' then x.zona_id::text
                                                    else x.parroquia_id::text end))
$$;

create or replace function pj.preparar_solicitud() returns trigger
language plpgsql security definer set search_path = pj, public as $$
begin
  if tg_op = 'INSERT' then
    new.autor_id := pj.yo(); new.creada := now(); new.estado := 'pendiente';
    new.respuesta := null; new.respondida_por := null; new.respondida_en := null;
  else
    new.autor_id := old.autor_id; new.creada := old.creada; new.tipo := old.tipo;
    new.texto := old.texto; new.datos := old.datos; new.diocesis_id := old.diocesis_id;
    new.respondida_por := pj.yo(); new.respondida_en := now();
  end if;
  return new;
end $$;
create or replace trigger preparar_solicitud before insert or update on pj.solicitudes
  for each row execute function pj.preparar_solicitud();
create or replace trigger anotar after insert or update or delete on pj.solicitudes for each row execute function pj.anotar();

alter table pj.solicitudes enable row level security;
drop policy if exists enviar on pj.solicitudes;
create policy enviar on pj.solicitudes for insert with check (pj.soy_equipo_de(diocesis_id));
drop policy if exists leer on pj.solicitudes;
create policy leer on pj.solicitudes for select
  using (autor_id = pj.yo() or pj.es_admin() or pj.puede_diocesis(diocesis_id));
drop policy if exists responder on pj.solicitudes;
create policy responder on pj.solicitudes for update using (pj.es_admin()) with check (pj.es_admin());

-- Retos ----------------------------------------------------------------------------
-- Nombre legible de un ámbito, para la firma
create or replace function pj.nombre_ambito(d text, z uuid, p uuid) returns text
language sql stable security definer set search_path = pj, public as $$
  select case when p is not null then (select 'Parroquia ' || nombre || coalesce(' (' || ciudad || ')', '') from pj.parroquias where id = p)
              when z is not null then (select nombre || ' · ' || (select nombre from pj.diocesis where id = zz.diocesis_id) from pj.zonas zz where id = z)
              when d is not null then (select tipo || ' de ' || nombre from pj.diocesis where id = d)
              else 'Pastoral Juvenil Zona Costa' end
$$;

-- Ámbito al que subiría un reto si se aprueba la propuesta
create or replace function pj.destino_reto(r pj.retos, out d text, out z uuid, out p uuid)
language sql stable as $$
  select case when r.propuesto_a in ('zona', 'diocesis') then r.diocesis_id end,
         case when r.propuesto_a = 'zona' then coalesce(r.zona_id, (select zona_id from pj.parroquias where id = r.parroquia_id)) end,
         null::uuid
$$;

-- ¿Puedo aprobar la propuesta de este reto? (quien gestiona el ámbito de destino)
create or replace function pj.puede_aprobar(r pj.retos) returns boolean
language sql stable security definer set search_path = pj, public as $$
  select r.propuesta = 'pendiente' and (select pj.puede_ambito(x.d, x.z, x.p) from pj.destino_reto(r) x)
$$;

-- Sin security definer: así, solo las funciones de abajo (que corren como dueño) cambian la propuesta
create or replace function pj.preparar_reto() returns trigger
language plpgsql set search_path = pj, public as $$
begin
  if tg_op = 'INSERT' then
    new.autor_id := pj.yo(); new.creado := now();
    new.firma := pj.nombre_ambito(new.diocesis_id, new.zona_id, new.parroquia_id);
    new.propuesto_a := null; new.propuesta := null; new.motivo := null; new.decidido_por := null;
  elsif not pj.es_sistema() then
    -- edición normal: la firma, el autor y la propuesta no se tocan a mano
    new.autor_id := old.autor_id; new.creado := old.creado; new.firma := old.firma;
    new.propuesta := old.propuesta; new.propuesto_a := old.propuesto_a;
    new.motivo := old.motivo; new.decidido_por := old.decidido_por;
  end if;
  return new;
end $$;
create or replace trigger completar_ambito before insert or update on pj.retos
  for each row execute function pj.completar_ambito();
create or replace trigger preparar_reto before insert or update on pj.retos
  for each row execute function pj.preparar_reto();
create or replace trigger tocar before update on pj.retos for each row execute function pj.tocar_actualizado();
create or replace trigger anotar after insert or update or delete on pj.retos for each row execute function pj.anotar();

-- Proponer un reto propio al nivel de arriba (zona, diócesis) o a toda la Costa
create or replace function pj.proponer_reto(reto uuid, a text) returns void
language plpgsql security definer set search_path = pj, public as $$
declare r pj.retos;
begin
  select * into r from pj.retos where id = reto;
  if r.id is null or not pj.puede_ambito(r.diocesis_id, r.zona_id, r.parroquia_id) then
    raise exception 'No puedes proponer este reto';
  end if;
  if a not in ('zona', 'diocesis', 'general')
     or (a = 'zona' and r.nivel <> 'parroquia')
     or (a = 'zona' and (select zona_id from pj.parroquias where id = r.parroquia_id) is null)
     or (a = 'diocesis' and r.nivel not in ('parroquia', 'zona'))
     or (a = 'general' and r.nivel = 'general') then
    raise exception 'Solo se puede proponer a un nivel más alto que el actual';
  end if;
  update pj.retos set propuesto_a = a, propuesta = 'pendiente', motivo = null, decidido_por = null where id = reto;
end $$;

-- Aprobar (sube de nivel, conserva la firma) o rechazar con un motivo
create or replace function pj.decidir_reto(reto uuid, aprobar boolean, razon text default null) returns void
language plpgsql security definer set search_path = pj, public as $$
declare r pj.retos; dst record;
begin
  select * into r from pj.retos where id = reto;
  if r.id is null or not pj.puede_aprobar(r) then
    raise exception 'No puedes decidir sobre este reto';
  end if;
  select * into dst from pj.destino_reto(r);
  if aprobar then
    update pj.retos set diocesis_id = dst.d, zona_id = dst.z, parroquia_id = dst.p,
           propuesta = 'aprobada', decidido_por = pj.yo(), motivo = null where id = reto;
  else
    update pj.retos set propuesta = 'rechazada', decidido_por = pj.yo(), motivo = razon where id = reto;
  end if;
end $$;

alter table pj.retos enable row level security;
drop policy if exists leer on pj.retos;
create policy leer on pj.retos for select using (
  estado = 'publicado'
  or pj.puede_ambito(diocesis_id, zona_id, parroquia_id)
  or pj.puede_aprobar(retos));
drop policy if exists crear on pj.retos;
create policy crear on pj.retos for insert with check (pj.puede_ambito(diocesis_id, zona_id, parroquia_id));
drop policy if exists editar on pj.retos;
create policy editar on pj.retos for update
  using (pj.puede_ambito(diocesis_id, zona_id, parroquia_id))
  with check (pj.puede_ambito(diocesis_id, zona_id, parroquia_id));
drop policy if exists borrar on pj.retos;
create policy borrar on pj.retos for delete using (pj.puede_ambito(diocesis_id, zona_id, parroquia_id));

-- Usuarios (C) -----------------------------------------------------------------
-- Registro con cédula. Desde 15 años consiente el propio joven; con menos de 15 hace falta
-- su representante legal (LOPDP art. 21). La cuenta queda "sin verificar" hasta que un
-- moderador de su parroquia o diócesis confirme identidad (y autorización) en persona.

create or replace function pj.registrarme(
  p_nombres text, p_apellidos text, p_cedula text, p_fecha_nacimiento date,
  p_diocesis text, p_parroquia uuid, p_acepto_version text, p_representante jsonb default null
) returns uuid
language plpgsql security definer set search_path = pj, public as $$
declare
  claims  json := nullif(current_setting('request.jwt.claims', true), '')::json;
  cuenta  uuid := coalesce(nullif(current_setting('app.cuenta_id', true), ''), claims ->> 'sub')::uuid;
  correo  text := lower(coalesce(nullif(current_setting('app.email', true), ''), claims ->> 'email'));
  existente pj.personas;
  nueva   uuid;
begin
  if cuenta is null or correo is null then
    raise exception 'Primero hay que iniciar sesión';
  end if;
  if not pj.cedula_valida(p_cedula) then
    raise exception 'La cédula no es válida';
  end if;
  if p_fecha_nacimiento > current_date then
    raise exception 'Fecha de nacimiento no válida';
  end if;
  if coalesce(trim(p_nombres), '') = '' or coalesce(trim(p_apellidos), '') = '' then
    raise exception 'Faltan nombres o apellidos';
  end if;
  if coalesce(p_acepto_version, '') = '' then
    raise exception 'Hay que aceptar el aviso de privacidad';
  end if;
  if pj.edad(p_fecha_nacimiento) < 15 and (
       p_representante is null
       or coalesce(trim(p_representante ->> 'nombres'), '') = ''
       or not pj.cedula_valida(p_representante ->> 'cedula')
       or p_representante ->> 'cedula' = p_cedula) then
    raise exception 'Menores de 15 años necesitan la autorización de su representante legal (nombres y cédula)';
  end if;
  if p_parroquia is not null and (select diocesis_id from pj.parroquias where id = p_parroquia) is distinct from p_diocesis then
    raise exception 'La parroquia no pertenece a esa diócesis';
  end if;

  select * into existente from pj.personas where cuenta_id = cuenta or lower(email) = correo limit 1;
  if existente.id is not null then
    if existente.cuenta_id is not null and existente.cuenta_id <> cuenta then
      raise exception 'Este correo ya está asociado a otra cuenta';
    end if;
    if exists (select 1 from pj.identidades where persona_id = existente.id) then
      raise exception 'Ya estás registrado';
    end if;
    update pj.personas set cuenta_id = cuenta, diocesis_id = p_diocesis, parroquia_id = p_parroquia
     where id = existente.id;
    nueva := existente.id;
  else
    insert into pj.personas (cuenta_id, email, diocesis_id, parroquia_id)
    values (cuenta, correo, p_diocesis, p_parroquia) returning id into nueva;
  end if;

  insert into pj.identidades (persona_id, cedula, nombres, apellidos, fecha_nacimiento, acepto_version, representante)
  values (nueva, p_cedula, trim(p_nombres), trim(p_apellidos), p_fecha_nacimiento, p_acepto_version,
          case when pj.edad(p_fecha_nacimiento) < 15 then p_representante end);
  return nueva;
exception when unique_violation then
  raise exception 'Esta cédula ya tiene una cuenta. Si es un error, contacta a tu parroquia.';
end $$;

-- Un moderador confirma en persona la identidad del joven (y la firma del representante si < 15)
create or replace function pj.verificar_usuario(persona uuid) returns void
language plpgsql security definer set search_path = pj, public as $$
begin
  if pj.yo() is null or persona = pj.yo() or not pj.usuario_en_mi_ambito(persona) then
    raise exception 'No puedes verificar a esta persona';
  end if;
  -- menores de 15: primero hay que subir el escaneo de la autorización firmada
  if exists (select 1 from pj.identidades where persona_id = persona and pj.edad(fecha_nacimiento) < 15)
     and not exists (select 1 from pj.documentos where persona_id = persona and tipo = 'autorizacion_representante') then
    raise exception 'Falta el escaneo de la autorización firmada por el representante legal';
  end if;
  update pj.identidades set verificada_por = pj.yo(), verificada_en = now() where persona_id = persona;
  if not found then raise exception 'Esta persona no tiene identidad registrada'; end if;
end $$;

-- ¿Puede esta persona participar en espacios con otros jóvenes (p. ej. el futuro chat)?
create or replace function pj.puede_participar(persona uuid) returns boolean
language sql stable security definer set search_path = pj, public as $$
  select exists (select 1 from pj.personas p join pj.identidades i on i.persona_id = p.id
                 where p.id = persona and not p.bloqueada and i.verificada_en is not null)
$$;

-- Lo que un moderador ve de los usuarios de su ámbito: nombre, edad y parroquia.
-- Nunca la cédula, la fecha de nacimiento, el email ni los datos del representante.
create or replace view pj.usuarios with (security_barrier) as
  select p.id as persona_id, i.nombres, i.apellidos, pj.edad(i.fecha_nacimiento) as edad,
         pj.edad(i.fecha_nacimiento) < 18 as menor_de_edad,
         p.diocesis_id, p.parroquia_id, i.verificada_en is not null as verificada, p.bloqueada
    from pj.personas p join pj.identidades i on i.persona_id = p.id
   where p.id = pj.yo() or pj.usuario_en_mi_ambito(p.id);

-- Formación (materiales) ---------------------------------------------------------------
-- ¿El punto (d, z, p) está dentro del ámbito (md, mz, mp)?
create or replace function pj.dentro(md text, mz uuid, mp uuid, d text, z uuid, p uuid) returns boolean
language sql stable security definer set search_path = pj, public as $$
  select case when mp is not null then p = mp
              when mz is not null then z = mz or (select zona_id from pj.parroquias where id = p) = mz
              when md is not null then d = md
              else true end
$$;

-- ¿Puedo ver este material como destinatario?
create or replace function pj.veo_material(m pj.materiales) returns boolean
language sql stable security definer set search_path = pj, public as $$
  select m.estado = 'publicado' and (
       'D' = any(m.audiencia)
    or ('C' = any(m.audiencia) and pj.puede_participar(pj.yo())
        and exists (select 1 from pj.personas u where u.id = pj.yo()
                    and pj.dentro(m.diocesis_id, m.zona_id, m.parroquia_id, u.diocesis_id, null, u.parroquia_id)))
    or exists (select 1 from pj.permisos x
               where x.persona_id = pj.yo()
                 and pj.tiene_rol(x.rol, case x.rol when 'moderador_diocesano' then x.diocesis_id
                                                    when 'moderador_zonal' then x.zona_id::text
                                                    when 'moderador_parroquial' then x.parroquia_id::text end)
                 and (case x.rol when 'moderador_diocesano' then 'B1' when 'moderador_zonal' then 'B2'
                                 when 'moderador_parroquial' then 'B3' end) = any(m.audiencia)
                 and pj.dentro(m.diocesis_id, m.zona_id, m.parroquia_id, x.diocesis_id, x.zona_id, x.parroquia_id)))
$$;

-- Siguiente nivel hacia arriba (siempre uno solo): parroquia → zona (o diócesis si no hay zona) → diócesis → general
-- (Lo propuesto por un joven se queda en su parroquia: lo aprueba el moderador parroquial.)
create or replace function pj.nivel_superior(m pj.materiales, out d text, out z uuid, out p uuid)
language sql stable security definer set search_path = pj, public as $$
  select case when m.de_joven then m.diocesis_id
              when m.parroquia_id is not null or m.zona_id is not null then m.diocesis_id end,
         case when m.de_joven then m.zona_id
              when m.parroquia_id is not null then (select zona_id from pj.parroquias where id = m.parroquia_id) end,
         case when m.de_joven then m.parroquia_id end
$$;

create or replace function pj.preparar_material() returns trigger
language plpgsql set search_path = pj, public as $$
begin
  -- etiquetas: minúsculas, sin espacios sobrantes ni repetidas, máximo 30 caracteres
  new.etiquetas := coalesce((select array_agg(distinct t order by t) from (
                     select left(lower(trim(both ' #' from e)), 30) as t from unnest(new.etiquetas) e) x where t <> ''), '{}');
  -- el tipo general se deduce de la etiqueta automática
  new.tipo := case pj.etiqueta_auto(new.url, new.formato, new.archivo is not null) when 'youtube' then 'video' when 'spotify' then 'audio' when 'mp3' then 'audio'
                when 'pdf' then 'pdf' when 'imagen' then 'imagen' when 'audio' then 'audio' when 'video' then 'video'
                when 'documento' then 'documento' else 'enlace' end;
  if tg_op = 'INSERT' then
    new.autor_id := pj.yo(); new.creado := now();
    new.firma := pj.nombre_ambito(new.diocesis_id, new.zona_id, new.parroquia_id);
    new.propuesta := null; new.motivo := null; new.decidido_por := null; new.audiencia_pedida := null;
    -- un joven (C) no publica: su material queda pendiente hasta que el moderador parroquial lo apruebe
    new.de_joven := not pj.es_sistema() and not pj.puede_ambito(new.diocesis_id, new.zona_id, new.parroquia_id);
    if new.de_joven then
      new.estado := 'borrador'; new.propuesta := 'pendiente';
      new.firma := 'Propuesto por jóvenes de ' || new.firma;
    end if;
  elsif not pj.es_sistema() then
    new.autor_id := old.autor_id; new.creado := old.creado; new.firma := old.firma; new.de_joven := old.de_joven;
    new.propuesta := old.propuesta; new.motivo := old.motivo; new.decidido_por := old.decidido_por;
    new.audiencia_pedida := old.audiencia_pedida;
  end if;
  return new;
end $$;
create or replace trigger completar_ambito before insert or update on pj.materiales
  for each row execute function pj.completar_ambito();
create or replace trigger preparar_material before insert or update on pj.materiales
  for each row execute function pj.preparar_material();
create or replace trigger tocar before update on pj.materiales for each row execute function pj.tocar_actualizado();
create or replace trigger anotar after insert or update or delete on pj.materiales for each row execute function pj.anotar();

-- Proponer al nivel inmediatamente superior (nunca saltando niveles)
-- pedir: rangos del nivel de arriba que se quieren añadir a la audiencia (p. ej. un zonal pide 'B1')
create or replace function pj.proponer_material(material uuid, pedir text[] default null) returns void
language plpgsql security definer set search_path = pj, public as $$
declare m pj.materiales;
begin
  select * into m from pj.materiales where id = material;
  if m.id is null or not pj.puede_ambito(m.diocesis_id, m.zona_id, m.parroquia_id) then
    raise exception 'No puedes proponer este material';
  end if;
  if m.nivel = 'general' then raise exception 'Este material ya es general'; end if;
  if m.propuesta = 'pendiente' then raise exception 'Ya está propuesto'; end if;
  -- solo se puede pedir el rango inmediatamente superior al ámbito
  if pedir is not null and not pedir <@ (case m.nivel when 'parroquia' then array['B2', 'B1'] when 'zona' then array['B1']
                                                     else array[]::text[] end)
     or (m.nivel = 'parroquia' and pedir is not null and 'B1' = any(pedir)
         and (select zona_id from pj.parroquias where id = m.parroquia_id) is not null) then
    raise exception 'Solo se puede pedir el nivel inmediatamente superior';
  end if;
  update pj.materiales set propuesta = 'pendiente', motivo = null, decidido_por = null, audiencia_pedida = pedir
   where id = material;
end $$;

create or replace function pj.puede_aprobar_material(m pj.materiales) returns boolean
language sql stable security definer set search_path = pj, public as $$
  select m.propuesta = 'pendiente' and (select pj.puede_ambito(x.d, x.z, x.p) from pj.nivel_superior(m) x)
$$;

-- Aprobar: sube un nivel (la firma se conserva); quien aprueba puede luego ampliar la audiencia
create or replace function pj.decidir_material(material uuid, aprobar boolean, razon text default null) returns void
language plpgsql security definer set search_path = pj, public as $$
declare m pj.materiales; dst record;
begin
  select * into m from pj.materiales where id = material;
  if m.id is null or not pj.puede_aprobar_material(m) then
    raise exception 'No puedes decidir sobre este material';
  end if;
  select * into dst from pj.nivel_superior(m);
  if aprobar then
    update pj.materiales set diocesis_id = dst.d, zona_id = dst.z, parroquia_id = dst.p,
           audiencia = (select array_agg(distinct a order by a) from unnest(audiencia || coalesce(audiencia_pedida, '{}')) a),
           audiencia_pedida = null,
           estado = case when de_joven then 'publicado'::pj.estado else estado end,
           propuesta = 'aprobada', decidido_por = pj.yo(), motivo = null where id = material;
  else
    update pj.materiales set propuesta = 'rechazada', decidido_por = pj.yo(), motivo = razon where id = material;
  end if;
end $$;

alter table pj.materiales enable row level security;
drop policy if exists leer on pj.materiales;
create policy leer on pj.materiales for select using (
  pj.es_admin() or pj.veo_material(materiales) or autor_id = pj.yo()
  or pj.puede_ambito(diocesis_id, zona_id, parroquia_id) or pj.puede_aprobar_material(materiales));
drop policy if exists crear on pj.materiales;
create policy crear on pj.materiales for insert with check (
  pj.puede_ambito(diocesis_id, zona_id, parroquia_id)
  -- un joven verificado propone a los jóvenes de su propia parroquia
  or (pj.puede_participar(pj.yo()) and audiencia <@ array['C']
      and parroquia_id = (select parroquia_id from pj.personas where id = pj.yo())));
drop policy if exists editar on pj.materiales;
create policy editar on pj.materiales for update
  using (pj.puede_ambito(diocesis_id, zona_id, parroquia_id))
  with check (pj.puede_ambito(diocesis_id, zona_id, parroquia_id));
drop policy if exists borrar on pj.materiales;
create policy borrar on pj.materiales for delete using (pj.puede_ambito(diocesis_id, zona_id, parroquia_id));

-- Mensajes internos ----------------------------------------------------------------

-- ¿Puedo abrir una conversación con este equipo? (máximo dos niveles hacia arriba)
create or replace function pj.puedo_escribir_a(para text, d text, z uuid, p uuid) returns boolean
language sql stable security definer set search_path = pj, public as $$
  with yo as (select u.parroquia_id as mi_par, x.zona_id as mi_zona, x.diocesis_id as mi_dio
                from pj.personas u left join pj.parroquias x on x.id = u.parroquia_id
               where u.id = pj.yo()),
       rol as (select x.rol, x.diocesis_id, x.zona_id, x.parroquia_id,
                      coalesce(x.zona_id, (select zona_id from pj.parroquias where id = x.parroquia_id)) as zona_de
                 from pj.permisos x
                where x.persona_id = pj.yo()
                  and pj.tiene_rol(x.rol, case x.rol when 'moderador_diocesano' then x.diocesis_id
                                                     when 'moderador_zonal' then x.zona_id::text
                                                     when 'moderador_parroquial' then x.parroquia_id::text end))
  select case para
    when 'B3' then pj.puede_parroquia(p)                                    -- equipo o superiores
                or (pj.puede_participar(pj.yo()) and (select mi_par from yo) = p)  -- joven de esa parroquia
    when 'B2' then pj.puede_zona(z)
                or (pj.puede_participar(pj.yo()) and (select mi_zona from yo) = z)
                or exists (select 1 from rol where rol = 'moderador_parroquial' and zona_de = z)
    when 'B1' then pj.puede_diocesis(d)
                or exists (select 1 from rol where rol in ('moderador_parroquial', 'moderador_zonal') and diocesis_id = d)
    when 'A'  then pj.es_admin()
                or exists (select 1 from rol where rol in ('moderador_zonal', 'moderador_diocesano'))
    else false end
$$;

create or replace function pj.veo_conversacion(c pj.conversaciones) returns boolean
language sql stable security definer set search_path = pj, public as $$
  select c.autor_id = pj.yo() or pj.puede_ambito(c.diocesis_id, c.zona_id, c.parroquia_id)
$$;

create or replace function pj.preparar_conversacion() returns trigger
language plpgsql security definer set search_path = pj, public as $$
declare yo uuid := pj.yo(); joven boolean; menor boolean;
begin
  if tg_op = 'INSERT' then
    -- completar el ámbito hacia arriba (sin bajar del nivel del equipo)
    if new.parroquia_id is not null then
      select diocesis_id, zona_id into strict new.diocesis_id, new.zona_id from pj.parroquias where id = new.parroquia_id;
    elsif new.zona_id is not null then
      select diocesis_id into strict new.diocesis_id from pj.zonas where id = new.zona_id;
    end if;
    if not pj.puedo_escribir_a(new.para, new.diocesis_id, new.zona_id, new.parroquia_id) then
      raise exception 'Solo puedes escribir a tu equipo o hasta dos niveles más arriba';
    end if;
    joven := not exists (select 1 from pj.permisos where persona_id = yo);
    select pj.edad(i.fecha_nacimiento) < 18 into menor from pj.identidades i where i.persona_id = yo;
    new.autor_id := yo; new.creada := now(); new.estado := 'abierta';
    new.de_joven := joven; new.de_menor := joven and coalesce(menor, true);
    new.firma := case when joven then (select 'Joven de ' || pj.nombre_ambito(null, null, parroquia_id) from pj.personas where id = yo)
                      else (select nombre from pj.personas where id = yo) end;
  else
    -- solo se puede cerrar o reabrir, y solo el equipo destinatario (o superiores)
    if (new.asunto, new.para, new.diocesis_id, new.zona_id, new.parroquia_id, new.de_joven, new.de_menor, new.firma, new.autor_id, new.creada)
       is distinct from (old.asunto, old.para, old.diocesis_id, old.zona_id, old.parroquia_id, old.de_joven, old.de_menor, old.firma, old.autor_id, old.creada) then
      raise exception 'Una conversación no se modifica; solo se cierra o se reabre';
    end if;
  end if;
  return new;
end $$;
create or replace trigger preparar_conversacion before insert or update on pj.conversaciones
  for each row execute function pj.preparar_conversacion();
create or replace trigger anotar after insert or update on pj.conversaciones for each row execute function pj.anotar();

create or replace function pj.preparar_mensaje() returns trigger
language plpgsql security definer set search_path = pj, public as $$
declare c pj.conversaciones; yo uuid := pj.yo();
begin
  select * into c from pj.conversaciones where id = new.conversacion_id;
  if c.id is null or not pj.veo_conversacion(c) then
    raise exception 'No participas en esta conversación';
  end if;
  if c.estado = 'cerrada' then raise exception 'La conversación está cerrada'; end if;
  new.autor_id := yo; new.creado := now(); new.insignia := pj.insignia(yo);
  new.autor_nombre := coalesce((select nombre from pj.personas where id = yo and exists (select 1 from pj.permisos where persona_id = yo)),
                               (select nombres from pj.identidades where persona_id = yo),
                               (select nombre from pj.personas where id = yo));
  update pj.conversaciones set actualizado = now() where id = c.id;
  return new;
end $$;
create or replace trigger preparar_mensaje before insert on pj.mensajes
  for each row execute function pj.preparar_mensaje();

alter table pj.conversaciones enable row level security;
alter table pj.mensajes enable row level security;
drop policy if exists leer on pj.conversaciones;
create policy leer on pj.conversaciones for select using (pj.veo_conversacion(conversaciones));
drop policy if exists abrir on pj.conversaciones;
create policy abrir on pj.conversaciones for insert with check (true);  -- lo decide preparar_conversacion
drop policy if exists cerrar on pj.conversaciones;
create policy cerrar on pj.conversaciones for update
  using (pj.puede_ambito(diocesis_id, zona_id, parroquia_id)) with check (true);
drop policy if exists leer on pj.mensajes;
create policy leer on pj.mensajes for select
  using (exists (select 1 from pj.conversaciones c where c.id = conversacion_id and pj.veo_conversacion(c)));
drop policy if exists escribir on pj.mensajes;
create policy escribir on pj.mensajes for insert with check (true);       -- lo decide preparar_mensaje

-- ¡Spontana! y comentarios -------------------------------------------------------------

-- Cuántos mensajes seguidos se pueden enviar en un minuto si nadie responde
create or replace function pj.limite_seguidos() returns int language sql immutable as $$ select 5 $$;
-- Y como máximo por minuto en total
create or replace function pj.limite_minuto() returns int language sql immutable as $$ select 10 $$;

-- Insignia de moderador junto al nombre: A (administración), MD, MZ, MP (el cargo más alto)
create or replace function pj.insignia(persona uuid) returns text
language sql stable security definer set search_path = pj, public as $$
  select case min(case x.rol when 'superadmin' then 1 when 'admin' then 1 when 'moderador_diocesano' then 2
                             when 'moderador_zonal' then 3 else 4 end)
           when 1 then 'A' when 2 then 'MD' when 3 then 'MZ' when 4 then 'MP' end
    from pj.permisos x where x.persona_id = persona
$$;

-- Nombre público. Adultos: "Nombre Apellido – Parroquia – Diócesis".
-- Menores de 18: "Nombre A. – Parroquia – Diócesis". Moderadores: nombre y lugar, con su insignia aparte.
create or replace function pj.firma_publica(persona uuid) returns text
language sql stable security definer set search_path = pj, public as $$
  select coalesce(
    (select p.nombre || ' – ' || pj.nombre_ambito(x.diocesis_id, x.zona_id, x.parroquia_id)
       from pj.personas p join pj.permisos x on x.persona_id = p.id
      where p.id = persona and p.nombre is not null
      order by x.rol limit 1),
    (select i.nombres || ' ' || case when pj.edad(i.fecha_nacimiento) < 18
                                     then left(i.apellidos, 1) || '.' else i.apellidos end
            || coalesce(' – ' || x.nombre, '') || coalesce(' – ' || d.nombre, '')
       from pj.personas p join pj.identidades i on i.persona_id = p.id
       left join pj.parroquias x on x.id = p.parroquia_id
       left join pj.diocesis d on d.id = coalesce(x.diocesis_id, p.diocesis_id)
      where p.id = persona))
$$;

-- ¿Puedo estar en esta sala? El chat de todos: cualquier persona verificada.
-- Una sala de equipo: los moderadores cuyo cargo está dentro de su ámbito, superiores y A1/A2.
create or replace function pj.en_sala(s pj.salas) returns boolean
language sql stable security definer set search_path = pj, public as $$
  select pj.es_admin() or pj.puede_ambito(s.diocesis_id, s.zona_id, s.parroquia_id)
    or (pj.puede_participar(pj.yo()) and (
         (not s.solo_equipo and exists (select 1 from pj.personas u left join pj.parroquias x on x.id = u.parroquia_id
                  where u.id = pj.yo()
                    and pj.dentro(s.diocesis_id, s.zona_id, s.parroquia_id,
                                  coalesce(x.diocesis_id, u.diocesis_id), x.zona_id, u.parroquia_id)))
      or exists (select 1 from pj.permisos x left join pj.parroquias y on y.id = x.parroquia_id
                  where x.persona_id = pj.yo()
                    and pj.dentro(s.diocesis_id, s.zona_id, s.parroquia_id,
                                  x.diocesis_id, coalesce(x.zona_id, y.zona_id), x.parroquia_id))))
$$;

-- Texto normalizado para comparar: minúsculas, sin tildes, sin trucos tipo "p3rr0"
create or replace function pj.normalizar(t text) returns text language sql immutable as $$
  select translate(lower(t), 'áéíóúüàèìòù0134@$5', 'aeiouuaeiouoieaass')
$$;

-- 'bloquear', 'revisar' o null según las palabras activas (de toda la Costa y de la diócesis)
create or replace function pj.revisar_texto(t text, d text) returns text
language sql stable security definer set search_path = pj, public as $$
  select case when bool_or(accion = 'bloquear') then 'bloquear' when count(*) > 0 then 'revisar' end
    from pj.palabras
   where activa and (diocesis_id is null or diocesis_id = d)
     and pj.normalizar(t) ~ ('(^|[^a-z0-9ñ])'
           || regexp_replace(pj.normalizar(palabra), '([.*+?^${}()|\[\]\\])', '\\\1', 'g')
           || '($|[^a-z0-9ñ])')
$$;

create or replace function pj.preparar_publicacion() returns trigger
language plpgsql security definer set search_path = pj, public as $$
declare yo uuid := pj.yo(); s pj.salas; m pj.materiales; d text; filtro text;
        ultimo_otro timestamptz; seguidos int; en_minuto int;
begin
  if tg_op = 'UPDATE' then
    -- solo se oculta o se muestra (el equipo); el texto y el autor no cambian
    -- me_gusta / no_me_gusta los cambia solo pj.contar_reacciones (sin permiso de columna para la web)
    if to_jsonb(new) - array['oculto', 'en_revision', 'oculto_por', 'motivo', 'me_gusta', 'no_me_gusta']
       is distinct from to_jsonb(old) - array['oculto', 'en_revision', 'oculto_por', 'motivo', 'me_gusta', 'no_me_gusta'] then
      raise exception 'Lo publicado no se edita; solo se oculta o se muestra';
    end if;
    if new.oculto is distinct from old.oculto then
      new.oculto_por := case when new.motivo = 'Reportado por 3 personas' then null else yo end;
      if not new.oculto then new.en_revision := false; new.motivo := null; end if;
    end if;
    return new;
  end if;

  if yo is null or not (pj.puede_participar(yo) or pj.es_admin()) then
    raise exception 'Para escribir necesitas una cuenta verificada';
  end if;
  if tg_table_name = 'chat' then
    -- sin sala indicada, va al chat de todos (¡Spontana!)
    if new.sala_id is null then
      select id into new.sala_id from pj.salas where not solo_equipo;
    end if;
    select * into s from pj.salas where id = new.sala_id;
    if s.id is null or not pj.en_sala(s) then raise exception 'No estás en esta sala'; end if;
    if not s.abierta then raise exception 'La sala está cerrada'; end if;
    -- palabras de toda la Costa y de la diócesis de quien escribe
    d := coalesce(s.diocesis_id, (select coalesce(x.diocesis_id, u.diocesis_id) from pj.personas u
                                    left join pj.parroquias x on x.id = u.parroquia_id where u.id = yo));
    -- antispam: mensajes seguidos sin que nadie responda, y total por minuto
    select max(creado) into ultimo_otro from pj.chat where sala_id = s.id and autor_id <> yo;
    select count(*) into seguidos from pj.chat
     where sala_id = s.id and autor_id = yo and creado > greatest(now() - interval '1 minute', coalesce(ultimo_otro, '-infinity'));
    select count(*) into en_minuto from pj.chat where autor_id = yo and creado > now() - interval '1 minute';
  else
    select * into m from pj.materiales where id = new.material_id;
    if m.id is null or not (pj.veo_material(m) or pj.puede_ambito(m.diocesis_id, m.zona_id, m.parroquia_id) or pj.es_admin()) then
      raise exception 'No puedes comentar este material';
    end if;
    d := m.diocesis_id;
    seguidos := 0;
    select count(*) into en_minuto from pj.comentarios where autor_id = yo and creado > now() - interval '1 minute';
  end if;
  if seguidos >= pj.limite_seguidos() then
    raise exception 'Espera un momento: ya enviaste % mensajes seguidos. Cuando alguien responda podrás seguir.', seguidos;
  end if;
  if en_minuto >= pj.limite_minuto() then
    raise exception 'Demasiados mensajes en un minuto. Espera un poco.';
  end if;
  -- nada de pasar a privado: sin teléfonos en el chat de todos ni en comentarios; menores, sin enlaces
  if (tg_table_name = 'comentarios' or not s.solo_equipo) then
    if new.texto ~ '(\d[\s.-]?){7,}' then
      raise exception 'Por seguridad no se comparten números de teléfono aquí';
    end if;
    if new.texto ~* '(https?://|www\.|\m[a-z0-9-]+\.(com|ec|net|org|me|ly)\M)'
       and (select pj.edad(fecha_nacimiento) < 18 from pj.identidades where persona_id = yo) then
      raise exception 'Por seguridad los menores de edad no comparten enlaces aquí';
    end if;
  end if;
  -- salas de equipo: enlaces (Zoom, YouTube…) solo desde la zona hacia arriba; quedan registrados
  if tg_table_name = 'chat' and s.solo_equipo and s.parroquia_id is not null
     and new.texto ~* '(https?://|www\.)' then
    raise exception 'Los enlaces se comparten en las salas de zona, diócesis o Costa, no en las de parroquia';
  end if;
  filtro := pj.revisar_texto(new.texto, d);
  if filtro = 'bloquear' then
    raise exception 'Tu mensaje tiene palabras que no se permiten aquí';
  end if;
  new.autor_id := yo; new.firma := pj.firma_publica(yo); new.insignia := pj.insignia(yo); new.creado := clock_timestamp();
  new.oculto := coalesce(filtro = 'revisar', false); new.en_revision := new.oculto;
  new.oculto_por := null; new.me_gusta := 0; new.no_me_gusta := 0; new.motivo := case when filtro = 'revisar' then 'Palabra a revisar' end;
  return new;
end $$;
create or replace trigger preparar before insert or update on pj.chat
  for each row execute function pj.preparar_publicacion();
create or replace trigger preparar before insert or update on pj.comentarios
  for each row execute function pj.preparar_publicacion();
-- en la bitácora queda quién oculta o muestra; no cada 👍
create or replace trigger anotar after update on pj.chat for each row
  when (old.oculto is distinct from new.oculto or old.en_revision is distinct from new.en_revision)
  execute function pj.anotar();
create or replace trigger anotar after update on pj.comentarios for each row
  when (old.oculto is distinct from new.oculto or old.en_revision is distinct from new.en_revision)
  execute function pj.anotar();

create or replace function pj.preparar_sala() returns trigger
language plpgsql security definer set search_path = pj, public as $$
begin
  if new.parroquia_id is not null then
    select diocesis_id, zona_id into strict new.diocesis_id, new.zona_id from pj.parroquias where id = new.parroquia_id;
  elsif new.zona_id is not null then
    select diocesis_id into strict new.diocesis_id from pj.zonas where id = new.zona_id;
  end if;
  if tg_op = 'INSERT' then new.creada_por := pj.yo(); new.creada := now();
  elsif (new.diocesis_id, new.zona_id, new.parroquia_id) is distinct from (old.diocesis_id, old.zona_id, old.parroquia_id) then
    raise exception 'Una sala no cambia de lugar';
  end if;
  return new;
end $$;
create or replace trigger preparar before insert or update on pj.salas
  for each row execute function pj.preparar_sala();

-- Equipo que modera un mensaje o comentario
-- Un solo chat para toda la Costa: A1/A2 moderan todo; cada moderador, a las personas de su territorio
create or replace function pj.modero_chat(c pj.chat) returns boolean
language sql stable security definer set search_path = pj, public as $$
  select exists (select 1 from pj.salas s where s.id = c.sala_id and pj.puede_ambito(s.diocesis_id, s.zona_id, s.parroquia_id))
      or (c.autor_id <> pj.yo() and exists (select 1 from pj.permisos x where x.persona_id = pj.yo()) and pj.usuario_en_mi_ambito(c.autor_id))
$$;
create or replace function pj.modero_comentario(c pj.comentarios) returns boolean
language sql stable security definer set search_path = pj, public as $$
  select exists (select 1 from pj.materiales m where m.id = c.material_id and pj.puede_ambito(m.diocesis_id, m.zona_id, m.parroquia_id))
$$;

create or replace function pj.preparar_reporte() returns trigger
language plpgsql security definer set search_path = pj, public as $$
declare n int;
begin
  if tg_op = 'INSERT' then
    if new.chat_id is not null and not exists (select 1 from pj.chat c join pj.salas s on s.id = c.sala_id
                                               where c.id = new.chat_id and not c.oculto and pj.en_sala(s)) then
      raise exception 'No ves este mensaje';
    end if;
    if new.comentario_id is not null and not exists (select 1 from pj.comentarios c join pj.materiales m on m.id = c.material_id
                                                     where c.id = new.comentario_id and not c.oculto
                                                       and (pj.veo_material(m) or pj.puede_ambito(m.diocesis_id, m.zona_id, m.parroquia_id))) then
      raise exception 'No ves este comentario';
    end if;
    new.autor_id := pj.yo(); new.creado := now(); new.resuelto_por := null; new.resuelto_en := null;
    if new.autor_id is null then raise exception 'Para reportar necesitas una cuenta'; end if;
    -- 👎 reemplaza al 👍 de la misma persona
    delete from pj.me_gusta where persona_id = new.autor_id
      and (chat_id = new.chat_id or comentario_id = new.comentario_id);
  else
    if (new.chat_id, new.comentario_id, new.autor_id, new.motivo) is distinct from (old.chat_id, old.comentario_id, old.autor_id, old.motivo) then
      raise exception 'Un reporte no se modifica; solo se marca como resuelto';
    end if;
    new.resuelto_por := pj.yo(); new.resuelto_en := now();
  end if;
  return new;
end $$;
create or replace trigger preparar before insert or update on pj.reportes
  for each row execute function pj.preparar_reporte();

-- Con 3 reportes distintos, el mensaje se oculta solo hasta que un moderador lo revise
create or replace function pj.ocultar_reportado() returns trigger
language plpgsql security definer set search_path = pj, public as $$
begin
  if new.chat_id is not null and (select count(*) from pj.reportes where chat_id = new.chat_id and resuelto_en is null) >= 3 then
    update pj.chat set oculto = true, en_revision = true, motivo = 'Reportado por 3 personas' where id = new.chat_id;
  elsif new.comentario_id is not null and (select count(*) from pj.reportes where comentario_id = new.comentario_id and resuelto_en is null) >= 3 then
    update pj.comentarios set oculto = true, en_revision = true, motivo = 'Reportado por 3 personas' where id = new.comentario_id;
  end if;
  return null;
end $$;
create or replace trigger ocultar_reportado after insert on pj.reportes
  for each row execute function pj.ocultar_reportado();

-- 👍 ---------------------------------------------------------------------------------
create or replace function pj.preparar_me_gusta() returns trigger
language plpgsql security definer set search_path = pj, public as $$
begin
  new.persona_id := pj.yo(); new.creado := now();
  if new.persona_id is null then raise exception 'Para dar 👍 necesitas una cuenta'; end if;
  if new.chat_id is not null and not exists (select 1 from pj.chat c join pj.salas s on s.id = c.sala_id
                                             where c.id = new.chat_id and not c.oculto and pj.en_sala(s)) then
    raise exception 'No ves este mensaje';
  end if;
  if new.comentario_id is not null and not exists (select 1 from pj.comentarios c join pj.materiales m on m.id = c.material_id
                                                   where c.id = new.comentario_id and not c.oculto
                                                     and (pj.veo_material(m) or pj.puede_ambito(m.diocesis_id, m.zona_id, m.parroquia_id))) then
    raise exception 'No ves este comentario';
  end if;
  if exists (select 1 from pj.chat where id = new.chat_id and autor_id = new.persona_id)
     or exists (select 1 from pj.comentarios where id = new.comentario_id and autor_id = new.persona_id) then
    raise exception 'No puedes dar 👍 a lo tuyo';
  end if;
  if exists (select 1 from pj.reportes r where r.autor_id = new.persona_id and r.resuelto_en is null
             and (r.chat_id = new.chat_id or r.comentario_id = new.comentario_id)) then
    raise exception 'Ya le diste 👎 a este mensaje';
  end if;
  return new;
end $$;
create or replace trigger preparar before insert on pj.me_gusta
  for each row execute function pj.preparar_me_gusta();

-- Los contadores del mensaje: 👍 = filas de me_gusta; 👎 = reportes sin resolver
create or replace function pj.contar_reacciones() returns trigger
language plpgsql security definer set search_path = pj, public as $$
declare r record;
begin
  r := coalesce(new, old);
  if r.chat_id is not null then
    update pj.chat set
      me_gusta    = (select count(*) from pj.me_gusta where chat_id = r.chat_id),
      no_me_gusta = (select count(*) from pj.reportes where chat_id = r.chat_id and resuelto_en is null)
    where id = r.chat_id;
  else
    update pj.comentarios set
      me_gusta    = (select count(*) from pj.me_gusta where comentario_id = r.comentario_id),
      no_me_gusta = (select count(*) from pj.reportes where comentario_id = r.comentario_id and resuelto_en is null)
    where id = r.comentario_id;
  end if;
  return null;
end $$;
create or replace trigger contar after insert or delete on pj.me_gusta
  for each row execute function pj.contar_reacciones();
create or replace trigger contar after insert or update on pj.reportes
  for each row execute function pj.contar_reacciones();

create or replace function pj.preparar_palabra() returns trigger
language plpgsql security definer set search_path = pj, public as $$
begin
  new.palabra := lower(trim(new.palabra));
  if tg_op = 'INSERT' then new.creada_por := pj.yo(); new.creada := now(); end if;
  return new;
end $$;
create or replace trigger preparar before insert or update on pj.palabras
  for each row execute function pj.preparar_palabra();
create or replace trigger anotar after insert or update or delete on pj.palabras for each row execute function pj.anotar();

alter table pj.salas       enable row level security;
alter table pj.chat        enable row level security;
alter table pj.comentarios enable row level security;
alter table pj.palabras    enable row level security;
alter table pj.reportes    enable row level security;
alter table pj.me_gusta    enable row level security;

-- cada uno ve y quita solo sus 👍; los demás ven el número en el mensaje
drop policy if exists mios on pj.me_gusta;
create policy mios on pj.me_gusta for select using (persona_id = pj.yo());
drop policy if exists dar on pj.me_gusta;
create policy dar on pj.me_gusta for insert with check (true);   -- lo decide preparar_me_gusta
drop policy if exists quitar on pj.me_gusta;
create policy quitar on pj.me_gusta for delete using (persona_id = pj.yo());

drop policy if exists leer on pj.salas;
create policy leer on pj.salas for select using (pj.en_sala(salas));
drop policy if exists crear on pj.salas;
-- salas de equipo: las abre el equipo de ese ámbito; el chat de los jóvenes no se duplica
create policy crear on pj.salas for insert with check (solo_equipo and pj.puede_ambito(diocesis_id, zona_id, parroquia_id));
drop policy if exists editar on pj.salas;
create policy editar on pj.salas for update using (pj.puede_ambito(diocesis_id, zona_id, parroquia_id))
  with check (pj.puede_ambito(diocesis_id, zona_id, parroquia_id));

drop policy if exists leer on pj.chat;
create policy leer on pj.chat for select using (
  exists (select 1 from pj.salas s where s.id = sala_id and pj.en_sala(s))
  and (not oculto or autor_id = pj.yo() or pj.modero_chat(chat)));
drop policy if exists escribir on pj.chat;
create policy escribir on pj.chat for insert with check (true);   -- lo decide preparar_publicacion
drop policy if exists moderar on pj.chat;
create policy moderar on pj.chat for update using (pj.modero_chat(chat)) with check (pj.modero_chat(chat));

drop policy if exists leer on pj.comentarios;
create policy leer on pj.comentarios for select using (
  exists (select 1 from pj.materiales m where m.id = material_id
          and (pj.veo_material(m) or pj.puede_ambito(m.diocesis_id, m.zona_id, m.parroquia_id) or pj.es_admin()))
  and (not oculto or autor_id = pj.yo() or pj.modero_comentario(comentarios)));
drop policy if exists escribir on pj.comentarios;
create policy escribir on pj.comentarios for insert with check (true);
drop policy if exists moderar on pj.comentarios;
create policy moderar on pj.comentarios for update using (pj.modero_comentario(comentarios)) with check (pj.modero_comentario(comentarios));

-- la lista de palabras la ven los moderadores; la cambian solo A1/A2 (decisión de la PJ Costa)
drop policy if exists leer on pj.palabras;
create policy leer on pj.palabras for select using (pj.es_admin() or pj.soy_equipo_de(coalesce(diocesis_id,
  (select x.diocesis_id from pj.permisos x where x.persona_id = pj.yo() and x.diocesis_id is not null limit 1))));
drop policy if exists crear on pj.palabras;
create policy crear on pj.palabras for insert with check (pj.es_admin());
drop policy if exists editar on pj.palabras;
create policy editar on pj.palabras for update
  using (pj.es_admin()) with check (pj.es_admin());

drop policy if exists leer on pj.reportes;
create policy leer on pj.reportes for select using (
  autor_id = pj.yo()
  or exists (select 1 from pj.chat c where c.id = chat_id and pj.modero_chat(c))
  or exists (select 1 from pj.comentarios c where c.id = comentario_id and pj.modero_comentario(c)));
drop policy if exists reportar on pj.reportes;
create policy reportar on pj.reportes for insert with check (true);
drop policy if exists resolver on pj.reportes;
create policy resolver on pj.reportes for update using (
  exists (select 1 from pj.chat c where c.id = chat_id and pj.modero_chat(c))
  or exists (select 1 from pj.comentarios c where c.id = comentario_id and pj.modero_comentario(c))) with check (true);

-- Retos aceptados y logrados -----------------------------------------------------------
create or replace function pj.preparar_reto_hecho() returns trigger
language plpgsql security definer set search_path = pj, public as $$
begin
  if tg_op = 'INSERT' then
    if pj.yo() is null then raise exception 'Para aceptar un reto necesitas una cuenta'; end if;
    if not exists (select 1 from pj.retos where id = new.reto_id and estado = 'publicado') then
      raise exception 'Este reto no está publicado';
    end if;
    new.persona_id := pj.yo(); new.aceptado := now(); new.logrado := null; new.marcado := null;
  else
    if (new.reto_id, new.persona_id, new.aceptado) is distinct from (old.reto_id, old.persona_id, old.aceptado) then
      raise exception 'Solo puedes marcar si lo lograste';
    end if;
    new.marcado := case when new.logrado is null then null else now() end;
  end if;
  return new;
end $$;
create or replace trigger preparar before insert or update on pj.retos_hechos
  for each row execute function pj.preparar_reto_hecho();

alter table pj.retos_hechos enable row level security;
drop policy if exists mios on pj.retos_hechos;
create policy mios on pj.retos_hechos for all using (persona_id = pj.yo()) with check (persona_id = pj.yo());

-- Cuántos aceptaron y lograron un reto. Para todos: el total (sin nombres).
create or replace function pj.total_reto(reto uuid, out aceptaron int, out lograron int)
language sql stable security definer set search_path = pj, public as $$
  select count(*)::int, (count(*) filter (where h.logrado))::int
    from pj.retos_hechos h join pj.retos r on r.id = h.reto_id
   where h.reto_id = reto and r.estado = 'publicado'
$$;

-- Para el equipo: cuántos de SU territorio (A1/A2: todos), y cuántos dijeron que esta vez no.
create or replace function pj.resumen_reto(reto uuid, out aceptaron int, out lograron int, out no_lograron int, out en_camino int)
language sql stable security definer set search_path = pj, public as $$
  select count(*)::int, (count(*) filter (where h.logrado))::int,
         (count(*) filter (where h.logrado = false))::int, (count(*) filter (where h.logrado is null))::int
    from pj.retos_hechos h
   where h.reto_id = reto
     and exists (select 1 from pj.permisos x where x.persona_id = pj.yo())
     and (pj.es_admin() or exists (select 1 from pj.personas u where u.id = h.persona_id
                                    and (pj.puede_diocesis(u.diocesis_id) or pj.puede_parroquia(u.parroquia_id))))
$$;

-- Registro de enlaces publicados en el chat y en las salas. Lo verifica el nivel de arriba:
-- sala de zona → moderador diocesano; sala de diócesis → A1/A2; sala de la Costa → A1;
-- chat de los jóvenes → A1/A2 y el moderador del territorio de quien lo envió.
create or replace function pj.verifico_enlace(e pj.enlaces) returns boolean
language sql stable security definer set search_path = pj, public as $$
  select e.autor_id is distinct from pj.yo() and exists (
    select 1 from pj.salas s where s.id = e.sala_id and case
      when not s.solo_equipo then pj.es_admin() or pj.usuario_en_mi_ambito(e.autor_id)
      when s.parroquia_id is not null then pj.puede_zona(s.zona_id) or pj.puede_diocesis(s.diocesis_id)
      when s.zona_id is not null then pj.puede_diocesis(s.diocesis_id)
      when s.diocesis_id is not null then pj.es_admin()
      else pj.es_superadmin() end)
$$;

create or replace function pj.registrar_enlaces() returns trigger
language plpgsql security definer set search_path = pj, public as $$
begin
  insert into pj.enlaces (chat_id, sala_id, url, autor_id, creado)
  select new.id, new.sala_id, m[1], new.autor_id, new.creado
    from regexp_matches(new.texto, '((https?://|www\.)[^\s<>"]+)', 'gi') m;
  return null;
end $$;
create or replace trigger registrar_enlaces after insert on pj.chat
  for each row execute function pj.registrar_enlaces();

create or replace function pj.preparar_enlace() returns trigger
language plpgsql security definer set search_path = pj, public as $$
begin
  if (new.chat_id, new.sala_id, new.url, new.autor_id, new.creado) is distinct from (old.chat_id, old.sala_id, old.url, old.autor_id, old.creado) then
    raise exception 'Un enlace registrado no se modifica; solo se verifica';
  end if;
  new.verificado_por := pj.yo(); new.verificado_en := now();
  return new;
end $$;
create or replace trigger preparar before update on pj.enlaces
  for each row execute function pj.preparar_enlace();

alter table pj.enlaces enable row level security;
drop policy if exists leer on pj.enlaces;
create policy leer on pj.enlaces for select using (autor_id = pj.yo() or pj.verifico_enlace(enlaces));
drop policy if exists verificar on pj.enlaces;
create policy verificar on pj.enlaces for update using (pj.verifico_enlace(enlaces)) with check (pj.verifico_enlace(enlaces));

-- Privilegios del rol web ------------------------------------------------------
grant usage on schema pj to pj_web;
grant select on all tables in schema pj to pj_web;
grant update on pj.diocesis to pj_web;
grant insert, update, delete on pj.zonas, pj.parroquias, pj.personas, pj.eventos to pj_web;
grant insert, delete on pj.permisos to pj_web;
grant update on pj.identidades to pj_web;
grant insert, delete on pj.documentos to pj_web;
grant insert, update, delete on pj.formularios to pj_web;
grant insert, update, delete on pj.grupos to pj_web;
grant insert, update on pj.solicitudes to pj_web;
grant insert, update, delete on pj.retos to pj_web;
grant insert, update, delete on pj.materiales to pj_web;
grant insert, update on pj.conversaciones to pj_web;
grant insert on pj.mensajes to pj_web;
grant insert, update, delete on pj.retos_hechos to pj_web;
grant update (estado, nota) on pj.enlaces to pj_web;
grant insert, update on pj.salas, pj.palabras, pj.reportes to pj_web;
-- chat y comentarios: se escriben; del resto solo se cambia la moderación (los contadores, nunca)
grant insert (sala_id, texto) on pj.chat to pj_web;
grant insert (material_id, texto) on pj.comentarios to pj_web;
grant update (oculto, en_revision, motivo) on pj.chat, pj.comentarios to pj_web;
grant insert, delete on pj.me_gusta to pj_web;
grant execute on all functions in schema pj to pj_web;
