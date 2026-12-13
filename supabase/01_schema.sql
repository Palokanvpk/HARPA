-- =====================================================================
-- HARPA – VPK:n harjoitusohjelma: taulut, apufunktiot ja kirjautuminen
-- Aja SQL Editorissa järjestyksessä 01, 02, 03 ...
-- Taulut ovat lukossa (RLS ilman sääntöjä); kaikki kulkee app_*-funktioiden kautta.
-- =====================================================================
begin;

create extension if not exists pgcrypto with schema extensions;

-- Vastuutahot: koulutusryhmät 1–4 (kind = 'ryhma'), sekä esim. ylläpitäjä ja muut (kind = 'muu')
create table if not exists public.groups (
  id              serial primary key,
  name            text not null unique check (char_length(name) between 1 and 40),
  kind            text not null default 'ryhma' check (kind in ('ryhma','muu')),
  rotation_order  int,                         -- null = ei kierrossa
  color           text not null default '#6b6a65',
  sort            int not null default 0
);

create table if not exists public.members (
  id              uuid primary key default gen_random_uuid(),
  name            text not null check (char_length(name) between 1 and 40),
  username        text not null unique check (username ~ '^[a-z0-9._-]{2,30}$'),
  pw_hash         text,
  must_change_pw  boolean not null default true,
  role            text not null default 'katselija' check (role in ('katselija','ryhma','paa')),
  group_id        int references public.groups(id) on delete set null,
  failed          int not null default 0,
  locked_until    timestamptz,
  last_seen       timestamptz,
  created_at      timestamptz not null default now()
);

create table if not exists public.sessions (
  token_hash  bytea primary key,
  member_id   uuid not null references public.members(id) on delete cascade,
  created_at  timestamptz not null default now(),
  expires_at  timestamptz not null default now() + interval '365 days'
);

-- Yleiset asetukset (yksi rivi)
create table if not exists public.settings (
  id             int primary key default 1 check (id = 1),
  default_start  time not null default '19:00',
  default_end    time not null default '21:00'
);
insert into public.settings (id) values (1) on conflict do nothing;

create table if not exists public.seasons (
  id          serial primary key,
  name        text not null check (char_length(name) between 1 and 60),
  start_date  date not null,
  end_date    date not null check (end_date >= start_date),
  breaks      jsonb not null default '[]',   -- [{name,start,end}]
  rotation    int[] not null default '{}',   -- kiertojärjestys (groups.id)
  created_at  timestamptz not null default now()
);

-- Harjoituskortit. basket_group_id null = avoin kori
create table if not exists public.cards (
  id               uuid primary key default gen_random_uuid(),
  title            text not null check (char_length(title) between 1 and 120),
  description      text not null default '',
  goals            text not null default '',
  equipment        text not null default '',
  duration_min     int check (duration_min is null or duration_min between 0 and 600),
  links            text not null default '',      -- yksi linkki per rivi
  basket_group_id  int references public.groups(id) on delete set null,
  copied_from      uuid references public.cards(id) on delete set null,
  created_by       uuid references public.members(id) on delete set null,
  created_at       timestamptz not null default now(),
  updated_by       uuid references public.members(id) on delete set null,
  updated_at       timestamptz not null default now()
);

-- Harjoituskerrat
create table if not exists public.practices (
  id           uuid primary key default gen_random_uuid(),
  season_id    int references public.seasons(id) on delete cascade,
  date         date not null,
  start_time   time not null default '19:00',
  end_time     time not null default '21:00',
  group_id     int references public.groups(id) on delete set null,
  card_id      uuid unique references public.cards(id) on delete set null,
  cancelled    boolean not null default false,
  extra        boolean not null default false,     -- lisäkerta (ei kierrossa)
  group_manual boolean not null default false,     -- vastuutaho vaihdettu käsin
  note         text not null default '',
  created_at   timestamptz not null default now()
);
create index if not exists practices_date_idx on public.practices(date);

create table if not exists public.audit_log (
  id         bigserial primary key,
  at         timestamptz not null default now(),
  member_id  uuid references public.members(id) on delete set null,
  action     text not null,
  details    text not null default ''
);
create index if not exists audit_log_at_idx on public.audit_log(at desc);

