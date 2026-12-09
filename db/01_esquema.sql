-- Pastoral Juvenil Zona Costa: esquema de datos
-- PostgreSQL 14+ estándar (sin extensiones). Funciona igual en Supabase o en un servidor propio.
-- Orden: 01_esquema.sql, 02_seguridad.sql, 03_datos_iniciales.sql

create schema if not exists pj;
set search_path = pj, public;

-- Roles de la aplicación ----------------------------------------------------
create type pj.rol as enum (
  'superadmin',          -- toda la zona Costa
  'admin_diocesis',      -- una diócesis
  'moderador_vicaria',   -- una vicaría / zona pastoral
  'moderador_parroquia'  -- una parroquia
);

create type pj.estado as enum ('borrador', 'publicado', 'oculto');

-- Territorio ----------------------------------------------------------------
create table pj.diocesis (
  id           text primary key,              -- 'daule', 'guayaquil', ... (igual que en la página)
  nombre       text not null,
  tipo         text not null,                 -- Diócesis, Arquidiócesis, Vicariato Apostólico
  color        text not null,
  descripcion  text,                          -- texto de la pastoral juvenil de la diócesis
  contacto     jsonb not null default '{}',   -- {"email":..,"telefono":..,"instagram":..}
  actualizado  timestamptz not null default now()
);

create table pj.vicarias (
  id           uuid primary key default gen_random_uuid(),
  diocesis_id  text not null references pj.diocesis(id),
  nombre       text not null,
  descripcion  text,
  contacto     jsonb not null default '{}',
  actualizado  timestamptz not null default now(),
  unique (diocesis_id, nombre)
);

create table pj.parroquias (
  id           uuid primary key default gen_random_uuid(),
  diocesis_id  text not null references pj.diocesis(id),
  vicaria_id   uuid references pj.vicarias(id),
  nombre       text not null,
  ciudad       text,
  descripcion  text,                          -- grupo juvenil, horarios, etc.
  contacto     jsonb not null default '{}',
  lat          double precision,
  lon          double precision,
  actualizado  timestamptz not null default now(),
  unique (diocesis_id, nombre)
);

-- Personas y permisos -------------------------------------------------------
-- cuenta_id = id de la cuenta de inicio de sesión (auth.users.id en Supabase).
-- En un servidor propio el backend puede usar directamente personas.id.
create table pj.personas (
  id           uuid primary key default gen_random_uuid(),
  cuenta_id    uuid unique,
  email        text not null unique,
  nombre       text,
  bloqueada    boolean not null default false,
  creada       timestamptz not null default now(),
  creada_por   uuid references pj.personas(id)
);

create table pj.permisos (
  id           uuid primary key default gen_random_uuid(),
  persona_id   uuid not null references pj.personas(id) on delete cascade,
  rol          pj.rol not null,
  diocesis_id  text references pj.diocesis(id),
  vicaria_id   uuid references pj.vicarias(id) on delete cascade,
  parroquia_id uuid references pj.parroquias(id) on delete cascade,
  otorgado_por uuid references pj.personas(id),
  otorgado     timestamptz not null default now(),
  -- cada rol lleva exactamente su ámbito
  constraint ambito_correcto check (
       (rol = 'superadmin'          and diocesis_id is null     and vicaria_id is null     and parroquia_id is null)
    or (rol = 'admin_diocesis'      and diocesis_id is not null and vicaria_id is null     and parroquia_id is null)
    or (rol = 'moderador_vicaria'   and diocesis_id is not null and vicaria_id is not null and parroquia_id is null)
    or (rol = 'moderador_parroquia' and diocesis_id is not null and parroquia_id is not null)
  )
);
create unique index permisos_unicos on pj.permisos
  (persona_id, rol, coalesce(diocesis_id, ''), coalesce(vicaria_id::text, ''), coalesce(parroquia_id::text, ''));

-- Eventos -------------------------------------------------------------------
-- El nivel sale de qué campos están llenos: zona (ninguno), diócesis, vicaría o parroquia.
create table pj.eventos (
  id           uuid primary key default gen_random_uuid(),
  diocesis_id  text references pj.diocesis(id),
  vicaria_id   uuid references pj.vicarias(id),
  parroquia_id uuid references pj.parroquias(id),
  nivel        text generated always as (
                 case when parroquia_id is not null then 'parroquia'
                      when vicaria_id   is not null then 'vicaria'
                      when diocesis_id  is not null then 'diocesis'
                      else 'zona' end) stored,
  titulo       text not null,
  descripcion  text,
  inicio       timestamptz not null,
  fin          timestamptz,
  lugar        text,
  imagen_url   text,
  enlace_url   text,
  estado       pj.estado not null default 'publicado',
  eliminado    timestamptz,                   -- borrado suave: solo superadmin borra de verdad
  autor_id     uuid references pj.personas(id),
  creado       timestamptz not null default now(),
  actualizado  timestamptz not null default now(),
  constraint fechas check (fin is null or fin >= inicio)
);
create index eventos_inicio on pj.eventos (inicio) where eliminado is null;
create index eventos_diocesis on pj.eventos (diocesis_id, inicio);

-- Bitácora: quién cambió qué y cuándo ---------------------------------------
create table pj.bitacora (
  id           bigint generated always as identity primary key,
  cuando       timestamptz not null default now(),
  persona_id   uuid,
  tabla        text not null,
  registro_id  text not null,
  accion       text not null,                 -- INSERT / UPDATE / DELETE
  diocesis_id  text,
  antes        jsonb,
  despues      jsonb
);
create index bitacora_diocesis on pj.bitacora (diocesis_id, cuando desc);
