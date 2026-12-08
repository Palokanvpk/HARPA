-- =====================================================================
-- 7) Pakolliset suoritteet
-- Suoritteet ovat vuosikohtaisia (esim. 2027 suoritukset -> pätevyydet 2028).
-- Suorite koskee joko kaikkia tai yhtä pätevyysryhmää (esim. savusukeltajat).
-- Ryhmä- ja pääkäyttäjät näkevät ja merkitsevät kaikkien suoritukset, katselija näkee omansa.
-- Aja kerran SQL Editorissa (06 ensin).
-- =====================================================================
begin;

-- Pätevyysryhmät (esim. Savusukeltaja, Pintapelastaja)
create table if not exists public.quals (
  id    serial primary key,
  name  text not null unique check (char_length(name) between 1 and 40),
  sort  int not null default 0
);
create table if not exists public.member_quals (
  member_id  uuid not null references public.members(id) on delete cascade,
  qual_id    int not null references public.quals(id) on delete cascade,
  primary key (member_id, qual_id)
);
-- Vuoden suoritteet
create table if not exists public.requirements (
  id           serial primary key,
  year         int not null check (year between 2020 and 2100),
  name         text not null check (char_length(name) between 1 and 80),
  description  text not null default '',
  qual_id      int references public.quals(id) on delete set null,   -- null = koskee kaikkia
  sort         int not null default 0,
  unique (year, name)
);
-- Kortilla voi suorittaa nämä suoritteet
create table if not exists public.card_requirements (
  card_id  uuid not null references public.cards(id) on delete cascade,
  req_id   int not null references public.requirements(id) on delete cascade,
  primary key (card_id, req_id)
);
-- Suoritukset
create table if not exists public.completions (
  req_id        int not null references public.requirements(id) on delete cascade,
  member_id     uuid not null references public.members(id) on delete cascade,
  practice_id   uuid references public.practices(id) on delete set null,
  completed_on  date not null,
  marked_by     uuid references public.members(id) on delete set null,
  marked_at     timestamptz not null default now(),
  primary key (req_id, member_id)
);

