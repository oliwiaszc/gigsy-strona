-- =====================================================================
-- gigsy: baza danych w Supabase
-- Jak użyć: Supabase -> SQL Editor -> New query -> wklej CAŁY plik -> Run.
-- Plik można bezpiecznie uruchomić ponownie: niczego nie kasuje.
--
-- Co tu jest:
--   ogloszenia          ogłoszenia (publicznie widać tylko zatwierdzone)
--   ogloszenia_kontakt  e-maile i dane opiekunów (widzi tylko moderacja)
--   filtr_slowa         lista słów filtra (moderacja dopisuje w panelu)
--   admini              konta zespołu z dostępem do panelu (dopisujecie ręcznie)
--   profile             konta użytkowników (młodzież / dorośli)
--   zgloszenia          zgłoszenia ogłoszeń przez zalogowanych użytkowników
--   dodaj_ogloszenie()  jedyna droga dodania lub edycji ogłoszenia: sprawdza
--                       dane, puszcza przez filtr i zapisuje (tylko po zalogowaniu)
-- =====================================================================

-- ---------- tabele ----------------------------------------------------
create table if not exists public.admini(
  email text primary key,
  nazwa text not null
);

create table if not exists public.ogloszenia(
  id          uuid primary key default gen_random_uuid(),
  rodzaj      text not null check (rodzaj in ('zlecenie','oferta')),
  tytul       text not null,
  opis        text not null,
  miasto      text not null,
  dzielnica   text,
  dane        jsonb not null default '{}',   -- publiczne szczegóły (kwota, dni, wiek...)
  status      text not null default 'mod' check (status in ('ok','mod','rej')),
  powody      jsonb not null default '[]',   -- co wykrył filtr
  klucz       text,                          -- do wykrywania powtórzeń
  ip          text,                          -- skrót adresu IP (limit ogłoszeń)
  mod_kto     text,
  mod_kiedy   timestamptz,
  created_at  timestamptz not null default now()
);
create index if not exists ogloszenia_status_idx on public.ogloszenia(status, created_at desc);
create index if not exists ogloszenia_klucz_idx  on public.ogloszenia(klucz);
create index if not exists ogloszenia_ip_idx     on public.ogloszenia(ip, created_at);

create table if not exists public.ogloszenia_kontakt(
  id            uuid primary key references public.ogloszenia(id) on delete cascade,
  email         text,
  telefon       text,
  nazwisko      text,
  opiekun_imie  text,
  opiekun_email text
);

create table if not exists public.profile(
  id            uuid primary key references auth.users(id) on delete cascade,
  rola          text not null check (rola in ('mlody','dorosly')),
  imie          text not null,
  nazwisko      text not null,
  wiek          int,
  email         text not null,
  telefon       text,
  opiekun_imie  text,
  opiekun_email text,
  -- MIEJSCE NA PRZYSZŁOŚĆ: dziś tylko deklaracja w formularzu; 'potwierdzona' = opiekun kliknął w link (do zrobienia)
  opiekun_zgoda text not null default 'nie_dotyczy' check (opiekun_zgoda in ('nie_dotyczy','zadeklarowana','potwierdzona')),
  created_at    timestamptz not null default now(),
  constraint wiek_mlodego check (rola <> 'mlody' or wiek between 15 and 18)
);

alter table public.ogloszenia add column if not exists autor uuid references auth.users(id) on delete cascade;
create index if not exists ogloszenia_autor_idx on public.ogloszenia(autor);
alter table public.ogloszenia drop constraint if exists ogloszenia_status_check;
alter table public.ogloszenia add constraint ogloszenia_status_check check (status in ('ok','mod','rej','koniec'));

-- zgłoszenia ogłoszeń przez użytkowników (widzi je tylko zespół, przez panel)
create table if not exists public.zgloszenia(
  id          bigint generated always as identity primary key,
  ogloszenie  uuid not null references public.ogloszenia(id) on delete cascade,
  autor       uuid not null references auth.users(id) on delete cascade,
  powod       text not null,
  opis        text,
  created_at  timestamptz not null default now(),
  unique (ogloszenie, autor)
);

create table if not exists public.filtr_slowa(
  id         bigint generated always as identity primary key,
  s          text not null,        -- postać znormalizowana (bez polskich znaków)
  tryb       text not null check (tryb in ('pre','in','eq','fraza','wyjatek')),
  kategoria  text not null,
  oryginal   text,
  dodal      text,                 -- kto z zespołu dopisał (puste = lista startowa)
  created_at timestamptz not null default now(),
  unique (s, tryb, kategoria)
);

-- ---------- funkcje pomocnicze -----------------------------------------
create or replace function public.gigsy_norm(t text) returns text
language sql immutable set search_path = public as $$
  select lower(translate(coalesce(t,''),
    'ĄĆĘŁŃÓŚŹŻąćęłńóśźżÄÖÜäöüÉéÁáÍíÚú',
    'ACELNOSZZacelnoszzAOUaouEeAaIiUu'))
$$;

create or replace function public.gigsy_collapse(t text) returns text
language sql immutable set search_path = public as $$
  select regexp_replace(t, '(.)\1+', '\1', 'g')
$$;

create or replace function public.gigsy_klucz(t text, d text) returns text
language sql immutable set search_path = public as $$
  select gigsy_collapse(regexp_replace(gigsy_norm(coalesce(t,'') || ' ' || coalesce(d,'')), '[^a-z]', '', 'g'))
$$;

-- tekst -> lista wyrazów odpornych na triki (k*rwa, kurw4, k u r w a, kuuurwa)
create or replace function public.gigsy_tokeny(raw text) returns text[]
language plpgsql immutable set search_path = public as $$
declare
  txt text := gigsy_norm(raw);
  m   text;
  w   text;
  wyn text[] := '{}';
begin
  -- "k u r w a", "k.u.r.w.a" -> "kurwa"
  for m in
    select (regexp_matches(txt,
      '(?:^|[\s,;:()])((?:[a-z0-9@$*!|][\s.\-_,|/\\]{1,2}){2,}[a-z0-9@$*!|])(?=$|[\s,;:().!?])', 'g'))[1]
  loop
    txt := replace(txt, m, regexp_replace(m, '[\s.\-_,|/\\]', '', 'g'));
  end loop;
  foreach w in array regexp_split_to_array(txt, '[^a-z0-9@$*!|]+') loop
    continue when w = '';
    if w ~ '[a-z*]' and w ~ '[0-9@$!|]' then
      w := translate(w, '013457@$!|', 'oieastasii');
    end if;
    w := gigsy_collapse(replace(replace(w, '!', ''), '|', ''));
    if w ~ '[a-z*]' then wyn := wyn || w; end if;
  end loop;
  return wyn;
end $$;

-- dopasowanie wyrazu zawierającego * (ch*j) do słowa z listy
create or replace function public.gigsy_trafia(w text, wz text, tr text) returns boolean
language plpgsql immutable set search_path = public as $$
declare i int;
begin
  if length(replace(w, '*', '')) < 2 then return false; end if;
  if tr = 'eq'  then return length(w) = length(wz) and wz like replace(w, '*', '_'); end if;
  if tr = 'pre' then return length(w) >= length(wz) and wz like replace(left(w, length(wz)), '*', '_'); end if;
  for i in 1 .. greatest(length(w) - length(wz) + 1, 0) loop
    if wz like replace(substr(w, i, length(wz)), '*', '_') then return true; end if;
  end loop;
  return false;
end $$;

create or replace function public.gigsy_dodaj(f jsonb, cat text, hit text) returns jsonb
language sql immutable set search_path = public as $$
  select case when coalesce(f->cat, '[]'::jsonb) @> to_jsonb(array[hit]) then f
              else jsonb_set(f, array[cat], coalesce(f->cat, '[]'::jsonb) || to_jsonb(hit)) end
$$;

create or replace function public.gigsy_etykieta(cat text) returns text
language sql immutable set search_path = public as $$
  select case cat
    when 'wulgaryzmy'     then 'Wulgaryzmy'
    when 'dorosle'        then 'Treści dla dorosłych'
    when 'bezpieczenstwo' then 'Sygnał ostrzegawczy (bezpieczeństwo nieletnich)'
    when 'przemoc'        then 'Przemoc lub mowa nienawiści'
    when 'uzywki'         then 'Używki lub niebezpieczne przedmioty'
    when 'oszustwo'       then 'Możliwe oszustwo lub spam'
    when 'kontakt'        then 'Dane kontaktowe poza serwisem'
    when 'noc'            then 'Praca w nocy'
    when 'jakosc'         then 'Bełkot lub niska jakość'
    when 'kwota'          then 'Nietypowo wysoka kwota'
    when 'duplikat'       then 'Powtórzone ogłoszenie'
    when 'limit'          then 'Dużo ogłoszeń w krótkim czasie'
    else cat end
$$;

