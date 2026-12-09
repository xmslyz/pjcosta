# Baza danych panelu administratorów (PostgreSQL)

Zwykły PostgreSQL 14+, bez rozszerzeń i bez zależności od dostawcy. Ten sam kod działa na Supabase (testy, ok. miesiąc) i na własnym serwerze PJ później. Obecna strona (`index.html`) jeszcze z tej bazy nie korzysta.

## Pliki

| Plik | Co robi |
|---|---|
| `01_esquema.sql` | tabele: `diocesis`, `vicarias`, `parroquias`, `personas`, `permisos`, `eventos`, `bitacora` |
| `02_seguridad.sql` | uprawnienia w samej bazie (Row Level Security), wyzwalacze, dziennik zmian; można uruchomić ponownie |
| `03_datos_iniciales.sql` | 9 diecezji Zona Costa (te same `id` co `#daule`, `#guayaquil` na stronie) |
| `04_solo_supabase.sql` | tylko na Supabase: łączy konto logowania z osobą zaproszoną przez admina |
| `pruebas/pruebas_permisos.sql` | 49 testów uprawnień; wszystko w transakcji, która na końcu się cofa |

## Role

| Rola | Zakres | Może |
|---|---|---|
| `superadmin` | cała Zona Costa | wszystko; jedyny, który blokuje osoby, usuwa na stałe i mianuje adminów diecezji |
| `admin_diocesis` | 1 diecezja | opis i kontakt diecezji, wydarzenia diecezjalne, wikariaty i parafie, zaprasza osoby i mianuje moderatorów w swojej diecezji, poprawia i ukrywa ich treści |
| `moderador_vicaria` | 1 wikariat | opis wikariatu, wydarzenia wikariatu i parafii z tego wikariatu |
| `moderador_parroquia` | 1 parafia | opis parafii, wydarzenia parafialne |

Domyślne ustalenia (do zmiany): wydarzenia pojawiają się od razu jako `publicado`, a admin diecezji może je ukryć (`oculto`); moderator wikariatu może poprawiać treści parafii swojego wikariatu. Nikt poza superadminem nie usuwa na stałe: pozostali ustawiają `eliminado` lub `oculto`, a każda zmiana trafia do `bitacora`.

## Kto jest zalogowany

Baza sama sprawdza, kim jest użytkownik:

- **własny serwer**: backend łączy się jako rola `pj_web` i w każdej transakcji robi `SET LOCAL app.persona_id = '<uuid osoby>'`;
- **Supabase**: czyta `sub` z tokenu logowania (JWT), więc wystarczy biblioteka `supabase-js` w przeglądarce.

Bez zalogowania widać tylko opublikowane treści.

## Uruchomienie na Supabase (testy)

1. Załóż projekt na supabase.com.
2. W SQL Editor wklej i uruchom po kolei `01`, `02`, `03`, `04`.
3. Settings → API → Exposed schemas: dodaj `pj`.
4. Authentication → Providers: włącz Email (link na e-mail). Przypadkowe konta nie dostają żadnych uprawnień, dopóki admin nie doda osoby z tym e-mailem.
5. Dodaj pierwszego superadmina (instrukcja na dole `03_datos_iniciales.sql`).
6. Darmowy projekt zasypia po tygodniu bez ruchu, więc w czasie testów trzeba go używać albo ustawić automatyczne odpytywanie.

## Uruchomienie na własnym serwerze

```sh
createdb pastoral
psql -d pastoral -c "create role pj_web nologin;"
psql -d pastoral -f 01_esquema.sql -f 02_seguridad.sql -f 03_datos_iniciales.sql
# backend loguje się rolą członkowską pj_web, np.:
psql -d pastoral -c "create role pj_api login password '...' in role pj_web;"
```

Przeniesienie z Supabase: `pg_dump --schema=pj` i wczytanie na nowym serwerze (bez `04_solo_supabase.sql`).

## Testy

```sh
psql -d baza_testowa -v ON_ERROR_STOP=1 -f pruebas/pruebas_permisos.sql
```

Na końcu musi pojawić się `TODAS LAS PRUEBAS PASARON`.
