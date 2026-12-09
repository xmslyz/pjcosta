# Baza danych panelu administratorów (PostgreSQL)

Zwykły PostgreSQL 14+, bez rozszerzeń i bez zależności od dostawcy. Ten sam kod działa na Supabase (testy) i na własnym serwerze PJ później. Obecna strona (`index.html`) jeszcze z tej bazy nie korzysta.

## Pliki

| Plik | Co robi |
|---|---|
| `01_esquema.sql` | tabele: `diocesis`, `zonas`, `parroquias`, `personas`, `identidades`, `documentos`, `permisos`, `eventos`, `grupos`, `retos`, `materiales`, `solicitudes`, `formularios`, `bitacora` |
| `02_seguridad.sql` | uprawnienia w samej bazie (Row Level Security), rejestracja użytkowników, dziennik zmian; można uruchomić ponownie |
| `03_datos_iniciales.sql` | 9 diecezji Zona Costa (te same `id` co `#daule`, `#guayaquil` na stronie) |
| `05_palabras_iniciales.sql` | propozycja startowej listy słów dla ¡Spontana! (do przejrzenia przed wgraniem) |
| `04_solo_supabase.sql` | tylko na Supabase: łączy konto logowania z osobą |
| `plantillas/autorizacion-representante.html` | wzór oświadczenia przedstawiciela do wydruku (szkic do sprawdzenia prawnego) |
| `pruebas/pruebas_permisos.sql` | 378 testów uprawnień; wszystko w transakcji, która na końcu się cofa |

## Rangi

| Ranga | Rola w bazie | Zakres | Może | Kto nadaje |
|---|---|---|---|---|
| A1 | `superadmin` | wszystko | wszystko, także usuwać na stałe i nadawać A1/A2 | A1 |
| A2 | `admin` | cała Costa | to co A1 w treściach, blokuje osoby (poza A1), nadaje B1; nie usuwa na stałe | A1 |
| B1 | `moderador_diocesano` | 1 diecezja | opis diecezji, wydarzenia, strefy i parafie; nadaje B2 i B3 w swojej diecezji | A1, A2 |
| B2 | `moderador_zonal` | 1 strefa (wikariat) | opis strefy, wydarzenia strefy i jej parafii; nadaje B3 w swojej strefie | B1 (i wyżej) |
| B3 | `moderador_parroquial` | 1 parafia | opis parafii, wydarzenia parafialne | B2 (i wyżej) |
| C | (bez rangi) | — | konto; przyszły czat „Spontana!” | rejestracja z cédulą |
| D | (bez konta) | — | przegląda stronę, wysyła formularze | nikt, bez logowania |

**Weryfikacja:** każdy poza A1/A2 musi być zweryfikowany. Ranga B działa dopiero po weryfikacji tożsamości: B1 weryfikuje A1/A2, B2 weryfikuje B1 (lub wyżej), B3 weryfikuje B2 (lub wyżej). Inny B1 tej samej diecezji nie może zweryfikować kolegi.

Wydarzenia pojawiają się od razu; każdy wyżej w hierarchii może je ukryć (`oculto`). Na stałe usuwa tylko A1, pozostali ustawiają `eliminado`. Każda zmiana trafia do `bitacora`.

## Użytkownicy C i ochrona nieletnich

Ustawa o ochronie danych (LOPDP, art. 21) pozwala młodym od 15 lat samodzielnie zgodzić się na przetwarzanie danych; poniżej 15 lat potrzebna jest zgoda przedstawiciela ustawowego. Przynależność do duszpasterstwa ujawnia wyznanie, a to dana wrażliwa (art. 4 i 26), więc potrzebna jest wyraźna zgoda z opisanym celem.

- Rejestracja przez `pj.registrarme(...)`: imiona, nazwiska, cédula (sprawdzana cyfra kontrolna), data urodzenia, diecezja, parafia, wersja zaakceptowanej informacji o prywatności.
- Poniżej 15 lat: bez imienia i cédula przedstawiciela rejestracja nie przechodzi.
- Jedna cédula = jedno konto.
- Konto jest „niezweryfikowane”, dopóki moderator jego parafii, strefy lub diecezji nie potwierdzi tożsamości osobiście (`pj.verificar_usuario`).
  - **15 lat i więcej:** weryfikacja uproszczona, moderator sprawdza cédulę na miejscu.
  - **Poniżej 15 lat:** przedstawiciel drukuje i podpisuje oświadczenie (`plantillas/autorizacion-representante.html`), moderator wgrywa skan (PDF/JPG/PNG, do 5 MB) do tabeli `documentos`. Bez skanu baza nie pozwala zweryfikować konta. Skan widzą tylko ten, kto go wgrał, oraz A1/A2. Cédula nie jest sprawdzana w Registro Civil, więc ta weryfikacja na miejscu jest jedyną pewnością, że ktoś nie wpisał cudzego numeru.
