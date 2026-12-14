-- =====================================================================
-- HARPA 20 (Tonyn päätökset 14.12.2026)
-- 1) Harjoituskerran voi perua (ja perumisen kumota) vain ylläpitäjä.
-- 2) Salasanan vaihto kysyy nykyisen salasanan, paitsi alkusalasanan vaihdossa.
-- 3) Ryhmänjohtaja muokkaa vain avoimen korin ja oman ryhmänsä korin kortteja
--    (sisältö, paikka, suoritteet ja liitteet).
-- =====================================================================
begin;

create or replace function public._can_edit_card(m public.members, c public.cards) returns boolean
language sql stable set search_path = public as $$
  select m.role = 'paa' or (public._is_rj(m.id) and (c.basket_group_id is null or c.basket_group_id = m.group_id));
$$;
revoke all on function public._can_edit_card(public.members, public.cards) from public, anon, authenticated;

create or replace function public._need_card(m public.members, c public.cards) returns void
language plpgsql stable set search_path = public as $$
begin
  if c.id is null then raise exception 'Korttia ei löydy'; end if;
  if not public._can_edit_card(m, c) then
    raise exception 'Ryhmänjohtaja voi muokata vain avoimen korin ja oman ryhmänsä korin kortteja'; end if;
end $$;
revoke all on function public._need_card(public.members, public.cards) from public, anon, authenticated;

-- 1) Peruminen vain ylläpitäjälle
create or replace function public.app_cancel_practice(p_token text, p_id uuid, p_cancel boolean, p_shift boolean)
returns void language plpgsql security definer set search_path = public as $$
declare m public.members; p public.practices;
begin
  m := public._me(p_token); perform public._need(m, 'paa');
  select * into p from public.practices where id = p_id;
  if p.id is null then raise exception 'Harjoitusta ei löydy'; end if;
  if p_cancel then
    if p.cancelled then return; end if;
    update public.practices set cancelled = true, card_id = null where id = p_id;
    perform public._log(m, 'Kerta peruttu', public._pdesc(p) || ' (' || public._gname(p.group_id) || ')'
      || case when p.card_id is not null then ', kortti palasi koriin' else '' end);
  else
    update public.practices set cancelled = false where id = p_id;
    perform public._log(m, 'Peruutus kumottu', public._pdesc(p));
  end if;
end $$;

create or replace function public.app_delete_practice(p_token text, p_id uuid)
returns void language plpgsql security definer set search_path = public as $$
declare m public.members; p public.practices;
begin
  m := public._me(p_token); perform public._need(m, 'ryhma');
  select * into p from public.practices where id = p_id;
  if p.id is null then return; end if;
  if m.role <> 'paa' and (not p.extra or p.date < public._today()) then
    raise exception 'Ryhmänjohtaja voi poistaa vain tulevia lisäkertoja'; end if;
  delete from public.practices where id = p_id;
  perform public._log(m, 'Kerta poistettu', public._pdesc(p) || ' (' || public._gname(p.group_id) || ')');
end $$;

-- 2) Salasana: alkusalasanan vaihto ilman vanhaa, muuten vanha pakollinen
create or replace function public.app_set_password(p_token text, p_new text) returns void
language plpgsql security definer set search_path = public, extensions as $$
declare m public.members;
begin
  m := public._me(p_token);
  if not m.must_change_pw then raise exception 'Anna nykyinen salasana'; end if;
  if char_length(coalesce(p_new,'')) < 8 then raise exception 'Salasanan pitää olla vähintään 8 merkkiä'; end if;
  update public.members set pw_hash = extensions.crypt(p_new, extensions.gen_salt('bf', 10)),
    must_change_pw = false, failed = 0, locked_until = null where id = m.id;
  delete from public.sessions where member_id = m.id and token_hash <> public._hash(p_token);
end $$;

create or replace function public.app_change_password(p_token text, p_old text, p_new text) returns json
language plpgsql security definer set search_path = public, extensions as $$
declare m public.members;
begin
  m := public._me(p_token);
  if m.locked_until is not null and m.locked_until > now() then
    return json_build_object('ok', false, 'error', 'Liian monta väärää yritystä. Yritä uudelleen 15 minuutin kuluttua.'); end if;
  if m.pw_hash is null or m.pw_hash <> extensions.crypt(coalesce(p_old,''), m.pw_hash) then
    update public.members set
      locked_until = case when failed + 1 >= 8 then now() + interval '15 minutes' end,
      failed = case when failed + 1 >= 8 then 0 else failed + 1 end
    where id = m.id;
    return json_build_object('ok', false, 'error', 'Nykyinen salasana on väärä'); end if;
  if char_length(coalesce(p_new,'')) < 8 then
    return json_build_object('ok', false, 'error', 'Salasanan pitää olla vähintään 8 merkkiä'); end if;
  update public.members set pw_hash = extensions.crypt(p_new, extensions.gen_salt('bf', 10)),
    must_change_pw = false, failed = 0, locked_until = null where id = m.id;
  delete from public.sessions where member_id = m.id and token_hash <> public._hash(p_token);
  return json_build_object('ok', true);
end $$;
revoke all on function public.app_change_password(text, text, text) from public;
grant execute on function public.app_change_password(text, text, text) to anon, authenticated;

