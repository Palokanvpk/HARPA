// HARPA: harjoituskorttien liitetiedostot.
// Selain ei pääse tallennuskansioon suoraan. Tämä funktio tarkistaa HARPAn
// kirjautumisen app_file_*-tietokantafunktioilla ja antaa lyhytaikaiset
// osoitteet tiedoston lähettämiseen ja lataamiseen.
// Julkaistaan ilman JWT-tarkistusta (verify_jwt = false), koska HARPA käyttää
// omaa kirjautumista. service_role-avain on vain tämän funktion ympäristössä.
import { createClient } from "npm:@supabase/supabase-js@2";

const BUCKET = "harpa-liitteet";
const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });

const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
  auth: { persistSession: false, autoRefreshToken: false },
});

// Poistaa tallennuskansiosta poistetut, vanhentuneet (13 kk) ja keskeneräiset tiedostot.
async function cleanup(): Promise<number> {
  const { data, error } = await sb.rpc("_file_garbage");
  if (error) throw new Error(error.message);
  const rows = (data ?? []) as { id: string; path: string }[];
  if (!rows.length) return 0;
  const { error: e2 } = await sb.storage.from(BUCKET).remove(rows.map((r) => r.path));
  if (e2) throw new Error(e2.message);
  const { error: e3 } = await sb.rpc("_file_purged", { p_ids: rows.map((r) => r.id) });
  if (e3) throw new Error(e3.message);
  return rows.length;
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ message: "Vain POST" }, 405);
  try {
    const body = await req.json().catch(() => ({}));
    const action = String(body.action ?? "");
    if (action === "cleanup") return json({ removed: await cleanup() });

    const token = String(body.token ?? "");
    const rpc = async (fn: string, args: Record<string, unknown>) => {
      const { data, error } = await sb.rpc(fn, { p_token: token, ...args });
      if (error) throw new Error(error.message);
      return data;
    };
    cleanup().catch(() => {});

    if (action === "upload") {
      const r = await rpc("app_file_init", { p_card: body.card_id, p_name: body.name, p_size: body.size, p_type: body.type ?? "" });
      const { data, error } = await sb.storage.from(BUCKET).createSignedUploadUrl(r.path);
      if (error) throw new Error(error.message);
      return json({ id: r.id, signedUrl: data.signedUrl });
    }
    if (action === "download") {
      const r = await rpc("app_file_get", { p_id: body.id });
      const { data, error } = await sb.storage.from(BUCKET).createSignedUrl(r.path, 300, body.inline ? undefined : { download: r.name });
      if (error) throw new Error(error.message);
      return json({ url: data.signedUrl, name: r.name });
    }
    if (action === "remove") {
      await rpc("app_file_remove", { p_id: body.id });
      await cleanup().catch(() => 0);
      return json({ ok: true });
    }
    return json({ message: "Tuntematon toiminto" }, 400);
  } catch (e) {
    return json({ message: e instanceof Error ? e.message : String(e) }, 400);
  }
});
