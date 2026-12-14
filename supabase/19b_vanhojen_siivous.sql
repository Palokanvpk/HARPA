-- =====================================================================
-- HARPA 19b: vanhojen, käyttämättömien osien siivous (VALINNAINEN)
-- Aja SQL Editorissa vasta, kun olet hyväksynyt poiston.
-- Poistaa:
--  * vanhan app_save_card-version (9 parametria), jonka 05 korvasi
--  * vanhan korttikohtaisen ilmoittautumisen funktion app_set_signup (18 korvasi)
--  * taulun signups (vanhat korttikohtaiset ilmoittautumiset, korvattu taululla practice_signups)
--  * taulun completions_v1 (suoritusten vanha muoto ennen 12_suoritushistoria.sql)
-- =====================================================================
begin;
drop function if exists public.app_save_card(text, uuid, text, text, text, text, integer, text, integer);
drop function if exists public.app_set_signup(text, uuid, text);
drop table if exists public.signups;
drop table if exists public.completions_v1;
commit;
