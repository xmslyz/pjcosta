-- Solo para Supabase (fase de pruebas). En un servidor propio no se usa.

-- Los roles de Supabase (anon = visitante, authenticated = con sesión) heredan los privilegios de pj_web
grant pj_web to anon, authenticated;

-- Cuando alguien entra por primera vez con un correo que un admin ya invitó,
-- su cuenta de Supabase se enlaza con su persona. Un correo no invitado obtiene
-- una cuenta sin ningún permiso: solo ve lo publicado, igual que un visitante.

create or replace function pj.enlazar_cuenta() returns trigger
language plpgsql security definer set search_path = pj, public as $$
begin
  update pj.personas set cuenta_id = new.id
   where lower(email) = lower(new.email) and cuenta_id is null;
  return new;
end $$;

drop trigger if exists pj_enlazar_cuenta on auth.users;
create trigger pj_enlazar_cuenta after insert on auth.users
  for each row execute function pj.enlazar_cuenta();

-- Si la persona se invitó después de crear su cuenta, enlazar al iniciar sesión:
create or replace function pj.enlazar_mi_cuenta() returns uuid
language sql security definer set search_path = pj, public as $$
  update pj.personas set cuenta_id = auth.uid()
   where lower(email) = lower(auth.jwt() ->> 'email') and cuenta_id is null
  returning id
$$;
grant execute on function pj.enlazar_mi_cuenta() to authenticated;

-- Recuerda: en Settings → API → Exposed schemas añadir "pj".

-- ¡Spontana! en tiempo real (Supabase Realtime respeta las políticas RLS de pj.chat)
alter publication supabase_realtime add table pj.chat, pj.comentarios;
