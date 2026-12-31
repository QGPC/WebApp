// class-files: gives a signed-in class student (not a member) a short-lived link to one class file.
// Body: { token, id, download }. The database checks the token (class_student), so this cannot be used
// without a class sign-in, and only files listed for the current class can be asked for.
import { createClient } from "npm:@supabase/supabase-js@2";
import nodemailer from "npm:nodemailer@6.9.16";

const SITE = Deno.env.get("SITE_URL") ?? "https://qgpc.github.io/WebApp/";
const GUILD = "Quilter's Guild of Parker County";
const cors = {
  "Access-Control-Allow-Origin": "https://qgpc.github.io",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
};
const reply = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });
const esc = (s: string) => s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;");
Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  try {
    const body = await req.json().catch(() => ({}));
    const admin = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
    const { data: who, error } = await admin.rpc("class_student", { p_token: String(body?.token ?? "") });
    if (error || !who?.ok) return reply({ error: "Please sign in again." }, 401);
    const f = (who.materials ?? []).find((m: any) => m.id === String(body?.id ?? ""));
    if (!f) return reply({ error: "That file is not available." }, 404);
    const ext = (f.path.match(/\.[a-z0-9]+$/i)?.[0] ?? "").toLowerCase();
    const name = f.name.replace(/[^\p{L}\p{N} _.-]/gu, "") + ext;
    const { data, error: se } = await admin.storage.from("class-materials").createSignedUrl(f.path, 600, body?.download ? { download: name } : undefined);
    if (se || !data) return reply({ error: "That file could not be opened." }, 500);
    return reply({ url: data.signedUrl });
  } catch (_e) {
    return reply({ error: "Something went wrong." }, 500);
  }
});
