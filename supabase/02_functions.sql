-- =====================================================================
-- HARPA – sovelluksen toiminnot (kaikki tarkistavat kirjautumisen ja oikeustason)
-- =====================================================================
begin;

-- Kortin tila: kalenteroimatta / kalenteroitu / pidetty
create or replace function public._card_state(p_card uuid) returns text
language sql stable security definer set search_path = public as $$
  select coalesce((select case when p.date < public._today() then 'pidetty' else 'kalenteroitu' end
                   from public.practices p where p.card_id = p_card and not p.cancelled), 'kalenteroimatta');
$$;

create or replace function public._gname(p_id int) returns text
language sql stable security definer set search_path = public as $$
  select coalesce((select name from public.groups where id = p_id), '–');
$$;

create or replace function public._pdesc(p public.practices) returns text
language sql stable as $$
  select to_char(p.date, 'DD.MM.YYYY') || ' klo ' || to_char(p.start_time, 'HH24:MI');
$$;

-- ---------- Kaikki tiedot yhdellä kutsulla ----------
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
    'practices', coalesce((select json_agg(json_build_object('id', id, 'season_id', season_id, 'date', date,
                 'start', to_char(start_time,'HH24:MI'), 'end', to_char(end_time,'HH24:MI'), 'group_id', group_id,
                 'card_id', card_id, 'cancelled', cancelled, 'extra', extra, 'group_manual', group_manual, 'note', note)
                 order by date, start_time) from public.practices), '[]'),
    'cards', coalesce((select json_agg(json_build_object('id', c.id, 'title', c.title, 'description', c.description,
                 'goals', c.goals, 'equipment', c.equipment, 'duration_min', c.duration_min, 'links', c.links,
                 'basket', c.basket_group_id, 'created_by', c.created_by, 'created_by_name', cm.name,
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

-- ---------- Kortit ----------
create or replace function public.app_save_card(p_token text, p_id uuid, p_title text, p_description text, p_goals text,
  p_equipment text, p_duration int, p_links text, p_basket int) returns uuid
language plpgsql security definer set search_path = public as $$
declare m public.members; c public.cards; v_id uuid; v_basket int := p_basket;
begin
  m := public._me(p_token); perform public._need(m, 'ryhma');
  if char_length(trim(coalesce(p_title,''))) = 0 then raise exception 'Anna kortille nimi'; end if;
  if v_basket is not null and not exists (select 1 from public.groups where id = v_basket and kind = 'ryhma') then
    raise exception 'Tuntematon kori'; end if;
  if p_id is null then
    if m.role <> 'paa' and v_basket is not null then raise exception 'Ryhmäkäyttäjä voi luoda kortteja vain avoimeen koriin'; end if;
    insert into public.cards (title, description, goals, equipment, duration_min, links, basket_group_id, created_by, updated_by)
    values (trim(p_title), coalesce(p_description,''), coalesce(p_goals,''), coalesce(p_equipment,''), p_duration,
            coalesce(p_links,''), v_basket, m.id, m.id) returning id into v_id;
    perform public._log(m, 'Uusi kortti', trim(p_title) || ' (' || case when v_basket is null then 'avoin kori' else public._gname(v_basket) end || ')');
    return v_id;
  end if;
  select * into c from public.cards where id = p_id;
  if c.id is null then raise exception 'Korttia ei löydy'; end if;
  if m.role <> 'paa' and v_basket is distinct from c.basket_group_id then
    raise exception 'Vain pääkäyttäjä voi siirtää kortin toiseen koriin'; end if;
  update public.cards set title = trim(p_title), description = coalesce(p_description,''), goals = coalesce(p_goals,''),
    equipment = coalesce(p_equipment,''), duration_min = p_duration, links = coalesce(p_links,''),
    basket_group_id = v_basket, updated_by = m.id, updated_at = now() where id = p_id;
  perform public._log(m, 'Kortti muokattu', trim(p_title) ||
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
  insert into public.cards (title, description, goals, equipment, duration_min, links, basket_group_id, copied_from, created_by, updated_by)
  values (c.title, c.description, c.goals, c.equipment, c.duration_min, c.links,
          case when m.role = 'paa' then c.basket_group_id else null end, c.id, m.id, m.id) returning id into v_id;
  perform public._log(m, 'Kortti kopioitu', c.title);
  return v_id;
end $$;

create or replace function public.app_delete_card(p_token text, p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
declare m public.members; c public.cards;
begin
  m := public._me(p_token); perform public._need(m, 'ryhma');
  select * into c from public.cards where id = p_id;
  if c.id is null then return; end if;
  if public._card_state(p_id) = 'pidetty' then raise exception 'Pidettyä korttia ei voi poistaa, se kuuluu historiaan'; end if;
  if m.role <> 'paa' and (c.basket_group_id is not null or c.created_by is distinct from m.id) then
    raise exception 'Voit poistaa vain itse avoimeen koriin luomiasi kortteja'; end if;
  delete from public.cards where id = p_id;
  perform public._log(m, 'Kortti poistettu', c.title);
end $$;

-- ---------- Harjoituskerrat ----------
create or replace function public.app_attach_card(p_token text, p_practice uuid, p_card uuid) returns void
language plpgsql security definer set search_path = public as $$
declare m public.members; p public.practices; c public.cards; old public.practices;
begin
  m := public._me(p_token); perform public._need(m, 'ryhma');
  select * into p from public.practices where id = p_practice;
  select * into c from public.cards where id = p_card;
  if p.id is null or c.id is null then raise exception 'Harjoitusta tai korttia ei löydy'; end if;
  if p.cancelled then raise exception 'Kerta on peruttu'; end if;
  if p.date < public._today() and m.role <> 'paa' then raise exception 'Mennyttä kertaa voi muuttaa vain pääkäyttäjä'; end if;
  if m.role <> 'paa' and c.basket_group_id is not null and c.basket_group_id is distinct from p.group_id then
    raise exception 'Kortti on ryhmän % korissa. Kerralle voi liittää vain vastuuryhmän oman korin tai avoimen korin kortin.', public._gname(c.basket_group_id);
  end if;
  select * into old from public.practices where card_id = p_card and id <> p_practice;
  if old.id is not null then
    if old.date < public._today() and not old.cancelled then raise exception 'Kortti on jo pidetty. Kopioi se uudeksi kortiksi.'; end if;
    update public.practices set card_id = null where id = old.id;
  end if;
  update public.practices set card_id = p_card where id = p_practice;
  perform public._log(m, 'Kortti liitetty', c.title || ' → ' || public._pdesc(p) || ' (' || public._gname(p.group_id) || ')'
    || case when old.id is not null then ', siirretty kerralta ' || public._pdesc(old) else '' end);
end $$;

create or replace function public.app_detach_card(p_token text, p_practice uuid) returns void
language plpgsql security definer set search_path = public as $$
declare m public.members; p public.practices;
begin
  m := public._me(p_token); perform public._need(m, 'ryhma');
  select * into p from public.practices where id = p_practice;
  if p.id is null or p.card_id is null then return; end if;
  if p.date < public._today() and m.role <> 'paa' then raise exception 'Mennyttä kertaa voi muuttaa vain pääkäyttäjä'; end if;
  update public.practices set card_id = null where id = p_practice;
  perform public._log(m, 'Kortti irrotettu', (select title from public.cards where id = p.card_id) || ' ← ' || public._pdesc(p));
end $$;

create or replace function public.app_update_practice(p_token text, p_id uuid, p_date date, p_start text, p_end text,
  p_group int, p_note text) returns void
language plpgsql security definer set search_path = public as $$
declare m public.members; p public.practices; v_s time := p_start::time; v_e time := p_end::time; ch text[] := '{}';
begin
  m := public._me(p_token); perform public._need(m, 'ryhma');
  select * into p from public.practices where id = p_id;
  if p.id is null then raise exception 'Harjoitusta ei löydy'; end if;
  if (p.date < public._today() or p_date < public._today()) and m.role <> 'paa' then
    raise exception 'Mennyttä kertaa voi muuttaa vain pääkäyttäjä'; end if;
  if v_e <= v_s then raise exception 'Loppumisajan pitää olla alkamisajan jälkeen'; end if;
  if p_group is not null and not exists (select 1 from public.groups where id = p_group) then raise exception 'Tuntematon vastuutaho'; end if;
  if p_date <> p.date then ch := ch || ('päivä ' || to_char(p.date,'DD.MM.') || ' → ' || to_char(p_date,'DD.MM.')); end if;
  if v_s <> p.start_time or v_e <> p.end_time then ch := ch || ('aika ' || to_char(p.start_time,'HH24:MI') || '–' || to_char(p.end_time,'HH24:MI')
     || ' → ' || to_char(v_s,'HH24:MI') || '–' || to_char(v_e,'HH24:MI')); end if;
  if p_group is distinct from p.group_id then ch := ch || ('vastuu ' || public._gname(p.group_id) || ' → ' || public._gname(p_group)); end if;
  if coalesce(p_note,'') <> p.note then ch := ch || 'lisätieto'::text; end if;
  update public.practices set date = p_date, start_time = v_s, end_time = v_e, group_id = p_group, note = coalesce(p_note,''),
    group_manual = group_manual or (p_group is distinct from p.group_id) where id = p_id;
  if array_length(ch,1) > 0 then perform public._log(m, 'Kerta muutettu', public._pdesc(p) || ': ' || array_to_string(ch, ', ')); end if;
end $$;

-- Peruutus. p_shift = peruttu kerta ei kuluta vuoroa: myöhempien kiertokertojen vastuutaho ja kortti
-- siirtyvät yhden kerran eteenpäin (käsin vaihdetut ja lisäkerrat pysyvät paikallaan)
create or replace function public.app_cancel_practice(p_token text, p_id uuid, p_cancel boolean, p_shift boolean) returns void
language plpgsql security definer set search_path = public as $$
declare m public.members; p public.practices; r record; prev_g int; prev_c uuid; v_moved int := 0;
begin
  m := public._me(p_token); perform public._need(m, 'ryhma');
  select * into p from public.practices where id = p_id;
  if p.id is null then raise exception 'Harjoitusta ei löydy'; end if;
  if p.date < public._today() and m.role <> 'paa' then raise exception 'Mennyttä kertaa voi muuttaa vain pääkäyttäjä'; end if;
  if p_cancel then
    if p.cancelled then return; end if;
    update public.practices set cancelled = true, card_id = null where id = p_id;
    if p_shift and not p.extra then
      prev_g := p.group_id; prev_c := p.card_id;
      for r in select id, group_id, card_id from public.practices
               where season_id is not distinct from p.season_id and date > p.date and not cancelled and not extra and not group_manual
               order by date, start_time loop
        update public.practices set card_id = null where id = r.id;
        update public.practices set group_id = prev_g, card_id = prev_c where id = r.id;
        prev_g := r.group_id; prev_c := r.card_id; v_moved := v_moved + 1;
      end loop;
    end if;
    perform public._log(m, 'Kerta peruttu', public._pdesc(p) || ' (' || public._gname(p.group_id) || ')'
      || case when p_shift and not p.extra then ', myöhemmät ' || v_moved || ' vuoroa siirtyivät kerralla eteenpäin'
              when p.card_id is not null then ', kortti palasi koriin' else '' end);
  else
    update public.practices set cancelled = false where id = p_id;
    perform public._log(m, 'Peruutus kumottu', public._pdesc(p));
  end if;
end $$;

create or replace function public.app_add_practice(p_token text, p_date date, p_start text, p_end text, p_group int, p_note text) returns uuid
language plpgsql security definer set search_path = public as $$
declare m public.members; v_id uuid;
begin
  m := public._me(p_token); perform public._need(m, 'ryhma');
  if p_date is null then raise exception 'Valitse päivä'; end if;
  if p_date < public._today() and m.role <> 'paa' then raise exception 'Menneelle päivälle voi lisätä vain pääkäyttäjä'; end if;
  if p_end::time <= p_start::time then raise exception 'Loppumisajan pitää olla alkamisajan jälkeen'; end if;
  insert into public.practices (season_id, date, start_time, end_time, group_id, extra, group_manual, note)
  values ((select id from public.seasons where p_date between start_date and end_date order by id limit 1),
          p_date, p_start::time, p_end::time, p_group, true, true, coalesce(p_note,'')) returning id into v_id;
  perform public._log(m, 'Lisäkerta', to_char(p_date,'DD.MM.YYYY') || ' klo ' || p_start || ' (' || public._gname(p_group) || ')');
  return v_id;
end $$;

create or replace function public.app_delete_practice(p_token text, p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
declare m public.members; p public.practices;
begin
  m := public._me(p_token); perform public._need(m, 'ryhma');
  select * into p from public.practices where id = p_id;
  if p.id is null then return; end if;
  if m.role <> 'paa' and (not p.extra or p.date < public._today()) then
    raise exception 'Ryhmäkäyttäjä voi poistaa vain tulevia lisäkertoja. Tavallisen kerran voi perua.'; end if;
  delete from public.practices where id = p_id;
  perform public._log(m, 'Kerta poistettu', public._pdesc(p) || ' (' || public._gname(p.group_id) || ')');
end $$;

-- ---------- Kausi ----------
-- Ehdotetut tauot: kesä = juhannusta edeltävä ma – 31.7., joulu = 24.12. – 1.1.
create or replace function public._default_breaks(p_start date, p_end date) returns jsonb
language plpgsql stable as $$
declare y int; res jsonb := '[]'; v_juh date; v_s date;
begin
  for y in extract(year from p_start)::int - 1 .. extract(year from p_end)::int loop
    v_juh := make_date(y, 6, 20) + ((6 - extract(dow from make_date(y, 6, 20))::int + 7) % 7);  -- juhannuspäivä (la 20.–26.6.)
    v_s := v_juh - 5;                                                                         -- sitä edeltävä maanantai
    if v_s <= p_end and make_date(y,7,31) >= p_start then
      res := res || jsonb_build_object('name', 'Kesätauko ' || y, 'start', v_s, 'end', make_date(y,7,31)); end if;
    if make_date(y,12,24) <= p_end and make_date(y+1,1,1) >= p_start then
      res := res || jsonb_build_object('name', 'Joulutauko ' || y || '–' || (y+1), 'start', make_date(y,12,24), 'end', make_date(y+1,1,1)); end if;
  end loop;
  return res;
end $$;

create or replace function public._season_dates(p_start date, p_end date, p_breaks jsonb) returns table(d date, skip text)
language sql stable as $$
  select g::date, coalesce(public._holiday(g::date),
      (select b->>'name' from jsonb_array_elements(coalesce(p_breaks,'[]')) b
       where g::date between (b->>'start')::date and (b->>'end')::date limit 1))
  from generate_series(p_start + ((8 - extract(isodow from p_start)::int) % 7), p_end, interval '7 days') g;
$$;

create or replace function public.app_season_preview(p_token text, p_start date, p_end date, p_breaks jsonb) returns json
language plpgsql security definer set search_path = public as $$
declare m public.members; v_b jsonb;
begin
  m := public._me(p_token); perform public._need(m, 'paa');
  if p_start is null or p_end is null or p_end < p_start then raise exception 'Tarkista kauden alku ja loppu'; end if;
  if p_end - p_start > 800 then raise exception 'Kausi voi olla enintään noin kaksi vuotta'; end if;
  v_b := coalesce(p_breaks, public._default_breaks(p_start, p_end));
  return json_build_object('breaks', v_b,
    'dates', coalesce((select json_agg(json_build_object('date', d, 'skip', skip) order by d) from public._season_dates(p_start, p_end, v_b)), '[]'));
end $$;

create or replace function public.app_create_season(p_token text, p_name text, p_start date, p_end date, p_breaks jsonb,
  p_rotation int[], p_first int) returns int
language plpgsql security definer set search_path = public as $$
declare m public.members; v_id int; r record; i int := 0; n int := coalesce(array_length(p_rotation,1),0); k int; st public.settings;
begin
  m := public._me(p_token); perform public._need(m, 'paa');
  if char_length(trim(coalesce(p_name,''))) = 0 then raise exception 'Anna kaudelle nimi'; end if;
  if p_start is null or p_end is null or p_end < p_start then raise exception 'Tarkista kauden alku ja loppu'; end if;
  if exists (select 1 from public.seasons where daterange(start_date, end_date, '[]') && daterange(p_start, p_end, '[]')) then
    raise exception 'Kausi menee päällekkäin olemassa olevan kauden kanssa'; end if;
  if n = 0 then raise exception 'Valitse vähintään yksi ryhmä kiertoon'; end if;
  select * into st from public.settings where id = 1;
  k := greatest(coalesce(array_position(p_rotation, p_first), 1), 1) - 1;
  insert into public.seasons (name, start_date, end_date, breaks, rotation)
  values (trim(p_name), p_start, p_end, coalesce(p_breaks,'[]'), p_rotation) returning id into v_id;
  for r in select d from public._season_dates(p_start, p_end, coalesce(p_breaks,'[]')) where skip is null order by d loop
    insert into public.practices (season_id, date, start_time, end_time, group_id)
    values (v_id, r.d, st.default_start, st.default_end, p_rotation[1 + (i + k) % n]);
    i := i + 1;
  end loop;
  perform public._log(m, 'Kausi luotu', trim(p_name) || ': ' || i || ' kertaa');
  return v_id;
end $$;

create or replace function public.app_update_season(p_token text, p_id int, p_name text) returns void
language plpgsql security definer set search_path = public as $$
declare m public.members;
begin
  m := public._me(p_token); perform public._need(m, 'paa');
  update public.seasons set name = trim(p_name) where id = p_id;
end $$;

create or replace function public.app_delete_season(p_token text, p_id int) returns void
language plpgsql security definer set search_path = public as $$
declare m public.members; s public.seasons;
begin
  m := public._me(p_token); perform public._need(m, 'paa');
  select * into s from public.seasons where id = p_id;
  if s.id is null then return; end if;
  if exists (select 1 from public.practices where season_id = p_id and date < public._today() and card_id is not null and not cancelled) then
    raise exception 'Kaudella on jo pidettyjä harjoituksia, joten sitä ei voi poistaa'; end if;
  delete from public.seasons where id = p_id;
  perform public._log(m, 'Kausi poistettu', s.name);
end $$;

-- Kierron uudelleenjako annetusta päivästä alkaen (käsin vaihdetut ja lisäkerrat pysyvät)
create or replace function public.app_rebuild_rotation(p_token text, p_season int, p_from date, p_rotation int[], p_first int) returns int
language plpgsql security definer set search_path = public as $$
declare m public.members; r record; i int := 0; n int := coalesce(array_length(p_rotation,1),0); k int;
begin
  m := public._me(p_token); perform public._need(m, 'paa');
  if n = 0 then raise exception 'Valitse vähintään yksi ryhmä kiertoon'; end if;
  k := greatest(coalesce(array_position(p_rotation, p_first), 1), 1) - 1;
  for r in select id from public.practices where season_id = p_season and date >= greatest(p_from, public._today())
           and not cancelled and not extra and not group_manual order by date, start_time loop
    update public.practices set group_id = p_rotation[1 + (i + k) % n] where id = r.id;
    i := i + 1;
  end loop;
  update public.seasons set rotation = p_rotation where id = p_season;
  perform public._log(m, 'Kierto jaettu uudelleen', (select name from public.seasons where id = p_season) || ' ' ||
    to_char(greatest(p_from, public._today()),'DD.MM.YYYY') || ' alkaen, ' || i || ' kertaa');
  return i;
end $$;

-- ---------- Vastuutahot ja asetukset ----------
create or replace function public.app_save_group(p_token text, p_id int, p_name text, p_kind text, p_color text, p_sort int) returns int
language plpgsql security definer set search_path = public as $$
declare m public.members; v_id int;
begin
  m := public._me(p_token); perform public._need(m, 'paa');
  if char_length(trim(coalesce(p_name,''))) = 0 then raise exception 'Anna nimi'; end if;
  if coalesce(p_color,'') !~ '^#[0-9a-fA-F]{6}$' then raise exception 'Väri muodossa #rrggbb'; end if;
  if p_id is null then
    insert into public.groups (name, kind, color, sort) values (trim(p_name), p_kind, p_color, coalesce(p_sort,0)) returning id into v_id;
  else
    update public.groups set name = trim(p_name), kind = p_kind, color = p_color, sort = coalesce(p_sort,0) where id = p_id returning id into v_id;
  end if;
  perform public._log(m, 'Vastuutaho tallennettu', trim(p_name));
  return v_id;
end $$;

create or replace function public.app_delete_group(p_token text, p_id int) returns void
language plpgsql security definer set search_path = public as $$
declare m public.members;
begin
  m := public._me(p_token); perform public._need(m, 'paa');
  if exists (select 1 from public.practices where group_id = p_id) or exists (select 1 from public.cards where basket_group_id = p_id)
     or exists (select 1 from public.members where group_id = p_id) then
    raise exception 'Vastuutaho on käytössä (kerroilla, korissa tai jäsenillä), joten sitä ei voi poistaa'; end if;
  perform public._log(m, 'Vastuutaho poistettu', public._gname(p_id));
  delete from public.groups where id = p_id;
end $$;

create or replace function public.app_save_settings(p_token text, p_start text, p_end text) returns void
language plpgsql security definer set search_path = public as $$
declare m public.members;
begin
  m := public._me(p_token); perform public._need(m, 'paa');
  if p_end::time <= p_start::time then raise exception 'Loppumisajan pitää olla alkamisajan jälkeen'; end if;
  update public.settings set default_start = p_start::time, default_end = p_end::time where id = 1;
  perform public._log(m, 'Oletusaika muutettu', p_start || '–' || p_end);
end $$;

-- ---------- Käyttäjät ----------
create or replace function public.app_create_member(p_token text, p_name text, p_username text, p_role text, p_group int) returns json
language plpgsql security definer set search_path = public, extensions as $$
declare m public.members; v_pw text := public._new_password(); v_user text := lower(trim(coalesce(p_username,'')));
begin
  m := public._me(p_token); perform public._need(m, 'paa');
  if char_length(trim(coalesce(p_name,''))) = 0 then raise exception 'Anna nimi'; end if;
  if v_user !~ '^[a-z0-9._-]{2,30}$' then raise exception 'Tunnuksessa saa olla vain kirjaimia a–z, numeroita sekä . _ -'; end if;
  if exists (select 1 from public.members where username = v_user) then raise exception 'Tunnus on jo käytössä'; end if;
  insert into public.members (name, username, pw_hash, role, group_id)
  values (trim(p_name), v_user, extensions.crypt(v_pw, extensions.gen_salt('bf', 10)), p_role, p_group);
  perform public._log(m, 'Uusi käyttäjä', trim(p_name) || ' (' || v_user || ')');
  return json_build_object('username', v_user, 'password', v_pw);
end $$;

create or replace function public.app_update_member(p_token text, p_id uuid, p_name text, p_username text, p_role text, p_group int) returns void
language plpgsql security definer set search_path = public as $$
declare m public.members; v_user text := lower(trim(coalesce(p_username,'')));
begin
  m := public._me(p_token); perform public._need(m, 'paa');
  if char_length(trim(coalesce(p_name,''))) = 0 then raise exception 'Anna nimi'; end if;
  if v_user !~ '^[a-z0-9._-]{2,30}$' then raise exception 'Tunnuksessa saa olla vain kirjaimia a–z, numeroita sekä . _ -'; end if;
  if exists (select 1 from public.members where username = v_user and id <> p_id) then raise exception 'Tunnus on jo käytössä'; end if;
  if p_role <> 'paa' and not exists (select 1 from public.members where role = 'paa' and id <> p_id) then
    raise exception 'Vähintään yhden käyttäjän pitää olla pääkäyttäjä'; end if;
  update public.members set name = trim(p_name), username = v_user, role = p_role, group_id = p_group where id = p_id;
  perform public._log(m, 'Käyttäjä muokattu', trim(p_name));
end $$;

create or replace function public.app_reset_password(p_token text, p_id uuid) returns text
language plpgsql security definer set search_path = public, extensions as $$
declare m public.members; v_pw text := public._new_password();
begin
  m := public._me(p_token); perform public._need(m, 'paa');
  update public.members set pw_hash = extensions.crypt(v_pw, extensions.gen_salt('bf', 10)), must_change_pw = true,
    failed = 0, locked_until = null where id = p_id;
  if p_id <> m.id then delete from public.sessions where member_id = p_id; end if;
  perform public._log(m, 'Salasana vaihdettu', (select name from public.members where id = p_id));
  return v_pw;
end $$;

create or replace function public.app_delete_member(p_token text, p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
declare m public.members;
begin
  m := public._me(p_token); perform public._need(m, 'paa');
  if p_id = m.id then raise exception 'Et voi poistaa omaa tunnustasi'; end if;
  perform public._log(m, 'Käyttäjä poistettu', (select name from public.members where id = p_id));
  delete from public.members where id = p_id;
end $$;

-- ---------- Oikeudet: selain saa kutsua vain app_*-funktioita ----------
do $$ declare f record; begin
  for f in select p.oid::regprocedure as sig, p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'public' loop
    execute format('revoke all on function %s from public, anon, authenticated', f.sig);
    if f.proname like 'app\_%' then execute format('grant execute on function %s to anon, authenticated', f.sig); end if;
  end loop;
end $$;

commit;
