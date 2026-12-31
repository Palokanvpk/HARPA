# HARPA – VPK:n harjoitusohjelma

Harjoitusten aikataulutus Excelin tilalle. Etusivulla seuraava harjoitus ja tulevat kerrat listana tai kalenterina, harjoituskortisto viidessä korissa (ryhmät 1–4 ja avoin kori), historia ja muutosloki sekä ylläpito.

- **Sivu:** GitHub Pages, osoite https://harpa.palokanvpk.fi/ (vanha https://palokanvpk.github.io/HARPA/ ohjautuu sinne; oma osoite määritetty tiedostossa `CNAME` ja DNS:ssä CNAME harpa → palokanvpk.github.io) (`index.html`, `config.js`, `favicon.svg`)
- **Tietokanta:** Supabase (EU)
- **Kirjautuminen:** käyttäjätunnus ja salasana, jotka ylläpitäjä luo Ylläpito-välilehdellä. Alkusalasana vaihdetaan ensimmäisellä kirjautumisella. Sähköposteja ei tallenneta.

## Oikeustasot
| Taso | Oikeudet |
|---|---|
| Käyttäjä | Näkee kaikki harjoitukset, korit ja historian sekä omat suorituksensa (henkilökortti) |
| Käyttäjä + Ryhmänjohtaja-kyky | Lisäksi liittää ja siirtää kortteja kerroille, vaihtaa vuoron toisen kerran kanssa, muuttaa päivää, lisää kertoja, luo ja muokkaa kortteja avoimessa ja oman ryhmän korissa ja lisää niihin liitteitä, merkitsee suorituksia ja näkee kaikkien suoritukset |
| Ylläpitäjä | Kaikki edellinen sekä käyttäjät, kyvyt, kortit kaikkiin koreihin, kertojen peruminen, kaudet, tauot, vuorokierto, suoritteet ja oletusaika |

## Kalenteri
Kausi luodaan Ylläpidossa. Harjoitukset tulevat maanantaille oletusajalla (19–21). Arkipyhät (2. pääsiäispäivä, uudenvuodenpäivä, loppiainen, vappu, itsenäisyyspäivä, jouluaatto, joulupäivä, tapaninpäivä) jäävät pois automaattisesti. Sovellus ehdottaa kesätauon (juhannusta edeltävä maanantai – 31.7.) ja joulutauon (24.12.–1.1.), ja niitä voi muokata ennen luontia. Vastuuvuorot jaetaan kiertojärjestyksessä vain pidettäville kerroille. Vuorot pysyvät paikallaan: jos ryhmä ei voi pitää harjoitusta, se vaihtaa vuoron toisen kerran kanssa (vastuutahot ja kortit vaihtavat paikkaa).

Harjoituksen aloitusaika, kesto ja paikka kuuluvat harjoituskorttiin, joten ne muutetaan kortilta ja ne kulkevat kortin mukana. Kerta ilman korttia käyttää oletusaikaa.

Ilmoittautuminen (Kyllä / Ehkä / Ei) on harjoituskertakohtainen ja tehdään etusivulla seuraavan harjoituksen kohdalla tai kerran tiedoissa.

Kortin tila päätellään: kalenteroimatta (ei kerralla), kalenteroitu (tulevalla kerralla), pidetty (kerran päivä on ohi).

## Pakolliset suoritteet
Ylläpitäjä ylläpitää pätevyysryhmiä (esim. savusukeltajat) ja vuoden suoritteita Ylläpidossa. Suorite koskee kaikkia tai yhtä pätevyysryhmää, ja vuoden suoritukset ovat pohjana seuraavan vuoden pätevyyksille. Kortille merkitään, mitä suoritteita siinä voi suorittaa. Harjoituksen jälkeen ryhmänjohtajat raahaavat suorittaneet suoritteen laatikkoon (tai käyttävät Merkitse-painiketta). Suoritteet-välilehdellä ryhmänjohtajat näkevät kaikkien tilanteen taulukkona, muut omansa.

Suoritteet koskevat lähtökohtaisesti kaikkia. Käyttäjän tiedoissa ruksataan ne suoritteet, jotka eivät ole hänelle pakollisia (vapautus). Suoritteelle voi asettaa ehdon: esim. Hätäpoistuminen on pakollinen vain, kun Kuuma savu on pakollinen mutta PVAT 1 ja PVAT 2 eivät ole. Kopioitaessa seuraavalle vuodelle ehdot ja vapautukset siirtyvät mukana.

