-- HARPA 17b: mallidatan siivous. Aja Supabasen SQL Editorissa ennen varsinaisen käytön alkua.
-- Poistaa vain rivit, jotka 17_mallidata.sql kirjasi tauluun public.mallidata. Muut tiedot säilyvät.
-- Huom: jos mallikortteihin on ladattu liitteitä, ne merkitään vanhentuneiksi (liitteiden siivous poistaa tiedostot).
begin;

delete from public.completions where id::text in (select id from public.mallidata where tbl = 'completions');
delete from public.signups where card_id::text in (select id from public.mallidata where tbl = 'cards');
-- Ilmoittautumiset ovat tiedostosta 18 alkaen kertakohtaisia: poistetaan mallikerroilta (taulu on olemassa vain, jos 18 on ajettu).
do $$ begin
  if to_regclass('public.practice_signups') is not null then
    execute $q$delete from public.practice_signups where practice_id::text in
      (select id from public.mallidata where tbl in ('practices', 'practices_card'))$q$;
  end if;
end $$;
delete from public.card_requirements where card_id::text in (select id from public.mallidata where tbl = 'cards');
update public.card_files set removed_at = coalesce(removed_at, now()), expires_at = now()
  where card_id::text in (select id from public.mallidata where tbl = 'cards');
delete from public.practice_plans where practice_id::text in
  (select id from public.mallidata where tbl in ('practices', 'practices_card'));
update public.practices set card_id = null where id::text in (select id from public.mallidata where tbl = 'practices_card');
update public.completions set practice_id = null where practice_id::text in (select id from public.mallidata where tbl = 'practices');
delete from public.practices where id::text in (select id from public.mallidata where tbl = 'practices');
update public.cards set copied_from = null where copied_from::text in (select id from public.mallidata where tbl = 'cards');
delete from public.cards where id::text in (select id from public.mallidata where tbl = 'cards');
drop table public.mallidata;

commit;
