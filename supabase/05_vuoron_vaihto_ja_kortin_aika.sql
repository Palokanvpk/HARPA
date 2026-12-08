-- =====================================================================
-- 5) Vuorot pysyvät paikallaan, vaihto toisen kerran kanssa, aika ja kesto kortille
-- Aja kerran SQL Editorissa.
-- =====================================================================
begin;

-- Kortin aloitusaika (tyhjä = oletusaika). Kesto on jo kortissa (duration_min).
alter table public.cards add column if not exists start_time time;

-- Kerran näkyvä aika: kortin aika ja kesto, jos kortti on liitetty; muuten kerran oma (oletus)aika
create or replace function public._p_start(p public.practices) returns time
language sql stable security definer set search_path = public as $$
  select coalesce((select c.start_time from public.cards c where c.id = p.card_id), p.start_time);
$$;
create or replace function public._p_end(p public.practices) returns time
language sql stable security definer set search_path = public as $$
  select coalesce((select coalesce(c.start_time, p.start_time) + make_interval(mins => c.duration_min)
                   from public.cards c where c.id = p.card_id and c.duration_min is not null), p.end_time);
$$;

create or replace function public._pdesc(p public.practices) returns text
language sql stable set search_path = public as $$
  select to_char(p.date, 'DD.MM.YYYY') || ' klo ' || to_char(public._p_start(p), 'HH24:MI');
$$;

-- Tila: kerran aika kortista, kortin aloitusaika mukaan
create or replace function public.app_state(p_token text) returns json
language plpgsql security definer set search_path = public as $$
declare m public.members;
begin
  m := public._me(p_token);
  update public.members set last_seen = now() where id = m.id and (last_seen is null or last_seen < now() - interval '1 hour');
  return json_build_object(
    'today', public._today(),
    'me', json_build_object('id', m.id, 'name', m.name, 'username', m.username, 'role', m.role,
                            'group_id', m.group_id, 'must_change_pw', m.must_change_pw),
    'settings', (select json_build_object('default_start', to_char(default_start,'HH24:MI'), 'default_end', to_char(default_end,'HH24:MI'))
                 from public.settings where id = 1),
    'groups', coalesce((select json_agg(json_build_object('id', id, 'name', name, 'kind', kind, 'rotation_order', rotation_order,
                 'color', color, 'sort', sort) order by sort, id) from public.groups), '[]'),
    'seasons', coalesce((select json_agg(json_build_object('id', id, 'name', name, 'start_date', start_date, 'end_date', end_date,
                 'breaks', breaks, 'rotation', rotation) order by start_date) from public.seasons), '[]'),
    'practices', coalesce((select json_agg(json_build_object('id', p.id, 'season_id', p.season_id, 'date', p.date,
                 'start', to_char(public._p_start(p),'HH24:MI'), 'end', to_char(public._p_end(p),'HH24:MI'),
                 'own_start', to_char(p.start_time,'HH24:MI'), 'own_end', to_char(p.end_time,'HH24:MI'), 'group_id', p.group_id,
                 'card_id', p.card_id, 'cancelled', p.cancelled, 'extra', p.extra, 'group_manual', p.group_manual, 'note', p.note)
                 order by p.date, public._p_start(p)) from public.practices p), '[]'),
    'cards', coalesce((select json_agg(json_build_object('id', c.id, 'title', c.title, 'description', c.description,
                 'goals', c.goals, 'equipment', c.equipment, 'duration_min', c.duration_min, 'start_time', to_char(c.start_time,'HH24:MI'),
                 'links', c.links, 'basket', c.basket_group_id, 'created_by', c.created_by, 'created_by_name', cm.name,
                 'updated_at', c.updated_at, 'copied_from', c.copied_from) order by c.title)
                 from public.cards c left join public.members cm on cm.id = c.created_by), '[]'),
    'log', coalesce((select json_agg(x) from (select json_build_object('at', l.at, 'who', coalesce(lm.name,'–'),
                 'action', l.action, 'details', l.details) x
                 from public.audit_log l left join public.members lm on lm.id = l.member_id
                 order by l.at desc limit 300) q), '[]'),
    'members', case when m.role = 'paa' then coalesce((select json_agg(json_build_object('id', id, 'name', name,
                 'username', username, 'role', role, 'group_id', group_id, 'last_seen', last_seen,
                 'must_change_pw', must_change_pw, 'locked', locked_until is not null and locked_until > now())
                 order by name) from public.members), '[]') else null end
  );