do $$ declare t text; begin
  foreach t in array array['quals','member_quals','requirements','card_requirements','completions'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from anon, authenticated', t);
  end loop;
end $$;
revoke all on all sequences in schema public from anon, authenticated;

-- ---------- Luku ----------
create or replace function public.app_reqs(p_token text) returns json
language plpgsql security definer set search_path = public as $$
declare m public.members; v_all boolean;
begin
  m := public._me(p_token); v_all := m.role in ('ryhma','paa');
  return json_build_object(
    'quals', coalesce((select json_agg(json_build_object('id', id, 'name', name, 'sort', sort) order by sort, name) from public.quals), '[]'),
    'requirements', coalesce((select json_agg(json_build_object('id', id, 'year', year, 'name', name, 'description', description,
        'qual_id', qual_id, 'sort', sort) order by year, sort, name) from public.requirements), '[]'),
    'card_requirements', coalesce((select json_agg(json_build_object('card_id', card_id, 'req_id', req_id)) from public.card_requirements), '[]'),
    'member_quals', coalesce((select json_agg(json_build_object('member_id', member_id, 'qual_id', qual_id))
        from public.member_quals where v_all or member_id = m.id), '[]'),
    'people', case when v_all then coalesce((select json_agg(json_build_object('id', id, 'name', name, 'group_id', group_id) order by name)
        from public.members), '[]') else null end,
    'completions', coalesce((select json_agg(json_build_object('req_id', c.req_id, 'member_id', c.member_id, 'practice_id', c.practice_id,
        'completed_on', c.completed_on, 'marked_by_name', mb.name))
        from public.completions c left join public.members mb on mb.id = c.marked_by
        where v_all or c.member_id = m.id), '[]'));
end $$;

-- ---------- Merkintä (ryhmäkäyttäjät) ----------
create or replace function public.app_set_completion(p_token text, p_req int, p_member uuid, p_practice uuid, p_done boolean) returns void
language plpgsql security definer set search_path = public as $$
declare m public.members; r public.requirements; v_date date; v_name text;
begin
  m := public._me(p_token); perform public._need(m, 'ryhma');
  select * into r from public.requirements where id = p_req;
  if r.id is null then raise exception 'Suoritetta ei löydy'; end if;
  select name into v_name from public.members where id = p_member;
  if v_name is null then raise exception 'Henkilöä ei löydy'; end if;
  if p_done then
    v_date := coalesce((select date from public.practices where id = p_practice), public._today());
    if extract(year from v_date) <> r.year then raise exception 'Suorite % kuuluu vuoteen %', r.name, r.year; end if;
    insert into public.completions (req_id, member_id, practice_id, completed_on, marked_by)
    values (p_req, p_member, p_practice, v_date, m.id)
    on conflict (req_id, member_id) do update set practice_id = excluded.practice_id, completed_on = excluded.completed_on,
      marked_by = excluded.marked_by, marked_at = now();
    perform public._log(m, 'Suoritus merkitty', r.name || ' ' || r.year || ': ' || v_name || ' (' || to_char(v_date,'DD.MM.YYYY') || ')');
  else
    delete from public.completions where req_id = p_req and member_id = p_member;
    perform public._log(m, 'Suoritus poistettu', r.name || ' ' || r.year || ': ' || v_name);
  end if;
end $$;

-- Kortin suoritteet (ryhmäkäyttäjät)
create or replace function public.app_set_card_reqs(p_token text, p_card uuid, p_reqs int[]) returns void
language plpgsql security definer set search_path = public as $$
declare m public.members;
begin
  m := public._me(p_token); perform public._need(m, 'ryhma');
  if not exists (select 1 from public.cards where id = p_card) then raise exception 'Korttia ei löydy'; end if;
  delete from public.card_requirements where card_id = p_card;
  insert into public.card_requirements (card_id, req_id)
  select p_card, x from unnest(coalesce(p_reqs, '{}')) x where exists (select 1 from public.requirements where id = x);
end $$;

-- ---------- Ylläpito (pääkäyttäjä) ----------
create or replace function public.app_save_qual(p_token text, p_id int, p_name text, p_sort int) returns int
language plpgsql security definer set search_path = public as $$
declare m public.members; v_id int;
begin
  m := public._me(p_token); perform public._need(m, 'paa');
  if char_length(trim(coalesce(p_name,''))) = 0 then raise exception 'Anna nimi'; end if;
  if p_id is null then insert into public.quals (name, sort) values (trim(p_name), coalesce(p_sort,0)) returning id into v_id;
  else update public.quals set name = trim(p_name), sort = coalesce(p_sort,0) where id = p_id returning id into v_id; end if;
  perform public._log(m, 'Pätevyysryhmä tallennettu', trim(p_name));
  return v_id;
end $$;

create or replace function public.app_delete_qual(p_token text, p_id int) returns void
language plpgsql security definer set search_path = public as $$
declare m public.members;
begin
  m := public._me(p_token); perform public._need(m, 'paa');
  if exists (select 1 from public.requirements where qual_id = p_id) then
    raise exception 'Pätevyysryhmällä on suoritteita. Muuta ne ensin.'; end if;
  perform public._log(m, 'Pätevyysryhmä poistettu', (select name from public.quals where id = p_id));
  delete from public.quals where id = p_id;
end $$;

create or replace function public.app_set_member_quals(p_token text, p_member uuid, p_quals int[]) returns void
language plpgsql security definer set search_path = public as $$
declare m public.members;
begin
  m := public._me(p_token); perform public._need(m, 'paa');
  delete from public.member_quals where member_id = p_member;
  insert into public.member_quals (member_id, qual_id)
  select p_member, x from unnest(coalesce(p_quals, '{}')) x where exists (select 1 from public.quals where id = x);
end $$;

create or replace function public.app_save_requirement(p_token text, p_id int, p_year int, p_name text, p_description text,
  p_qual int, p_sort int) returns int
language plpgsql security definer set search_path = public as $$
declare m public.members; v_id int;
begin
  m := public._me(p_token); perform public._need(m, 'paa');
  if char_length(trim(coalesce(p_name,''))) = 0 then raise exception 'Anna suoritteelle nimi'; end if;
  if exists (select 1 from public.requirements where year = p_year and name = trim(p_name) and id is distinct from p_id) then
    raise exception 'Vuodella % on jo suorite %', p_year, trim(p_name); end if;
  if p_id is null then
    insert into public.requirements (year, name, description, qual_id, sort)
    values (p_year, trim(p_name), coalesce(p_description,''), p_qual, coalesce(p_sort,0)) returning id into v_id;
  else
    if p_year <> (select year from public.requirements where id = p_id) and exists (select 1 from public.completions where req_id = p_id) then
      raise exception 'Suoritteella on jo suorituksia, joten sen vuotta ei voi vaihtaa'; end if;
    update public.requirements set year = p_year, name = trim(p_name), description = coalesce(p_description,''), qual_id = p_qual,
      sort = coalesce(p_sort,0) where id = p_id returning id into v_id;
  end if;
  perform public._log(m, 'Suorite tallennettu', trim(p_name) || ' ' || p_year);
  return v_id;
end $$;

create or replace function public.app_delete_requirement(p_token text, p_id int) returns void
language plpgsql security definer set search_path = public as $$
declare m public.members; r public.requirements;
begin
  m := public._me(p_token); perform public._need(m, 'paa');
  select * into r from public.requirements where id = p_id;
  if r.id is null then return; end if;
  if exists (select 1 from public.completions where req_id = p_id) then
    raise exception 'Suoritteella on suorituksia, joten sitä ei voi poistaa'; end if;
  delete from public.requirements where id = p_id;
  perform public._log(m, 'Suorite poistettu', r.name || ' ' || r.year);
end $$;

-- Kopioi vuoden suoritteet seuraavalle vuodelle (jo olemassa olevat ohitetaan)
create or replace function public.app_copy_requirements(p_token text, p_from int, p_to int) returns int
language plpgsql security definer set search_path = public as $$
declare m public.members; n int;
begin
  m := public._me(p_token); perform public._need(m, 'paa');
  insert into public.requirements (year, name, description, qual_id, sort)
  select p_to, name, description, qual_id, sort from public.requirements where year = p_from
  on conflict (year, name) do nothing;
  get diagnostics n = row_count;
  perform public._log(m, 'Suoritteet kopioitu', p_from || ' → ' || p_to || ': ' || n || ' kpl');
  return n;
end $$;

do $$ declare f record; begin
  for f in select p.oid::regprocedure as sig, p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'public' loop
    execute format('revoke all on function %s from public, anon, authenticated', f.sig);
    if f.proname like 'app\_%' then execute format('grant execute on function %s to anon, authenticated', f.sig); end if;
  end loop;
end $$;

commit;