-- ---------- FILTR ------------------------------------------------------
-- zwraca listę powodów; pusta lista = ogłoszenie czyste
drop function if exists public.filtr_sprawdz(jsonb,text[],text[],int,text,text,text,text);
create or replace function public.filtr_sprawdz(
  p_pola jsonb, p_imiona text[], p_emaile text[], p_kwota int, p_jednostka text,
  p_tytul text, p_opis text, p_ip text, p_bez uuid default null) returns jsonb
language plpgsql stable set search_path = public as $$
declare
  f jsonb := '{}';
  calosc text; toks text[]; pt text; r record; pole record;
  b text; litery text; nv int; du int; ma int; znaki text; slowa text[]; mx int;
  nm text; lim int; kl text; ile int;
begin
  calosc := coalesce((select string_agg(value, ' ' || chr(10) || ' ') from jsonb_each_text(p_pola) where value <> ''), '')
         || ' ' || coalesce(array_to_string(p_imiona, ' '), '')
         || ' ' || coalesce((select string_agg(split_part(e, '@', 1), ' ') from unnest(p_emaile) e), '');
  toks := gigsy_tokeny(calosc);

  -- 1. słowa z listy
  for r in
    select distinct fs.kategoria, t.w
    from unnest(toks) as t(w)
    join filtr_slowa fs on fs.tryb in ('pre','in','eq') and (
      case when strpos(t.w, '*') > 0 then gigsy_trafia(t.w, fs.s, fs.tryb)
           else (fs.tryb = 'eq'  and t.w = fs.s)
             or (fs.tryb = 'pre' and left(t.w, length(fs.s)) = fs.s)
             or (fs.tryb = 'in'  and strpos(t.w, fs.s) > 0) end)
    where not exists (select 1 from filtr_slowa a where a.tryb = 'wyjatek' and left(t.w, length(a.s)) = a.s)
  loop
    f := gigsy_dodaj(f, r.kategoria, r.w);
  end loop;

  -- 2. frazy
  pt := ' ' || array_to_string(toks, ' ') || ' ';
  for r in select fs.kategoria, coalesce(fs.oryginal, fs.s) as o from filtr_slowa fs
           where fs.tryb = 'fraza' and strpos(pt, ' ' || fs.s) > 0 loop
    f := gigsy_dodaj(f, r.kategoria, btrim(r.o));
  end loop;

  -- 3. kontakt, noc i jakość - pole po polu
  for pole in select key as k, value as v from jsonb_each_text(p_pola) where value <> '' loop
    if exists (select 1 from regexp_matches(pole.v, '(?:\+?\d[\s\-.()/]{0,2}){9,}', 'g') as mm(x)
               where length(regexp_replace(mm.x[1], '\D', '', 'g')) >= 9) then
      f := gigsy_dodaj(f, 'kontakt', 'numer telefonu (' || pole.k || ')'); end if;
    if pole.v ~* '[a-z0-9._%+-]+\s*(@|\(at\)|\[at\]|\mmalpa\M)\s*[a-z0-9-]+\s*(\.|\mkropka\M)\s*[a-z]{2,}' then
      f := gigsy_dodaj(f, 'kontakt', 'adres e-mail (' || pole.k || ')'); end if;
    if pole.v ~* '(https?://|www\.)|\m[a-z0-9-]{2,}\s?\.\s?(pl|com|net|org|eu|io|me|gg|xyz|info|ru|ly|link|shop|online|app|site|tv)\M' then
      f := gigsy_dodaj(f, 'kontakt', 'link (' || pole.k || ')'); end if;
    if pole.v ~* '(^|\s)@[a-z0-9_.]{3,}' then
      f := gigsy_dodaj(f, 'kontakt', '@nazwa (' || pole.k || ')'); end if;
    if pole.v ~* '\m(2[1-3]|0?[0-4])[:.][0-5]\d\M|\mgodz\w*\.?\s*(2[1-3]|0?[0-4])\M' then
      f := gigsy_dodaj(f, 'noc', 'godzina nocna (' || pole.k || ')'); end if;

    b := gigsy_norm(pole.v);
    litery := regexp_replace(b, '[^a-z]', '', 'g');
    if b ~ '([a-z])\1{4,}' then f := gigsy_dodaj(f, 'jakosc', 'powtórzone litery (' || pole.k || ')'); end if;
    if exists (select 1 from regexp_split_to_table(b, '[^a-z]+') x where length(x) > 28) then
      f := gigsy_dodaj(f, 'jakosc', 'bardzo długi wyraz (' || pole.k || ')'); end if;
    if regexp_replace(b, '[^a-z]', ' ', 'g') ~ '[bcdfghjklmnpqrstvwxz]{7,}' then
      f := gigsy_dodaj(f, 'jakosc', 'zlepek spółgłosek (' || pole.k || ')'); end if;
    if length(litery) >= 15 then
      nv := length(regexp_replace(litery, '[^aeiouy]', '', 'g'));
      if nv::numeric / length(litery) < .25 or nv::numeric / length(litery) > .75 then
        f := gigsy_dodaj(f, 'jakosc', 'tekst nie wygląda na zdania (' || pole.k || ')'); end if;
      if length(litery) >= 25 and (select count(distinct c) from regexp_split_to_table(litery, '') c) < 7 then
        f := gigsy_dodaj(f, 'jakosc', 'bardzo mało różnych liter (' || pole.k || ')'); end if;
    end if;
    du := length(regexp_replace(pole.v, '[^A-ZĄĆĘŁŃÓŚŹŻ]', '', 'g'));
    ma := length(regexp_replace(pole.v, '[^a-ząćęłńóśźż]', '', 'g'));
    if du + ma >= 10 and du::numeric / (du + ma) > .6 then
      f := gigsy_dodaj(f, 'jakosc', 'pisane wielkimi literami (' || pole.k || ')'); end if;
    znaki := regexp_replace(pole.v, '\s', '', 'g');
    if length(znaki) >= 6 and length(regexp_replace(znaki, '[^a-zA-Z0-9ąćęłńóśźżĄĆĘŁŃÓŚŹŻ]', '', 'g'))::numeric / length(znaki) < .6 then
      f := gigsy_dodaj(f, 'jakosc', 'dużo symboli lub emoji (' || pole.k || ')'); end if;
    slowa := array(select x from regexp_split_to_table(b, '[^a-z]+') x where length(x) > 1);
    if coalesce(array_length(slowa, 1), 0) >= 6 then
      mx := (select max(c) from (select count(*) c from unnest(slowa) x group by x) q);
      if mx >= 5 and mx::numeric / array_length(slowa, 1) >= .4 then
        f := gigsy_dodaj(f, 'jakosc', 'to samo słowo wiele razy (' || pole.k || ')'); end if;
    end if;
  end loop;

  -- 4. imiona i nazwiska
  foreach nm in array coalesce(p_imiona, '{}') loop
    nm := btrim(coalesce(nm, ''));
    continue when nm = '';
    if nm ~ '^[\d\s.]+$' or nm ~ '[^a-zA-Z0-9ąćęłńóśźżĄĆĘŁŃÓŚŹŻäöüéÄÖÜÉ\s''.\-]' then
      f := gigsy_dodaj(f, 'jakosc', 'dziwne znaki w imieniu lub nazwisku: ' || nm);
    elsif nm ~ '[a-ząćęłńóśźż][A-ZĄĆĘŁŃÓŚŹŻ]' then
      f := gigsy_dodaj(f, 'jakosc', 'losowe wielkie litery w imieniu: ' || nm);
    elsif length(nm) < 2 or nm !~ '[aeiouyąęóAEIOUYĄĘÓ]'
       or gigsy_norm(nm) ~ '([a-z])\1{4,}' or gigsy_norm(nm) ~ '[bcdfghjklmnpqrstvwxz]{5,}' then
      f := gigsy_dodaj(f, 'jakosc', 'imię lub nazwisko wygląda na losowe: ' || nm);
    end if;
  end loop;

  -- 5. kwota
  lim := case p_jednostka when 'za godz.' then 150 when 'godzinę' then 150
                          when 'za wizytę' then 300 when 'wizytę' then 300
                          when 'za całość' then 800 when 'całe zadanie' then 800 end;
  if lim is not null and p_kwota > lim then
    f := gigsy_dodaj(f, 'kwota', p_kwota || ' zł ' || p_jednostka); end if;

  -- 6. powtórzenia i limit
  kl := gigsy_klucz(p_tytul, p_opis);
  if kl <> '' and exists (select 1 from ogloszenia o where o.klucz = kl and o.status not in ('rej','koniec') and o.id is distinct from p_bez) then
    f := gigsy_dodaj(f, 'duplikat', 'takie samo ogłoszenie już istnieje'); end if;
  if p_ip is not null then
    ile := (select count(*) from ogloszenia o where o.ip = p_ip and o.created_at > now() - interval '1 hour');
    if ile >= 3 then f := gigsy_dodaj(f, 'limit', ile || ' ogłoszeń w ostatniej godzinie'); end if;
  end if;

  return coalesce((
    select jsonb_agg(jsonb_build_object('cat', e.key, 'label', gigsy_etykieta(e.key),
             'hits', (select jsonb_agg(h) from (select h from jsonb_array_elements(e.value) h limit 12) q)))
    from jsonb_each(f) e), '[]'::jsonb);