end $$;

-- Kortin tallennus aloitusajan kanssa (vanha versio poistetaan, jotta kutsu on yksiselitteinen)
drop function if exists public.app_save_card(text, uuid, text, text, text, text, int, text, int);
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
    if m.role <> 'paa' and v_basket is not null then raise exception 'Ryhmäkäyttäjä voi luoda kortteja vain avoimeen koriin'; end if;
    insert into public.cards (title, description, goals, equipment, duration_min, start_time, links, basket_group_id, created_by, updated_by)
    values (trim(p_title), coalesce(p_description,''), coalesce(p_goals,''), coalesce(p_equipment,''), p_duration, v_start,
            coalesce(p_links,''), v_basket, m.id, m.id) returning id into v_id;
    perform public._log(m, 'Uusi kortti', trim(p_title) || ' (' || case when v_basket is null then 'avoin kori' else public._gname(v_basket) end || ')');
    return v_id;
  end if;
  select * into c from public.cards where id = p_id;
  if c.id is null then raise exception 'Korttia ei löydy'; end if;
  if m.role <> 'paa' and v_basket is distinct from c.basket_group_id then
    raise exception 'Vain pääkäyttäjä voi siirtää kortin toiseen koriin'; end if;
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

create or replace function public.app_copy_card(p_token text, p_id uuid) returns uuid
language plpgsql security definer set search_path = public as $$
declare m public.members; c public.cards; v_id uuid;
begin
  m := public._me(p_token); perform public._need(m, 'ryhma');
  select * into c from public.cards where id = p_id;
  if c.id is null then raise exception 'Korttia ei löydy'; end if;
  insert into public.cards (title, description, goals, equipment, duration_min, start_time, links, basket_group_id, copied_from, created_by, updated_by)
  values (c.title, c.description, c.goals, c.equipment, c.duration_min, c.start_time, c.links,
          case when m.role = 'paa' then c.basket_group_id else null end, c.id, m.id, m.id) returning id into v_id;
  perform public._log(m, 'Kortti kopioitu', c.title);
  return v_id;
end $$;

-- Peruutus: vuorot eivät siirry koskaan. Kortti palaa koriin. (p_shift jätetään yhteensopivuuden vuoksi, ei käytössä)
create or replace function public.app_cancel_practice(p_token text, p_id uuid, p_cancel boolean, p_shift boolean) returns void
language plpgsql security definer set search_path = public as $$
declare m public.members; p public.practices;
begin
  m := public._me(p_token); perform public._need(m, 'ryhma');
  select * into p from public.practices where id = p_id;
  if p.id is null then raise exception 'Harjoitusta ei löydy'; end if;
  if p.date < public._today() and m.role <> 'paa' then raise exception 'Mennyttä kertaa voi muuttaa vain pääkäyttäjä'; end if;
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

-- Vuoron vaihto: kaksi kertaa vaihtavat vastuutahon ja kortin keskenään (kortin aika ja kesto kulkevat kortin mukana)
create or replace function public.app_swap_practices(p_token text, p_a uuid, p_b uuid) returns void
language plpgsql security definer set search_path = public as $$
declare m public.members; a public.practices; b public.practices;
begin
  m := public._me(p_token); perform public._need(m, 'ryhma');
  select * into a from public.practices where id = p_a;
  select * into b from public.practices where id = p_b;
  if a.id is null or b.id is null or a.id = b.id then raise exception 'Valitse kaksi eri kertaa'; end if;
  if a.cancelled or b.cancelled then raise exception 'Peruttua kertaa ei voi vaihtaa'; end if;
  if (a.date < public._today() or b.date < public._today()) and m.role <> 'paa' then
    raise exception 'Mennyttä kertaa voi muuttaa vain pääkäyttäjä'; end if;
  update public.practices set card_id = null where id in (a.id, b.id);
  update public.practices set group_id = b.group_id, card_id = b.card_id, group_manual = true where id = a.id;
  update public.practices set group_id = a.group_id, card_id = a.card_id, group_manual = true where id = b.id;
  perform public._log(m, 'Vuorot vaihdettu', to_char(a.date,'DD.MM.YYYY') || ' (' || public._gname(a.group_id) || ') ⇄ ' ||
    to_char(b.date,'DD.MM.YYYY') || ' (' || public._gname(b.group_id) || ')');
