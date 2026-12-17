// auth-reset · "forgot password" by username (or email): Supabase emails a reset link to the address on the account.
// Always answers the same, so it does not reveal which usernames exist.
// Deploy with "Verify JWT" turned OFF. Secrets: TURNSTILE_SECRET (optional), APP_URL (the site address, e.g.
// https://ben111000111.github.io/Mokad/). The reset link always leads there, never to an address sent by the browser.
import { createClient } from 'npm:@supabase/supabase-js@2.117.2';

const CORS = { 'Access-Control-Allow-Origin': '*', 'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type', 'Access-Control-Allow-Methods': 'POST, OPTIONS' };
const reply = (status, obj) => new Response(JSON.stringify(obj), { status, headers: { ...CORS, 'Content-Type': 'application/json' } });
const env = k => Deno.env.get(k) || '';
const serviceKey = () => env('SUPABASE_SERVICE_ROLE_KEY') || (() => { try { const o = JSON.parse(env('SUPABASE_SECRET_KEYS') || '{}'); return Object.values(o)[0] || ''; } catch (e) { return ''; } })();

async function botCheck(token, req) {
  const secret = env('TURNSTILE_SECRET'); if (!secret) return true;
  if (!token) return false;
  const ip = req.headers.get('cf-connecting-ip') || (req.headers.get('x-forwarded-for') || '').split(',')[0].trim();
  const form = new FormData(); form.append('secret', secret); form.append('response', token); if (ip) form.append('remoteip', ip);
  try { const r = await fetch('https://challenges.cloudflare.com/turnstile/v0/siteverify', { method: 'POST', body: form }); const j = await r.json(); return !!j.success; } catch (e) { return false; }
}

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: CORS });
  if (req.method !== 'POST') return reply(405, { error: 'POST only' });
  let b = {}; try { b = await req.json(); } catch (e) {}
  const login = String(b.username || '').trim().toLowerCase();
  if (!login) return reply(400, { error: 'missing' });
  if (!(await botCheck(b.captcha, req))) return reply(403, { error: 'captcha' });
  const admin = createClient(env('SUPABASE_URL'), serviceKey(), { auth: { persistSession: false, autoRefreshToken: false } });
  let email = login.includes('@') ? login : '';
  if (!email) { const { data } = await admin.from('profiles').select('email').eq('username', login).maybeSingle(); email = data && data.email ? data.email : ''; }
  if (email && !email.endsWith('.local')) await admin.auth.resetPasswordForEmail(email, { redirectTo: env('APP_URL') || undefined });
  return reply(200, { ok: true });
});
