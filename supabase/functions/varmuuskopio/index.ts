// HARPA: viikoittaisen varmuuskopion liitetiedostot.
// Palauttaa lyhytaikaiset latausosoitteet kaikille voimassa oleville liitteille ja
// turvaohjeille. Vaatii kertakäyttöisen tunnisteen, jonka public._backup_token()
// luo (vain tietokannan ylläpitoyhteydellä). Julkaistaan ilman JWT-tarkistusta,
// koska tunniste tarkistetaan tietokannassa (_backup_files).
import { createClient } from "npm:@supabase/supabase-js@2";

const BUCKET = "harpa-liitteet";
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } });

const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
  auth: { persistSession: false, autoRefreshToken: false },
});

Deno.serve(async (req) => {
  if (req.method !== "POST") return json({ message: "Vain POST" }, 405);
  const body = await req.json().catch(() => ({}));
  const { data, error } = await sb.rpc("_backup_files", { p_token: String(body.token ?? "") });
  if (error) return json({ message: "Tunniste ei kelpaa" }, 403);
  const files = (data ?? []) as { id: string; path: string; name: string; size: number; folder: string }[];
  if (!files.length) return json({ files: [] });
  const { data: urls, error: e2 } = await sb.storage.from(BUCKET).createSignedUrls(files.map((f) => f.path), 900);
  if (e2) return json({ message: e2.message }, 500);
  return json({ files: files.map((f, i) => ({ ...f, url: urls[i].signedUrl, error: urls[i].error })) });
});