-- 3) Korttien muokkaus: ryhmänjohtaja vain avoin ja oma kori
create or replace function public.app_save_card(p_token text, p_id uuid, p_title text, p_description text, p_goals text, p_equipment text, p_duration integer, p_start text, p_links text, p_basket integer)
returns uuid language plpgsql security definer set search_path = public as $$
declare m public.members; c public.cards; v_id uuid; v_basket int := p_basket; v_start time := nullif(trim(coalesce(p_start,'')),'')::time;
begin
  m := public._me(p_token); perform public._need(m, 'ryhma');
  if char_length(trim(coalesce(p_title,''))) = 0 then raise exception 'Anna kortille nimi'; end if;
  if v_basket is not null and not exists (select 1 from public.groups where id = v_basket and kind = 'ryhma') then
    raise exception 'Tuntematon kori'; end if;
  if m.role <> 'paa' and v_basket is not null and v_basket is distinct from m.group_id then
    raise exception 'Ryhmänjohtaja voi käyttää vain avointa koria ja oman ryhmänsä koria'; end if;
  if p_id is null then
    insert into public.cards (title, description, goals, equipment, duration_min, start_time, links, basket_group_id, created_by, updated_by)
    values (trim(p_title), coalesce(p_description,''), coalesce(p_goals,''), coalesce(p_equipment,''), p_duration, v_start,
            coalesce(p_links,''), v_basket, m.id, m.id) returning id into v_id;
    perform public._log(m, 'Uusi kortti', trim(p_title) || ' (' || case when v_basket is null then 'avoin kori' else public._gname(v_basket) end || ')');
    return v_id;
  end if;
  select * into c from public.cards where id = p_id;
  perform public._need_card(m, c);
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

create or replace function public.app_set_card_location(p_token text, p_card uuid, p_location text)
returns void language plpgsql security definer set search_path = public as $$
declare m public.members; c public.cards; v text := left(trim(coalesce(p_location,'')), 200);
begin
  m := public._me(p_token); perform public._need(m, 'ryhma');
  select * into c from public.cards where id = p_card;
  perform public._need_card(m, c);
  if v is distinct from c.location then
    update public.cards set location = v, updated_by = m.id, updated_at = now() where id = p_card;
    perform public._log(m, 'Kortti muokattu', c.title || ' – paikka: ' || coalesce(nullif(v,''),'–'));
  end if;
end $$;

create or replace function public.app_set_card_reqs(p_token text, p_card uuid, p_reqs integer[])
returns void language plpgsql security definer set search_path = public as $$
declare m public.members; c public.cards;
begin
  m := public._me(p_token); perform public._need(m, 'ryhma');
  select * into c from public.cards where id = p_card;
  perform public._need_card(m, c);
  delete from public.card_requirements where card_id = p_card;
  insert into public.card_requirements (card_id, req_id)
  select p_card, x from unnest(coalesce(p_reqs, '{}')) x where exists (select 1 from public.requirements where id = x);
end $$;

create or replace function public.app_file_init(p_token text, p_card uuid, p_name text, p_size integer, p_type text)
returns json language plpgsql security definer set search_path = public as $$
declare m public.members; c public.cards; v_id uuid := gen_random_uuid(); v_name text; v_ext text; v_path text;
begin
  m := public._me(p_token); perform public._need(m, 'ryhma');
  select * into c from public.cards where id = p_card;
  perform public._need_card(m, c);
  v_name := left(trim(regexp_replace(coalesce(p_name,''), '[\\/[:cntrl:]]', '_', 'g')), 200);
  if v_name = '' then raise exception 'Tiedostolla ei ole nimeä'; end if;
  if coalesce(p_size, 0) <= 0 then raise exception 'Tiedosto on tyhjä'; end if;
  if p_size > 26214400 then raise exception 'Tiedosto on liian suuri (enintään 25 Mt)'; end if;
  if (select count(*) from public.card_files where card_id = p_card and removed_at is null and expires_at > now()) >= 20 then
    raise exception 'Kortilla on jo 20 tiedostoa'; end if;
  v_ext := lower(coalesce(substring(v_name from '\.([A-Za-z0-9]{1,8})$'), 'bin'));
  v_path := p_card::text || '/' || v_id::text || '.' || v_ext;
  insert into public.card_files (id, card_id, name, size, mime, path, created_by)
  values (v_id, p_card, v_name, p_size, left(coalesce(p_type,''), 100), v_path, m.id);
  return json_build_object('id', v_id, 'path', v_path);
end $$;

create or replace function public.app_file_remove(p_token text, p_id uuid)
returns void language plpgsql security definer set search_path = public as $$
declare m public.members; f public.card_files; c public.cards;
begin
  m := public._me(p_token); perform public._need(m, 'ryhma');
  select * into f from public.card_files where id = p_id and removed_at is null;
  if f.id is null then return; end if;
  select * into c from public.cards where id = f.card_id;
  if c.id is not null then perform public._need_card(m, c); end if;
  update public.card_files set removed_at = now() where id = p_id;
  perform public._log(m, 'Liite poistettu', f.name || ' ← ' || coalesce(c.title, '?'));
end $$;

commit;
