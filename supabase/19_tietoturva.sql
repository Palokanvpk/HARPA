-- =====================================================================
-- HARPA 19: tietoturvatarkastuksen korjaukset (2026-12-14)
-- Alkusalasanat arvotaan kryptografisella satunnaisluvulla (gen_random_bytes)
-- tavallisen random()-funktion sijaan. Ei muuta tauluja eikä tietoja.
-- =====================================================================
create or replace function public._new_password() returns text
language plpgsql volatile set search_path = public, extensions as $$
declare
  a text[] := array['letku','kypara','tikas','paloauto','sireeni','kartta','kompassi','radio','reppu','teltta',
    'kuksa','puukko','kirves','vasara','naula','lauta','silta','polku','satama','majakka','vene','airo','ankkuri',
    'saari','niemi','lahti','koski','harju','korpi','koivu','manty','kuusi','tammi','pihlaja','karhu','kettu','ilves',
    'hirvi','susi','orava','majava','kotka','haukka','kurki','hauki','ahven','kivi','kallio','joki','lampi','tuuli',
    'myrsky','sade','lumi','pakkanen','kesa','talvi','syksy','aamu','ilta','kuu','tahti','pilvi','salama','sumu',
    'sauna','tuli','savu','kipina','hiillos','pumppu','suutin','jakoputki','vaahto','sammutin','hydrantti'];
  b bytea := extensions.gen_random_bytes(8);
  n int := array_length(a, 1);
  r int;
begin
  r := (get_byte(b,0) * 256 + get_byte(b,1)) % n;
  return a[1 + r] || '-' || a[1 + (get_byte(b,2) * 256 + get_byte(b,3)) % n] || '-' ||
         a[1 + (get_byte(b,4) * 256 + get_byte(b,5)) % n] || '-' ||
         lpad(((get_byte(b,6) * 256 + get_byte(b,7)) % 100)::text, 2, '0');
end $$;
revoke all on function public._new_password() from public, anon, authenticated;
