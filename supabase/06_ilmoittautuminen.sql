-- =====================================================================
-- 6) Ilmoittautuminen harjoitukseen: Kyllä / Ehkä / Ei, korttikohtainen
-- Aja kerran SQL Editorissa (05 ensin).
-- Myöhempää autoihin sijoittelua varten ilmoittautuminen on oma rivinsä (kortti + jäsen),
-- johon istumapaikka voidaan liittää omalla taululla.
-- =====================================================================
begin;

create table if not exists public.signups (
  card_id     uuid not null references public.cards(id) on delete cascade,
  member_id   uuid not null references public.members(id) on delete cascade,
  status      text not null check (status in ('kylla','ehka','ei')),
  updated_at  timestamptz not null default now(),
  primary key (card_id, member_id)
);
alter table public.signups enable row level security;
revoke all on public.signups from anon, authenticated;

-- Oma ilmoittautuminen. p_status null = poista vastaus.
create or replace function public.app_set_signup(p_token text, p_card uuid, p_status text) returns void
language plpgsql security definer set search_path = public as $$
declare m public.members; p public.practices;
begin
  m := public._me(p_token);
  if p_status is not null and p_status not in ('kylla','ehka','ei') then raise exception 'Tuntematon vastaus'; end if;
  select * into p from public.practices where card_id = p_card and not cancelled;
  if p.id is null then raise exception 'Kortti ei ole millään harjoituskerralla'; end if;
  if p.date < public._today() then raise exception 'Harjoitus on jo pidetty'; end if;
  if p_status is null then
    delete from public.signups where card_id = p_card and member_id = m.id;
  else
    insert into public.signups (card_id, member_id, status) values (p_card, m.id, p_status)
    on conflict (card_id, member_id) do update set status = excluded.status, updated_at = now();
  end if;
end $$;

-- Tilaan ilmoittautumiset ja jäsenmäärä
create or replace function public.app_signups(p_token text) returns json
language plpgsql security definer set search_path = public as $$
declare m public.members;
begin
  m := public._me(p_token);
  return json_build_object(
    'member_count', (select count(*) from public.members),
    'signups', coalesce((select json_agg(json_build_object('card_id', s.card_id, 'member_id', s.member_id, 'name', mb.name,
                 'group_id', mb.group_id, 'status', s.status) order by mb.name)
                 from public.signups s join public.members mb on mb.id = s.member_id), '[]'));
end $$;

do $$ declare f record; begin
  for f in select p.oid::regprocedure as sig, p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'public' loop
    execute format('revoke all on function %s from public, anon, authenticated', f.sig);
    if f.proname like 'app\_%' then execute format('grant execute on function %s to anon, authenticated', f.sig); end if;
  end loop;
end $$;

commit;
