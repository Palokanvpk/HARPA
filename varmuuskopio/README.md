# Varmuuskopio

Ajastettu tehtävä kokoaa HARPAn varmuuskopion joka tiistai ja tallentaa sen Tonyn Google Driven kansioon "HARPA varmuuskopiot". Kopiota ei koskaan tallenneta tähän julkiseen repoon.

## Kopion teko
1. Aja `kysely.sql` HARPAn tietokannassa. Tulos sisältää kaikki taulut paitsi kirjautumiset. Salasanojen tiivisteet jäävät pois.
2. Luo liitteille kertakäyttöinen tunniste (`select public._backup_token()`, voimassa 10 min) ja hae sillä latausosoitteet palvelinfunktiolta `varmuuskopio` (`POST {"token": "..."}`). Osoitteet ovat voimassa 15 min.
3. Kokoa zip: `python3 -I varmuuskopio/kokoa.py KYSELYN_TULOS KOHDE_KANSIO --liitteet OSOITTEET.json`. Ohjelma tarkistaa tarkistussumman ja tiedostojen koot ja pysähtyy virheeseen, jos jotain puuttuu.

## Palautus
1. Tyhjään tietokantaan: aja ensin zipin `koodi/supabase/`-kansion SQL-tiedostot README:n järjestyksessä.
2. Aja `palautus.sql` Supabasen SQL Editorissa. **Se korvaa kaikki nykyiset tiedot** ja kirjaa kaikki ulos.
3. Samaan kantaan palautettaessa nykyiset salasanat säilyvät. Uudessa kannassa ensimmäiselle ylläpitäjälle asetetaan salasana SQL Editorissa: `update public.members set pw_hash = extensions.crypt('alkusalasana', extensions.gen_salt('bf', 10)), must_change_pw = true where username = 'tunnus';`. Muut saavat uuden salasanan Ylläpidosta.
4. Liitetiedostot ovat zipin kansiossa `liitteet/`. Jos ne ovat kadonneet Supabase Storagesta, ne lisätään takaisin sovelluksessa.
