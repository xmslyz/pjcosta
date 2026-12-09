-- Pastoral Juvenil Zona Costa: esquema de datos
-- PostgreSQL 14+ estándar (sin extensiones). Funciona igual en Supabase o en un servidor propio.
-- Orden: 01_esquema.sql, 02_seguridad.sql, 03_datos_iniciales.sql

create schema if not exists pj;
set search_path = pj, public;

-- Roles de la aplicación ----------------------------------------------------
-- Rangos del equipo. Los usuarios (C) no tienen fila en permisos: solo persona + identidad.
create type pj.rol as enum (
  'superadmin',           -- A1: todo
  'admin',                -- A2: poder general (2-3 cuentas), sin borrados definitivos
  'moderador_diocesano',  -- B1: una diócesis; lo nombra A1 o A2
  'moderador_zonal',      -- B2: una zona / vicaría; lo nombra B1
  'moderador_parroquial'  -- B3: una parroquia; lo nombra B2 (o B1)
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
  aviso        text check (length(aviso) <= 90),          -- mensaje destacado arriba de la página de la diócesis
  aviso_url    text check (aviso_url ~ '^https://'),      -- opcional: el aviso se muestra con un botón a este enlace
  aviso_boton  text check (length(aviso_boton) between 2 and 24), -- texto del botón; vacío = "Ver más"
  constraint aviso_boton_con_url check (aviso_boton is null or aviso_url is not null),
  constraint aviso_url_con_aviso check (aviso_url is null or aviso is not null),
  actualizado  timestamptz not null default now()
);

