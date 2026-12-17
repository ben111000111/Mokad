// POST { ws, text } from the app: sends the schedule to the workspace's Telegram channel now.
// Only the channel saved in the center's settings: the bot cannot be used to write anywhere else.
// Only admins and schedulers of that workspace may call it.
import { createClient } from "jsr:@supabase/supabase-js@2";
import { cors, json, sendTelegram, chatIdFor } from "../_shared/telegram.ts";

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  try {
    const url = Deno.env.get("SUPABASE_URL")!, anon = Deno.env.get("SUPABASE_ANON_KEY")!, service = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
    const token = Deno.env.get("TELEGRAM_BOT_TOKEN");
    if (!token) return json({ error: "TELEGRAM_BOT_TOKEN is not set (supabase secrets set TELEGRAM_BOT_TOKEN=...)" }, 500);
    const user = createClient(url, anon, { global: { headers: { Authorization: req.headers.get("Authorization") || "" } } });
    const { data: u } = await user.auth.getUser();
    if (!u?.user) return json({ error: "not signed in" }, 401);
    const { ws, text } = await req.json();
    if (!ws || !text) return json({ error: "ws and text are required" }, 400);
    const { data: role } = await user.rpc("ws_role", { p_ws: ws });
    if (role !== "admin" && role !== "scheduler") return json({ error: "no permission" }, 403);
    const admin = createClient(url, service);
    const chat = await chatIdFor(admin, ws);
    if (!chat) return json({ error: "no Telegram channel id saved for this workspace" }, 400);
    await sendTelegram(token, String(chat), String(text));
    await admin.from("publications").insert({ ws, text, chat_id: String(chat), send_at: new Date().toISOString(), sent_at: new Date().toISOString(), created_by: u.user.id });
    return json({ ok: true });
  } catch (e) { return json({ error: String((e as Error).message || e) }, 500); }
});
