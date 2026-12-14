-- HARPA 17: mallidata harjoittelua varten (tammi–helmikuu 2027).
-- Kaikki lisätyt rivit kirjataan tauluun public.mallidata, jotta ne voidaan siivota tiedostolla 17b_mallidata_siivous.sql.
create table if not exists public.mallidata (
  tbl        text not null,
  id         text not null,
  created_at timestamptz not null default now(),
  primary key (tbl, id)
);
alter table public.mallidata enable row level security;
revoke all on public.mallidata from anon, authenticated;

do $$
declare
  v_me uuid := (select id from public.members where username = 'haverto');
  v_season int := (select id from public.seasons where start_date <= '2027-01-01' and end_date >= '2027-02-28' limit 1);
  c record; v_card uuid; v_p uuid; r record; v_cid bigint;
begin
  if exists (select 1 from public.mallidata) then raise notice 'Mallidata on jo lisätty'; return; end if;

  -- Harjoituskortit: (otsikko, kori, kesto, kuvaus, tavoitteet, kalusto, paikka, suorite, päivä tai null = kalenteroimaton)
  for c in select * from (values
    ('Tipe 1 – Pelastaminen ajoneuvon alta', 1, 120,
     'Taakan alla puristuksissa olevan pelastaminen. Kokeillaan nostamiseen ja varmistamiseen soveltuvia välineitä; pääpaino turvallisimmassa ja nopeimmassa toimintamallissa omalla kalustolla.',
     'RJ: perustelee työvaiheet ja valitsee oikean nostovälineen. Miehistö: turvallinen nostaminen, kontakti pelastettavaan, hätäsiirto.',
     'Nostotyynyt, tunkit, tukipuut, pelastusnukke', 'Paloasema, piha', null::int, '2027-01-13'::date),
    ('Savusukellus kylmä 1', 1, 120,
     'Savusukellustehtävä porrashuoneen kautta palavaan huoneistoon. Porrashuone ylipaineistetaan, palohuoneistoon järjestetään poistoaukko ja savua poistetaan suihkuputkella sammutushyökkäyksen yhteydessä.',
     'Sammutustuuletus ylipaineella porrashuoneessa, poistoaukon järjestäminen, savunpoisto suihkuputkella. RJ valvoo turvajärjestelyt.',
     'Paineilmalaitteet, savutuuletin, savukone, letkukalusto', 'Harjoituskohde, porrashuone', 2, '2027-02-10'::date),
    ('Aikuisen elvytys', 1, 120,
     'Teoriakertaus (liikennevalomalli, päätöksentekopisteet) ja kaksi skenaariota: elottomana löydetty ja ensivasteen nähden elottomaksi menevä potilas.',
     'Elottomuuden tunnistaminen, laadukas painelu ja ventilointi, defibrillaattorin käyttö, I-Gel, ROSC-jälkeiset toimet, raportti ensihoidolle.',
     'Elvytysnukke, harjoitusdefibrillaattori, imulaite, EVY-reppu', 'Paloasema, luokka', null, null),
    ('Tipe 2 – Hallittu kääntö', 2, 120,
     'Henkilöauto käännetään hallitusti kyljelleen, katolleen, kyljelleen ja takaisin renkailleen vinssi- ja taljakalustolla.',
     'RJ: perustelee työvaiheet. Miehistö: tietää hallitun käännön työvaiheet ja toteuttaa sen turvallisesti.',
     'Vinssi, taljat, liinat, harjoitusauto', 'Harjoitusalue', null, '2027-01-20'),
    ('Savusukellus kuuma', 2, 180,
     'Kuumasavusukellus lämpökameran kanssa; sammutuksessa käytetään täydentäviä sammutusmenetelmiä (sammutussauva, powdernail). Lopuksi puhdas paloasema -mallin mukaiset huollot.',
     'Huonepalon tulkinta, sammutus eri tekniikoilla, lämpökameran käyttö, altistumisen vähentäminen.',
     'Paineilmalaitteet, lämpökamera, sammutussauvat, powdernail, letkukalusto', 'Palotalo / kontti', 1, '2027-02-08'),
    ('Lapsen elvytys', 2, 120,
     'Lapsipotilaan elvytys: liikennevalomalli, defibrillaattorin lapsiasetukset ja kaksi skenaariota eri vahvuuksilla.',
     'Elottomuuden tunnistaminen, maskiventilaatio, defibrillaattori lapsiasetuksilla, vierasesineen poisto, raportti ensihoidolle.',
     'Lapsen elvytysnukke, harjoituslätkät, imulaite', 'Paloasema, luokka', null, null),
    ('Tipe 3 – Siirtoreitti katollaan olevaan autoon', 3, 120,
     'Henkilöauto katollaan, sisällä yksi pelastettava (nukke). Kontaktin otto, ensiarvio, hätäsiirtoreitti ja siirtoreitti ohjevideon mukaisesti.',
     'RJ: perustelee työvaiheet. Miehistö: tekee turvallisesti siirtoreitit ja turvallisen siirron pelastettavalle.',
     'Hydrauliset pelastusvälineet, tukikalusto, pelastusnukke, harjoitusauto', 'Harjoitusalue', null, '2027-01-27'),
    ('PVAT 1 – Laskeutuminen ja varmistaminen', 3, 90,
     'Kahdessa osassa: laskeutuminen ja varmistaminen yläköysilähdöllä pareittain sekä kiinnittäytyminen vaara-alueella.',
     'Turvallinen kiinnittäytyminen, laskeutumislaitteen käyttö, varmistaminen, käytön jälkeinen huolto ja tarkastus.',
     'PVAT-kalusto, valjaat, köydet, kiinnityspisteet', 'Harjoitustorni', 6, '2027-02-15'),
    ('Ensivaste: vamma- ja sisätautipotilas', 3, 120,
     'Teoriana ensiarvio ja uudistunut tuentaohje; käytännössä caseja tyhjiöpatjalla, kauhapaareilla, rankalaudalla ja CAT-kiristyssiteellä.',
     'Laadukas ensiarvio, tuennan tarpeen tunnistus, kylkiasennot, CAT ja painesiteet, potilaan siirto ja lämpötalous.',
     'EVY-reppu, tyhjiöpatja, kauhapaarit, rankalauta, CAT', 'Paloasema', null, null),
    ('Pinturi 1 – Jäistä pelastaminen', 4, 150,
     'Teoriana pintapelastuksen turvaohje ja varusteiden pukeminen; käytännössä jäistä pelastaminen hälytysluontoisesti yhden yksikön (1+3) voimin.',
     'RJ toimii perustoimintamallin mukaan, avustaja avustaa pukeutumisessa ja kaluston selvityksessä, pintapelastaja siirtää pelastetun apuvälineillä.',
     'Pintapelastusvarusteet, jäänaskalit, heittoliinat, pelastuskelkka', 'Rantaharjoituspaikka', null, '2027-02-03'),
    ('PVAT 2 – Kattotyöskentely ja hätälaskeutuminen', 4, 120,
     'Kattotyöskentelyn perustoimintamalli ja hätälaskeutuminen teoriassa ja käytännössä.',
     'Kattotyöskentelyn perustoimintamalli, turvallinen hätälaskeutuminen.',
     'PVAT-kalusto, kattotikkaat, valjaat', 'Harjoitustorni', 7, '2027-02-22'),
    ('Pinturi 2 – Pukeutuminen, huolto ja etsintämenetelmät', 4, 180,
     'Pintapelastusvarusteiden pukeutuminen, käytönjälkeinen huolto ja etsintämenetelmät.',
     'RJ arvioi, määrittää ja eristää vaara-alueet; pintapelastajat hallitsevat etsintämenetelmät.',
     'Pintapelastusvarusteet', 'Ranta / uimahalli', null, null),
    ('Mönkijällä ajon perusharjoitus', null, 60,
     'Teoriana mönkijän käyttöönottotarkastus ja ajotekniikka; käytännössä purku trailerilta, esteiden ylitys painoa siirtäen ja pujottelurata.',
     'Käyttöönottotarkastus, painonsiirto, kiven tai rungon turvallinen ylitys.',
     'Mönkijä, traileri, kypärät', 'Harjoitusalue', null, null),
    ('Sammutussauva ja powdernail', null, 90,
     'Täydentävien sammutusvälineiden käyttö: sammutussauva (2 m ja 4 m) ja powdernail-pistojaheputki.',
     'Sammutussauvan turvallinen ja tehokas käyttö ulkoa käsin, powdernailin käyttö.',
     'Sammutussauvat, powdernail, jauhesammutin', 'Palotalo', null, null),
    ('Savusukellus kylmä 2', null, 120,
     'Kylmä savusukellus: etsintä ja pelastaminen savutäytteisessä rakennuksessa.',
     'Etsintätekniikat, hengitysilman riittävyyden tarkkailu, viestintä parin kanssa.',
     'Paineilmalaitteet, savukone, pelastusnukke', 'Harjoituskohde', 3, null)
  ) as t(title, basket, dur, descr, goals, equip, loc, req, pdate)
  loop
    insert into public.cards (title, description, goals, equipment, duration_min, location, basket_group_id, created_by, updated_by)
    values (c.title, c.descr, c.goals, c.equip, c.dur, c.loc, c.basket, v_me, v_me) returning id into v_card;
    insert into public.mallidata values ('cards', v_card::text);
    if c.req is not null then
      insert into public.card_requirements (card_id, req_id) values (v_card, c.req);
    end if;
    if c.pdate is not null then
      select id into v_p from public.practices where date = c.pdate and card_id is null and not cancelled limit 1;
      if v_p is null then
        insert into public.practices (season_id, date, group_id, extra, group_manual)
        values (v_season, c.pdate, c.basket, true, true) returning id into v_p;
        insert into public.mallidata values ('practices', v_p::text);
      else
        insert into public.mallidata values ('practices_card', v_p::text);
      end if;
      update public.practices set card_id = v_card where id = v_p;
    end if;
  end loop;

  -- Ilmoittautumiset mallikortteihin (noin 60 % vastaa)
  for r in select ca.id card_id, m.id member_id, random() x from public.cards ca cross join public.members m
           where ca.id::text in (select id from public.mallidata where tbl = 'cards') loop
    if r.x < 0.6 then
      insert into public.signups (card_id, member_id, status)
      values (r.card_id, r.member_id, case when r.x < 0.42 then 'kylla' when r.x < 0.5 then 'ehka' else 'ei' end)
      on conflict do nothing;
    end if;
  end loop;
  insert into public.mallidata select 'signups', card_id::text || '/' || member_id::text from public.signups
    where card_id::text in (select id from public.mallidata where tbl = 'cards') on conflict do nothing;

  -- Pakollisten suoritteiden kirjaukset: noin puolet henkilö × suorite -pareista (2027, ehdottomat suoritteet)
  for r in select q.id req_id, m.id member_id from public.requirements q cross join public.members m
           where q.year = 2027 and q.cond_req is null and random() < 0.5 and not (q.id = any(m.exempt_reqs))
             and not exists (select 1 from public.completions x where x.req_id = q.id and x.member_id = m.id and x.removed_at is null) loop
    select p.id into v_p from public.practices p join public.card_requirements cr on cr.card_id = p.card_id and cr.req_id = r.req_id
      where p.date between '2027-01-01' and '2027-02-28' order by p.date limit 1;
    insert into public.completions (req_id, member_id, practice_id, completed_on, note, marked_by)
    values (r.req_id, r.member_id, v_p,
            coalesce((select date from public.practices where id = v_p), date '2027-01-04' + (floor(random() * 50))::int),
            case when v_p is null then 'Mallidata' else '' end, v_me)
    returning id into v_cid;
    insert into public.mallidata values ('completions', v_cid::text);
  end loop;
end $$;
