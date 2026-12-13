-- =====================================================================
-- 13) Käyttäjätasot: Käyttäjä, Ryhmänjohtaja (kyky) ja Ylläpitäjä
-- Ryhmäkäyttäjä-taso poistuu. Entiset ryhmäkäyttäjän oikeudet (kerrat, kortit,
-- liitteet, suoritusten merkintä) kuuluvat nyt Ryhmänjohtaja-kyvylle.
-- Ryhmänjohtaja voi luoda kortteja avoimeen koriin ja oman ryhmänsä koriin.
-- Nykyiset ryhmäkäyttäjät muutetaan käyttäjiksi; Ryhmänjohtaja-kyky annetaan erikseen.
-- Tiedostossa ei poisteta tietoja. Aja 12 ensin.
-- =====================================================================
begin;

insert into public.quals (name, sort) values ('Ryhmänjohtaja', 1) on conflict (name) do nothing;

create or replace function public._is_rj(p_member uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.member_quals mq join public.quals q on q.id = mq.qual_id
                  where mq.member_id = p_member and q.name = 'Ryhmänjohtaja');
$$;

-- 'ryhma' = Ryhmänjohtaja-kyky tai ylläpitäjä
create or replace function public._need(m public.members, p_role text) returns void
language plpgsql stable set search_path = public as $$
begin
  if p_role = 'ryhma' and not (m.role = 'paa' or public._is_rj(m.id)) then
    raise exception 'Ei oikeutta: vaatii Ryhmänjohtaja-kyvyn'; end if;
  if p_role = 'paa' and m.role <> 'paa' then raise exception 'Ei oikeutta: vain ylläpitäjälle'; end if;
end $$;

update public.members set role = 'katselija' where role = 'ryhma';

create or replace function public.app_save_card(p_token text, p_id uuid, p_title text, p_description text, p_goals text,
  p_equipment text, p_duration int, p_start text, p_links text, p_basket int) returns uuid
language plpgsql security definer set search_path = public as $$
declare m public.members; c public.cards; v_id uuid; v_basket int := p_basket; v_start time := nullif(trim(coalesce(p_start,'')),'')::time;
begin
  m := public._me(p_token); perform public._need(m, 'ryhma');
  if char_length(trim(coalesce(p_title,''))) = 0 then raise exception 'Anna kortille nimi'; end if;
  if v_basket is not null and not exists (select 1 from public.groups where id = v_basket and kind = 'ryhma') then
    raise exception 'Tuntematon kori'; end if;
  if p_id is null then
    if m.role <> 'paa' and v_basket is not null and v_basket is distinct from m.group_id then
      raise exception 'Ryhmänjohtaja voi luoda kortteja vain avoimeen koriin tai oman ryhmänsä koriin'; end if;
    insert into public.cards (title, description, goals, equipment, duration_min, start_time, links, basket_group_id, created_by, updated_by)
    values (trim(p_title), coalesce(p_description,''), coalesce(p_goals,''), coalesce(p_equipment,''), p_duration, v_start,
            coalesce(p_links,''), v_basket, m.id, m.id) returning id into v_id;
    perform public._log(m, 'Uusi kortti', trim(p_title) || ' (' || case when v_basket is null then 'avoin kori' else public._gname(v_basket) end || ')');
    return v_id;
  end if;
  select * into c from public.cards where id = p_id;
  if c.id is null then raise exception 'Korttia ei löydy'; end if;
  if m.role <> 'paa' and v_basket is distinct from c.basket_group_id
     and (v_basket is not null and v_basket is distinct from m.group_id
          or c.basket_group_id is not null and c.basket_group_id is distinct from m.group_id) then
    raise exception 'Ryhmänjohtaja voi siirtää kortin vain avoimen korin ja oman ryhmänsä korin välillä'; end if;
  update public.cards set title = trim(p_title), description = coalesce(p_description,''), goals = coalesce(p_goals,''),
    equipment = coalesce(p_equipment,''), duration_min = p_duration, start_time = v_start, links = coalesce(p_links,''),
    basket_group_id = v_basket, updated_by = m.id, updated_at = now() where id = p_id;
  perform public._log(m, 'Kortti muokattu', trim(p_title) ||
    case when v_start is distinct from c.start_time or p_duration is distinct from c.duration_min then ' – aika ' ||
      coalesce(to_char(v_start,'HH24:MI'),'oletus') || ', kesto ' || coalesce(p_duration::text || ' min','–') else '' end ||
    case when v_basket is distinct from c.basket_group_id then ' – kori: ' ||
      case when c.basket_group_id is null then 'avoin' else public._gname(c.basket_group_id) end || ' → ' ||
      case when v_basket is null then 'avoin' else public._gname(v_basket) end else '' end);
  return p_id;
end $$;


create or replace function public.app_reqs(p_token text) returns json
language plpgsql security definer set search_path = public as $$
declare m public.members; v_all boolean; v_ppl boolean;
begin
  m := public._me(p_token);
  v_all := m.role = 'paa' or public._is_rj(m.id);
  v_ppl := v_all;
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
        where c.removed_at is null and (v_all or c.member_id = m.id)), '[]'));
end $$;


revoke all on function public._is_rj(uuid) from public, anon, authenticated;

commit;
