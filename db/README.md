# Baza danych panelu administratorów (PostgreSQL)

Zwykły PostgreSQL 14+, bez rozszerzeń i bez zależności od dostawcy. Ten sam kod działa na Supabase (testy) i na własnym serwerze PJ później. Obecna strona (`index.html`) jeszcze z tej bazy nie korzysta.

## Pliki

| Plik | Co robi |
|---|---|
| `01_esquema.sql` | tabele: `diocesis`, `zonas`, `parroquias`, `personas`, `identidades`, `permisos`, `eventos`, `bitacora` |
| `02_seguridad.sql` | uprawnienia w samej bazie (Row Level Security), rejestracja użytkowników, dziennik zmian; można uruchomić ponownie |
| `03_datos_iniciales.sql` | 9 diecezji Zona Costa (te same `id` co `#daule`, `#guayaquil` na stronie) |
| `04_solo_supabase.sql` | tylko na Supabase: łączy konto logowania z osobą |
| `pruebas/pruebas_permisos.sql` | 87 testów uprawnień; wszystko w transakcji, która na końcu się cofa |

## Rangi

| Ranga | Rola w bazie | Zakres | Może | Kto nadaje |
|---|---|---|---|---|
| A1 | `superadmin` | wszystko | wszystko, także usuwać na stałe i nadawać A1/A2 | A1 |
| A2 | `admin` | cała Costa | to co A1 w treściach, blokuje osoby (poza A1), nadaje B1; nie usuwa na stałe | A1 |
| B1 | `moderador_diocesano` | 1 diecezja | opis diecezji, wydarzenia, strefy i parafie; nadaje B2 i B3 w swojej diecezji | A1, A2 |
| B2 | `moderador_zonal` | 1 strefa (wikariat) | opis strefy, wydarzenia strefy i jej parafii; nadaje B3 w swojej strefie | B1 (i wyżej) |
| B3 | `moderador_parroquial` | 1 parafia | opis parafii, wydarzenia parafialne | B2 (i wyżej) |
| C | (bez rangi) | — | ogląda; przyszły czat „Spontana!” | rejestracja z cédulą |

Wydarzenia pojawiają się od razu; każdy wyżej w hierarchii może je ukryć (`oculto`). Na stałe usuwa tylko A1, pozostali ustawiają `eliminado`. Każda zmiana trafia do `bitacora`.

## Użytkownicy C i ochrona nieletnich

Ustawa o ochronie danych (LOPDP, art. 21) pozwala młodym od 15 lat samodzielnie zgodzić się na przetwarzanie danych; poniżej 15 lat potrzebna jest zgoda przedstawiciela ustawowego. Przynależność do duszpasterstwa ujawnia wyznanie, a to dana wrażliwa (art. 4 i 26), więc potrzebna jest wyraźna zgoda z opisanym celem.

- Rejestracja przez `pj.registrarme(...)`: imiona, nazwiska, cédula (sprawdzana cyfra kontrolna), data urodzenia, diecezja, parafia, wersja zaakceptowanej informacji o prywatności.
- Poniżej 15 lat: bez imienia i cédula przedstawiciela rejestracja nie przechodzi.
- Jedna cédula = jedno konto.
- Konto jest „niezweryfikowane”, dopóki moderator jego parafii, strefy lub diecezji nie potwierdzi tożsamości osobiście (`pj.verificar_usuario`). Cédula nie jest sprawdzana w Registro Civil, więc ta weryfikacja na miejscu jest jedyną pewnością, że ktoś nie wpisał cudzego numeru.
- Cédula, data urodzenia i dane przedstawiciela widzą tylko sam użytkownik oraz A1/A2. Moderatorzy w widoku `pj.usuarios` widzą wyłącznie imię, nazwisko, wiek, parafię i to, czy konto jest zweryfikowane. Nie widzą e-maila.
- `pj.puede_participar(osoba)` zwraca prawdę tylko dla konta zweryfikowanego i niezablokowanego. Przyszły czat ma wpuszczać wyłącznie takie osoby.

### Zasady dla przyszłego czatu „Spontana!” (propozycja, jeszcze nie zbudowane)

1. Tylko pokoje grupowe moderowane przez B1–B3; żadnych prywatnych wiadomości między dorosłym a niepełnoletnim.
2. Osobne pokoje według wieku (np. poniżej 15, 15–17, 18+); dorośli z zespołu są w pokoju widoczni jako moderatorzy.
3. Przycisk „zgłoś” przy każdej wiadomości, szybkie wyciszenie i blokada przez moderatora, zgłoszenia trafiają do B1 i A1/A2.
4. Wiadomości przechowywane przez określony czas i widoczne dla moderatorów; bez znikających wiadomości.
5. Dla niepełnoletnich bez wysyłania zdjęć, numerów telefonu i linków (filtr po stronie bazy).
6. Moderatorzy podpisują kodeks postępowania diecezji w sprawie ochrony małoletnich, zanim dostaną rangę.

## Kto jest zalogowany

Baza sama sprawdza, kim jest użytkownik:

- **własny serwer**: backend łączy się rolą należącą do `pj_web` i w każdej transakcji robi `SET LOCAL app.cuenta_id = '<id konta>'` (przy rejestracji także `app.email`);
- **Supabase**: czyta `sub` i `email` z tokenu logowania (JWT), więc wystarczy biblioteka `supabase-js` w przeglądarce.

Bez zalogowania widać tylko opublikowane treści.

## Uruchomienie na Supabase (testy)

1. Załóż projekt na supabase.com.
2. W SQL Editor wklej i uruchom po kolei `01`, `02`, `03`, `04`.
3. Settings → API → Exposed schemas: dodaj `pj`.
4. Authentication → Providers: włącz Email (link na e-mail).
5. Dodaj pierwszego superadmina (instrukcja na dole `03_datos_iniciales.sql`).
6. Darmowy projekt zasypia po tygodniu bez ruchu.

Na czas testów używaj zmyślonych danych, nie prawdziwych cédul młodzieży.

## Uruchomienie na własnym serwerze

```sh
createdb pastoral
psql -d pastoral -c "create role pj_web nologin;"
psql -d pastoral -f 01_esquema.sql -f 02_seguridad.sql -f 03_datos_iniciales.sql
psql -d pastoral -c "create role pj_api login password '...' in role pj_web;"
```

Przeniesienie z Supabase: `pg_dump --schema=pj` i wczytanie na nowym serwerze (bez `04_solo_supabase.sql`).

## Testy

```sh
psql -d baza_testowa -v ON_ERROR_STOP=1 -f pruebas/pruebas_permisos.sql
```

Na końcu musi pojawić się `TODAS LAS PRUEBAS PASARON`.
