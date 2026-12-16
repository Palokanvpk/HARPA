-- =====================================================================
-- 22) Oma, palokunnan ulkopuolinen suoritus: jokainen voi kirjata itselleen
--     suorituksen kuluvan vuoden päivälle (ei tulevaisuuteen) vahvistuksella.
-- =====================================================================
begin;

create or replace function public.app_add_own_completion(p_token text, p_req int, p_date date, p_place text, p_confirm boolean) returns void
language plpgsql security definer set search_path = public as $$
declare m public.members; r public.requirements; v_place text := left(trim(coalesce(p_place,'')), 250); v_today date := public._today();
begin
  m := public._me(p_token);
  if not coalesce(p_confirm, false) then raise exception 'Vahvista, että olet tehnyt suorituksen hyväksytysti'; end if;
  select * into r from public.requirements where id = p_req;
  if r.id is null then raise exception 'Suoritetta ei löydy'; end if;
  if p_date is null then raise exception 'Anna päivä'; end if;
  if extract(year from p_date) <> extract(year from v_today) then raise exception 'Päivän on oltava kuluvalta vuodelta'; end if;
  if p_date > v_today then raise exception 'Päivä ei voi olla tulevaisuudessa'; end if;
  if extract(year from p_date) <> r.year then raise exception 'Suorite % kuuluu vuoteen %', r.name, r.year; end if;
  if v_place = '' then raise exception 'Kerro, missä suoritus on tehty'; end if;
  if exists (select 1 from public.completions where req_id = p_req and member_id = m.id and completed_on = p_date and removed_at is null) then
    raise exception 'Sinulla on jo tämän suoritteen suoritus päivälle %', to_char(p_date,'DD.MM.YYYY'); end if;
  insert into public.completions (req_id, member_id, practice_id, completed_on, note, marked_by)
  values (p_req, m.id, null, p_date, 'Oma ilmoitus: ' || v_place, m.id);
  perform public._log(m, 'Oma suoritus kirjattu', r.name || ' ' || r.year || ': ' || m.name || ' (' || to_char(p_date,'DD.MM.YYYY')
    || ', ' || v_place || ', vahvistettu)');
end $$;

revoke all on function public.app_add_own_completion(text, int, date, text, boolean) from public;
grant execute on function public.app_add_own_completion(text, int, date, text, boolean) to anon, authenticated;

commit;
