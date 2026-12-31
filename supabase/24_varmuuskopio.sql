-- =====================================================================
-- 24) Viikoittaisen varmuuskopion liitetiedostot
-- Varmuuskopio hakee liitteet ja turvaohjeet palvelinfunktiolla "varmuuskopio".
-- Funktio vaatii kertakäyttöisen tunnisteen, jonka voi luoda vain tietokannan
-- ylläpitoyhteydellä (_backup_token). Tunniste vanhenee 10 minuutissa, ja
-- kannassa on siitä vain tiiviste. Tiedostossa ei poisteta tietoja. Aja 23 ensin.
-- =====================================================================
begin;

create table if not exists public.backup_tokens (
  token_hash  bytea primary key,
  created_at  timestamptz not null default now(),
  used_at     timestamptz
);
alter table public.backup_tokens enable row level security;
revoke all on public.backup_tokens from public, anon, authenticated;

create or replace function public._backup_token() returns text
language plpgsql security definer set search_path = public, extensions as $$
declare t text := encode(extensions.gen_random_bytes(32), 'hex');
begin
  insert into public.backup_tokens (token_hash) values (extensions.digest(t, 'sha256'));
  return t;
end $$;

-- Kuluttaa tunnisteen ja palauttaa voimassa olevat tiedostot (vain palvelinfunktio)
create or replace function public._backup_files(p_token text) returns json
language plpgsql security definer set search_path = public, extensions as $$
begin
  update public.backup_tokens set used_at = now()
   where token_hash = extensions.digest(coalesce(p_token, ''), 'sha256')
     and used_at is null and created_at > now() - interval '10 minutes';
  if not found then raise exception 'Tunniste ei kelpaa'; end if;
  return coalesce((select json_agg(json_build_object('id', f.id, 'path', f.path, 'name', f.name, 'size', f.size,
      'folder', case when f.card_id = public._guide_card() then 'Turvaohjeet' else coalesce(c.title, 'Muut') end) order by f.created_at)
    from public.card_files f left join public.cards c on c.id = f.card_id
    where f.uploaded and f.removed_at is null and f.purged_at is null and f.expires_at > now()), '[]');
end $$;

revoke all on function public._backup_token() from public, anon, authenticated, service_role;
revoke all on function public._backup_files(text) from public, anon, authenticated;
grant execute on function public._backup_files(text) to service_role;

commit;