end $$;

-- Kerran muokkaus: jos kortti on liitetty, aika ja kesto tallennetaan korttiin; muuten kerralle
create or replace function public.app_update_practice(p_token text, p_id uuid, p_date date, p_start text, p_end text,
  p_group int, p_note text) returns void
language plpgsql security definer set search_path = public as $$
declare m public.members; p public.practices; c public.cards; v_s time := p_start::time; v_e time := p_end::time;
        o_s time; o_e time; ch text[] := '{}';
begin
  m := public._me(p_token); perform public._need(m, 'ryhma');
  select * into p from public.practices where id = p_id;
  if p.id is null then raise exception 'Harjoitusta ei löydy'; end if;
  if (p.date < public._today() or p_date < public._today()) and m.role <> 'paa' then
    raise exception 'Mennyttä kertaa voi muuttaa vain pääkäyttäjä'; end if;
  if v_e <= v_s then raise exception 'Loppumisajan pitää olla alkamisajan jälkeen'; end if;
  if p_group is not null and not exists (select 1 from public.groups where id = p_group) then raise exception 'Tuntematon vastuutaho'; end if;
  o_s := public._p_start(p); o_e := public._p_end(p);
  if p_date <> p.date then ch := ch || ('päivä ' || to_char(p.date,'DD.MM.') || ' → ' || to_char(p_date,'DD.MM.')); end if;
  if v_s <> o_s or v_e <> o_e then ch := ch || ('aika ' || to_char(o_s,'HH24:MI') || '–' || to_char(o_e,'HH24:MI')
     || ' → ' || to_char(v_s,'HH24:MI') || '–' || to_char(v_e,'HH24:MI') || case when p.card_id is not null then ' (kortille)' else '' end); end if;
  if p_group is distinct from p.group_id then ch := ch || ('vastuu ' || public._gname(p.group_id) || ' → ' || public._gname(p_group)); end if;
  if coalesce(p_note,'') <> p.note then ch := ch || 'lisätieto'::text; end if;
  if p.card_id is not null and (v_s <> o_s or v_e <> o_e) then
    update public.cards set start_time = v_s, duration_min = (extract(epoch from (v_e - v_s)) / 60)::int,
      updated_by = m.id, updated_at = now() where id = p.card_id;
    update public.practices set date = p_date, group_id = p_group, note = coalesce(p_note,''),
      group_manual = group_manual or (p_group is distinct from p.group_id) where id = p_id;
  else
    update public.practices set date = p_date, group_id = p_group, note = coalesce(p_note,''),
      start_time = case when p.card_id is null then v_s else start_time end,
      end_time = case when p.card_id is null then v_e else end_time end,
      group_manual = group_manual or (p_group is distinct from p.group_id) where id = p_id;
  end if;
  if array_length(ch,1) > 0 then perform public._log(m, 'Kerta muutettu', public._pdesc(p) || ': ' || array_to_string(ch, ', ')); end if;
end $$;

-- Oikeudet: selain saa kutsua vain app_*-funktioita
do $$ declare f record; begin
  for f in select p.oid::regprocedure as sig, p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'public' loop
    execute format('revoke all on function %s from public, anon, authenticated', f.sig);
    if f.proname like 'app\_%' then execute format('grant execute on function %s to anon, authenticated', f.sig); end if;
  end loop;
end $$;

commit;
