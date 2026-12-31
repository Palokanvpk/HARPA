#!/usr/bin/env python3
"""Kokoaa HARPAn varmuuskopion zip-tiedostoksi.

  python3 -I varmuuskopio/kokoa.py KYSELYN_TULOS KOHDE_KANSIO [--liitteet URL_JSON]

KYSELYN_TULOS = tiedosto, johon varmuuskopio/kysely.sql:n tulos on tallentunut.
URL_JSON = palvelinfunktion "varmuuskopio" vastaus (latausosoitteet).
Poistuu virheellä, jos tarkistussumma tai jonkin tiedoston koko ei täsmää.
"""
import argparse, hashlib, json, os, re, subprocess, sys, urllib.request, zipfile

ap = argparse.ArgumentParser()
ap.add_argument("tulos"); ap.add_argument("kohde"); ap.add_argument("--liitteet")
a = ap.parse_args()

raw = open(a.tulos, encoding="utf-8").read()
try:
    raw = json.loads(raw)["result"]
except (ValueError, KeyError, TypeError):
    pass
start = raw.find('[{"otettu"')
if start < 0:
    sys.exit("VIRHE: kyselyn tulosta ei löydy tiedostosta")
row = json.JSONDecoder().raw_decode(raw[start:])[0][0]
if hashlib.md5(row["data"].encode()).hexdigest() != row["md5"]:
    sys.exit("VIRHE: tarkistussumma ei täsmää, tulos on vajaa")
data = json.loads(row["data"])
for t in ("members", "practices", "cards", "groups", "audit_log"):
    if not data.get(t):
        sys.exit(f"VIRHE: taulu {t} on tyhjä tai puuttuu")
pvm = row["otettu"][:10]


def palautus():
    q = lambda s: '"' + s.replace('"', '""') + '"'
    tag = "$harpa$"
    assert tag not in row["data"]
    ts = sorted(data)
    out = ["-- HARPAn tietojen palautus, kopio otettu " + row["otettu"],
           "-- HUOM: korvaa kaikki nykyiset tiedot. Aja ensin koodi/supabase/*.sql, jos kanta on tyhjä.",
           "begin;", "set local session_replication_role = replica;",
           "create temp table _vanhat on commit drop as select id, pw_hash from public.members;",
           "truncate " + ", ".join("public." + q(t) for t in ts + ["sessions"]) + ";"]
    for t in ts:
        if not data[t]:
            continue
        rows = data[t]
        cols = ", ".join(q(c) for c in rows[0])
        sel = cols
        if t == "members":
            cols += ", pw_hash"
            sel = ", ".join("r." + q(c) for c in rows[0]) + (
                ", coalesce((select v.pw_hash from _vanhat v where v.id = r.id),"
                " extensions.crypt(gen_random_uuid()::text, extensions.gen_salt('bf', 10)))")
        out.append(f"insert into public.{q(t)} ({cols}) select {sel} from jsonb_populate_recordset("
                   f"null::public.{q(t)}, {tag}{json.dumps(rows, ensure_ascii=False)}{tag}::jsonb) r;")
        if "id" in rows[0] and isinstance(rows[0]["id"], int):
            out.append(f"select setval(s, (select max(id) from public.{q(t)})) from pg_get_serial_sequence("
                       f"'public.{q(t)}', 'id') s where s is not null;")
    return "\n".join(out + ["commit;", ""])


files, puuttuu = [], []
if a.liitteet:
    lista = json.load(open(a.liitteet, encoding="utf-8"))
    if "files" not in lista:
        sys.exit("VIRHE: liitteiden haku ei onnistunut: " + str(lista)[:200])
    safe = lambda s: re.sub(r'[\\/:*?"<>|\x00-\x1f]', "_", s).strip(". ") or "_"
    for f in lista["files"]:
        try:
            b = urllib.request.urlopen(f["url"], timeout=120).read()
            if len(b) != f["size"]:
                raise ValueError(f"koko {len(b)}, odotettu {f['size']}")
        except Exception as e:
            puuttuu.append(f"{f['name']}: {e}")
            continue
        files.append((f"liitteet/{safe(f['folder'])}/{f['id'][:8]}_{safe(f['name'])}", b))
if puuttuu:
    sys.exit("VIRHE: liitteitä ei saatu:\n" + "\n".join(puuttuu))

repo = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
koodi = subprocess.run(["git", "-C", repo, "ls-files", "-z"], check=True, capture_output=True).stdout.decode().split("\0")
rivit = {t: len(r) for t, r in sorted(data.items())}
lue = f"""HARPAn varmuuskopio, otettu {row['otettu']}

tiedot.json    tietokannan sisältö tauluittain
palautus.sql   sama sisältö SQL-muodossa, ajetaan Supabasen SQL Editorissa
liitteet/      {len(files) if a.liitteet else 'EI MUKANA tässä kopiossa'}{' tiedostoa (harjoituskorttien liitteet ja turvaohjeet)' if a.liitteet else ''}
koodi/         sovelluksen koodi ja tietokannan rakenne (supabase/*.sql)

Mukana ei ole salasanojen tiivisteitä eikä kirjautumisia. Jos palautus tehdään
samaan kantaan, nykyiset salasanat säilyvät. Uuteen kantaan palautettaessa
jokaiselle annetaan uusi salasana. Ohje: koodi/varmuuskopio/README.md

Rivejä: {', '.join(f'{t} {n}' for t, n in rivit.items())}
"""
os.makedirs(a.kohde, exist_ok=True)
out = os.path.join(a.kohde, f"HARPA_varmuuskopio_{pvm}.zip")
with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
    z.writestr("LUE_MINUT.txt", lue)
    z.writestr("tiedot.json", json.dumps(data, ensure_ascii=False, indent=1))
    z.writestr("palautus.sql", palautus())
    for n, b in files:
        z.writestr(n, b)
    for p in filter(None, koodi):
        z.write(os.path.join(repo, p), "koodi/" + p)
print(json.dumps({"tiedosto": out, "sha256": hashlib.sha256(open(out, "rb").read()).hexdigest(),
                  "tavuja": os.path.getsize(out), "liitteita": len(files) if a.liitteet else None, "rivit": rivit}, ensure_ascii=False))
