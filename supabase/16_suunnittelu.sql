-- HARPA 16: harjoituksen suunnittelu – ryhmiin jako ja autoihin jako harjoituskerralle.
-- Ajoneuvot (ylläpitäjä muokkaa): ryhmänjohtajan paikka, C-kuljettajan paikka ja muut paikat.
begin;

create table if not exists public.vehicles (
  id           serial primary key,
  name         text not null check (char_length(name) between 1 and 40),
  rj_seat      boolean not null default false,
  c_seat       boolean not null default false,
  other_seats  int not null default 0 check (other_seats between 0 and 30),
  sort         int not null default 0,
  removed_at   timestamptz
);
alter table public.vehicles enable row level security;
revoke all on public.vehicles from anon, authenticated;

insert into public.vehicles (name, rj_seat, c_seat, other_seats, sort)
select v.* from (values ('131', true, true, 4, 1), ('133', true, true, 4, 2), ('1396', true, true, 4, 3), ('137', false, false, 9, 4))
  as v(name, rj_seat, c_seat, other_seats, sort)
where not exists (select 1 from public.vehicles);

-- Harjoituskerran suunnitelma. groups: [[member_id, ...], ...]; cars: [{"v": vehicle_id, "rj": id, "c": id, "m": [id, ...]}, ...]
create table if not exists public.practice_plans (
  practice_id  uuid primary key references public.practices(id),
  groups       jsonb,
  cars         jsonb,
  updated_by   uuid references public.members(id),
  updated_at   timestamptz not null default now()
);
alter table public.practice_plans enable row level security;
revoke all on public.practice_plans from anon, authenticated;

-- Suunnitelma ja ajoneuvot (kaikki kirjautuneet näkevät)
create or replace function public.app_plan(p_token text, p_practice uuid) returns json
language plpgsql security definer set search_path = public as $$
declare m public.members; pl public.practice_plans; v_ids text[];
begin
  m := public._me(p_token);
  select * into pl from public.practice_plans where practice_id = p_practice;
  select array_agg(distinct x) into v_ids from (
    select jsonb_array_elements_text(g) x from jsonb_array_elements(coalesce(pl.groups,'[]')) g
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

-- Tallennus (ryhmänjohtajat ja ylläpitäjä). p_kind = 'groups' tai 'cars'; p_data null tyhjentää.
create or replace function public.app_save_plan(p_token text, p_practice uuid, p_kind text, p_data jsonb) returns void
language plpgsql security definer set search_path = public as $$
declare m public.members; p public.practices;
begin
  m := public._me(p_token); perform public._need(m, 'ryhma');
  select * into p from public.practices where id = p_practice;
  if p.id is null then raise exception 'Harjoituskertaa ei löydy'; end if;
  if p_kind not in ('groups','cars') then raise exception 'Tuntematon suunnitelma'; end if;
  if p_data is not null and (jsonb_typeof(p_data) <> 'array' or length(p_data::text) > 20000) then raise exception 'Virheellinen suunnitelma'; end if;
  insert into public.practice_plans (practice_id, updated_by) values (p_practice, m.id) on conflict (practice_id) do nothing;
  if p_kind = 'groups' then update public.practice_plans set groups = p_data, updated_by = m.id, updated_at = now() where practice_id = p_practice;
  else update public.practice_plans set cars = p_data, updated_by = m.id, updated_at = now() where practice_id = p_practice; end if;
  perform public._log(m, case when p_data is null then 'Suunnitelma tyhjennetty' else 'Suunnitelma tallennettu' end,
    case when p_kind = 'groups' then 'Ryhmiin jako' else 'Autoihin jako' end || ': harjoitus ' || to_char(p.date,'DD.MM.YYYY'));
end $$;

-- Ajoneuvon lisäys, muokkaus ja poisto (ylläpitäjä). p_id null = uusi; p_remove = true poistaa käytöstä.
create or replace function public.app_save_vehicle(p_token text, p_id int, p_name text, p_rj boolean, p_c boolean, p_seats int, p_sort int, p_remove boolean)
returns void language plpgsql security definer set search_path = public as $$
declare m public.members; v_name text := trim(coalesce(p_name,''));
begin
  m := public._me(p_token); perform public._need(m, 'paa');
  if p_remove then
    update public.vehicles set removed_at = now() where id = p_id;
    perform public._log(m, 'Ajoneuvo poistettu', (select name from public.vehicles where id = p_id)); return;
  end if;
  if v_name = '' then raise exception 'Anna ajoneuvon nimi'; end if;
  if p_id is null then
    insert into public.vehicles (name, rj_seat, c_seat, other_seats, sort) values (v_name, coalesce(p_rj,false), coalesce(p_c,false), coalesce(p_seats,0), coalesce(p_sort,0));
  else
    update public.vehicles set name = v_name, rj_seat = coalesce(p_rj,false), c_seat = coalesce(p_c,false), other_seats = coalesce(p_seats,0),
      sort = coalesce(p_sort,0) where id = p_id;
  end if;
  perform public._log(m, 'Ajoneuvo tallennettu', v_name);
end $$;

revoke all on function public.app_plan(text, uuid) from public;
revoke all on function public.app_save_plan(text, uuid, text, jsonb) from public;
revoke all on function public.app_save_vehicle(text, int, text, boolean, boolean, int, int, boolean) from public;
grant execute on function public.app_plan(text, uuid) to anon, authenticated;
grant execute on function public.app_save_plan(text, uuid, text, jsonb) to anon, authenticated;
grant execute on function public.app_save_vehicle(text, int, text, boolean, boolean, int, int, boolean) to anon, authenticated;

commit;