create table pj.zonas (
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
  zona_id   uuid references pj.zonas(id),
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
-- Toda persona con cuenta: equipo (A1-B3) y usuarios (C).
-- cuenta_id = id de la cuenta de inicio de sesión (auth.users.id en Supabase).
-- En un servidor propio el backend puede usar directamente personas.id.
create table pj.personas (
  id           uuid primary key default gen_random_uuid(),
  cuenta_id    uuid unique,
  email        text not null unique,
  nombre       text,                          -- nombre visible (equipo)
  diocesis_id  text references pj.diocesis(id),      -- usuarios: su diócesis
  parroquia_id uuid references pj.parroquias(id),     -- usuarios: su parroquia (opcional)
  bloqueada    boolean not null default false,
  creada       timestamptz not null default now(),
  creada_por   uuid references pj.personas(id)
);

-- Identidad de cada usuario (cédula). Datos sensibles: solo los ven la propia persona, A1 y A2.
-- Los moderadores ven solo nombre, edad y parroquia (vista pj.usuarios).
create table pj.identidades (
  persona_id        uuid primary key references pj.personas(id) on delete cascade,
  cedula            text not null unique,
  nombres           text not null,
  apellidos         text not null,
  fecha_nacimiento  date not null,
  -- consentimiento (LOPDP art. 21): desde 15 años lo da el titular; antes, su representante legal
  acepto_version    text not null,                     -- versión del texto de privacidad aceptado
  acepto_en         timestamptz not null default now(),
  representante     jsonb,                             -- {"nombres","cedula","parentesco","telefono"} si < 15
  -- un moderador confirma la identidad (y la autorización del representante) en persona
  verificada_por    uuid references pj.personas(id),
  verificada_en     timestamptz,
  constraint fecha_razonable check (fecha_nacimiento > date '1900-01-01')
);

create table pj.permisos (
  id           uuid primary key default gen_random_uuid(),
  persona_id   uuid not null references pj.personas(id) on delete cascade,
  rol          pj.rol not null,
  diocesis_id  text references pj.diocesis(id),
  zona_id   uuid references pj.zonas(id) on delete cascade,
  parroquia_id uuid references pj.parroquias(id) on delete cascade,
  otorgado_por uuid references pj.personas(id),
  otorgado     timestamptz not null default now(),
  -- cada rol lleva exactamente su ámbito
  constraint ambito_correcto check (
       (rol in ('superadmin', 'admin') and diocesis_id is null     and zona_id is null     and parroquia_id is null)
    or (rol = 'moderador_diocesano'      and diocesis_id is not null and zona_id is null     and parroquia_id is null)
    or (rol = 'moderador_zonal'   and diocesis_id is not null and zona_id is not null and parroquia_id is null)
    or (rol = 'moderador_parroquial' and diocesis_id is not null and parroquia_id is not null)
  )
);
create unique index permisos_unicos on pj.permisos
  (persona_id, rol, coalesce(diocesis_id, ''), coalesce(zona_id::text, ''), coalesce(parroquia_id::text, ''));

-- Eventos -------------------------------------------------------------------
-- El nivel sale de qué campos están llenos: toda la Costa (ninguno), diócesis, zona o parroquia.
create table pj.eventos (
  id           uuid primary key default gen_random_uuid(),
  diocesis_id  text references pj.diocesis(id),
  zona_id   uuid references pj.zonas(id),
  parroquia_id uuid references pj.parroquias(id),
  nivel        text generated always as (
                 case when parroquia_id is not null then 'parroquia'
                      when zona_id   is not null then 'zona'
                      when diocesis_id  is not null then 'diocesis'
                      else 'general' end) stored,
  titulo       text not null,
  descripcion  text,
  inicio       timestamptz not null,
  fin          timestamptz,
  lugar        text,
  imagen_url   text check (imagen_url ~ '^https://'),        -- afiche guardado fuera (p. ej. Supabase Storage)
  afiche       bytea check (octet_length(afiche) <= 5 * 1024 * 1024),  -- o el afiche en la base: PDF, PNG o JPG
  afiche_formato text check (afiche_formato in ('application/pdf', 'image/png', 'image/jpeg')),
  afiche_nombre  text,
  constraint afiche_con_formato check ((afiche is null) = (afiche_formato is null)),
  enlace_url   text check (enlace_url ~ '^https://'),        -- el spot: post de Instagram, TikTok, video…
  enlace_red   text generated always as (
                 case when enlace_url ~* '^https://([a-z0-9-]+\.)?instagram\.com/' then 'instagram'
                      when enlace_url ~* '^https://([a-z0-9-]+\.)?tiktok\.com/' then 'tiktok'
                      when enlace_url ~* '^https://([a-z0-9-]+\.)?(facebook\.com|fb\.watch)/' then 'facebook'
                      when enlace_url ~* '^https://([a-z0-9-]+\.)?(youtube\.com|youtu\.be)/' then 'youtube'
                      when enlace_url ~* '^https://(wa\.me|chat\.whatsapp\.com)/' then 'whatsapp'
                      when enlace_url is not null then 'web' end) stored,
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

-- Documentos de verificación ------------------------------------------------
-- Menores de 15: escaneo de la autorización firmada por el representante legal.
-- Se guarda dentro de la base (bytea) para que una copia de seguridad lo incluya todo.
create table pj.documentos (
  id           uuid primary key default gen_random_uuid(),
  persona_id   uuid not null references pj.personas(id) on delete cascade,
  tipo         text not null default 'autorizacion_representante',
  archivo      bytea not null,
  formato      text not null check (formato in ('application/pdf', 'image/jpeg', 'image/png')),
  subido_por   uuid references pj.personas(id),
  subido_en    timestamptz not null default now(),
  constraint tamano check (octet_length(archivo) between 1 and 5 * 1024 * 1024)
);

-- Formularios de visitantes (D, sin cuenta) ----------------------------------
-- Cualquiera puede enviar; solo el equipo del ámbito lo lee. Pedir lo mínimo.
create table pj.formularios (
  id           uuid primary key default gen_random_uuid(),
  tipo         text not null default 'contacto',      -- contacto, inscripcion, oracion...
  diocesis_id  text references pj.diocesis(id),
  parroquia_id uuid references pj.parroquias(id),
  nombre       text not null check (length(nombre) between 1 and 120),
  contacto     text not null check (length(contacto) between 3 and 160),   -- email o teléfono
  mensaje      text check (length(mensaje) <= 2000),
  acepto_privacidad boolean not null check (acepto_privacidad),
  enviado      timestamptz not null default now(),
  atendido_por uuid references pj.personas(id),
  atendido_en  timestamptz
);
create index formularios_diocesis on pj.formularios (diocesis_id, enviado desc);

-- Grupos de Pastoral Juvenil de cada parroquia ---------------------------------
-- Una parroquia puede tener varios grupos (confirmación, juvenil, misionero...).
create table pj.grupos (
  id           uuid primary key default gen_random_uuid(),
  parroquia_id uuid not null references pj.parroquias(id) on delete cascade,
  diocesis_id  text references pj.diocesis(id),       -- se completa desde la parroquia
  zona_id      uuid references pj.zonas(id),           -- se completa desde la parroquia
  nombre       text not null,
  descripcion  text,
  horario      text,                                   -- "Sábados 16:00"
  edades       text,                                   -- "15 a 25 años"
  contacto     jsonb not null default '{}',            -- {"whatsapp":..,"instagram":..}
  activo       boolean not null default true,
  creado       timestamptz not null default now(),
  actualizado  timestamptz not null default now()
);

-- Solicitudes del equipo a A1/A2 (p. ej. añadir una parroquia nueva) -------------
create table pj.solicitudes (
  id           uuid primary key default gen_random_uuid(),
  tipo         text not null check (tipo in ('nueva_parroquia', 'corregir_datos', 'ayuda', 'otro')),
  diocesis_id  text references pj.diocesis(id),
  texto        text not null check (length(texto) between 3 and 2000),
  datos        jsonb not null default '{}',            -- {"nombre":..,"ciudad":..} para nueva_parroquia
  estado       text not null default 'pendiente' check (estado in ('pendiente', 'hecha', 'rechazada')),
  respuesta    text,
  autor_id     uuid references pj.personas(id),
  creada       timestamptz not null default now(),
  respondida_por uuid references pj.personas(id),
  respondida_en  timestamptz
);

-- Retos (desafíos del día para "Maná de hoy") ---------------------------------------
-- Ámbito como en eventos: general (todo nulo), diócesis, zona o parroquia.
-- Quien lo escribe firma con su ámbito de origen ("reta: Parroquia San Pedro"), y esa firma
-- se mantiene aunque el reto suba de nivel tras una aprobación.
create table pj.retos (
  id           uuid primary key default gen_random_uuid(),
  texto        text not null check (length(texto) between 5 and 280),
  fecha        date,                                   -- día programado; nulo = cualquier día
  tiempo       text check (tiempo in ('adviento', 'navidad', 'cuaresma', 'pascua', 'ordinario')),  -- nulo = cualquier tiempo
  diocesis_id  text references pj.diocesis(id),
  zona_id      uuid references pj.zonas(id),
  parroquia_id uuid references pj.parroquias(id),
  nivel        text generated always as (
                 case when parroquia_id is not null then 'parroquia'
                      when zona_id      is not null then 'zona'
                      when diocesis_id  is not null then 'diocesis'
                      else 'general' end) stored,
  firma        text,                                   -- lo pone la base al crear
  estado       pj.estado not null default 'publicado',
  -- propuesta para subir de nivel: zona, diocesis o general
  propuesto_a  text check (propuesto_a in ('zona', 'diocesis', 'general')),
  propuesta    text check (propuesta in ('pendiente', 'aprobada', 'rechazada')),
  motivo       text,                                   -- por qué se rechazó
  decidido_por uuid references pj.personas(id),
  autor_id     uuid references pj.personas(id),
  creado       timestamptz not null default now(),
  actualizado  timestamptz not null default now()
);
create index retos_fecha on pj.retos (fecha);

-- Formación: materiales por rangos ---------------------------------------------------
-- Ámbito (dónde): general, diócesis, zona o parroquia, como en eventos.
-- Audiencia (quién lo ve): rangos al nivel del ámbito o por debajo.
--   general/diócesis: B1, B2, B3, C, D · zona: B2, B3, C · parroquia: B3, C
--   (A1/A2 ven todo; C = jóvenes verificados del territorio del ámbito; D = público sin cuenta,
--    solo desde el nivel diocesano hacia arriba)
-- Etiqueta que se pone sola según el enlace o el archivo (youtube, spotify, mp3, pdf, enlace…)
create or replace function pj.etiqueta_auto(url text, formato text, hay_archivo boolean)
returns text language sql immutable as $$
  select case when url ~* '^https://([a-z0-9-]+\.)?(youtube\.com|youtu\.be)/' then 'youtube'
              when url ~* '^https://([a-z0-9-]+\.)?spotify\.com/' then 'spotify'
              when url ~* '\.mp3(\?|$)' or formato = 'audio/mpeg' then 'mp3'
              when url ~* '\.pdf(\?|$)' or formato = 'application/pdf' then 'pdf'
              when formato like 'image/%' then 'imagen'
              when formato like 'audio/%' then 'audio'
              when formato like 'video/%' then 'video'
              when hay_archivo then 'documento'
              else 'enlace' end
$$;

create table pj.materiales (
  id           uuid primary key default gen_random_uuid(),
  titulo       text not null check (length(titulo) between 3 and 140),
  descripcion  text check (length(descripcion) <= 2000),
  tipo         text not null check (tipo in ('pdf', 'documento', 'video', 'audio', 'enlace', 'imagen')),
  url          text check (url ~ '^https://'),           -- YouTube, Spotify, página web...
  archivo      bytea,                                    -- o un archivo subido
  formato      text,
  nombre_archivo text,
  tiempo       text check (tiempo in ('adviento', 'navidad', 'cuaresma', 'pascua', 'ordinario')),
  -- etiqueta automática según el enlace o el archivo: youtube, spotify, mp3, pdf, imagen, documento, video, audio, enlace
  etiqueta_auto text generated always as (pj.etiqueta_auto(url, formato, archivo is not null)) stored,
  -- etiquetas libres de quien lo sube (minúsculas, hasta 10)
  etiquetas    text[] not null default '{}' check (cardinality(etiquetas) <= 10),
  audiencia    text[] not null check (audiencia <@ array['B1', 'B2', 'B3', 'C', 'D']),   -- puede quedar vacía mientras espera aprobación
  audiencia_pedida text[] check (audiencia_pedida <@ array['B1', 'B2', 'B3', 'C', 'D']),   -- rango de arriba que se pide al proponer
  de_joven     boolean not null default false,           -- lo propuso un joven (C) a su parroquia
  diocesis_id  text references pj.diocesis(id),
  zona_id      uuid references pj.zonas(id),
  parroquia_id uuid references pj.parroquias(id),
  nivel        text generated always as (
                 case when parroquia_id is not null then 'parroquia'
                      when zona_id      is not null then 'zona'
                      when diocesis_id  is not null then 'diocesis'
                      else 'general' end) stored,
  firma        text,                                     -- quién lo comparte; no cambia al subir de nivel
  estado       pj.estado not null default 'publicado',
  propuesta    text check (propuesta in ('pendiente', 'aprobada', 'rechazada')),
  motivo       text,
  decidido_por uuid references pj.personas(id),
  autor_id     uuid references pj.personas(id),
  creado       timestamptz not null default now(),
  actualizado  timestamptz not null default now(),
  constraint url_o_archivo check ((url is not null) <> (archivo is not null)),
  constraint archivo_tamano check (archivo is null or octet_length(archivo) <= 15 * 1024 * 1024),
  constraint audiencia_segun_ambito check (
       (parroquia_id is not null and audiencia <@ array['B3', 'C'])
    or (parroquia_id is null and zona_id is not null and audiencia <@ array['B2', 'B3', 'C'])
    or (parroquia_id is null and zona_id is null))
);
create index materiales_etiquetas on pj.materiales using gin (etiquetas);

-- Mensajes internos ---------------------------------------------------------------
-- Se escribe a un EQUIPO (moderadores de una parroquia, zona, diócesis o la administración),
-- nunca a una persona. Como mucho dos niveles hacia arriba:
--   joven (C) → su parroquia (B3) o su zona (B2); parroquial (B3) → zona (B2) o diócesis (B1);
--   zonal (B2) → diócesis (B1) o administración (A); diocesano (B1) → administración (A).
-- Nadie inicia una conversación con un joven: los moderadores solo responden en la suya,
-- y lo ve todo el equipo destinatario y los niveles superiores. No se borra ni se edita.
create table pj.conversaciones (
  id           uuid primary key default gen_random_uuid(),
  asunto       text not null check (length(asunto) between 3 and 120),
  para         text not null check (para in ('B3', 'B2', 'B1', 'A')),  -- equipo destinatario
  diocesis_id  text references pj.diocesis(id),
  zona_id      uuid references pj.zonas(id),
  parroquia_id uuid references pj.parroquias(id),
  constraint ambito_del_equipo check (
       (para = 'B3' and parroquia_id is not null)
    or (para = 'B2' and zona_id is not null and parroquia_id is null)
    or (para = 'B1' and diocesis_id is not null and zona_id is null and parroquia_id is null)
    or (para = 'A'  and diocesis_id is null and zona_id is null and parroquia_id is null)),
  de_joven     boolean not null default false,   -- la inició un joven (C): nunca es privada
  de_menor     boolean not null default false,   -- y es menor de 18
  firma        text,                             -- "Parroquia San José" o nombre del moderador
  estado       text not null default 'abierta' check (estado in ('abierta', 'cerrada')),
  autor_id     uuid references pj.personas(id),
  creada       timestamptz not null default now(),
  actualizado  timestamptz not null default now()
);
create index conversaciones_equipo on pj.conversaciones (para, diocesis_id, zona_id, parroquia_id);

create table pj.mensajes (
  id              uuid primary key default gen_random_uuid(),
  conversacion_id uuid not null references pj.conversaciones(id),
  texto           text not null check (length(texto) between 1 and 2000),
  autor_id        uuid references pj.personas(id),
  autor_nombre    text,      -- nombre visible al escribir (los jóvenes: solo el nombre de pila)
  insignia        text,      -- MP, MZ, MD o A si escribe un moderador
  creado          timestamptz not null default now()
);
create index mensajes_conv on pj.mensajes (conversacion_id, creado);


-- ¡Spontana! (chat por salas) y comentarios a materiales ------------------------------
-- No hay mensajes privados. Los jóvenes tienen un solo chat para toda la Costa (beta);
-- los moderadores pueden tener salas de equipo (Costa, diócesis, zona, parroquia).
-- Y comentarios públicos bajo los materiales. Siempre con el nombre de la cuenta, sin apodos.
create table pj.salas (
  id           uuid primary key default gen_random_uuid(),
  nombre       text not null check (length(nombre) between 3 and 60),
  diocesis_id  text references pj.diocesis(id),
  zona_id      uuid references pj.zonas(id),
  parroquia_id uuid references pj.parroquias(id),
  abierta      boolean not null default true,     -- cerrada: se lee, pero no se escribe
  solo_equipo  boolean not null default true,     -- salas de moderadores; el chat de los jóvenes es uno solo
  constraint jovenes_un_solo_chat check (solo_equipo or (diocesis_id is null and zona_id is null and parroquia_id is null)),
  creada_por   uuid references pj.personas(id),
  creada       timestamptz not null default now()
);
create unique index salas_una_por_ambito on pj.salas
  (solo_equipo, coalesce(diocesis_id, ''), coalesce(zona_id::text, ''), coalesce(parroquia_id::text, ''));

create table pj.chat (
  id           uuid primary key default gen_random_uuid(),
  sala_id      uuid not null references pj.salas(id),   -- sin indicar: el chat de todos (se pone solo)
  texto        text not null check (length(texto) between 1 and 1000),
  autor_id     uuid references pj.personas(id),
  firma        text,          -- "Nombre Apellido – Parroquia – Diócesis" (menores: "Nombre A.")
  insignia     text,          -- moderadores: MP, MZ, MD o A junto al nombre
  creado       timestamptz not null default now(),
  oculto       boolean not null default false,   -- nunca se borra: se oculta (queda en el archivo)
  en_revision  boolean not null default false,   -- tenía una palabra "a revisar": espera a un moderador
  oculto_por   uuid references pj.personas(id),
  motivo       text,
  me_gusta     int not null default 0,   -- 👍 (los cuenta la base; nadie los escribe a mano)
  no_me_gusta  int not null default 0    -- 👎 = reportes sin resolver
);
create index chat_sala on pj.chat (sala_id, creado);

create table pj.comentarios (
  id           uuid primary key default gen_random_uuid(),
  material_id  uuid not null references pj.materiales(id),
  texto        text not null check (length(texto) between 1 and 1000),
  autor_id     uuid references pj.personas(id),
  firma        text,
  insignia     text,
  creado       timestamptz not null default now(),
  oculto       boolean not null default false,
  en_revision  boolean not null default false,
  oculto_por   uuid references pj.personas(id),
  motivo       text,
  me_gusta     int not null default 0,   -- 👍 (los cuenta la base; nadie los escribe a mano)
  no_me_gusta  int not null default 0    -- 👎 = reportes sin resolver
);
create index comentarios_material on pj.comentarios (material_id, creado);

-- Palabras no permitidas. Sin diócesis = para toda la Costa (también puede haber de una diócesis).
-- Solo A1/A2 las marcan o desmarcan (activa) y añaden nuevas desde el panel; no están en el HTML.
--   bloquear: el mensaje no se envía;  revisar: se guarda oculto hasta que un moderador lo vea.
create table pj.palabras (
  id           uuid primary key default gen_random_uuid(),
  palabra      text not null check (length(palabra) between 2 and 40),
  accion       text not null default 'bloquear' check (accion in ('bloquear', 'revisar')),
  activa       boolean not null default true,
  diocesis_id  text references pj.diocesis(id),
  creada_por   uuid references pj.personas(id),
  creada       timestamptz not null default now()
);
create unique index palabras_unica on pj.palabras (lower(palabra), coalesce(diocesis_id, ''));

-- Reportes de cualquiera que vea el mensaje o comentario. Con 3 reportes se oculta solo.
create table pj.reportes (
  id            uuid primary key default gen_random_uuid(),
  chat_id       uuid references pj.chat(id),
  comentario_id uuid references pj.comentarios(id),
  constraint uno_solo check ((chat_id is null) <> (comentario_id is null)),
  motivo        text check (length(motivo) <= 300),
  autor_id      uuid references pj.personas(id),
  creado        timestamptz not null default now(),
  resuelto_por  uuid references pj.personas(id),
  resuelto_en   timestamptz
);
create unique index reportes_uno_por_persona on pj.reportes
  (autor_id, coalesce(chat_id, comentario_id));

-- 👍 de una persona a un mensaje o comentario: uno por persona, y no a la vez que su 👎 (reporte).
-- Cada uno ve solo los suyos; los demás ven solo el número (chat.me_gusta, comentarios.me_gusta).
create table pj.me_gusta (
  id            uuid primary key default gen_random_uuid(),
  chat_id       uuid references pj.chat(id),
  comentario_id uuid references pj.comentarios(id),
  constraint uno_solo check ((chat_id is null) <> (comentario_id is null)),
  persona_id    uuid not null references pj.personas(id),
  creado        timestamptz not null default now()
);
create unique index me_gusta_uno_por_persona on pj.me_gusta (persona_id, coalesce(chat_id, comentario_id));

-- Retos aceptados: cada persona acepta un reto y luego marca si lo logró.
-- Los moderadores solo ven cuántos (en su territorio), nunca quién.
create table pj.retos_hechos (
  reto_id      uuid not null references pj.retos(id),
  persona_id   uuid not null references pj.personas(id),
  aceptado     timestamptz not null default now(),
  logrado      boolean,             -- nulo = en camino; true = lo logré; false = esta vez no
  marcado      timestamptz,
  primary key (reto_id, persona_id)
);
create index retos_hechos_reto on pj.retos_hechos (reto_id);

-- Historial de enlaces compartidos (Zoom, YouTube…): no se borran; el nivel de arriba los verifica
create table pj.enlaces (
  id            uuid primary key default gen_random_uuid(),
  chat_id       uuid not null references pj.chat(id),
  sala_id       uuid not null references pj.salas(id),
  url           text not null,
  autor_id      uuid references pj.personas(id),
  creado        timestamptz not null default now(),
  estado        text not null default 'sin_revisar' check (estado in ('sin_revisar', 'correcto', 'sospechoso')),
  nota          text check (length(nota) <= 300),
  verificado_por uuid references pj.personas(id),
  verificado_en  timestamptz
);
create index enlaces_sala on pj.enlaces (sala_id, creado);
