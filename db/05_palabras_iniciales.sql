-- Lista inicial de palabras para ¡Spontana! (toda la Costa). PROPUESTA: revisarla con el equipo
-- antes de cargarla. Después se gestiona desde el panel (marcar, desmarcar, añadir).
--
-- Fuentes: selección propia a partir de la lista en español de LDNOOBW
-- (github.com/LDNOOBW/List-of-Dirty-Naughty-Obscene-and-Otherwise-Bad-Words, licencia CC BY 4.0),
-- más groserías habituales en Ecuador y frases típicas de acoso a menores (grooming).
-- De esa lista se dejaron fuera palabras normales en una pastoral: infierno, asesinato, drogas,
-- sexo, maldito, asno, martillo, concha (apellido y conchas de mar), nazi, racista, etc.
-- La comparación es por palabra entera, sin mayúsculas ni tildes y con trucos tipo "p3nd3jo".
--
--   bloquear = el mensaje no se envía.   revisar = se guarda oculto hasta que un moderador lo vea.

insert into pj.palabras (palabra, accion) values
  -- insultos y groserías (no se envían)
  ('hijo de puta', 'bloquear'), ('hija de puta', 'bloquear'), ('hijueputa', 'bloquear'), ('hdp', 'bloquear'),
  ('puta', 'bloquear'), ('puto', 'bloquear'), ('prostituta', 'bloquear'), ('ramera', 'bloquear'),
  ('verga', 'bloquear'), ('mamaverga', 'bloquear'), ('careverga', 'bloquear'),
  ('chucha', 'bloquear'), ('chuchaetumadre', 'bloquear'), ('chucha de tu madre', 'bloquear'),
  ('concha de tu madre', 'bloquear'), ('malparido', 'bloquear'), ('malparida', 'bloquear'),
  ('cabrón', 'bloquear'), ('coño', 'bloquear'), ('mierda', 'bloquear'), ('vete a la mierda', 'bloquear'),
  ('pendejo', 'bloquear'), ('pendeja', 'bloquear'), ('cojudo', 'bloquear'), ('cojuda', 'bloquear'),
  ('gilipollas', 'bloquear'), ('imbécil', 'bloquear'), ('idiota', 'bloquear'), ('estúpido', 'bloquear'), ('estúpida', 'bloquear'),
  ('maricón', 'bloquear'), ('marica', 'bloquear'), ('mariconazo', 'bloquear'), ('bollera', 'bloquear'),
  ('mamada', 'bloquear'), ('chupapollas', 'bloquear'), ('lameculos', 'bloquear'), ('soplapollas', 'bloquear'),
  ('pinche', 'bloquear'), ('culo', 'bloquear'), ('tetas', 'bloquear'), ('follar', 'bloquear'),
  ('paja', 'revisar'), ('semen', 'bloquear'), ('porno', 'bloquear'), ('nudes', 'bloquear'), ('pack', 'revisar'),
  -- suaves o con doble sentido en Ecuador: se revisan, no se bloquean
  ('huevón', 'revisar'), ('cholo', 'revisar'), ('longo', 'revisar'), ('sapo', 'revisar'), ('gordo', 'revisar'),
  ('negro', 'revisar'), ('sexo', 'revisar'), ('droga', 'revisar'), ('matar', 'revisar'), ('suicidio', 'revisar'),
  -- pasar a lo privado o datos personales (protección de menores): se revisan
  ('whatsapp', 'revisar'), ('wsp', 'revisar'), ('telegram', 'revisar'), ('snapchat', 'revisar'),
  ('por privado', 'revisar'), ('al privado', 'revisar'), ('por interno', 'revisar'), ('dm', 'revisar'),
  ('mi número', 'revisar'), ('tu número', 'revisar'), ('pásame tu', 'revisar'), ('tu dirección', 'revisar'),
  ('dónde vives', 'revisar'), ('donde vives', 'revisar'), ('cuántos años tienes', 'revisar'),
  ('mándame una foto', 'revisar'), ('manda foto', 'revisar'), ('foto tuya', 'revisar'),
  ('no le digas a nadie', 'revisar'), ('nuestro secreto', 'revisar'), ('estás sola', 'revisar'), ('estás solo', 'revisar'),
  ('vernos a solas', 'revisar'), ('te recojo', 'revisar')
on conflict do nothing;
