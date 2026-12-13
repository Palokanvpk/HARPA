-- HARPA 15: suoritusten lokirivit kertovat harjoituskerran (päivä ja kortti) tai kirjauksen harjoitusten ulkopuolella,
-- ja poistoriveistä näkyy, mistä suoritus poistettiin.
begin;

-- Kuvaus suorituksen kohteesta: "harjoitus 25.01.2027: Kortin nimi" tai "harjoitusten ulkopuolella 25.01.2027"
create or replace function public._comp_where(p_practice uuid, p_date date) returns text
language sql stable security definer set search_path = public as $$
  select case when p_practice is null then 'harjoitusten ulkopuolella ' || to_char(p_date,'DD.MM.YYYY')
    else coalesce((select 'harjoitus ' || to_char(p.date,'DD.MM.YYYY') || coalesce(': ' || c.title, ' (ei korttia)')
                   from public.practices p left join public.cards c on c.id = p.card_id where p.id = p_practice),
                  'harjoitus ' || to_char(p_date,'DD.MM.YYYY')) end
$$;
revoke all on function public._comp_where(uuid, date) from public, anon, authenticated;

create or replace function public.app_set_completion(p_token text, p_req int, p_member uuid, p_practice uuid, p_done boolean) returns void
language plpgsql security definer set search_path = public as $$
declare m public.members; r public.requirements; v_date date; v_name text; c public.completions;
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
    perform public._log(m, 'Suoritus merkitty', r.name || ' ' || r.year || ': ' || v_name || ' – ' || public._comp_where(p_practice, v_date)
      || case when p_practice is null then ' (Suoritteet-taulukosta)' else ' (harjoituskerralta)' end);
  else
    select * into c from public.completions where req_id = p_req and member_id = p_member and removed_at is null
      and (p_practice is null or practice_id = p_practice) order by completed_on desc, id desc limit 1;
    if c.id is null then return; end if;
    update public.completions set removed_at = now(), removed_by = m.id where id = c.id;
    perform public._log(m, 'Suoritus poistettu', r.name || ' ' || r.year || ': ' || v_name || ' – ' || public._comp_where(c.practice_id, c.completed_on)
      || case when p_practice is null then ' (poistettu Suoritteet-taulukosta)' else ' (poistettu harjoituskerralta)' end);
  end if;
end $$;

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
    || ' – ' || public._comp_where(c.practice_id, c.completed_on)
    || case when p_date <> c.completed_on then ' → päivä ' || to_char(p_date,'DD.MM.YYYY') else '' end || ' (henkilökortilta)');
end $$;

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
    || ' – ' || public._comp_where(c.practice_id, c.completed_on) || ' (poistettu henkilökortilta)');
end $$;

commit;
