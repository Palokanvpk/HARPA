-- =====================================================================
-- 4) Sisäisille apufunktioille kiinteä search_path (Supabasen tietoturvasuositus). Aja kerran.
-- =====================================================================
alter function public._pdesc(public.practices) set search_path = public;
alter function public._season_dates(date, date, jsonb) set search_path = public;
alter function public._default_breaks(date, date) set search_path = public;
alter function public._new_password() set search_path = public;
alter function public._today() set search_path = public;
alter function public._need(public.members, text) set search_path = public;
alter function public._easter(int) set search_path = public;
alter function public._holiday(date) set search_path = public;
