// class-password-link: "Forgot password?" for class students who are not using a member sign-in.
// Anyone can call it, so it is careful:
//   * It ALWAYS answers the same way ({ ok: true }), so it cannot be used to find out who is in the class.
//   * It only sends to an accepted student whose access has not ended.
//   * At most one email per address every 10 minutes, and 50 a day from this function.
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
// Closing statement. "Contact us here" goes to the Guild email address saved on the Site Appearance page.
async function noReply(db: any) {
  const { data } = await db.from("guild_contact").select("email").limit(1);
  const email = String(data?.[0]?.email ?? "").trim();
  const warn = "DO NOT REPLY!  This email address is not monitored.";
  const ask = "If you have any questions,";
  const attr = (s: string) => s.replace(/&/g, "&amp;").replace(/"/g, "&quot;").replace(/</g, "&lt;");
  return {
    text: email ? `${warn}  ${ask} Contact us here: ${email}` : warn,
    html: `<p style="margin:18px 0 0;font-weight:700;white-space:pre-wrap">${warn}` +
      (email ? `  ${ask} <a href="mailto:${attr(email)}">Contact us here</a>.` : "") + `</p>`,
  };
}

const sha256 = async (s: string) =>
  [...new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(s)))].map((b) => b.toString(16).padStart(2, "0")).join("");
const newToken = () => [...crypto.getRandomValues(new Uint8Array(32))].map((b) => b.toString(16).padStart(2, "0")).join("");

async function send(gmailUser: string, pass: string, to: string, subject: string, lines: string[], foot: { text: string; html: string }) {
  const text = `${lines.join("\n\n")}\n\n${GUILD}\n\n${foot.text}`;
  const html = `<div style="font-family:Arial,Helvetica,sans-serif;font-size:16px;color:#1F2433">` +
    lines.map((l) => `<p style="margin:0 0 14px;line-height:1.5">${esc(l).replace(/\n/g, "<br>").replace(/(https?:\/\/[^\s<]+)/g, '<a href="$1">$1</a>')}</p>`).join("") +
    `<p style="margin:18px 0 0">${esc(GUILD)}</p>${foot.html}</div>`;
  const t = nodemailer.createTransport({ host: "smtp.gmail.com", port: 465, secure: true, auth: { user: gmailUser, pass } });
  await t.sendMail({ from: `"${GUILD}" <${gmailUser}>`, to, subject, text, html });
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  try {
    const body = await req.json().catch(() => ({}));
    const email = String(body?.email ?? "").trim().toLowerCase();
    if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email) || email.length > 200) return reply({ ok: true });
    const admin = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);

    // exact match ignoring capitals: % _ and \ must not act as wildcards
    const { data: rows } = await admin.from("class_students").select("*")
      .ilike("email", email.replace(/[\\%_]/g, "\\$&")).eq("status", "accepted");
    const today = new Intl.DateTimeFormat("en-CA", { timeZone: "America/Chicago" }).format(new Date());
    const { data: last } = await admin.from("class_sessions").select("class_on").order("class_on", { ascending: false }).limit(1);
    const lastDay = last?.[0]?.class_on;
    const currentOpen = !lastDay || new Date(Date.parse(lastDay + "T12:00:00Z") + 30 * 86400000).toISOString().slice(0, 10) >= today;
    const open = (rows ?? []).filter((r: any) => r.ended_on ? r.access_until >= today : currentOpen);
    // the current class first
    const s: any = open.find((r: any) => !r.ended_on) ?? open[0];
    if (!s) return reply({ ok: true });

    const user = Deno.env.get("GMAIL_USER"), pass = Deno.env.get("GMAIL_APP_PASSWORD");
    if (!user || !pass) return reply({ ok: true });
    const count = async (since: number, mine: boolean) => {
      let q = admin.from("class_rate_log").select("id", { count: "exact", head: true }).eq("kind", "link").gte("at", new Date(Date.now() - since).toISOString());
      if (mine) q = q.eq("email_lc", email);
      return (await q).count ?? 0;
    };
    if ((await count(10 * 60 * 1000, true)) > 0 || (await count(24 * 60 * 60 * 1000, false)) >= 50) return reply({ ok: true });
    await admin.from("class_rate_log").insert({ kind: "link", email_lc: email });

    const token = newToken();
    const { error } = await admin.from("class_students")
      .update({ link_hash: await sha256(token), link_expires: new Date(Date.now() + 24 * 60 * 60 * 1000).toISOString() }).eq("id", s.id);
    if (error) return reply({ ok: true });
    await send(user, pass, s.email, "Set your Beginner's Piecing Class password", [
      `Hello ${s.name},`,
      `Use this private link to set a new password for the Beginner's Piecing Class. It works once, for 24 hours:\n${SITE}class-password.html#t=${token}`,
      "If you did not ask for this, you can ignore this message. Nothing will change.",
    ], await noReply(admin));
    return reply({ ok: true });
  } catch (_e) {
    return reply({ ok: true });
  }
});
