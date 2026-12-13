-- =====================================================================
-- 12) Suoritushistoria: henkilöllä voi olla useita suorituksia samasta suoritteesta
-- Vanha taulu (yksi suoritus / henkilö / suorite) nimetään completions_v1:ksi ja
-- sen rivit kopioidaan uuteen completions-tauluun, jossa jokainen suoritus on oma rivinsä.
-- Taulukoissa näkyy uusin suoritus, henkilökortilla kaikki.
-- Aja 11 ensin.
-- =====================================================================
begin;

alter table public.completions rename to completions_v1;
alter table public.completions_v1 rename constraint completions_pkey to completions_v1_pkey;

create table public.completions (
  id            bigserial constraint completions_id_pkey primary key,
  req_id        int not null references public.requirements(id),
  member_id     uuid not null,                 -- ei viiteavainta (henkilön poisto ei esty)
  practice_id   uuid,                          -- ei viiteavainta (kerran poisto ei esty)
  completed_on  date not null,
  note          text not null default '',
  marked_by     uuid,
  marked_at     timestamptz not null default now(),
  removed_at    timestamptz,                   -- poistettu suoritus (ei näy)
  removed_by    uuid
);
create index completions_req_member on public.completions (req_id, member_id, completed_on desc);
create index completions_practice on public.completions (practice_id);
insert into public.completions (req_id, member_id, practice_id, completed_on, note, marked_by, marked_at)
select req_id, member_id, practice_id, completed_on, note, marked_by, marked_at from public.completions_v1 order by marked_at;

alter table public.completions enable row level security;
revoke all on public.completions from anon, authenticated;
revoke all on public.completions_v1 from anon, authenticated;
revoke all on all sequences in schema public from anon, authenticated;

-- ---------- Luku ----------
-- Kaikkien suoritukset näkevät pääkäyttäjät ja ne, joilla on Ryhmänjohtaja-kyky (see_all).
-- Muut ryhmäkäyttäjät saavat henkilölistan ja harjoituskerroilla merkityt suoritukset,
-- jotta he voivat merkitä suorituksia harjoituksissa. Jokainen näkee omat suorituksensa.
create or replace function public.app_reqs(p_token text) returns json
language plpgsql security definer set search_path = public as $$
declare m public.members; v_all boolean; v_ppl boolean;
begin
  m := public._me(p_token);
  v_all := m.role = 'paa' or exists (select 1 from public.member_quals mq join public.quals q on q.id = mq.qual_id
                                      where mq.member_id = m.id and q.name = 'Ryhmänjohtaja');
  v_ppl := v_all or m.role = 'ryhma';
  return json_build_object(
    'see_all', v_all,
    'quals', coalesce((select json_agg(json_build_object('id', id, 'name', name, 'sort', sort) order by sort, name) from public.quals), '[]'),
    'requirements', coalesce((select json_agg(json_build_object('id', id, 'year', year, 'name', name, 'description', description,
        'qual_id', qual_id, 'sort', sort, 'cond_req', cond_req, 'cond_not', cond_not) order by year, sort, name) from public.requirements), '[]'),
    'card_requirements', coalesce((select json_agg(json_build_object('card_id', card_id, 'req_id', req_id)) from public.card_requirements), '[]'),
    'member_quals', coalesce((select json_agg(json_build_object('member_id', member_id, 'qual_id', qual_id))
        from public.member_quals where v_ppl or member_id = m.id), '[]'),
    'exempt', coalesce((select json_agg(json_build_object('member_id', x.id, 'req_id', e))
        from public.members x cross join lateral unnest(x.exempt_reqs) e where v_ppl or x.id = m.id), '[]'),
    'people', case when v_ppl then coalesce((select json_agg(json_build_object('id', id, 'name', name, 'group_id', group_id) order by name)
        from public.members), '[]') else null end,
    'completions', coalesce((select json_agg(json_build_object('id', c.id, 'req_id', c.req_id, 'member_id', c.member_id,
        'practice_id', c.practice_id, 'completed_on', c.completed_on, 'note', c.note, 'marked_by_name', mb.name)
        order by c.completed_on desc, c.id desc)
        from public.completions c left join public.members mb on mb.id = c.marked_by
        where c.removed_at is null and (v_all or c.member_id = m.id or (m.role = 'ryhma' and c.practice_id is not null))), '[]'));
end $$;