Harjoituskortille voi lisätä tiedostoja (enintään 25 Mt / tiedosto). Ne tallennetaan Supabase Storagen yksityiseen kansioon `harpa-liitteet`, ja palvelinfunktio `liitteet` tarkistaa HARPAn kirjautumisen ennen lyhytaikaisen lataus- tai lähetysosoitteen antamista. Tiedostot säilyvät enintään 13 kuukautta.

Turvaohjeet avautuvat alaosan linkistä. Ne ovat samassa yksityisessä kansiossa kuin liitteet, joten ne näkyvät vain kirjautuneille. Ylläpitäjä lisää ja poistaa ne Turvaohjeet-sivulla, eivätkä ne vanhene. Ohjeita ei lisätä tähän julkiseen repoon, koska niissä on allekirjoittajan henkilötietoja.

Kyvyt (esim. Ryhmänjohtaja, C-kortti, Savusukeltaja) ovat henkilökohtaisia, ja ne valitaan käyttäjän tiedoista. Ylläpitäjä näkee Suoritteet-välilehdellä kaikki kirjatut suoritukset ja voi kirjata suorituksen harjoitusten ulkopuolella vapaalle päivälle lisätiedon kanssa.

## Tietokannan muutokset (Supabase → SQL Editor, järjestyksessä)
`supabase/01_schema.sql`, `02_functions.sql`, `03_seed.sql`, `04_search_path.sql`, `05_vuoron_vaihto_ja_kortin_aika.sql`, `06_ilmoittautuminen.sql`, `07_suoritteet.sql`, `08_vapautukset.sql`, `09_kortin_paikka.sql`, `10_kyvyt_ja_suoritukset.sql`, `11_liitteet.sql` (+ valinnainen `11b_liitteet_siivous.sql`), `12_suoritushistoria.sql`, `13_kayttajatasot.sql`, `14_historia_yllapitajalle.sql`, `15_suoritusloki.sql`, `16_suunnittelu.sql`, `18_ilmoittautuminen_kerralle.sql`, `19_tietoturva.sql`, `20_oikeudet_ja_salasana.sql`, `21_kouluttajaryhmat.sql`, `22_oma_suoritus.sql`, `23_turvaohjeet.sql`, `24_varmuuskopio.sql`. Mallidata harjoittelua varten: `17_mallidata.sql` (lisäys) ja `17b_mallidata_siivous.sql` (poisto ennen varsinaista käyttöä; älä aja uudessa asennuksessa). Palvelinfunktiot `supabase/functions/liitteet` ja `supabase/functions/varmuuskopio` julkaistaan Supabaseen ilman JWT-tarkistusta. Ensimmäinen ylläpitäjä luodaan erikseen (ohje `03_seed.sql`:n lopussa).

## Ajastettu haku
Supabase tauottaa ilmaisen projektin, jos sen tietokantaa ei käytetä viikkoon. `.github/workflows/tietokannat-hereilla.yml` tekee neljästi päivässä pienen haun HARPAn ja AmkN26:n tietokantoihin. GitHub sammuttaa ajastuksen, jos tässä repossa ei ole toimintaa 60 päivään; sen saa takaisin päälle Actions-välilehdeltä (Enable workflow).

## Varmuuskopio
Tietokanta, liitteet ja koodi kopioidaan viikoittain ylläpitäjän Google Driveen. Teko ja palautus: [varmuuskopio/README.md](varmuuskopio/README.md).

## Tietosuoja
Henkilöistä tallennetaan vain nimimerkki (ei oikeaa nimeä), käyttäjätunnus, salasanan tiiviste (bcrypt), koulutusryhmä, oikeustaso, kyvyt, ilmoittautumiset, suoritukset ja vapautukset sekä viimeisin käyttöpäivä. Taulut ovat lukossa (RLS ilman sääntöjä, ei oikeuksia anon- ja authenticated-rooleille), ja kaikki toiminnot kulkevat kirjautumisen ja oikeustason tarkistavien funktioiden kautta. Kirjautumistunniste säilytetään tietokannassa vain tiivisteenä ja vanhenee vuodessa. `config.js`:n avain on julkinen *publishable*-avain. Sivulla on sisältöturvakäytäntö (CSP), joka sallii yhteydet vain omaan Supabase-projektiin.

## Versiot ja muutoshistoria

Jokainen julkaistava muutos lisää rivin tiedoston `muutokset.js` loppuun (`{ d: "pp.kk.vvvv", t: "Muutos tiivistettynä." }`). Versionumero (0.9.N-beta) lasketaan automaattisesti rivien määrästä ja näkyy sovelluksen alaosassa, josta muutoshistoria avautuu.