- Cédula, data urodzenia i dane przedstawiciela widzą tylko sam użytkownik oraz A1/A2. Moderatorzy w widoku `pj.usuarios` widzą wyłącznie imię, nazwisko, wiek, parafię i to, czy konto jest zweryfikowane. Nie widzą e-maila.
- `pj.puede_participar(osoba)` zwraca prawdę tylko dla konta zweryfikowanego i niezablokowanego. Przyszły czat ma wpuszczać wyłącznie takie osoby.

### Czat „¡Spontana!” a ochrona nieletnich

Zbudowany: zob. sekcję „¡Spontana! (czat) i komentarze”. Bez prywatnych wiadomości, wszystko widoczne dla moderatorów i archiwizowane, zgłoszenia, filtr słów, numerów telefonu i (dla niepełnoletnich) linków. Do ustalenia poza bazą: kodeks postępowania w sprawie ochrony małoletnich, który moderatorzy podpisują przed nadaniem rangi.

## Strona diecezji

B1 edytuje w `pj.diocesis` opis (`descripcion`), kontakt (`contacto`) i komunikat wyróżniony: `aviso` (do 90 znaków), opcjonalnie z przyciskiem: `aviso_url` (link `https://`) i `aviso_boton` (napis na przycisku, 2–24 znaki; puste = „Ver más”). Przycisk wymaga linku, link wymaga komunikatu. Nazwę, typ i kolor diecezji zmieniają tylko A1/A2.

## Wydarzenia: plakat i link

`pj.eventos` ma plakat: w bazie (`afiche` do 5 MB, `afiche_formato` PDF/PNG/JPG, `afiche_nombre`) albo poza nią (`imagen_url`, np. Supabase Storage). `enlace_url` (tylko https) to link do spotu; `enlace_red` rozpoznaje się sam: `instagram`, `tiktok`, `facebook`, `youtube`, `whatsapp` albo `web`. Pliki nie trafiają do historii zmian (`bitacora`).

## Retos (wyzwania dnia do „Maná de hoy”)

Tabela `pj.retos`. Pola potrzebne stronie:

| Pole | Znaczenie |
|---|---|
| `texto` | treść (5–280 znaków) |
| `nivel` | `general`, `diocesis`, `zona`, `parroquia` (liczone z pól poniżej) |
| `diocesis_id`, `zona_id`, `parroquia_id` | do kogo należy; wszystkie puste = ogólny |
| `firma` | kto rzuca wyzwanie, np. „Parroquia San Pedro (Pedro Carbo)”; ustawia baza i nie zmienia się po awansie |
| `fecha` | dzień publikacji (planowanie z wyprzedzeniem); puste = dowolny dzień |
| `tiempo` | `adviento`, `navidad`, `cuaresma`, `pascua`, `ordinario`; puste = każdy |
| `estado` | `borrador`, `publicado`, `oculto` |
| `propuesto_a`, `propuesta` | wysłany wyżej: do `zona`, `diocesis` lub `general`; stan `pendiente`, `aprobada`, `rechazada` (+ `motivo`) |

Każdy pisze retos swojego poziomu (A2: ogólne, B1: diecezjalne, B2: strefowe, B3: parafialne). `pj.proponer_reto(id, 'zona'|'diocesis'|'general')` wysyła wyżej; `pj.decidir_reto(id, true|false, motivo)` zatwierdza ten, kto zarządza poziomem docelowym (ogólne: A1/A2). Po zatwierdzeniu reto przechodzi na wyższy poziom, a podpis zostaje. Strona pobiera np. `select texto, firma, nivel from pj.retos where estado = 'publicado' and (fecha = current_date or fecha is null)` dla diecezji/parafii, którą ogląda.

### Przyjęcie i wypełnienie reto