-- ---------- Merkintä harjoituskerralla (ryhmäkäyttäjät) ----------
-- p_done = true: lisää suorituksen tälle kerralle (tai ilman kertaa tälle päivälle), jos sitä ei vielä ole.
-- p_done = false: poistaa tämän kerran suorituksen (ilman kertaa: henkilön uusimman suorituksen).
create or replace function public.app_set_completion(p_token text, p_req int, p_member uuid, p_practice uuid, p_done boolean) returns void
language plpgsql security definer set search_path = public as $$
declare m public.members; r public.requirements; v_date date; v_name text; v_id bigint;
begin
  m := public._me(p_token); perform public._need(m, 'ryhma');
  select * into r from public.requirements where id = p_req;
  if r.id is null then raise exception 'Suoritetta ei löydy'; end if;
  select name into v_name from public.members where id = p_member;
  if v_name is null then raise exception 'Henkilöä ei löydy'; end if;
  if p_done then
    v_date := coalesce((select date from public.practices where id = p_practice), public._today());
    if extract(year from v_date) <> r.year then raise exception 'Suorite % kuuluu vuoteen %', r.name, r.year; end if;
    if exists (select 1 from public.completions where req_id = p_req and member_id = p_member and removed_at is null
               and (practice_id = p_practice or (p_practice is null and practice_id is null and completed_on = v_date))) then return; end if;
    insert into public.completions (req_id, member_id, practice_id, completed_on, marked_by) values (p_req, p_member, p_practice, v_date, m.id);
    perform public._log(m, 'Suoritus merkitty', r.name || ' ' || r.year || ': ' || v_name || ' (' || to_char(v_date,'DD.MM.YYYY') || ')');
  else
    select id into v_id from public.completions where req_id = p_req and member_id = p_member and removed_at is null
      and (p_practice is null or practice_id = p_practice) order by completed_on desc, id desc limit 1;
    if v_id is null then return; end if;
    update public.completions set removed_at = now(), removed_by = m.id where id = v_id;
    perform public._log(m, 'Suoritus poistettu', r.name || ' ' || r.year || ': ' || v_name);
  end if;
end $$;

-- ---------- Kirjaus harjoitusten ulkopuolella (pääkäyttäjä) ----------
create or replace function public.app_add_completion(p_token text, p_req int, p_member uuid, p_date date, p_note text) returns void
language plpgsql security definer set search_path = public as $$
declare m public.members; r public.requirements; v_name text; v_note text := left(trim(coalesce(p_note,'')), 300);
begin
  m := public._me(p_token); perform public._need(m, 'paa');
  select * into r from public.requirements where id = p_req;
  if r.id is null then raise exception 'Suoritetta ei löydy'; end if;
  select name into v_name from public.members where id = p_member;
  if v_name is null then raise exception 'Henkilöä ei löydy'; end if;
  if p_date is null then raise exception 'Anna päivä'; end if;
  if extract(year from p_date) <> r.year then raise exception 'Suorite % kuuluu vuoteen %', r.name, r.year; end if;
  if exists (select 1 from public.completions where req_id = p_req and member_id = p_member and completed_on = p_date and removed_at is null) then
    raise exception 'Henkilöllä on jo tämän suoritteen suoritus päivälle %', to_char(p_date,'DD.MM.YYYY'); end if;
  insert into public.completions (req_id, member_id, practice_id, completed_on, note, marked_by)
  values (p_req, p_member, null, p_date, v_note, m.id);
  perform public._log(m, 'Suoritus kirjattu', r.name || ' ' || r.year || ': ' || v_name || ' (' || to_char(p_date,'DD.MM.YYYY')
    || ', harjoitusten ulkopuolella' || case when v_note <> '' then ': ' || v_note else '' end || ')');
end $$;

-- Yksittäisen suorituksen muokkaus (pääkäyttäjä): päivä ja lisätieto
create or replace function public.app_update_completion(p_token text, p_id bigint, p_date date, p_note text) returns void
language plpgsql security definer set search_path = public as $$
declare m public.members; c public.completions; r public.requirements;
begin
  m := public._me(p_token); perform public._need(m, 'paa');
  select * into c from public.completions where id = p_id and removed_at is null;
  if c.id is null then raise exception 'Suoritusta ei löydy'; end if;
  select * into r from public.requirements where id = c.req_id;
  if p_date is null or extract(year from p_date) <> r.year then raise exception 'Päivän pitää olla vuodelta %', r.year; end if;
  update public.completions set completed_on = p_date, note = left(trim(coalesce(p_note,'')), 300), marked_by = m.id, marked_at = now()
   where id = p_id;
  perform public._log(m, 'Suoritus muokattu', r.name || ' ' || r.year || ': ' || (select name from public.members where id = c.member_id)
    || ' (' || to_char(p_date,'DD.MM.YYYY') || ')');
end $$;

-- Yksittäisen suorituksen poisto (ryhmä- ja pääkäyttäjät)
create or replace function public.app_remove_completion(p_token text, p_id bigint) returns void
language plpgsql security definer set search_path = public as $$
declare m public.members; c public.completions; r public.requirements;
begin
  m := public._me(p_token); perform public._need(m, 'ryhma');
  select * into c from public.completions where id = p_id and removed_at is null;
  if c.id is null then return; end if;
  select * into r from public.requirements where id = c.req_id;
  update public.completions set removed_at = now(), removed_by = m.id where id = p_id;
  perform public._log(m, 'Suoritus poistettu', r.name || ' ' || r.year || ': ' || (select name from public.members where id = c.member_id)
    || ' (' || to_char(c.completed_on,'DD.MM.YYYY') || ')');
end $$;

revoke all on function public.app_update_completion(text, bigint, date, text) from public;
revoke all on function public.app_remove_completion(text, bigint) from public;
grant execute on function public.app_update_completion(text, bigint, date, text) to anon, authenticated;
grant execute on function public.app_remove_completion(text, bigint) to anon, authenticated;

commit;
