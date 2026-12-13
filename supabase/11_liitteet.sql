-- =====================================================================
-- 11) Harjoituskorttien liitetiedostot (Supabase Storage)
-- Tiedostot ovat yksityisessä tallennuskansiossa "harpa-liitteet". Selain ei
-- pääse kansioon suoraan: palvelinfunktio "liitteet" tarkistaa kirjautumisen
-- app_file_*-funktioilla ja antaa lyhytaikaisen latausosoitteen.
-- Tiedosto säilyy enintään 13 kuukautta. Vanhentuneet ja poistetut tiedostot
-- siivotaan aina palvelinfunktion käytön yhteydessä ja lisäksi kerran
-- vuorokaudessa, jos 11b_liitteet_siivous.sql on ajettu.
-- Tiedostossa ei poisteta tietoja. Aja 10 ensin.
-- =====================================================================
begin;

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('harpa-liitteet', 'harpa-liitteet', false, 26214400, null)
on conflict (id) do update set public = false, file_size_limit = 26214400;

create table if not exists public.card_files (
  id          uuid primary key default gen_random_uuid(),
  card_id     uuid not null,                    -- ei viiteavainta: kortin poisto ei esty, orvot siivotaan
  name        text not null check (char_length(name) between 1 and 200),
  size        int not null check (size between 1 and 26214400),
  mime        text not null default '',
  path        text not null unique,
  uploaded    boolean not null default false,
  created_at  timestamptz not null default now(),
  created_by  uuid,
  expires_at  timestamptz not null default now() + interval '13 months',
  removed_at  timestamptz,
  purged_at   timestamptz                       -- tiedosto poistettu tallennuskansiosta
);
create index if not exists card_files_card on public.card_files (card_id);
alter table public.card_files enable row level security;
revoke all on public.card_files from anon, authenticated;

-- Näkyvät tiedostot (kaikki kirjautuneet)
create or replace function public.app_files(p_token text) returns json
language plpgsql security definer set search_path = public as $$
declare m public.members;
begin
  m := public._me(p_token);
  return coalesce((select json_agg(json_build_object('id', f.id, 'card_id', f.card_id, 'name', f.name, 'size', f.size, 'mime', f.mime,
      'created_at', f.created_at, 'expires_at', f.expires_at, 'created_by_name', cm.name) order by f.created_at)
    from public.card_files f left join public.members cm on cm.id = f.created_by
    where f.uploaded and f.removed_at is null and f.expires_at > now()), '[]');
end $$;

-- Lisäyksen aloitus (ryhmäkäyttäjät): palauttaa tallennuspolun
create or replace function public.app_file_init(p_token text, p_card uuid, p_name text, p_size int, p_type text) returns json
language plpgsql security definer set search_path = public as $$
declare m public.members; c public.cards; v_id uuid := gen_random_uuid(); v_name text; v_ext text; v_path text;
begin
  m := public._me(p_token); perform public._need(m, 'ryhma');
  select * into c from public.cards where id = p_card;
  if c.id is null then raise exception 'Harjoituskorttia ei löydy'; end if;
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

-- Lisäyksen vahvistus: tiedoston pitää olla tallennuskansiossa
create or replace function public.app_file_done(p_token text, p_id uuid) returns void
language plpgsql security definer set search_path = public, storage as $$
declare m public.members; f public.card_files;
begin
  m := public._me(p_token); perform public._need(m, 'ryhma');
  select * into f from public.card_files where id = p_id;
  if f.id is null then raise exception 'Tiedostoa ei löydy'; end if;
  if not exists (select 1 from storage.objects o where o.bucket_id = 'harpa-liitteet' and o.name = f.path) then
    raise exception 'Tiedoston lähetys ei onnistunut'; end if;
  update public.card_files set uploaded = true where id = p_id;
  perform public._log(m, 'Liite lisätty', f.name || ' → ' || coalesce((select title from public.cards where id = f.card_id), '?'));
end $$;

-- Latauksen tarkistus (kaikki kirjautuneet)
create or replace function public.app_file_get(p_token text, p_id uuid) returns json
language plpgsql security definer set search_path = public as $$
declare m public.members; f public.card_files;
begin
  m := public._me(p_token);
  select * into f from public.card_files where id = p_id and uploaded and removed_at is null and expires_at > now();
  if f.id is null then raise exception 'Tiedostoa ei löydy tai se on vanhentunut'; end if;
  return json_build_object('path', f.path, 'name', f.name);
end $$;

-- Poisto (ryhmäkäyttäjät): merkitään poistetuksi, siivous poistaa tiedoston
create or replace function public.app_file_remove(p_token text, p_id uuid) returns void
language plpgsql security definer set search_path = public as $$
declare m public.members; f public.card_files;
begin
  m := public._me(p_token); perform public._need(m, 'ryhma');
  select * into f from public.card_files where id = p_id and removed_at is null;
  if f.id is null then return; end if;
  update public.card_files set removed_at = now() where id = p_id;
  perform public._log(m, 'Liite poistettu', f.name || ' ← ' || coalesce((select title from public.cards where id = f.card_id), '?'));
end $$;

-- Siivottavat: poistetut, vanhentuneet, keskeneräiset (yli vrk) ja poistettujen korttien tiedostot
create or replace function public._file_garbage() returns table (id uuid, path text)
language sql security definer set search_path = public as $$
  select f.id, f.path from public.card_files f
   where f.purged_at is null and (f.removed_at is not null or f.expires_at <= now()
      or (not f.uploaded and f.created_at < now() - interval '1 day')
      or not exists (select 1 from public.cards c where c.id = f.card_id))
   limit 200;
$$;

-- Siivouksen kuittaus (vain palvelinfunktio)
create or replace function public._file_purged(p_ids uuid[]) returns void
language sql security definer set search_path = public as $$
  update public.card_files set purged_at = now(), removed_at = coalesce(removed_at, now()) where id = any(p_ids);
$$;

revoke all on function public.app_files(text) from public;
revoke all on function public.app_file_init(text, uuid, text, int, text) from public;
revoke all on function public.app_file_done(text, uuid) from public;
revoke all on function public.app_file_get(text, uuid) from public;
revoke all on function public.app_file_remove(text, uuid) from public;
revoke all on function public._file_garbage() from public, anon, authenticated;
grant execute on function public.app_files(text) to anon, authenticated, service_role;
grant execute on function public.app_file_init(text, uuid, text, int, text) to anon, authenticated, service_role;
grant execute on function public.app_file_done(text, uuid) to anon, authenticated, service_role;
grant execute on function public.app_file_get(text, uuid) to anon, authenticated, service_role;
grant execute on function public.app_file_remove(text, uuid) to anon, authenticated, service_role;
revoke all on function public._file_purged(uuid[]) from public, anon, authenticated;
grant execute on function public._file_garbage() to service_role;
grant execute on function public._file_purged(uuid[]) to service_role;

commit;