`pj.retos_hechos`: osoba z kontem przyjmuje opublikowany reto (`insert (reto_id)`), a potem zaznacza `logrado` = true (udało się) lub false (tym razem nie). Każdy widzi tylko swoje wiersze.
- `pj.total_reto(id)` → `aceptaron`, `lograron`: dla wszystkich, bez nazwisk (np. „124 jóvenes aceptaron”).
- `pj.resumen_reto(id)` → `aceptaron`, `lograron`, `no_lograron`, `en_camino`: dla zespołu, liczone tylko z jego terenu (parafia, strefa, diecezja; A1/A2 wszyscy). Nikt nie widzi, kto konkretnie.

## Formación (materiały)

Tabela `pj.materiales`: PDF lub inny plik (do 15 MB, w bazie) albo link `https://` (YouTube, Spotify, strona).

- **Gdzie** (`diocesis_id`, `zona_id`, `parroquia_id`, wszystkie puste = ogólne) i **dla kogo** (`audiencia`: tablica z `B1`, `B2`, `B3`, `C`, `D`).
- Odbiorców zaznacza się dowolnie (checkboxy, nie trzeba własnego poziomu, np. parafialny tylko dla C, diecezjalny tylko dla B2): diecezja/ogólne B1, B2, B3, C, D; strefa B2, B3, C; parafia B3, C. Gości (D, publiczne) mogą wybrać tylko diecezjalni i wyżej.
- C to zawsze młodzi z terenu materiału: materiał parafii widzą tylko jej młodzi, strefy młodzi jej parafii, diecezji młodzi diecezji. Muszą być zweryfikowani.
- Poziom tuż nad sobą można zaznaczyć jako prośbę: `pj.proponer_material(id, array['B1'])`. Kto zarządza tym poziomem, zatwierdza `pj.decidir_material(id, true)`: materiał przechodzi wyżej, a do odbiorców dochodzi zaznaczony poziom. Bez prośby (`pedir` puste) propozycja to po prostu „o jeden poziom wyżej”.
- Młody (C) może zaproponować link lub plik dla młodych swojej parafii; do zatwierdzenia przez moderatora parafii (`de_joven`, podpis „Propuesto por jóvenes de…” bez jego nazwiska).
- **Etykiety**: `etiqueta_auto` ustawia się sama z linku lub pliku (`youtube`, `spotify`, `mp3`, `pdf`, `imagen`, `audio`, `video`, `documento`, `enlace`) i z niej wynika `tipo`. Do tego `etiquetas`: własne etykiety dodającego (do 10; baza usuwa `#`, zamienia na małe litery, usuwa powtórzenia). Szukanie: `where etiquetas @> array['adviento']`.
- Strona dla odbiorców: `select titulo, etiqueta_auto, etiquetas, descripcion, tipo, url, firma, tiempo from pj.materiales` zwraca już tylko to, co zalogowana osoba może zobaczyć.

## Wiadomości wewnętrzne

Pisze się do **zespołu**, nigdy do jednej osoby: `pj.conversaciones` (temat, `para` = B3/B2/B1/A i teren zespołu) i `pj.mensajes` (treść). Najwyżej dwa poziomy w górę:

| Kto pisze | Do kogo może |
|---|---|
| młody (C, zweryfikowany) | moderatorzy jego parafii (B3) lub jego strefy (B2) |
| moderador parroquial (B3) | strefa (B2) lub diecezja (B1) |
| moderador zonal (B2) | diecezja (B1) lub administracja (A) |
| moderador diocesano (B1) | administracja (A) |

Ochrona nieletnich:
- Nikt nie zaczyna rozmowy z młodym; moderatorzy odpowiadają tylko w rozmowie, którą młody zaczął.
- Rozmowę widzi cały zespół adresat i poziomy wyżej (np. wiadomość do parafii widzą też strefa i diecezja). Inny młody jej nie widzi.
- Rozmowy z młodym oznaczone `de_joven`, z niepełnoletnim `de_menor`. Młody podpisuje się tylko imieniem („Joven de Parroquia…”).
- Wiadomości nie da się edytować ani usunąć (archiwum). Zespół może rozmowę zamknąć lub otworzyć ponownie.

## ¡Spontana! (czat) i komentarze

