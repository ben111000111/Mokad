// admin-users · the center's managers create and manage accounts (public sign-up is off).
// Actions: create · set_password · send_reset · remove (access to this center; when no other center is left the
// account is blocked from signing in, not deleted, so its handovers, messages and the audit trail stay).
// Deploy with "Verify JWT" turned OFF: the caller's token is checked here, in code.
// Secrets: APP_URL (the site address; reset links lead only there).
import { createClient } from 'npm:@supabase/supabase-js@2.117.2';

const CORS = { 'Access-Control-Allow-Origin': '*', 'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type', 'Access-Control-Allow-Methods': 'POST, OPTIONS' };
const reply = (status, obj) => new Response(JSON.stringify(obj), { status, headers: { ...CORS, 'Content-Type': 'application/json' } });
const fail = msg => reply(400, { error: msg });
const env = k => Deno.env.get(k) || '';
const serviceKey = () => env('SUPABASE_SERVICE_ROLE_KEY') || (() => { try { const o = JSON.parse(env('SUPABASE_SECRET_KEYS') || '{}'); return Object.values(o)[0] || ''; } catch (e) { return ''; } })();
const USER_RE = /^[a-z0-9א-ת._-]{3,32}$/;
const ROLES = ['admin', 'scheduler', 'employee'];

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: CORS });
  if (req.method !== 'POST') return reply(405, { error: 'POST only' });
  const admin = createClient(env('SUPABASE_URL'), serviceKey(), { auth: { persistSession: false, autoRefreshToken: false } });

  // who is calling
  const jwt = (req.headers.get('authorization') || '').replace(/^Bearer\s+/i, '');
  const { data: who, error: werr } = await admin.auth.getUser(jwt);
  if (werr || !who || !who.user) return reply(401, { error: 'לא מחובר' });
  const caller = who.user.id;

  let b = {}; try { b = await req.json(); } catch (e) {}
  const ws = String(b.ws || '');
  if (!ws) return fail('חסר מוקד');
  const { data: me, error: e1 } = await admin.from('profiles').select('is_superadmin').eq('id', caller).maybeSingle();
  const { data: mm, error: e2 } = await admin.from('memberships').select('role').eq('ws', ws).eq('user_id', caller).maybeSingle();
  // a database error here is not "no permission": usually the server key has no table grants (run migration 0011)
  if (e1 || e2) return reply(500, { error: 'שגיאת שרת: ' + ((e1 || e2).message || '') + '. כנראה חסרות הרשאות למפתח השרת: הריצו את 0011_service_grants_titles.sql' });
  const isSuper = !!(me && me.is_superadmin);
  if (!isSuper && !(mm && mm.role === 'admin')) return reply(403, { error: 'רק מנהל המוקד יכול לנהל משתמשים' });

  // the target of set_password / send_reset / remove must belong to this center, and only a superadmin touches a superadmin
  async function target(uid) {
    const { data: t } = await admin.from('memberships').select('user_id').eq('ws', ws).eq('user_id', uid).maybeSingle();
    if (!t) return null;
    const { data: p } = await admin.from('profiles').select('id,email,is_superadmin').eq('id', uid).maybeSingle();
    if (!p || (p.is_superadmin && !isSuper)) return null;
    return p;
  }
  // a password is set by hand only for an account whose every center is managed by the caller:
  // otherwise an admin of one center could take over an account (and its rights) in another center
  async function onlyMine(uid) {
    if (isSuper) return true;
    const { data: ms } = await admin.from('memberships').select('ws').eq('user_id', uid);
    const { data: mine } = await admin.from('memberships').select('ws').eq('user_id', caller).eq('role', 'admin');
    const own = new Set((mine || []).map(m => m.ws));
    return (ms || []).every(m => own.has(m.ws));
  }

  const action = String(b.action || '');

  if (action === 'create') {
    const username = String(b.username || '').trim().toLowerCase(), email = String(b.email || '').trim().toLowerCase();
    const password = String(b.password || ''), role = String(b.role || 'employee'), emp = b.emp ? String(b.emp) : null;
    const name = String(b.display_name || '').trim() || username;
    if (!USER_RE.test(username)) return fail('שם משתמש: 3 עד 32 תווים, אותיות, ספרות, נקודה, מקף או קו תחתון');
    if (!/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(email)) return fail('מייל לא תקין');
    if (password.length < 8) return fail('סיסמה זמנית: לפחות 8 תווים');
    if (!ROLES.includes(role)) return fail('תפקיד לא מוכר');
    const { data: taken } = await admin.from('profiles').select('id,email').eq('username', username).maybeSingle();
    if (taken && taken.email !== email) return fail('שם המשתמש תפוס');
    const { data: existing } = await admin.from('profiles').select('id,username').eq('email', email).maybeSingle();
    let uid, created = false;
    if (existing) {                       // the person already has an account (another center): just give access here
      uid = existing.id;
      if (existing.username && existing.username !== username) return fail('למייל הזה כבר יש חשבון עם שם משתמש אחר. בקשו מהעובד את שם המשתמש שלו');
      if (!existing.username) await admin.from('profiles').update({ username }).eq('id', uid);
      await admin.auth.admin.updateUserById(uid, { ban_duration: 'none' });   // in case it was blocked after leaving every center
    } else {
      const { data: c, error: cerr } = await admin.auth.admin.createUser({ email, password, email_confirm: true, user_metadata: { username, display_name: name, must_change: true } });
      if (cerr || !c || !c.user) return fail('לא נוצר: ' + (cerr ? cerr.message : ''));
      uid = c.user.id; created = true;
      await admin.from('profiles').upsert({ id: uid, email, display_name: name, username, must_change_password: true });
      await admin.rpc('mark_temp_password', { p_uid: uid });
    }
    const { error: merr } = await admin.from('memberships').upsert({ ws, user_id: uid, role, emp_id: emp }, { onConflict: 'ws,user_id' });
    if (merr) return fail(merr.message);
    return reply(200, { ok: true, created, user_id: uid });
  }

  if (action === 'set_password') {
    const t = await target(String(b.user_id || '')); if (!t) return fail('המשתמש לא נמצא במוקד');
    if (!(await onlyMine(t.id))) return fail('למשתמש הזה יש גישה גם למוקד אחר. אפשר לשלוח לו קישור איפוס למייל, או לבקש ממנהל-על');
    const password = String(b.password || ''); if (password.length < 8) return fail('סיסמה זמנית: לפחות 8 תווים');
    const { error } = await admin.auth.admin.updateUserById(t.id, { password });
    if (error) return fail(error.message);
    const { error: terr } = await admin.rpc('mark_temp_password', { p_uid: t.id });
    if (terr) await admin.from('profiles').update({ must_change_password: true }).eq('id', t.id);
    return reply(200, { ok: true });
  }

  if (action === 'send_reset') {
    const t = await target(String(b.user_id || '')); if (!t) return fail('המשתמש לא נמצא במוקד');
    const { error } = await admin.auth.resetPasswordForEmail(t.email, { redirectTo: env('APP_URL') || undefined });
    if (error) return fail(error.message);
    return reply(200, { ok: true });
  }

  if (action === 'remove') {
    const t = await target(String(b.user_id || '')); if (!t) return fail('המשתמש לא נמצא במוקד');
    if (t.id === caller) return fail('אי אפשר להסיר את עצמך');
    await admin.from('memberships').delete().eq('ws', ws).eq('user_id', t.id);
    const { count } = await admin.from('memberships').select('ws', { count: 'exact', head: true }).eq('user_id', t.id);
    let blocked = false;
    if (!count && !t.is_superadmin) { const { error } = await admin.auth.admin.updateUserById(t.id, { ban_duration: '876000h' }); blocked = !error; }
    return reply(200, { ok: true, blocked });
  }

  return fail('פעולה לא מוכרת');
});
