-- =====================================================================
-- 10) Kyvyt ja suoritusten kirjaus harjoitusten ulkopuolella
-- Kyvyt (esim. Ryhmänjohtaja, C-kortti) ovat henkilökohtaisia ja ne valitaan
-- käyttäjän tiedoista. Ne käyttävät samaa taulua kuin aiemmat pätevyysryhmät
-- (quals), joten suoritteen voi edelleen rajata koskemaan tiettyä kykyä.
-- Pääkäyttäjä voi kirjata suorituksen vapaalle päivälle ilman harjoituskertaa.
-- Tiedostossa ei poisteta tietoja. Aja 09 ensin.
-- =====================================================================
begin;

insert into public.quals (name, sort) values ('Ryhmänjohtaja', 1), ('C-kortti', 2) on conflict (name) do nothing;
alter table public.completions add column if not exists note text not null default '';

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
        'completed_on', c.completed_on, 'note', c.note, 'marked_by_name', mb.name))
        from public.completions c left join public.members mb on mb.id = c.marked_by
        where v_all or c.member_id = m.id), '[]'));
end $$;


-- Suorituksen kirjaus vapaalle päivälle (pääkäyttäjä)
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
  insert into public.completions (req_id, member_id, practice_id, completed_on, note, marked_by)
  values (p_req, p_member, null, p_date, v_note, m.id)
  on conflict (req_id, member_id) do update set practice_id = null, completed_on = excluded.completed_on, note = excluded.note,
    marked_by = excluded.marked_by, marked_at = now();
  perform public._log(m, 'Suoritus kirjattu', r.name || ' ' || r.year || ': ' || v_name || ' (' || to_char(p_date,'DD.MM.YYYY')
    || ', harjoitusten ulkopuolella' || case when v_note <> '' then ': ' || v_note else '' end || ')');
end $$;

revoke all on function public.app_add_completion(text, int, uuid, date, text) from public;
grant execute on function public.app_add_completion(text, int, uuid, date, text) to anon, authenticated;

commit;