Nie ma prywatnych wiadomości. Młodzi mają **jeden wspólny czat** dla całej Costy (wersja beta), do tego **komentarze pod materiałami** (`pj.comentarios`). **Pokoje** (`pj.salas`, `solo_equipo`) są tylko dla moderatorów: „Moderadores de la Costa” (tworzy `03`) oraz pokoje diecezji, strefy lub parafii, które zakłada ich moderator. Wspólny czat to jedyny wiersz z `solo_equipo = false`; `insert into pj.chat (texto)` bez `sala_id` trafia tam sam.

- Wspólny czat: czytać i pisać mogą tylko zweryfikowani (z kontem). Goście nic nie widzą. Pokój zespołu: moderatorzy z jego terenu i wyżej; młodzi go nie widzą.
- Moderuje A1/A2 (wszystko) i każdy moderator osoby ze swojego terenu (parafialny swoich młodych, diecezjalny całej diecezji).
- Podpis zawsze z konta (`firma`), bez nicków: `Imię Nazwisko – Parafia – Diecezja`; poniżej 18 lat `Imię I. – Parafia – Diecezja`. Moderatorzy mają `insignia`: `MP`, `MZ`, `MD` lub `A` (także w `pj.mensajes`).
- Do 1000 znaków. Antyspam: najwyżej `pj.limite_seguidos()` = 5 wiadomości z rzędu, jeśli nikt nie odpowiedział w ciągu minuty, i `pj.limite_minuto()` = 10 na minutę.
- **Słowa** (`pj.palabras`): lista w bazie, nie w HTML. Zmienia ją **tylko A1/A2** (decyzja mati): w panelu zaznacza/odznacza (`activa`) i dopisuje nowe, dla całej Costy albo jednej diecezji. Moderatorzy B listę tylko widzą. `bloquear` = wiadomość się nie wyśle; `revisar` = zapisuje się ukryta, aż moderator ją pokaże. Porównanie bez wielkich liter, akcentów i trików typu „t0nt0”.
- **Zgłoszenia** (`pj.reportes`): każdy może zgłosić wiadomość lub komentarz; przy 3 zgłoszeniach ukrywa się sama. Moderator terenu autora (przy komentarzach: terenu materiału) ukrywa i pokazuje; nic się nie kasuje i nie edytuje (archiwum, `bitacora`).
- **👍 i 👎**: 👍 to `pj.me_gusta` (wiadomość albo komentarz), 👎 to zgłoszenie z `pj.reportes`. Jedna reakcja na osobę: można dać 👍 albo 👎, nie oba; 👎 zastępuje własny 👍. Cofnięcie 👍 = `delete` własnego wiersza. Nie daje się 👍 sobie, ukrytym wiadomościom ani bez konta. Każdy widzi tylko swoje 👍 (żeby podświetlić przycisk); liczby są w wiadomości: `me_gusta` i `no_me_gusta` (= niezałatwione zgłoszenia). Liczy je baza, ręcznie nie da się ich zmienić, a w Realtime zmiana licznika przychodzi jako `UPDATE` wiadomości. Reakcje nie zapisują się w `bitacora`.
- **Linki w pokojach moderatorów** (Zoom, YouTube…) tylko w pokojach strefy, diecezji i Costy; w pokojach parafii nie. Każdy link (także z czatu młodych) trafia do `pj.enlaces` (nie da się go usunąć ani zmienić) i sprawdza go poziom wyżej: pokój strefy → moderator diecezjalny, pokój diecezji → A1/A2, pokój Costy → A1, czat młodych → A1/A2 i moderator terenu autora. Ustawia `estado` = `correcto` / `sospechoso` (+ `nota`); zapisuje się kto i kiedy.
- Na wspólnym czacie i w komentarzach nikt nie poda numeru telefonu (7 cyfr i więcej), a niepełnoletni nie wkleją linku: żeby kontakt nie przechodził do prywatnych rozmów.
- Czas rzeczywisty na Supabase: `04` dodaje `pj.chat` i `pj.comentarios` do Realtime (respektuje RLS).

## Gość D i formularze

Gość bez konta może wysłać formularz (`pj.formularios`: imię, kontakt, wiadomość, diecezja/parafia, obowiązkowa zgoda na przetwarzanie). Sam nie może niczego odczytać. Formularz czytają A1/A2 i moderatorzy wybranej diecezji lub parafii; oznaczają go jako obsłużony, ale nie mogą zmienić treści. Ochronę przed spamem (np. captcha, limit zgłoszeń) trzeba dodać po stronie serwera lub strony.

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