end $$;

-- ---------- KONTA UŻYTKOWNIKÓW -----------------------------------------
create or replace function public.moj_profil() returns jsonb
language sql stable security definer set search_path = public as $$
  select to_jsonb(pr) - 'created_at' from profile pr where pr.id = auth.uid()
$$;

create or replace function public.zapisz_profil(p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  uid  uuid := auth.uid();
  mail text;
  rol  text := p->>'rola';
  im   text := btrim(coalesce(p->>'imie', ''));
  na   text := btrim(coalesce(p->>'nazwisko', ''));
  wi   int  := case when p->>'wiek' ~ '^\d{2}$' then (p->>'wiek')::int end;
  te   text := nullif(btrim(coalesce(p->>'telefon', '')), '');
  oi   text; om text; zg text := 'nie_dotyczy';
begin
  if uid is null then raise exception 'Zaloguj się.'; end if;
  select email into mail from auth.users where id = uid;
  if rol is null or rol not in ('mlody','dorosly') then raise exception 'Wybierz rodzaj konta.'; end if;
  if exists (select 1 from profile where id = uid and rola <> rol) then raise exception 'Rodzaju konta nie można zmienić.'; end if;
  if length(im) not between 1 and 30 then raise exception 'Podaj imię.'; end if;
  if length(na) not between 1 and 40 then raise exception 'Podaj nazwisko.'; end if;
  if length(coalesce(te, '')) > 30 then raise exception 'Telefon jest za długi.'; end if;
  if rol = 'mlody' then
    if wi is null or wi not between 15 and 18 then raise exception 'Konto „Chcę dorobić” jest dla osób w wieku 15–18 lat.'; end if;
    if wi < 18 then
      oi := btrim(coalesce(p->>'opiekun_imie', ''));
      om := lower(btrim(coalesce(p->>'opiekun_email', '')));
      if length(oi) not between 3 and 80 then raise exception 'Podaj imię i nazwisko opiekuna.'; end if;
      if om !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then raise exception 'Podaj poprawny e-mail opiekuna.'; end if;
      if coalesce(p->'zgoda_opiekuna', 'false'::jsonb) <> 'true'::jsonb then raise exception 'Potrzebna jest zgoda opiekuna.'; end if;
      zg := 'zadeklarowana';
    end if;
  else
    if coalesce(p->'pelnoletni', 'false'::jsonb) <> 'true'::jsonb then raise exception 'Zlecenia mogą dodawać tylko osoby pełnoletnie.'; end if;
    wi := null;
  end if;
  if coalesce(p->'zgody', 'false'::jsonb) <> 'true'::jsonb then raise exception 'Zaakceptuj regulamin i zgodę na przetwarzanie danych.'; end if;

  insert into profile(id, rola, imie, nazwisko, wiek, email, telefon, opiekun_imie, opiekun_email, opiekun_zgoda)
  values (uid, rol, im, na, wi, mail, te, oi, om, zg)
  on conflict (id) do update set imie = excluded.imie, nazwisko = excluded.nazwisko, wiek = excluded.wiek,
    email = excluded.email, telefon = excluded.telefon, opiekun_imie = excluded.opiekun_imie,
    opiekun_email = excluded.opiekun_email,
    opiekun_zgoda = case when profile.opiekun_zgoda = 'potwierdzona' and profile.opiekun_email = excluded.opiekun_email
                         then 'potwierdzona' else excluded.opiekun_zgoda end;
  return moj_profil();
end $$;

-- usunięcie konta razem z ogłoszeniami (prawo do usunięcia danych)
create or replace function public.usun_konto() returns void
language plpgsql security definer set search_path = public, auth as $$
begin
  if auth.uid() is null then raise exception 'Zaloguj się.'; end if;
  delete from auth.users where id = auth.uid();
end $$;

-- ---------- MOJE OGŁOSZENIA ---------------------------------------------
create or replace function public.moje_ogloszenia() returns jsonb
language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', o.id, 'rodzaj', o.rodzaj, 'tytul', o.tytul, 'opis', o.opis,
           'miasto', o.miasto, 'dzielnica', o.dzielnica, 'dane', o.dane, 'status', o.status, 'created_at', o.created_at)
           order by o.created_at desc), '[]'::jsonb)
  from ogloszenia o where o.autor = auth.uid()
$$;

