-- =====================================================================
-- 18) Ilmoittautuminen on harjoituskertakohtainen (ei korttikohtainen).
-- Jos kerran harjoituskortti vaihtuu, ilmoittautumiset pysyvät kerralla.
-- Vanhat korttikohtaiset ilmoittautumiset siirretään sille kerralle, jolla kortti nyt on.
-- Vanha taulu signups jää käyttämättömäksi. Vastauksen poisto = status null.
-- =====================================================================
begin;

create table if not exists public.practice_signups (
  practice_id uuid not null references public.practices(id),
  member_id   uuid not null references public.members(id),
  status      text check (status in ('kylla','ehka','ei')),
  updated_at  timestamptz not null default now(),
  primary key (practice_id, member_id)
);
alter table public.practice_signups enable row level security;
revoke all on public.practice_signups from anon, authenticated;

insert into public.practice_signups (practice_id, member_id, status, updated_at)
select p.id, s.member_id, s.status, s.updated_at
from public.signups s join public.practices p on p.card_id = s.card_id
on conflict do nothing;

-- Oma ilmoittautuminen harjoituskerralle. p_status null = poista vastaus.
create or replace function public.app_set_practice_signup(p_token text, p_practice uuid, p_status text) returns void
language plpgsql security definer set search_path = public as $$
declare m public.members; p public.practices;
begin
  m := public._me(p_token);
  if p_status is not null and p_status not in ('kylla','ehka','ei') then raise exception 'Tuntematon vastaus'; end if;
  select * into p from public.practices where id = p_practice;
  if p.id is null then raise exception 'Harjoituskertaa ei löydy'; end if;
  if p.cancelled then raise exception 'Harjoitus on peruttu'; end if;
  if p.date < public._today() then raise exception 'Harjoitus on jo pidetty'; end if;
  insert into public.practice_signups (practice_id, member_id, status) values (p_practice, m.id, p_status)
  on conflict (practice_id, member_id) do update set status = excluded.status, updated_at = now();
end $$;

-- Vanha korttikohtainen kutsu ohjataan kortin nykyiselle kerralle (välimuistissa olevia sivuja varten).
create or replace function public.app_set_signup(p_token text, p_card uuid, p_status text) returns void
language plpgsql security definer set search_path = public as $$
declare v uuid;
begin
  select id into v from public.practices where card_id = p_card and not cancelled order by date desc limit 1;
  if v is null then raise exception 'Kortti ei ole millään harjoituskerralla'; end if;
  perform public.app_set_practice_signup(p_token, v, p_status);
end $$;

-- Ilmoittautumiset (kertakohtaiset) ja jäsenmäärä. card_id mukana vanhoja sivuja varten.
create or replace function public.app_signups(p_token text) returns json
language plpgsql security definer set search_path = public as $$
declare m public.members;
begin
  m := public._me(p_token);
  return json_build_object(
    'member_count', (select count(*) from public.members),
    'signups', coalesce((select json_agg(json_build_object('practice_id', s.practice_id, 'card_id', p.card_id, 'member_id', s.member_id,
                 'name', mb.name, 'group_id', mb.group_id, 'status', s.status) order by mb.name)
                 from public.practice_signups s join public.members mb on mb.id = s.member_id
                 join public.practices p on p.id = s.practice_id
                 where s.status is not null), '[]'));
end $$;

do $$ declare f record; begin
  for f in select p.oid::regprocedure as sig, p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'public' loop
    execute format('revoke all on function %s from public, anon, authenticated', f.sig);
    if f.proname like 'app\_%' then execute format('grant execute on function %s to anon, authenticated', f.sig); end if;
  end loop;
end $$;

commit;