-- Lukitaan kaikki taulut: ei suoraa pääsyä selaimesta
do $$ declare t text; begin
  foreach t in array array['groups','members','sessions','settings','seasons','cards','practices','audit_log'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from anon, authenticated', t);
  end loop;
end $$;
revoke all on all sequences in schema public from anon, authenticated;

-- ---------- Apufunktiot ----------
create or replace function public._hash(p text) returns bytea
language sql immutable set search_path = public, extensions as $$
  select extensions.digest(coalesce(p,''), 'sha256');
$$;

create or replace function public._new_token() returns text
language sql volatile set search_path = public, extensions as $$
  select encode(extensions.gen_random_bytes(32), 'hex');
$$;

create or replace function public._today() returns date
language sql stable as $$ select (now() at time zone 'Europe/Helsinki')::date; $$;

create or replace function public._me(p_token text) returns public.members
language plpgsql security definer set search_path = public as $$
declare m public.members;
begin
  select mb.* into m from public.sessions s join public.members mb on mb.id = s.member_id
  where s.token_hash = public._hash(p_token) and s.expires_at > now();
  if m.id is null then raise exception 'Kirjautuminen ei ole voimassa' using errcode = '28000'; end if;
  return m;
end $$;

create or replace function public._need(m public.members, p_role text) returns void
language plpgsql as $$
begin
  if p_role = 'ryhma' and m.role not in ('ryhma','paa') then raise exception 'Ei oikeutta: vaatii ryhmäkäyttäjän oikeudet'; end if;
  if p_role = 'paa' and m.role <> 'paa' then raise exception 'Ei oikeutta: vain pääkäyttäjälle'; end if;
end $$;

create or replace function public._log(m public.members, p_action text, p_details text) returns void
language sql security definer set search_path = public as $$
  insert into public.audit_log (member_id, action, details) values (m.id, p_action, coalesce(p_details,''));
$$;

-- Pääsiäispäivä (gregoriaaninen kalenteri)
create or replace function public._easter(y int) returns date
language plpgsql immutable as $$
declare a int; b int; c int; d int; e int; f int; g int; h int; i int; k int; l int; mm int; mon int; dy int;
begin
  a := y % 19; b := y / 100; c := y % 100; d := b / 4; e := b % 4; f := (b + 8) / 25; g := (b - f + 1) / 3;
  h := (19*a + b - d - g + 15) % 30; i := c / 4; k := c % 4; l := (32 + 2*e + 2*i - h - k) % 7;
  mm := (a + 11*h + 22*l) / 451; mon := (h + l - 7*mm + 114) / 31; dy := ((h + l - 7*mm + 114) % 31) + 1;
  return make_date(y, mon, dy);
end $$;

-- Arkipyhä, joka voi osua maanantaille; palauttaa nimen tai null
create or replace function public._holiday(p date) returns text
language plpgsql immutable as $$
declare y int := extract(year from p); md text := to_char(p, 'MM-DD');
begin
  if p = public._easter(y) + 1 then return '2. pääsiäispäivä'; end if;
  if p = public._easter(y) - 2 then return 'Pitkäperjantai'; end if;
  if p = public._easter(y) + 39 then return 'Helatorstai'; end if;
  return case md when '01-01' then 'Uudenvuodenpäivä' when '01-06' then 'Loppiainen' when '05-01' then 'Vappu'
    when '12-06' then 'Itsenäisyyspäivä' when '12-24' then 'Jouluaatto' when '12-25' then 'Joulupäivä'
    when '12-26' then 'Tapaninpäivä' else null end;
end $$;

-- ---------- Kirjautuminen ----------
create or replace function public._new_password() returns text
language sql volatile as $$
  with w as (select array['letku','kypara','tikas','paloauto','sireeni','kartta','kompassi','radio','reppu','teltta',
    'kuksa','puukko','kirves','vasara','naula','lauta','silta','polku','satama','majakka','vene','airo','ankkuri',
    'saari','niemi','lahti','koski','harju','korpi','koivu','manty','kuusi','tammi','pihlaja','karhu','kettu','ilves',
    'hirvi','susi','orava','majava','kotka','haukka','kurki','hauki','ahven','kivi','kallio','joki','lampi','tuuli',
    'myrsky','sade','lumi','pakkanen','kesa','talvi','syksy','aamu','ilta','kuu','tahti','pilvi','salama','sumu',
    'sauna','tuli','savu','kipina','hiillos','pumppu','suutin','jakoputki','vaahto','sammutin','hydrantti']::text[] as a)
  select a[1 + floor(random()*array_length(a,1))::int] || '-' || a[1 + floor(random()*array_length(a,1))::int] || '-' ||
         a[1 + floor(random()*array_length(a,1))::int] || '-' || lpad(floor(random()*100)::int::text, 2, '0') from w;
$$;

create or replace function public.app_login(p_username text, p_password text) returns json
language plpgsql security definer set search_path = public, extensions as $$
declare m public.members; v_tok text;
begin
  select * into m from public.members where username = lower(trim(coalesce(p_username,'')));
  if m.id is null or m.pw_hash is null then
    perform extensions.crypt('x', extensions.gen_salt('bf', 10));
    return json_build_object('ok', false, 'error', 'Väärä käyttäjätunnus tai salasana');
  end if;
  if m.locked_until is not null and m.locked_until > now() then
    return json_build_object('ok', false, 'error', 'Liian monta väärää yritystä. Yritä uudelleen 15 minuutin kuluttua.');
  end if;
  if m.pw_hash = extensions.crypt(coalesce(p_password,''), m.pw_hash) then
    update public.members set failed = 0, locked_until = null, last_seen = now() where id = m.id;
    v_tok := public._new_token();
    insert into public.sessions (token_hash, member_id) values (public._hash(v_tok), m.id);
    delete from public.sessions where expires_at < now();
    return json_build_object('ok', true, 'token', v_tok);
  end if;
  update public.members set
    locked_until = case when failed + 1 >= 8 then now() + interval '15 minutes' end,
    failed = case when failed + 1 >= 8 then 0 else failed + 1 end
  where id = m.id;
  return json_build_object('ok', false, 'error', 'Väärä käyttäjätunnus tai salasana');
end $$;

create or replace function public.app_logout(p_token text) returns void
language sql security definer set search_path = public as $$
  delete from public.sessions where token_hash = public._hash(p_token);
$$;

create or replace function public.app_set_password(p_token text, p_new text) returns void
language plpgsql security definer set search_path = public, extensions as $$
declare m public.members;
begin
  m := public._me(p_token);
  if char_length(coalesce(p_new,'')) < 8 then raise exception 'Salasanan pitää olla vähintään 8 merkkiä'; end if;
  update public.members set pw_hash = extensions.crypt(p_new, extensions.gen_salt('bf', 10)),
    must_change_pw = false, failed = 0, locked_until = null where id = m.id;
  delete from public.sessions where member_id = m.id and token_hash <> public._hash(p_token);
end $$;

commit;