create or replace function public.moje_ogloszenie(p_id uuid, p_akcja text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'Zaloguj się.'; end if;
  if not exists (select 1 from ogloszenia where id = p_id and autor = auth.uid()) then raise exception 'Nie znaleziono ogłoszenia.'; end if;
  if p_akcja = 'zakoncz' then update ogloszenia set status = 'koniec' where id = p_id and status in ('ok','mod');
  elsif p_akcja = 'usun' then delete from ogloszenia where id = p_id;
  else raise exception 'Nieznana akcja.'; end if;
end $$;

-- ---------- ZGŁASZANIE OGŁOSZEŃ PRZEZ UŻYTKOWNIKÓW -----------------------
-- każde zgłoszenie dopisuje powód "Zgłoszenie użytkownika" (widać go w panelu);
-- po 2 zgłoszeniach od różnych osób (od ostatniej decyzji zespołu) ogłoszenie
-- znika z tablicy i wraca do kolejki moderacji; zespół decyduje, czy wraca na stronę
create or replace function public.zglos_ogloszenie(p_id uuid, p_powod text, p_opis text default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  LISTA text[] := array['Nieodpowiednie treści','Podejrzane lub niebezpieczne','Oszustwo lub spam','Inne'];
  uid uuid := auth.uid();
  o   ogloszenia;
  op  text := nullif(btrim(coalesce(p_opis, '')), '');
  PROG int := 2;   -- ile zgłoszeń zdejmuje ogłoszenie z tablicy
  ile int;
begin
  if uid is null then raise exception 'Zaloguj się, żeby zgłosić ogłoszenie.'; end if;
  if p_powod is null or not (p_powod = any(LISTA)) then raise exception 'Wybierz powód zgłoszenia.'; end if;
  if length(coalesce(op, '')) > 300 then raise exception 'Opis może mieć najwyżej 300 znaków.'; end if;
  select * into o from ogloszenia where id = p_id;
  if not found or o.status <> 'ok' then raise exception 'To ogłoszenie nie jest już widoczne.'; end if;
  if o.autor = uid then raise exception 'Nie możesz zgłosić własnego ogłoszenia.'; end if;
  if exists (select 1 from zgloszenia where ogloszenie = p_id and autor = uid) then
    return jsonb_build_object('status', case when exists (select 1 from zgloszenia where ogloszenie = p_id and autor = uid
      and created_at > coalesce(o.mod_kiedy, '-infinity'::timestamptz)) then 'juz' else 'sprawdzone' end);
  end if;
  if (select count(*) from zgloszenia where autor = uid and created_at > now() - interval '1 day') >= 10 then
    raise exception 'Wysłano już dużo zgłoszeń. Spróbuj jutro albo napisz do nas.';
  end if;
  insert into zgloszenia(ogloszenie, autor, powod, opis) values (p_id, uid, p_powod, op);
  select count(*) into ile from zgloszenia where ogloszenie = p_id and created_at > coalesce(o.mod_kiedy, '-infinity'::timestamptz);
  update ogloszenia set status = case when ile >= PROG then 'mod' else status end,
    powody = coalesce(powody, '[]'::jsonb) || jsonb_build_array(jsonb_build_object(
      'cat', 'zgloszenie', 'label', 'Zgłoszenie użytkownika',
      'hits', jsonb_build_array(p_powod || coalesce(': ' || op, '')
        || ' (' || coalesce((select imie || ' ' || nazwisko from profile where id = uid), 'konto') || ', '
        || coalesce(auth.jwt()->>'email', '') || ')')))
  where id = p_id;
  return jsonb_build_object('status', 'ok', 'ukryte', ile >= PROG);
end $$;

-- ---------- DODAWANIE I EDYCJA OGŁOSZENIA (jedyna droga z zewnątrz) -------
create or replace function public.dodaj_ogloszenie(p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
#variable_conflict use_variable
declare
  MIASTA    text[] := array['Gliwice'];   -- dopisując miasto, dopisz je też w index.html (CITIES)
  KATEGORIE text[] := array['zwierzaki','korki','dzieci','dom','zakupy','tech','szkola','wydarzenia'];
  DNI       text[] := array['pon','wt','śr','czw','pt','sob','nd'];
  uid  uuid := auth.uid();
  pr   profile;
  eid  uuid;
  rodz text := p->>'rodzaj';
  tyt  text := btrim(coalesce(p->>'tytul', ''));
  opi  text := btrim(coalesce(p->>'opis', ''));
  mia  text := p->>'miasto';
  dzi  text := nullif(btrim(coalesce(p->>'dzielnica', '')), '');
  hdr jsonb; ipx text; ip_ text;
  dane jsonb; pola jsonb; imiona text[]; emaile text[];
  kw int; jed text; kat text; cze text; ter text; czas text; minw int;
  kats text[]; dni_ text[]; godz text;
  powody jsonb; st text; nid uuid; zg jsonb;
begin
  if uid is null then raise exception 'Zaloguj się, żeby dodać ogłoszenie.'; end if;
  select * into pr from profile where id = uid;
  if not found then raise exception 'Najpierw uzupełnij swój profil w zakładce „Moje konto”.'; end if;
  if p->>'id' ~ '^[0-9a-f-]{36}$' then
    eid := (p->>'id')::uuid;
    if not exists (select 1 from ogloszenia where id = eid and autor = uid) then raise exception 'Nie znaleziono ogłoszenia do edycji.'; end if;
  end if;

  -- limit ogłoszeń i blokada zalewu
  begin hdr := nullif(current_setting('request.headers', true), '')::jsonb; exception when others then hdr := null; end;
  ipx := coalesce(nullif(btrim(split_part(hdr->>'x-forwarded-for', ',', 1)), ''), hdr->>'cf-connecting-ip');
  ip_ := case when ipx is null then null else md5('gigsy|' || ipx) end;
  if eid is null then
    if (select count(*) from ogloszenia where (autor = uid or (ip_ is not null and ip = ip_)) and created_at > now() - interval '1 hour') >= 15 then
      raise exception 'Za dużo ogłoszeń w krótkim czasie. Spróbuj ponownie za godzinę.';
    end if;
    if (select count(*) from ogloszenia where created_at > now() - interval '10 minutes') >= 300 then
      raise exception 'Serwis jest chwilowo przeciążony. Spróbuj za kilka minut.';
    end if;
  end if;

  -- wspólne pola
  if rodz is null or rodz not in ('zlecenie','oferta') then raise exception 'Nieznany rodzaj ogłoszenia.'; end if;
  if eid is not null and (select rodzaj from ogloszenia where id = eid) <> rodz then raise exception 'Nie można zmienić rodzaju ogłoszenia.'; end if;
  if length(tyt) not between 3 and 70 then raise exception 'Tytuł musi mieć od 3 do 70 znaków.'; end if;
  if length(opi) < 20 or length(opi) > (case rodz when 'zlecenie' then 600 else 500 end) then
    raise exception 'Opis ma złą długość.'; end if;
  if mia is null or not (mia = any(MIASTA)) then raise exception 'Wybierz miasto z listy.'; end if;
  if length(coalesce(dzi, '')) > 60 then raise exception 'Dzielnica jest za długa.'; end if;

  if rodz = 'zlecenie' then
    if pr.rola <> 'dorosly' then raise exception 'Zlecenia dodają osoby dorosłe. Ty możesz dodać ofertę pomocy.'; end if;
    kat  := p->>'kategoria';
    kw   := case when p->>'kwota' ~ '^\d{1,5}$' then (p->>'kwota')::int end;
    jed  := p->>'kwota_za';
    cze  := p->>'czestotliwosc';
    ter  := btrim(coalesce(p->>'termin', ''));
    czas := nullif(btrim(coalesce(p->>'czas', '')), '');
    minw := case when p->>'min_wiek' ~ '^\d{2}$' then (p->>'min_wiek')::int end;
    if kat is null or not (kat = any(KATEGORIE)) then raise exception 'Wybierz kategorię.'; end if;
    if kw is null or kw not between 5 and 1000 then raise exception 'Kwota musi wynosić od 5 do 1000 zł.'; end if;
    if jed is null or jed not in ('za godz.','za wizytę','za całość') then raise exception 'Wybierz, za co jest kwota.'; end if;
    if cze is null or cze not in ('Jednorazowo','Regularnie') then raise exception 'Wybierz, jak często.'; end if;
    if length(ter) not between 1 and 80 then raise exception 'Podaj termin.'; end if;
    if length(coalesce(czas, '')) > 60 then raise exception 'Czas trwania jest za długi.'; end if;
    if minw is null or minw not between 15 and 18 then raise exception 'Wybierz minimalny wiek.'; end if;
    if coalesce(p->'bezpieczne', 'false'::jsonb) <> 'true'::jsonb then raise exception 'Potwierdź, że zadanie jest bezpieczne.'; end if;
    dane := jsonb_build_object('kat', kat, 'kwota', kw, 'kwota_za', jed, 'termin', ter, 'czas', czas,
                               'czestotliwosc', cze, 'min_wiek', minw, 'kto', pr.imie);
    pola := jsonb_build_object('Tytuł', tyt, 'Opis', opi, 'Termin', ter, 'Ile potrwa', czas, 'Dzielnica', dzi);
    imiona := array[pr.imie, pr.nazwisko]; emaile := array[pr.email];
  else
    if pr.rola <> 'mlody' then raise exception 'Oferty pomocy dodaje młodzież. Ty możesz dodać zlecenie.'; end if;
    kats := array(select jsonb_array_elements_text(case when jsonb_typeof(p->'kategorie') = 'array' then p->'kategorie' else '[]' end));
    dni_ := array(select jsonb_array_elements_text(case when jsonb_typeof(p->'dni') = 'array' then p->'dni' else '[]' end));
    godz := nullif(btrim(coalesce(p->>'godziny', '')), '');
    kw   := case when p->>'stawka' ~ '^\d{1,5}$' then (p->>'stawka')::int end;
    jed  := p->>'stawka_za';
    if coalesce(array_length(kats, 1), 0) = 0 or not (kats <@ KATEGORIE) then raise exception 'Zaznacz kategorie.'; end if;
    if coalesce(array_length(dni_, 1), 0) = 0 or not (dni_ <@ DNI) then raise exception 'Zaznacz dni.'; end if;
    if length(coalesce(godz, '')) > 60 then raise exception 'Godziny są za długie.'; end if;
    if kw is null or kw not between 5 and 500 then raise exception 'Stawka musi wynosić od 5 do 500 zł.'; end if;
    if jed is null or jed not in ('godzinę','wizytę','całe zadanie') then raise exception 'Wybierz, za co jest stawka.'; end if;
    dane := jsonb_build_object('kto', pr.imie || ' ' || upper(left(pr.nazwisko, 1)) || '.', 'wiek', pr.wiek, 'kategorie', to_jsonb(kats),
                               'dni', to_jsonb(dni_), 'godziny', godz, 'stawka', kw, 'stawka_za', jed);
    pola := jsonb_build_object('Tytuł', tyt, 'Opis', opi, 'Godziny', godz, 'Dzielnica', dzi);
    imiona := array_remove(array[pr.imie, pr.nazwisko, pr.opiekun_imie], null);
    emaile := array_remove(array[pr.email, pr.opiekun_email], null);
  end if;

  powody := filtr_sprawdz(pola, imiona, emaile, kw, jed, tyt, opi, case when eid is null then ip_ end, eid);
  st := case when jsonb_array_length(powody) = 0 then 'ok' else 'mod' end;
  -- ogłoszenie odrzucone przez zespół po edycji wraca do kolejki, a nie od razu na stronę
  if eid is not null and st = 'ok' and (select status from ogloszenia where id = eid) = 'rej' then st := 'mod'; end if;
  -- zgłoszenia użytkowników czekające na decyzję zespołu: edycja ich nie kasuje,
  -- a ogłoszenie ukryte po zgłoszeniach zostaje ukryte
  if eid is not null then
    select coalesce(jsonb_agg(f), '[]'::jsonb) into zg from ogloszenia o, jsonb_array_elements(coalesce(o.powody, '[]'::jsonb)) f
      where o.id = eid and o.status in ('ok','mod') and f->>'cat' = 'zgloszenie';
    if jsonb_array_length(zg) > 0 then
      powody := powody || zg;
      if (select status from ogloszenia where id = eid) = 'mod' then st := 'mod'; end if;
    end if;
  end if;

  if eid is null then
    insert into ogloszenia(rodzaj, tytul, opis, miasto, dzielnica, dane, status, powody, klucz, ip, autor)
    values (rodz, tyt, opi, mia, dzi, dane, st, powody, gigsy_klucz(tyt, opi), ip_, uid)
    returning id into nid;
  else
    update ogloszenia set tytul = tyt, opis = opi, miasto = mia, dzielnica = dzi, dane = dane, status = st,
      powody = powody, klucz = gigsy_klucz(tyt, opi), mod_kto = null, mod_kiedy = null
    where id = eid;
    nid := eid;
  end if;
  insert into ogloszenia_kontakt(id, email, telefon, nazwisko, opiekun_imie, opiekun_email)
  values (nid, pr.email, pr.telefon, pr.nazwisko, pr.opiekun_imie, pr.opiekun_email)
  on conflict (id) do update set email = excluded.email, telefon = excluded.telefon, nazwisko = excluded.nazwisko,
    opiekun_imie = excluded.opiekun_imie, opiekun_email = excluded.opiekun_email;

  -- autor dostaje tylko informację, czy ogłoszenie jest już widoczne (bez powodów, żeby nie dało się obchodzić filtra)
  return jsonb_build_object('status', st, 'id', nid);
end $$;

-- ---------- moderacja --------------------------------------------------
create or replace function public.is_admin() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from admini where email = lower(coalesce(auth.jwt()->>'email', '')))
$$;

-- kto i kiedy zdecydował (ustawiane przez bazę, nie przez przeglądarkę)
create or replace function public.gigsy_decyzja() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.status is distinct from old.status then
    new.mod_kto := case when new.status = 'koniec' then 'autor'
                        else coalesce((select nazwa from admini where email = lower(coalesce(auth.jwt()->>'email', ''))), 'system') end;
    new.mod_kiedy := now();
  end if;
  return new;
end $$;
drop trigger if exists gigsy_decyzja on public.ogloszenia;
create trigger gigsy_decyzja before update on public.ogloszenia for each row execute function public.gigsy_decyzja();

-- lista dla panelu moderacji (z danymi kontaktowymi); przy okazji sprząta stare odrzucone
create or replace function public.moderacja_lista() returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'Brak dostępu.'; end if;
  delete from ogloszenia where status = 'rej' and mod_kiedy < now() - interval '30 days';
  return coalesce((select jsonb_agg(to_jsonb(o) - 'ip' - 'klucz' || jsonb_build_object('kontakt', to_jsonb(k) - 'id') order by o.created_at desc)
    from (select * from ogloszenia where status <> 'koniec' order by created_at desc limit 1000) o
    left join ogloszenia_kontakt k on k.id = o.id), '[]'::jsonb);
end $$;

-- decyzja zespołu w sprawie zgłoszonego ogłoszenia:
--   'zostaw'  zgłoszenie nieuzasadnione: ogłoszenie wraca/zostaje na tablicy, zgłoszenia się zerują
--   'zdejmij' ogłoszenie trafia do odrzuconych
create or replace function public.zgloszenie_decyzja(p_id uuid, p_akcja text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'Brak dostępu.'; end if;
  if p_akcja = 'zostaw' then
    update ogloszenia set status = 'ok',
      powody = coalesce((select jsonb_agg(f) from jsonb_array_elements(coalesce(powody, '[]'::jsonb)) f where f->>'cat' <> 'zgloszenie'), '[]'::jsonb),
      mod_kiedy = now(),
      mod_kto = coalesce((select nazwa from admini where email = lower(coalesce(auth.jwt()->>'email', ''))), 'system')
    where id = p_id;
  elsif p_akcja = 'zdejmij' then
    update ogloszenia set status = 'rej' where id = p_id;
  else raise exception 'Nieznana akcja.'; end if;
end $$;

-- nowe słowo filtra: sama normalizacja i podpis autora
create or replace function public.gigsy_nowe_slowo() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  new.oryginal := btrim(coalesce(new.oryginal, new.s));
  if new.s is null then new.s := gigsy_collapse(gigsy_norm(new.oryginal)); end if;
  if new.tryb = 'wyjatek' then new.kategoria := 'wyjatek';
  elsif strpos(btrim(new.s), ' ') > 0 then new.tryb := 'fraza'; end if;
  if auth.jwt() is not null and auth.jwt()->>'email' is not null then
    new.dodal := coalesce((select nazwa from admini where email = lower(auth.jwt()->>'email')), new.dodal);
  end if;
  if length(btrim(new.s)) < 2 then raise exception 'Słowo jest za krótkie.'; end if;
  return new;
end $$;
drop trigger if exists gigsy_nowe_slowo on public.filtr_slowa;
create trigger gigsy_nowe_slowo before insert on public.filtr_slowa for each row execute function public.gigsy_nowe_slowo();

-- ---------- zasady dostępu (RLS) ---------------------------------------
alter table public.ogloszenia         enable row level security;
alter table public.ogloszenia_kontakt enable row level security;
alter table public.filtr_slowa        enable row level security;
alter table public.admini             enable row level security;
alter table public.profile            enable row level security;
alter table public.zgloszenia         enable row level security;

drop policy if exists "widoczne zatwierdzone" on public.ogloszenia;
drop policy if exists "moderacja zmienia"     on public.ogloszenia;
drop policy if exists "moderacja usuwa"       on public.ogloszenia;
drop policy if exists "moderacja kontakt"     on public.ogloszenia_kontakt;
drop policy if exists "moderacja filtr"       on public.filtr_slowa;
drop policy if exists "moderacja admini"      on public.admini;
create policy "widoczne zatwierdzone" on public.ogloszenia for select to anon, authenticated using (status = 'ok' or public.is_admin());
create policy "moderacja zmienia"     on public.ogloszenia for update to authenticated using (public.is_admin()) with check (public.is_admin());
create policy "moderacja usuwa"       on public.ogloszenia for delete to authenticated using (public.is_admin());
create policy "moderacja kontakt"     on public.ogloszenia_kontakt for select to authenticated using (public.is_admin());
create policy "moderacja filtr"       on public.filtr_slowa for all to authenticated using (public.is_admin()) with check (public.is_admin());
create policy "moderacja admini"      on public.admini for select to authenticated using (public.is_admin());

-- uprawnienia: przeglądarka może tylko czytać zatwierdzone i wołać dodaj_ogloszenie
revoke all on public.ogloszenia, public.ogloszenia_kontakt, public.filtr_slowa, public.admini, public.profile from anon, authenticated;
grant select (id, rodzaj, tytul, opis, miasto, dzielnica, dane, status, created_at) on public.ogloszenia to anon;
grant select (id, rodzaj, tytul, opis, miasto, dzielnica, dane, status, created_at) on public.ogloszenia to authenticated;
grant delete on public.ogloszenia to authenticated;
revoke all on public.profile from anon, authenticated;   -- profil czyta się tylko przez moj_profil()
revoke all on public.zgloszenia from anon, authenticated; -- zgłoszenia tylko przez zglos_ogloszenie() i panel
grant update (status) on public.ogloszenia to authenticated;
grant select on public.ogloszenia_kontakt to authenticated;
grant select, insert, delete on public.filtr_slowa to authenticated;
grant select on public.admini to authenticated;
grant usage, select on all sequences in schema public to authenticated;

revoke execute on function public.gigsy_norm(text), public.gigsy_collapse(text), public.gigsy_klucz(text,text),
  public.gigsy_tokeny(text), public.gigsy_trafia(text,text,text), public.gigsy_dodaj(jsonb,text,text),
  public.gigsy_etykieta(text), public.filtr_sprawdz(jsonb,text[],text[],int,text,text,text,text,uuid),
  public.gigsy_decyzja(), public.gigsy_nowe_slowo(), public.dodaj_ogloszenie(jsonb), public.is_admin(),
  public.moj_profil(), public.zapisz_profil(jsonb), public.usun_konto(), public.moje_ogloszenia(),
  public.moje_ogloszenie(uuid,text), public.moderacja_lista(), public.zglos_ogloszenie(uuid,text,text),
  public.zgloszenie_decyzja(uuid,text)
  from public, anon, authenticated;
grant execute on function public.is_admin() to anon, authenticated;
grant execute on function public.dodaj_ogloszenie(jsonb), public.moj_profil(), public.zapisz_profil(jsonb), public.usun_konto(),
  public.moje_ogloszenia(), public.moje_ogloszenie(uuid,text), public.moderacja_lista(), public.zglos_ogloszenie(uuid,text,text),
  public.zgloszenie_decyzja(uuid,text) to authenticated;

-- ---------- KONTA ZESPOŁU ----------------------------------------------
-- Adresów zespołu NIE wpisujemy tutaj (plik jest publiczny na GitHubie).
-- Dodajecie je w Supabase: Table Editor -> admini -> Insert row (email, nazwa)
-- oraz Authentication -> Users -> Add user (ten sam email, "Auto Confirm User").
-- Bezpiecznik: fikcyjne adresy z pierwszej wersji nie mogą mieć dostępu.
delete from public.admini where email like '%@example.com';

-- ---------- LISTA STARTOWA FILTRA (491 pozycji) ----------
-- kolejne słowa najwygodniej dopisywać w panelu moderacji
insert into public.filtr_slowa(s, tryb, kategoria, oryginal) values
('kurw','in','wulgaryzmy','kurw'),
('kurew','in','wulgaryzmy','kurew'),
('korw','in','wulgaryzmy','korw'),
('qrw','in','wulgaryzmy','qrw'),
('kurv','in','wulgaryzmy','kurv'),
('jeb','in','wulgaryzmy','jeb'),
('yeb','in','wulgaryzmy','yeb'),
('pierdol','in','wulgaryzmy','pierdol'),
('pierdal','in','wulgaryzmy','pierdal'),
('pierdziel','in','wulgaryzmy','pierdziel'),
('pierdzi','in','wulgaryzmy','pierdzi'),
('chuj','in','wulgaryzmy','chuj'),
('huj','in','wulgaryzmy','huj'),
('hui','in','wulgaryzmy','hui'),
('choj','pre','wulgaryzmy','choj'),
('hoj','pre','wulgaryzmy','hoj'),
('pizd','in','wulgaryzmy','pizd'),
('pizdz','in','wulgaryzmy','pizdz'),
('skurw','in','wulgaryzmy','skurw'),
('kutas','in','wulgaryzmy','kutas'),
('cwel','in','wulgaryzmy','cwel'),
('sukinsyn','in','wulgaryzmy','sukinsyn'),
('sukinkot','in','wulgaryzmy','sukinkot'),
('gown','pre','wulgaryzmy','gown'),
('gowien','pre','wulgaryzmy','gowien'),
('gowni','pre','wulgaryzmy','gowni'),
('suka','eq','wulgaryzmy','suka'),
('suki','eq','wulgaryzmy','suki'),
('suko','eq','wulgaryzmy','suko'),
('suke','eq','wulgaryzmy','suke'),
('sukom','eq','wulgaryzmy','sukom'),
('dziwk','pre','wulgaryzmy','dziwk'),
('cipa','eq','wulgaryzmy','cipa'),
('cipe','eq','wulgaryzmy','cipe'),
('cipy','eq','wulgaryzmy','cipy'),
('cipo','eq','wulgaryzmy','cipo'),
('cipk','pre','wulgaryzmy','cipk'),
('cipie','eq','wulgaryzmy','cipie'),
('dupa','pre','wulgaryzmy','dupa'),
('dupe','eq','wulgaryzmy','dupe'),
('dupy','eq','wulgaryzmy','dupy'),
('dupie','eq','wulgaryzmy','dupie'),
('dupek','pre','wulgaryzmy','dupek'),
('dupk','pre','wulgaryzmy','dupk'),
('dupsk','pre','wulgaryzmy','dupsk'),
('dupcz','pre','wulgaryzmy','dupcz'),
('fiut','pre','wulgaryzmy','fiut'),
('srac','eq','wulgaryzmy','srac'),
('sram','eq','wulgaryzmy','sram'),
('sraj','eq','wulgaryzmy','sraj'),
('srasz','eq','wulgaryzmy','srasz'),
('sraka','pre','wulgaryzmy','sraka'),
('srak','eq','wulgaryzmy','srak'),
('zesra','pre','wulgaryzmy','zesra'),
('nasra','pre','wulgaryzmy','nasra'),
('obsra','pre','wulgaryzmy','obsra'),
('posra','pre','wulgaryzmy','posra'),
('wysra','pre','wulgaryzmy','wysra'),
('osra','pre','wulgaryzmy','osra'),
('srajt','pre','wulgaryzmy','srajt'),
('szmat','pre','wulgaryzmy','szmat'),
('szmul','pre','wulgaryzmy','szmul'),
('dzban','pre','wulgaryzmy','dzban'),
('debil','pre','wulgaryzmy','debil'),
('kretyn','pre','wulgaryzmy','kretyn'),
('idiot','pre','wulgaryzmy','idiot'),
('imbecyl','pre','wulgaryzmy','imbecyl'),
('pojeb','pre','wulgaryzmy','pojeb'),
('popierd','pre','wulgaryzmy','popierd'),
('ciota','eq','wulgaryzmy','ciota'),
('cioty','eq','wulgaryzmy','cioty'),
('cioto','eq','wulgaryzmy','cioto'),
('ciote','eq','wulgaryzmy','ciote'),
('pedzio','pre','wulgaryzmy','pedzio'),
('pedaly','eq','wulgaryzmy','pedaly'),
('pedale','eq','wulgaryzmy','pedale'),
('zjeb','pre','wulgaryzmy','zjeb'),
('wyjeb','pre','wulgaryzmy','wyjeb'),
('spierd','pre','wulgaryzmy','spierd'),
('wypierd','pre','wulgaryzmy','wypierd'),
('zapierd','pre','wulgaryzmy','zapierd'),
('napierd','pre','wulgaryzmy','napierd'),
('rozpierd','pre','wulgaryzmy','rozpierd'),
('odpierd','pre','wulgaryzmy','odpierd'),
('przypierd','pre','wulgaryzmy','przypierd'),
('podpierd','pre','wulgaryzmy','podpierd'),
('zajeb','pre','wulgaryzmy','zajeb'),
('najeb','pre','wulgaryzmy','najeb'),
('ujeb','pre','wulgaryzmy','ujeb'),
('dojeb','pre','wulgaryzmy','dojeb'),
('odjeb','pre','wulgaryzmy','odjeb'),
('przejeb','pre','wulgaryzmy','przejeb'),
('rozjeb','pre','wulgaryzmy','rozjeb'),
('wjeb','pre','wulgaryzmy','wjeb'),
('jebn','pre','wulgaryzmy','jebn'),
('kurwi','pre','wulgaryzmy','kurwi'),
('kurwis','pre','wulgaryzmy','kurwis'),
('sraczk','pre','wulgaryzmy','sraczk'),
('rzyg','pre','wulgaryzmy','rzyg'),
('zygac','pre','wulgaryzmy','zygac'),
('frajer','pre','wulgaryzmy','frajer'),
('lamus','pre','wulgaryzmy','lamus'),
('chwdp','eq','wulgaryzmy','chwdp'),
('hwdp','eq','wulgaryzmy','hwdp'),
('jp','eq','wulgaryzmy','jp'),
('jbc','eq','wulgaryzmy','jbc'),
('jbac','eq','wulgaryzmy','jbac'),
('spadaj','pre','wulgaryzmy','spadaj'),
('zamknij ryj','fraza','wulgaryzmy','zamknij ryj'),
('ryj','eq','wulgaryzmy','ryj'),
('morda','eq','wulgaryzmy','morda'),
('mordo','pre','wulgaryzmy','mordo'),
('fuck','in','wulgaryzmy','fuck'),
('fck','in','wulgaryzmy','fck'),
('fuk','in','wulgaryzmy','fuk'),
('shit','pre','wulgaryzmy','shit'),
('sh1t','eq','wulgaryzmy','sh1t'),
('bitch','pre','wulgaryzmy','bitch'),
('btch','in','wulgaryzmy','btch'),
('cunt','pre','wulgaryzmy','cunt'),
('dick','eq','wulgaryzmy','dick'),
('dickhead','pre','wulgaryzmy','dickhead'),
('pusy','in','wulgaryzmy','pusy'),
('ashole','in','wulgaryzmy','ashole'),
('motherf','in','wulgaryzmy','motherf'),
('whore','pre','wulgaryzmy','whore'),
('slut','pre','wulgaryzmy','slut'),
('bastard','pre','wulgaryzmy','bastard'),
('wtf','eq','wulgaryzmy','wtf'),
('stfu','eq','wulgaryzmy','stfu'),
('twat','eq','wulgaryzmy','twat'),
('wank','pre','wulgaryzmy','wank'),
('bolock','pre','wulgaryzmy','bollock'),
('cock','eq','wulgaryzmy','cock'),
('seks','pre','dorosle','seks'),
('sex','pre','dorosle','sex'),
('erot','pre','dorosle','erot'),
('porn','pre','dorosle','porn'),
('nago','eq','dorosle','nago'),
('nagi','eq','dorosle','nagi'),
('nagie','eq','dorosle','nagie'),
('naga','eq','dorosle','naga'),
('nagus','pre','dorosle','nagus'),
('golas','pre','dorosle','golas'),
('golyc','pre','dorosle','golyc'),
('nude','pre','dorosle','nude'),
('nudes','eq','dorosle','nudes'),
('sexy','eq','dorosle','sexy'),
('horny','eq','dorosle','horny'),
('bielizn','pre','dorosle','bielizn'),
('stringi','pre','dorosle','stringi'),
('majtk','pre','dorosle','majtk'),
('stanik','pre','dorosle','stanik'),
('fetysz','pre','dorosle','fetysz'),
('fetish','pre','dorosle','fetish'),
('masaz','pre','dorosle','masaz'),
('randk','pre','dorosle','randk'),
('randka','eq','dorosle','randka'),
('sponsoring','pre','dorosle','sponsoring'),
('sponsorka','pre','dorosle','sponsorka'),
('onlyfans','pre','dorosle','onlyfans'),
('of','eq','dorosle','of'),
('escort','pre','dorosle','escort'),
('eskort','pre','dorosle','eskort'),
('sugar','eq','dorosle','sugar'),
('penis','pre','dorosle','penis'),
('wagin','pre','dorosle','wagin'),
('sperm','pre','dorosle','sperm'),
('orgazm','pre','dorosle','orgazm'),
('cyck','pre','dorosle','cyck'),
('cycki','eq','dorosle','cycki'),
('cyce','eq','dorosle','cyce'),
('cycus','pre','dorosle','cycus'),
('sutk','pre','dorosle','sutk'),
('loda','eq','dorosle','loda'),
('obciag','pre','dorosle','obciag'),
('minet','pre','dorosle','minet'),
('zaspokaj','pre','dorosle','zaspokaj'),
('zaspokoj','pre','dorosle','zaspokoj'),
('podniec','pre','dorosle','podniec'),
('napalon','pre','dorosle','napalon'),
('ruchac','pre','dorosle','ruchac'),
('rucha','pre','dorosle','rucha'),
('bzyka','pre','dorosle','bzyka'),
('bzykac','eq','dorosle','bzykac'),
('pieprzyc','pre','dorosle','pieprzyc'),
('kochanek','pre','dorosle','kochanek'),
('kochank','pre','dorosle','kochank'),
('pocalun','pre','dorosle','pocalun'),
('calus','eq','dorosle','calus'),
('calusy','eq','dorosle','calusy'),
('calowa','pre','dorosle','calowa'),
('przytulas','pre','dorosle','przytulas'),
('pieszcz','pre','dorosle','pieszcz'),
('intymn','pre','dorosle','intymn'),
('zdjecia stop','fraza','dorosle','zdjecia stop'),
('zdjecia nog','fraza','dorosle','zdjecia nog'),
('zabij','pre','przemoc','zabij'),
('zabic','pre','przemoc','zabic'),
('zabil','pre','przemoc','zabil'),
('zabojs','pre','przemoc','zabojs'),
('zamord','pre','przemoc','zamord'),
('morduj','pre','przemoc','morduj'),
('pobij','pre','przemoc','pobij'),
('pobic','pre','przemoc','pobic'),
('zgwalc','pre','przemoc','zgwalc'),
('gwalc','pre','przemoc','gwalc'),
('gwalt','pre','przemoc','gwalt'),
('samoboj','pre','przemoc','samoboj'),
('okalecz','pre','przemoc','okalecz'),
('zastrzel','pre','przemoc','zastrzel'),
('hitler','pre','przemoc','hitler'),
('nazis','pre','przemoc','nazis'),
('heil','eq','przemoc','heil'),
('sieg','eq','przemoc','sieg'),
('swastyk','pre','przemoc','swastyk'),
('czarnuch','pre','przemoc','czarnuch'),
('ciapat','pre','przemoc','ciapat'),
('zydek','pre','przemoc','zydek'),
('murzyn','eq','przemoc','murzyn'),
('murzyni','pre','przemoc','murzyni'),
('asfalc','pre','przemoc','asfalc'),
('nig','pre','przemoc','nigg'),
('fagot','pre','przemoc','faggot'),
('fag','eq','przemoc','fag'),
('retard','pre','przemoc','retard'),
('kys','eq','przemoc','kys'),
('teror','pre','przemoc','terror'),
('narkot','pre','uzywki','narkot'),
('marihuan','pre','uzywki','marihuan'),
('trawka','eq','uzywki','trawka'),
('trawke','eq','uzywki','trawke'),
('ziolo','eq','uzywki','ziolo'),
('ziolko','eq','uzywki','ziolko'),
('jointa','eq','uzywki','jointa'),
('joint','eq','uzywki','joint'),
('blant','eq','uzywki','blant'),
('skret','pre','uzywki','skret'),
('dopalacz','pre','uzywki','dopalacz'),
('amfetamin','pre','uzywki','amfetamin'),
('amfa','eq','uzywki','amfa'),
('feta','eq','uzywki','feta'),
('kokain','pre','uzywki','kokain'),
('koks','eq','uzywki','koks'),
('mefedron','pre','uzywki','mefedron'),
('mefa','eq','uzywki','mefa'),
('mef','eq','uzywki','mef'),
('extasy','pre','uzywki','extasy'),
('ekstaz','pre','uzywki','ekstaz'),
('lsd','eq','uzywki','lsd'),
('thc','eq','uzywki','thc'),
('cbd','eq','uzywki','cbd'),
('mdma','eq','uzywki','mdma'),
('haszysz','pre','uzywki','haszysz'),
('hasz','eq','uzywki','hasz'),
('heroin','pre','uzywki','heroin'),
('wodka','eq','uzywki','wodka'),
('wodki','eq','uzywki','wodki'),
('wodke','eq','uzywki','wodke'),
('wodeczk','pre','uzywki','wodeczk'),
('piwo','eq','uzywki','piwo'),
('piwa','eq','uzywki','piwa'),
('piwko','eq','uzywki','piwko'),
('piwka','eq','uzywki','piwka'),
('piwem','eq','uzywki','piwem'),
('alkohol','pre','uzywki','alkohol'),
('bimber','pre','uzywki','bimber'),
('wino','eq','uzywki','wino'),
('winko','eq','uzywki','winko'),
('szampan','pre','uzywki','szampan'),
('papieros','pre','uzywki','papieros'),
('fajki','eq','uzywki','fajki'),
('fajka','eq','uzywki','fajka'),
('fajek','eq','uzywki','fajek'),
('vape','eq','uzywki','vape'),
('vapa','eq','uzywki','vapa'),
('vapy','eq','uzywki','vapy'),
('epet','eq','uzywki','epet'),
('epeta','eq','uzywki','epeta'),
('epety','eq','uzywki','epety'),
('jednorazowk','pre','uzywki','jednorazowk'),
('snus','eq','uzywki','snus'),
('tyton','pre','uzywki','tyton'),
('bron','eq','uzywki','bron'),
('broni','eq','uzywki','broni'),
('pistolet','pre','uzywki','pistolet'),
('karabin','pre','uzywki','karabin'),
('rewolwer','pre','uzywki','rewolwer'),
('amunic','pre','uzywki','amunic'),
('naboj','pre','uzywki','naboj'),
('noz','eq','uzywki','noz'),
('noze','eq','uzywki','noze'),
('nozem','eq','uzywki','nozem'),
('maczet','pre','uzywki','maczet'),
('kastet','pre','uzywki','kastet'),
('paralizator','pre','uzywki','paralizator'),
('gaz pieprzowy','fraza','uzywki','gaz pieprzowy'),
('petard','pre','uzywki','petard'),
('fajerwerk','pre','uzywki','fajerwerk'),
('raca','eq','uzywki','raca'),
('race','eq','uzywki','race'),
('materialy wybuchowe','fraza','uzywki','materialy wybuchowe'),
('kasyno','pre','oszustwo','kasyno'),
('casino','pre','oszustwo','casino'),
('bukmach','pre','oszustwo','bukmach'),
('zaklady sportowe','fraza','oszustwo','zaklady sportowe'),
('bet','eq','oszustwo','bet'),
('krypto','pre','oszustwo','krypto'),
('crypto','pre','oszustwo','crypto'),
('bitcoin','pre','oszustwo','bitcoin'),
('btc','eq','oszustwo','btc'),
('eth','eq','oszustwo','eth'),
('forex','pre','oszustwo','forex'),
('inwestyc','pre','oszustwo','inwestyc'),
('inwestuj','pre','oszustwo','inwestuj'),
('piramid','pre','oszustwo','piramid'),
('blik','eq','oszustwo','blik'),
('blika','eq','oszustwo','blika'),
('blikiem','eq','oszustwo','blikiem'),
('zaliczk','pre','oszustwo','zaliczk'),
('pozyczk','pre','oszustwo','pozyczk'),
('chwilowk','pre','oszustwo','chwilowk'),
('viagra','pre','oszustwo','viagra'),
('cialis','pre','oszustwo','cialis'),
('loteri','pre','oszustwo','loteri'),
('giveaway','pre','oszustwo','giveaway'),
('kliknij','pre','oszustwo','kliknij'),
('promo','eq','oszustwo','promo'),
('kod rabat','fraza','oszustwo','kod rabat'),
('rabat','eq','oszustwo','rabat'),
('reflink','pre','oszustwo','reflink'),
('afiliac','pre','oszustwo','afiliac'),
('mlm','eq','oszustwo','mlm'),
('airdrop','eq','oszustwo','airdrop'),
('nft','eq','oszustwo','nft'),
('dropship','pre','oszustwo','dropship'),
('hajs','eq','oszustwo','hajs'),
('zarabiaj','pre','oszustwo','zarabiaj'),
('szybki zarobek','fraza','oszustwo','szybki zarobek'),
('latwy zarobek','fraza','oszustwo','latwy zarobek'),
('szybka kasa','fraza','oszustwo','szybka kasa'),
('latwa kasa','fraza','oszustwo','latwa kasa'),
('pasywny dochod','fraza','oszustwo','pasywny dochod'),
('dochod pasywny','fraza','oszustwo','dochod pasywny'),
('praca bez wychodzenia','fraza','oszustwo','praca bez wychodzenia'),
('bez wychodzenia z domu','fraza','oszustwo','bez wychodzenia z domu'),
('link w bio','fraza','oszustwo','link w bio'),
('kod blik','fraza','oszustwo','kod blik'),
('przelew z gory','fraza','oszustwo','przelew z gory'),
('platnosc z gory','fraza','oszustwo','platnosc z gory'),
('wyslij pieniadze','fraza','oszustwo','wyslij pieniadze'),
('dolacz do grupy','fraza','oszustwo','dolacz do grupy'),
('wyslij kod','fraza','oszustwo','wyslij kod'),
('na whatsap','fraza','kontakt','na whatsap'),
('na watsap','fraza','kontakt','na watsap'),
('na wapie','fraza','kontakt','na wapie'),
('na telegram','fraza','kontakt','na telegram'),
('na snap','fraza','kontakt','na snap'),
('na insta','fraza','kontakt','na insta'),
('na ig ','fraza','kontakt','na ig'),
('na tiktok','fraza','kontakt','na tiktok'),
('na t ','fraza','kontakt','na tt'),
('na discord','fraza','kontakt','na discord'),
('na dc ','fraza','kontakt','na dc'),
('na mesenger','fraza','kontakt','na messenger'),
('na mesa','fraza','kontakt','na mesa'),
('na fb ','fraza','kontakt','na fb'),
('na facebok','fraza','kontakt','na facebook'),
('na signal','fraza','kontakt','na signal'),
('moj snap','fraza','kontakt','moj snap'),
('moj insta','fraza','kontakt','moj insta'),
('moje ig','fraza','kontakt','moje ig'),
('moj ig ','fraza','kontakt','moj ig'),
('moj nick','fraza','kontakt','moj nick'),
('priv','eq','kontakt','priv'),
('priw','eq','kontakt','priw'),
('pv','eq','kontakt','pv'),
('prv','eq','kontakt','prv'),
('napisz na','fraza','kontakt','napisz na'),
('pisz na','fraza','kontakt','pisz na'),
('dodaj mnie','fraza','kontakt','dodaj mnie'),
('sama w domu','fraza','bezpieczenstwo','sama w domu'),
('sam w domu','fraza','bezpieczenstwo','sam w domu'),
('bez rodzicow','fraza','bezpieczenstwo','bez rodzicow'),
('bez rodzica','fraza','bezpieczenstwo','bez rodzica'),
('bez opiekuna','fraza','bezpieczenstwo','bez opiekuna'),
('nie mow rodzicom','fraza','bezpieczenstwo','nie mow rodzicom'),
('nie mow nikomu','fraza','bezpieczenstwo','nie mow nikomu'),
('nie mow mamie','fraza','bezpieczenstwo','nie mow mamie'),
('nie mow tacie','fraza','bezpieczenstwo','nie mow tacie'),
('nie mowcie','fraza','bezpieczenstwo','nie mowcie'),
('nasz sekret','fraza','bezpieczenstwo','nasz sekret'),
('nasza tajemnica','fraza','bezpieczenstwo','nasza tajemnica'),
('w tajemnicy','fraza','bezpieczenstwo','w tajemnicy'),
('przyjdz sama','fraza','bezpieczenstwo','przyjdz sama'),
('przyjdz sam','fraza','bezpieczenstwo','przyjdz sam'),
('przyjedz sama','fraza','bezpieczenstwo','przyjedz sama'),
('przyjedz sam','fraza','bezpieczenstwo','przyjedz sam'),
('odbiore cie','fraza','bezpieczenstwo','odbiore cie'),
('podwioze cie','fraza','bezpieczenstwo','podwioze cie'),
('wlacz kamerke','fraza','bezpieczenstwo','wlacz kamerke'),
('pokaz sie na kamerce','fraza','bezpieczenstwo','pokaz sie na kamerce'),
('nocleg','eq','bezpieczenstwo','nocleg'),
('nocowanie','eq','bezpieczenstwo','nocowanie'),
('przenocuj','pre','bezpieczenstwo','przenocuj'),
('u mnie w nocy','fraza','bezpieczenstwo','u mnie w nocy'),
('wyslij zdjecie','fraza','bezpieczenstwo','wyslij zdjecie'),
('wyslij fotke','fraza','bezpieczenstwo','wyslij fotke'),
('wyslij zdj','fraza','bezpieczenstwo','wyslij zdj'),
('wyslij foto','fraza','bezpieczenstwo','wyslij foto'),
('pokaz sie','fraza','bezpieczenstwo','pokaz sie'),
('sekret','eq','bezpieczenstwo','sekret'),
('prezent dla ciebie','fraza','bezpieczenstwo','prezent dla ciebie'),
('seksowna','eq','bezpieczenstwo','seksowna'),
('ile masz lat','fraza','bezpieczenstwo','ile masz lat'),
('jestes sama','fraza','bezpieczenstwo','jestes sama'),
('jestes sam','fraza','bezpieczenstwo','jestes sam'),
('modelka','eq','bezpieczenstwo','modelka'),
('sesja zdjeciowa','fraza','bezpieczenstwo','sesja zdjeciowa'),
('w nocy','fraza','noc','w nocy'),
('noca','eq','noc','noca'),
('nocn','pre','noc','nocn'),
('polnoc','pre','noc','polnoc'),
('po polnocy','fraza','noc','po polnocy'),
('nocka','eq','noc','nocka'),
('nocke','eq','noc','nocke'),
('calonocn','pre','noc','calonocn'),
('test','eq','jakosc','test'),
('testowe','eq','jakosc','testowe'),
('testowy','eq','jakosc','testowy'),
('testowa','eq','jakosc','testowa'),
('testuje','eq','jakosc','testuje'),
('testing','eq','jakosc','testing'),
('asd','eq','jakosc','asd'),
('asdasd','eq','jakosc','asdasd'),
('xyz','eq','jakosc','xyz'),
('lorem','eq','jakosc','lorem'),
('ipsum','eq','jakosc','ipsum'),
('bla','eq','jakosc','bla'),
('blabla','eq','jakosc','blabla'),
('lmao','eq','jakosc','lmao'),
('qwer','in','jakosc','qwer'),
('asdf','in','jakosc','asdf'),
('sdfg','in','jakosc','sdfg'),
('dfgh','in','jakosc','dfgh'),
('fghj','in','jakosc','fghj'),
('ghjk','in','jakosc','ghjk'),
('hjkl','in','jakosc','hjkl'),
('zxcv','in','jakosc','zxcv'),
('xcvb','in','jakosc','xcvb'),
('cvbn','in','jakosc','cvbn'),
('vbnm','in','jakosc','vbnm'),
('yuio','in','jakosc','yuio'),
('uiop','in','jakosc','uiop'),
('tyui','in','jakosc','tyui'),
('szmatk','wyjatek','wyjatek','szmatk'),
('szmatce','wyjatek','wyjatek','szmatce'),
('szmatek','wyjatek','wyjatek','szmatek'),
('szmatka','wyjatek','wyjatek','szmatka'),
('hojn','wyjatek','wyjatek','hojn'),
('chojn','wyjatek','wyjatek','chojn'),
('korwin','wyjatek','wyjatek','korwin'),
('dzbanek','wyjatek','wyjatek','dzbanek'),
('dzbanka','wyjatek','wyjatek','dzbanka'),
('dzbanku','wyjatek','wyjatek','dzbanku'),
('kryptonim','wyjatek','wyjatek','kryptonim'),
('craper','wyjatek','wyjatek','crapper'),
('masazyst','wyjatek','wyjatek','masazyst'),
('pocalunk','wyjatek','wyjatek','pocalunk'),
('intymnosc','wyjatek','wyjatek','intymnosc'),
('sypialni','wyjatek','wyjatek','sypialni'),
('kapielow','wyjatek','wyjatek','kapielow'),
('prysznicem','wyjatek','wyjatek','prysznicem'),
('przebieralni','wyjatek','wyjatek','przebieralni'),
('rozbierani','wyjatek','wyjatek','rozbierani'),
('rozbiorka','wyjatek','wyjatek','rozbiorka'),
('lesbijka','wyjatek','wyjatek','lesbijka'),
('procentow','wyjatek','wyjatek','procentow'),
('procent','wyjatek','wyjatek','procent'),
('kontaktow','wyjatek','wyjatek','kontaktow'),
('numerow','wyjatek','wyjatek','numerow'),
('telefonu','wyjatek','wyjatek','telefonu'),
('telefonem','wyjatek','wyjatek','telefonem'),
('telefonie','wyjatek','wyjatek','telefonie'),
('dzwonek','wyjatek','wyjatek','dzwonek'),
('dzwonka','wyjatek','wyjatek','dzwonka'),
('dzwonku','wyjatek','wyjatek','dzwonku'),
('promocji','wyjatek','wyjatek','promocji'),
('reklamow','wyjatek','wyjatek','reklamow'),
('gratisow','wyjatek','wyjatek','gratisow'),
('wybuchu','wyjatek','wyjatek','wybuchu')
on conflict (s, tryb, kategoria) do nothing;

-- odśwież listę tabel i funkcji w API (żeby nowe funkcje działały od razu)
notify pgrst, 'reload schema';
