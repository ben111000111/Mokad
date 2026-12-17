// auth-login · sign in with a username (or an email) and a password, behind Cloudflare Turnstile.
// The email behind a username is looked up here, on the server, and never sent to the browser.
// Deploy with "Verify JWT" turned OFF: the caller is not signed in yet.
// Secrets: TURNSTILE_SECRET (optional; without it the bot check is skipped).
// Guessing passwords is stopped on the server: after 5 failures of one username (or 30 from one address) within
// 15 minutes, more attempts are refused until the 15 minutes pass (migration 0013).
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
  const login = String(b.username || '').trim().toLowerCase(), password = String(b.password || '');
  if (!login || !password) return reply(400, { error: 'missing' });
  if (!(await botCheck(b.captcha, req))) return reply(403, { error: 'captcha' });
  const admin = createClient(env('SUPABASE_URL'), serviceKey(), { auth: { persistSession: false, autoRefreshToken: false } });
  const ip = req.headers.get('cf-connecting-ip') || (req.headers.get('x-forwarded-for') || '').split(',')[0].trim();
  const { data: wait, error: werr } = await admin.rpc('login_wait', { p_user: login, p_ip: ip });
  if (werr) return reply(500, { error: 'server', detail: 'run migration 0013_security.sql' });
  if (wait > 0) return reply(429, { error: 'locked', wait });
  let email = login;
  if (!login.includes('@')) {
    const { data } = await admin.from('profiles').select('email').eq('username', login).maybeSingle();
    email = data && data.email ? data.email : 'nobody-' + crypto.randomUUID() + '@invalid.local'; // same answer whether or not the username exists
  }
  const { data, error } = await admin.auth.signInWithPassword({ email, password });
  const ok = !error && !!(data && data.session);
  await admin.rpc('login_result', { p_user: login, p_ip: ip, p_ok: ok });
  if (!ok) return reply(400, { error: 'invalid' });
  return reply(200, { access_token: data.session.access_token, refresh_token: data.session.refresh_token });
});
