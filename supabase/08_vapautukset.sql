-- =====================================================================
-- 8) Henkilökohtaiset vapautukset ja ehdolliset suoritteet
-- Suorite koskee lähtökohtaisesti kaikkia. Henkilön tiedoissa ruksataan ne
-- suoritteet, jotka eivät ole hänelle pakollisia (vapautus).
-- Ehdollinen suorite (esim. Hätäpoistuminen) on pakollinen vain, jos
-- cond_req on henkilölle pakollinen eikä mikään cond_not-suoritteista ole.
-- Tiedostossa ei poisteta tietoja. Aja 07 ensin.
-- =====================================================================
begin;

alter table public.members      add column if not exists exempt_reqs int[] not null default '{}';
alter table public.requirements add column if not exists cond_req int;   -- ei viiteavainta, kuten cond_not
alter table public.requirements add column if not exists cond_not int[] not null default '{}';

-- ---------- Luku ----------
create or replace function public.app_reqs(p_token text) returns json
language plpgsql security definer set search_path = public as $$
declare m public.members; v_all boolean;
begin
  m := public._me(p_token); v_all := m.role in ('ryhma','paa');
  return json_build_object(
    'quals', coalesce((select json_agg(json_build_object('id', id, 'name', name, 'sort', sort) order by sort, name) from public.quals), '[]'),
    'requirements', coalesce((select json_agg(json_build_object('id', id, 'year', year, 'name', name, 'description', description,
        'qual_id', qual_id, 'sort', sort, 'cond_req', cond_req, 'cond_not', cond_not) order by year, sort, name) from public.requirements), '[]'),
    'card_requirements', coalesce((select json_agg(json_build_object('card_id', card_id, 'req_id', req_id)) from public.card_requirements), '[]'),
    'member_quals', coalesce((select json_agg(json_build_object('member_id', member_id, 'qual_id', qual_id))
        from public.member_quals where v_all or member_id = m.id), '[]'),
    'exempt', coalesce((select json_agg(json_build_object('member_id', x.id, 'req_id', e))
        from public.members x cross join lateral unnest(x.exempt_reqs) e where v_all or x.id = m.id), '[]'),
    'people', case when v_all then coalesce((select json_agg(json_build_object('id', id, 'name', name, 'group_id', group_id) order by name)
        from public.members), '[]') else null end,
    'completions', coalesce((select json_agg(json_build_object('req_id', c.req_id, 'member_id', c.member_id, 'practice_id', c.practice_id,
        'completed_on', c.completed_on, 'marked_by_name', mb.name))
        from public.completions c left join public.members mb on mb.id = c.marked_by
        where v_all or c.member_id = m.id), '[]'));
end $$;

-- ---------- Henkilön vapautukset (pääkäyttäjä) ----------
-- p_year: vain tämän vuoden vapautukset korvataan, muiden vuosien säilyvät.
create or replace function public.app_set_member_exempt(p_token text, p_member uuid, p_year int, p_reqs int[]) returns void
language plpgsql security definer set search_path = public as $$
declare m public.members; v_name text;
begin
  m := public._me(p_token); perform public._need(m, 'paa');
  select name into v_name from public.members where id = p_member;
  if v_name is null then raise exception 'Henkilöä ei löydy'; end if;
  update public.members x set exempt_reqs = coalesce((
      select array_agg(distinct e) from (
        select e from unnest(x.exempt_reqs) e
         where e in (select id from public.requirements where year <> p_year)
        union
        select e from unnest(coalesce(p_reqs, '{}')) e
         where e in (select id from public.requirements where year = p_year)) s), '{}')
   where x.id = p_member;
  perform public._log(m, 'Vapautukset tallennettu', v_name || ' ' || p_year || ': ' ||
    coalesce((select string_agg(name, ', ' order by sort, name) from public.requirements
               where id = any(coalesce(p_reqs, '{}')) and year = p_year), 'ei vapautuksia'));
end $$;

-- ---------- Suoritteen ehto (pääkäyttäjä) ----------
create or replace function public.app_set_req_condition(p_token text, p_id int, p_cond_req int, p_cond_not int[]) returns void
language plpgsql security definer set search_path = public as $$
declare m public.members; r public.requirements;
begin
  m := public._me(p_token); perform public._need(m, 'paa');
  select * into r from public.requirements where id = p_id;
  if r.id is null then raise exception 'Suoritetta ei löydy'; end if;
  if p_cond_req = p_id or p_id = any(coalesce(p_cond_not, '{}')) then raise exception 'Suorite ei voi olla oma ehtonsa'; end if;
  if p_cond_req is not null and not exists (select 1 from public.requirements where id = p_cond_req and year = r.year) then
    raise exception 'Ehtosuoritteen pitää olla samalta vuodelta'; end if;
  update public.requirements set cond_req = p_cond_req,
    cond_not = coalesce((select array_agg(distinct e) from unnest(coalesce(p_cond_not, '{}')) e
                          where e in (select id from public.requirements where year = r.year)), '{}')
   where id = p_id;
end $$;

-- Kopioi vuoden suoritteet seuraavalle vuodelle. Ehdot ja vapautukset siirtyvät nimen perusteella.
create or replace function public.app_copy_requirements(p_token text, p_from int, p_to int) returns int
language plpgsql security definer set search_path = public as $$
declare m public.members; n int;
begin
  m := public._me(p_token); perform public._need(m, 'paa');
  insert into public.requirements (year, name, description, qual_id, sort)
  select p_to, name, description, qual_id, sort from public.requirements where year = p_from
  on conflict (year, name) do nothing;
  get diagnostics n = row_count;
  -- ehdot
  update public.requirements t set
    cond_req = (select t2.id from public.requirements s2 join public.requirements t2 on t2.year = p_to and t2.name = s2.name where s2.id = s.cond_req),
    cond_not = coalesce((select array_agg(t2.id) from public.requirements s2 join public.requirements t2 on t2.year = p_to and t2.name = s2.name
                          where s2.id = any(s.cond_not)), '{}')
    from public.requirements s
   where s.year = p_from and t.year = p_to and t.name = s.name and t.cond_req is null and t.cond_not = '{}';
  -- vapautukset
  update public.members x set exempt_reqs = (
      select array_agg(distinct e) from (
        select unnest(x.exempt_reqs) e
        union
        select t.id from public.requirements s join public.requirements t on t.year = p_to and t.name = s.name
         where s.year = p_from and s.id = any(x.exempt_reqs)) q)
   where exists (select 1 from public.requirements s where s.year = p_from and s.id = any(x.exempt_reqs));
  perform public._log(m, 'Suoritteet kopioitu', p_from || ' → ' || p_to || ': ' || n || ' kpl');
  return n;
end $$;

revoke all on function public.app_set_member_exempt(text, uuid, int, int[]) from public;
revoke all on function public.app_set_req_condition(text, int, int, int[]) from public;
grant execute on function public.app_set_member_exempt(text, uuid, int, int[]) to anon, authenticated;
grant execute on function public.app_set_req_condition(text, int, int, int[]) to anon, authenticated;

commit;
