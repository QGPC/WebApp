// send-class-accepted: emails a person that they are accepted into the Beginner's Piecing Class.
// Who can call it: the Beginner Class Coordinator, Administrators, Superuser.
// Body: { student_id }. Sent through the guild Gmail account (GMAIL_USER, GMAIL_APP_PASSWORD).
// Members are told to sign in as usual. Others get a link to set a class password (7 days, works once);
// only a fingerprint of the link is stored. The result is recorded on the student's row.
// Wording is a first draft for Rex to approve.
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
    const url = Deno.env.get("SUPABASE_URL")!;
    const auth = req.headers.get("Authorization") ?? "";
    const caller = createClient(url, Deno.env.get("SUPABASE_ANON_KEY")!, { global: { headers: { Authorization: auth } } });
    const { data: u } = await caller.auth.getUser();
    if (!u?.user) return reply({ error: "Please sign in again." }, 401);
    const ok = await caller.rpc("can_manage_class");
    if (ok.data !== true) return reply({ error: "Only the Beginner Class Coordinator can send this email." }, 403);

    const body = await req.json().catch(() => ({}));
    const id = String(body?.student_id ?? "");
    if (!id) return reply({ error: "No person was given." }, 400);
    const admin = createClient(url, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
    const { data: s } = await admin.from("class_students").select("*").eq("id", id).single();
    if (!s) return reply({ error: "That person was not found." }, 404);
    if (s.status !== "accepted") return reply({ error: "That person is not accepted." }, 409);
    const note = async (msg: string | null) => {
      await admin.from("class_students").update(msg ? { email_error: msg.slice(0, 300) } : { email_error: null, accepted_email_at: new Date().toISOString() }).eq("id", id);
    };

    const gmailUser = Deno.env.get("GMAIL_USER"), pass = Deno.env.get("GMAIL_APP_PASSWORD");
    if (!gmailUser || !pass) {
      const msg = "Email sending is not set up yet (missing GMAIL_USER or GMAIL_APP_PASSWORD).";
      await note(msg);
      return reply({ error: msg }, 500);
    }

    const { data: info } = await admin.from("class_info").select("*").eq("id", 1).single();
    const { data: days } = await admin.from("class_sessions").select("class_on").order("class_on").limit(1);
    const first = days?.[0]?.class_on;
    const starts = first ? new Date(first + "T12:00:00Z").toLocaleDateString("en-US", { weekday: "long", month: "long", day: "numeric", year: "numeric", timeZone: "UTC" }) : "";
    const lines = [
      `Hello ${s.name},`,
      `You are accepted into the Beginner's Piecing Class. We are glad you are coming!`,
      [starts && `Starts: ${starts}`, info?.time_text && `Time: ${info.time_text}`, info?.location && `Where: ${info.location}`].filter(Boolean).join("\n"),
    ].filter(Boolean) as string[];

    if (s.member_id) {
      lines.push(`Sign in to the Guild website as you usually do, then open the Beginner's Piecing Class tile. Your class materials are there:\n${SITE}beginners-class.html`);
    } else if (s.password_hash) {
      lines.push(`Your class materials are open. On the Guild home page choose "Beginner's Piecing Class sign in" and use this email address and your class password:\n${SITE}`);
    } else {
      const token = newToken();
      const { error } = await admin.from("class_students")
        .update({ link_hash: await sha256(token), link_expires: new Date(Date.now() + 7 * 24 * 60 * 60 * 1000).toISOString() }).eq("id", id);
      if (error) return reply({ error: "Email not sent. Try again." }, 500);
      lines.push(`To see your class materials, set a password with this private link. It works once, for 7 days:\n${SITE}class-password.html#t=${token}`);
      lines.push(`After that, choose "Beginner's Piecing Class sign in" on the Guild home page. If the link has stopped working, choose "Forgot password?" there and we will send a new one.`);
    }

    try {
      await send(gmailUser, pass, s.email, "You are accepted into the Beginner's Piecing Class", lines, await noReply(admin));
    } catch (e) {
      await note("The email could not be sent. " + (e instanceof Error ? e.message : ""));
      return reply({ error: "Email not sent. Try again." }, 502);
    }
    await note(null);
    return reply({ ok: true });
  } catch (e) {
    return reply({ error: e instanceof Error ? e.message : "Something went wrong." }, 500);
  }
});
