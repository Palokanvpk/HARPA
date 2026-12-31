/* HARPAn muutoshistoria. Lisää jokaisesta julkaistavasta muutoksesta rivi LOPPUUN (uusin viimeisenä).
   Versionumero lasketaan automaattisesti rivien järjestyksestä: 0.9.0-beta, 0.9.1-beta, …
   Muoto: { d: "pp.kk.vvvv", t: "Muutos tiivistettynä." } */
const MUUTOKSET = [
  { d: "13.12.2026", t: "Ensimmäinen beetaversio: etusivu, harjoituskerrat, harjoituskortit ja korit, ilmoittautuminen, pakolliset suoritteet, kyvyt, liitteet, harjoituksen suunnittelu (ryhmä- ja autojako) sekä käyttäjien ylläpito." },
  { d: "14.12.2026", t: "Mallidata tammi–helmikuulle 2027 harjoittelua varten (siivotaan ennen käyttöönottoa)." },
  { d: "14.12.2026", t: "Autojako: käytössä olevat autot valitaan, ja automaattinen jako täyttää autot järjestyksessä täyteen." },
  { d: "14.12.2026", t: "Autojako: valinta etenee automaattisesti C → RJ → 1–4 ja seuraavaan autoon." },
  { d: "14.12.2026", t: "Automaattinen jako seuraa jo tehtyä ryhmä- tai autojakoa." },
  { d: "14.12.2026", t: "Ikkunan sulkeminen palaa edelliseen näkymään (esim. kortilta takaisin harjoituskerralle)." },
  { d: "14.12.2026", t: "Ilmoittautuminen on harjoituskertakohtainen: vastaukset pysyvät kerralla, vaikka kortti vaihtuu." },
  { d: "14.12.2026", t: "Kokonaistarkastus: termit, kellonajat, tumma tila, tietosuojateksti ja tietoturva-asetukset." },
  { d: "14.12.2026", t: "Harjoituskerran peruminen vain ylläpitäjälle, salasanan vaihto kysyy vanhan salasanan, ryhmänjohtaja muokkaa vain avoimen ja oman ryhmän kortteja." },
  { d: "15.12.2026", t: "Kouluttajaryhmät-välilehti (aihe, johtajat, jäsenet), Kouluttajat-ryhmä suunnitteluun, oman ryhmän korostus ja harjoituksen vienti tekstinä." },
  { d: "15.12.2026", t: "Versionumero ja muutoshistoria alaosan valikkoon." },
  { d: "16.12.2026", t: "Oma osoite: HARPA löytyy osoitteesta harpa.palokanvpk.fi." },
  { d: "16.12.2026", t: "Oman, palokunnan ulkopuolisen suorituksen lisääminen omiin suorituksiin sekä kalenterinappi päivämääräkenttiin." },
  { d: "16.12.2026", t: "Ylläpitäjä voi esikatsella sivua ryhmänjohtajan tai käyttäjän roolissa." },
  { d: "28.12.2026", t: "Ajastettu haku pitää HARPAn ja AmkN26:n tietokannat käynnissä, vaikka käyttöä olisi vähän." },
  { d: "30.12.2026", t: "Turvaohjeet omalla sivullaan, linkki alaosan valikossa. Ylläpitäjä lisää ja poistaa ohjeet." },
  { d: "30.12.2026", t: "Viikoittainen varmuuskopio tietokannasta ja liitteistä." },
];
const VERSIO = `0.9.${MUUTOKSET.length - 1}-beta`;
