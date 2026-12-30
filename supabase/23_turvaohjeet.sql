-- =====================================================================
-- 23) Turvaohjeet (alaosan linkki "Turvaohjeet")
-- Ohjeet ovat samassa yksityisessä tallennuskansiossa kuin korttien liitteet,
-- varatulla kortin tunnuksella 00000000-0000-0000-0000-0000000000a1.
-- Kaikki kirjautuneet voivat avata ohjeet, vain ylläpitäjä lisää ja poistaa.
-- Ohjeet eivät vanhene 13 kuukaudessa, vaan säilyvät, kunnes ne poistetaan.
-- Palvelinfunktio "liitteet" ei muutu. Tiedostossa ei poisteta tietoja. Aja 20 ensin.
-- =====================================================================
begin;

create or replace function public._guide_card() returns uuid
language sql immutable set search_path = public as $$ select '00000000-0000-0000-0000-0000000000a1'::uuid $$;
revoke all on function public._guide_card() from public, anon, authenticated;

create or replace function public.app_file_init(p_token text, p_card uuid, p_name text, p_size integer, p_type text)
returns json language plpgsql security definer set search_path = public as $$
declare m public.members; c public.cards; v_id uuid := gen_random_uuid(); v_name text; v_ext text; v_path text;
  v_guide boolean := coalesce(p_card = public._guide_card(), false);
  v_max int := case when p_card = public._guide_card() then 50 else 20 end;
begin
  m := public._me(p_token);
  if v_guide then
    perform public._need(m, 'paa');
  else
    perform public._need(m, 'ryhma');
    select * into c from public.cards where id = p_card;
    perform public._need_card(m, c);
  end if;
  v_name := left(trim(regexp_replace(coalesce(p_name,''), '[\\/[:cntrl:]]', '_', 'g')), 200);
  if v_name = '' then raise exception 'Tiedostolla ei ole nimeä'; end if;
  if v_guide and v_name !~* '\.pdf$' then raise exception 'Turvaohjeen pitää olla PDF-tiedosto'; end if;
  if coalesce(p_size, 0) <= 0 then raise exception 'Tiedosto on tyhjä'; end if;
  if p_size > 26214400 then raise exception 'Tiedosto on liian suuri (enintään 25 Mt)'; end if;
  if (select count(*) from public.card_files where card_id = p_card and removed_at is null and expires_at > now()) >= v_max then
    raise exception '% on jo % tiedostoa', case when v_guide then 'Turvaohjeissa' else 'Kortilla' end, v_max; end if;
  v_ext := lower(coalesce(substring(v_name from '\.([A-Za-z0-9]{1,8})$'), 'bin'));
  v_path := p_card::text || '/' || v_id::text || '.' || v_ext;
  insert into public.card_files (id, card_id, name, size, mime, path, created_by, expires_at)
  values (v_id, p_card, v_name, p_size, left(coalesce(p_type,''), 100), v_path, m.id,
    case when v_guide then timestamptz '2100-01-01' else now() + interval '13 months' end);
  return json_build_object('id', v_id, 'path', v_path);
end $$;

create or replace function public.app_file_done(p_token text, p_id uuid) returns void
language plpgsql security definer set search_path = public, storage as $$
declare m public.members; f public.card_files; v_guide boolean;
begin
  m := public._me(p_token); perform public._need(m, 'ryhma');
  select * into f from public.card_files where id = p_id;
  if f.id is null then raise exception 'Tiedostoa ei löydy'; end if;
  v_guide := f.card_id = public._guide_card();
  if v_guide then perform public._need(m, 'paa'); end if;
  if not exists (select 1 from storage.objects o where o.bucket_id = 'harpa-liitteet' and o.name = f.path) then
    raise exception 'Tiedoston lähetys ei onnistunut'; end if;
  update public.card_files set uploaded = true where id = p_id;
  perform public._log(m, case when v_guide then 'Turvaohje lisätty' else 'Liite lisätty' end,
    f.name || case when v_guide then '' else ' → ' || coalesce((select title from public.cards where id = f.card_id), '?') end);
end $$;

create or replace function public.app_file_remove(p_token text, p_id uuid)
returns void language plpgsql security definer set search_path = public as $$
declare m public.members; f public.card_files; c public.cards; v_guide boolean;
begin
  m := public._me(p_token); perform public._need(m, 'ryhma');
  select * into f from public.card_files where id = p_id and removed_at is null;
  if f.id is null then return; end if;
  v_guide := f.card_id = public._guide_card();
  if v_guide then perform public._need(m, 'paa'); end if;
  select * into c from public.cards where id = f.card_id;
  if c.id is not null then perform public._need_card(m, c); end if;
  update public.card_files set removed_at = now() where id = p_id;
  perform public._log(m, case when v_guide then 'Turvaohje poistettu' else 'Liite poistettu' end,
    f.name || case when v_guide then '' else ' ← ' || coalesce(c.title, '?') end);
end $$;

-- Siivous ei koske turvaohjeisiin, ellei ohjetta ole poistettu tai lähetys jäänyt kesken
create or replace function public._file_garbage() returns table (id uuid, path text)
language sql security definer set search_path = public as $$
  select f.id, f.path from public.card_files f
   where f.purged_at is null and (f.removed_at is not null or f.expires_at <= now()
      or (not f.uploaded and f.created_at < now() - interval '1 day')
      or (f.card_id <> public._guide_card() and not exists (select 1 from public.cards c where c.id = f.card_id)))
   limit 200;
$$;

commit;
