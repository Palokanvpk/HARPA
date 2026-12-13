-- =====================================================================
-- 11b) Liitteiden päivittäinen siivous (valinnainen)
-- Ajastaa pg_cronilla klo 03.15 (UTC) kutsun palvelinfunktiolle "liitteet",
-- joka poistaa tallennuskansiosta vanhentuneet (13 kk) ja poistetut tiedostot.
-- Ilman tätä siivous tehdään aina, kun joku lisää, lataa tai poistaa liitteen.
-- Vanhentunut tiedosto ei näy eikä sitä voi ladata, vaikka siivous viivästyisi.
-- Aja SQL Editorissa 11:n ja palvelinfunktion julkaisun jälkeen.
-- =====================================================================
create extension if not exists pg_net;
create extension if not exists pg_cron;
select cron.schedule('harpa-liitteet-siivous', '15 3 * * *',
  $$select net.http_post(url := 'https://zkkmuzekddbmmlgrmamk.supabase.co/functions/v1/liitteet',
      headers := '{"Content-Type":"application/json"}'::jsonb, body := '{"action":"cleanup"}'::jsonb)$$);
