-- =====================================================================
-- 21) Kouluttajaryhmät: aihe, ryhmänjohtaja ja varajohtaja, jäsenlista kaikille,
--     ylläpitäjä siirtää jäseniä ryhmästä toiseen.
-- =====================================================================
begin;

alter table public.groups add column if not exists topic text not null default '';
alter table public.groups add column if not exists leader_id uuid references public.members(id);
alter table public.groups add column if not exists deputy_id uuid references public.members(id);

-- Kouluttajaryhmät ja niiden jäsenet (kaikille kirjautuneille).
create or replace function public.app_training_groups(p_token text) returns json
language plpgsql security definer set search_path = public as $$
declare m public.members;
begin
  m := public._me(p_token);
  return json_build_object(
    'groups', coalesce((select json_agg(json_build_object('id', g.id, 'name', g.name, 'topic', g.topic, 'color', g.color,
                'leader_id', g.leader_id, 'deputy_id', g.deputy_id) order by g.sort, g.id)
              from public.groups g where g.kind = 'ryhma'), '[]'),
    'members', coalesce((select json_agg(json_build_object('id', x.id, 'name', x.name, 'group_id', x.group_id) order by x.name)
              from public.members x), '[]'));
end $$;

-- Jäsenen siirto kouluttajaryhmään (ylläpitäjä). p_group null = ei ryhmää.
create or replace function public.app_set_member_group(p_token text, p_member uuid, p_group int) returns void
language plpgsql security definer set search_path = public as $$
declare m public.members; v_name text; v_old int;
begin
  m := public._me(p_token); perform public._need(m, 'paa');
  select name, group_id into v_name, v_old from public.members where id = p_member;
  if v_name is null then raise exception 'Henkilöä ei löydy'; end if;
  if p_group is not null and not exists (select 1 from public.groups where id = p_group and kind = 'ryhma') then raise exception 'Ryhmää ei löydy'; end if;
  if v_old is not distinct from p_group then return; end if;
  update public.members set group_id = p_group where id = p_member;
  update public.groups set leader_id = null where id = v_old and leader_id = p_member;
  update public.groups set deputy_id = null where id = v_old and deputy_id = p_member;
  perform public._log(m, 'Kouluttajaryhmä vaihdettu', v_name || ': ' || coalesce((select name from public.groups where id = v_old), '–')
    || ' → ' || coalesce((select name from public.groups where id = p_group), '–'));
end $$;

-- Ryhmän nimi, aihe, johtaja ja varajohtaja (ylläpitäjä).
create or replace function public.app_save_training_group(p_token text, p_id int, p_name text, p_topic text, p_leader uuid, p_deputy uuid)
returns void language plpgsql security definer set search_path = public as $$
declare m public.members; v_name text := trim(coalesce(p_name,''));
begin
  m := public._me(p_token); perform public._need(m, 'paa');
  if not exists (select 1 from public.groups where id = p_id and kind = 'ryhma') then raise exception 'Ryhmää ei löydy'; end if;
  if char_length(v_name) not between 1 and 40 then raise exception 'Nimen pituus 1–40 merkkiä'; end if;
  if char_length(coalesce(p_topic,'')) > 300 then raise exception 'Aihe on liian pitkä'; end if;
  if exists (select 1 from public.groups where name = v_name and id <> p_id) then raise exception 'Nimi on jo käytössä'; end if;
  update public.groups set name = v_name, topic = trim(coalesce(p_topic,'')), leader_id = p_leader, deputy_id = p_deputy where id = p_id;
  perform public._log(m, 'Kouluttajaryhmä tallennettu', v_name);
end $$;

-- Suunnitelman ryhmäjaon viimeinen alkio voi olla {"kouluttajat": [...]} (Kouluttajat-ryhmä).
create or replace function public.app_plan(p_token text, p_practice uuid) returns json
language plpgsql security definer set search_path = public as $$
declare m public.members; pl public.practice_plans; v_ids text[];
begin
  m := public._me(p_token);
  select * into pl from public.practice_plans where practice_id = p_practice;
  select array_agg(distinct x) into v_ids from (
    select jsonb_array_elements_text(case when jsonb_typeof(g) = 'array' then g else coalesce(g->'kouluttajat','[]') end) x
      from jsonb_array_elements(coalesce(pl.groups,'[]')) g
    union all select c->>'rj' from jsonb_array_elements(coalesce(pl.cars,'[]')) c
    union all select c->>'c' from jsonb_array_elements(coalesce(pl.cars,'[]')) c
    union all select jsonb_array_elements_text(coalesce(c->'m','[]')) from jsonb_array_elements(coalesce(pl.cars,'[]')) c) q
  where x is not null;
  return json_build_object(
    'vehicles', coalesce((select json_agg(json_build_object('id', id, 'name', name, 'rj_seat', rj_seat, 'c_seat', c_seat,
                 'other_seats', other_seats, 'sort', sort) order by sort, id) from public.vehicles where removed_at is null), '[]'),
    'groups', pl.groups, 'cars', pl.cars, 'updated_at', pl.updated_at,
    'updated_by_name', (select name from public.members where id = pl.updated_by),
    'names', coalesce((select json_object_agg(id, name) from public.members where id::text = any(coalesce(v_ids, '{}'))), '{}'),
    'rj', coalesce((select json_agg(mq.member_id) from public.member_quals mq join public.quals q on q.id = mq.qual_id
                    where q.name = 'Ryhmänjohtaja' and mq.member_id::text = any(coalesce(v_ids, '{}'))), '[]'),
    'c', coalesce((select json_agg(mq.member_id) from public.member_quals mq join public.quals q on q.id = mq.qual_id
                    where q.name = 'C-kortti' and mq.member_id::text = any(coalesce(v_ids, '{}'))), '[]'));
end $$;

do $$ declare f record; begin
  for f in select p.oid::regprocedure as sig, p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'public' loop
    execute format('revoke all on function %s from public, anon, authenticated', f.sig);
    if f.proname like 'app\_%' then execute format('grant execute on function %s to anon, authenticated', f.sig); end if;
  end loop;
end $$;

commit;
