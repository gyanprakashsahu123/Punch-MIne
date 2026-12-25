const crypto = require('crypto'), { createClient } = require('@supabase/supabase-js');
const env = k => { const v = process.env[k]; if (!v) throw new Error('Missing env ' + k); return v; };
let _db; const db = () => _db || (_db = createClient(env('SUPABASE_URL'), env('SUPABASE_SERVICE_ROLE_KEY'), { auth: { persistSession: false } }));
const rpc = async (fn, args) => { const { data, error } = await db().rpc(fn, args); if (error) { if (!/^[A-Z_]{4,}$/.test(error.message)) console.error('rpc', fn, 'failed:', error.message, error.details || '', error.hint || ''); throw new Error(error.message); } return data; };
const hmac = (k, s) => crypto.createHmac('sha256', k).update(s);
const same = (a, b) => a.length === b.length && crypto.timingSafeEqual(Buffer.from(a), Buffer.from(b));

/* HS256 session token (no dependency) */
const b64u = x => Buffer.from(x).toString('base64url');
function signJwt(sub, ttl = 86400) {
  const h = b64u('{"alg":"HS256","typ":"JWT"}'), p = b64u(JSON.stringify({ sub, exp: Math.floor(Date.now() / 1e3) + ttl }));
  return h + '.' + p + '.' + hmac(env('APP_JWT_SECRET'), h + '.' + p).digest('base64url');
}
function verifyJwt(t) {
  const [h, p, s] = String(t || '').split('.'); if (!s) return null;
  if (!same(hmac(env('APP_JWT_SECRET'), h + '.' + p).digest('base64url'), s)) return null;
  try { const d = JSON.parse(Buffer.from(p, 'base64url')); return d.exp > Date.now() / 1e3 ? d : null; } catch { return null; }
}

/* Telegram Mini App initData validation: https://core.telegram.org/bots/webapps#validating-data-received-via-the-mini-app */
function checkInitData(initData, botToken, maxAge = 86400) {
  const u = new URLSearchParams(initData), hash = u.get('hash'); if (!hash) return null; u.delete('hash');
  const str = [...u.entries()].sort(([a], [b]) => (a < b ? -1 : 1)).map(([k, v]) => k + '=' + v).join('\n');
  const secret = hmac('WebAppData', botToken).digest();
  if (!same(hmac(secret, str).digest('hex'), hash)) return null;
  if (Date.now() / 1e3 - Number(u.get('auth_date')) > maxAge) return null;
  try { const user = JSON.parse(u.get('user')); return user && user.id ? { user, start_param: u.get('start_param') } : null; } catch { return null; }
}

/* Wallet-link challenge: bound to the user, expires in 10 min, stateless */
function makePayload(uid) {
  const n = crypto.randomBytes(8).toString('hex'), exp = Math.floor(Date.now() / 1e3) + 600;
  return `${n}.${exp}.${hmac(env('APP_JWT_SECRET'), `${n}.${exp}.${uid}`).digest('hex').slice(0, 32)}`;
}
function checkPayload(uid, payload) {
  const [n, exp, mac] = String(payload).split('.'); if (!mac || Number(exp) < Date.now() / 1e3) return false;
  return same(hmac(env('APP_JWT_SECRET'), `${n}.${exp}.${uid}`).digest('hex').slice(0, 32), mac);
}

async function getState(uid) {
  const s = await rpc('app_state_v3', { uid }), bot = process.env.BOT_USERNAME, app = process.env.MINIAPP_SHORT_NAME;
  s.profile.ref_link = bot ? `https://t.me/${bot}${app ? '/' + app : ''}?startapp=ref_${s.profile.telegram_id}` : '';
  s.event = await rpc('event_state', { uid }).catch(e => { console.error('event', e.message); return null; });
  return s;
}

/* Re-read the on-chain jetton balance if stale (or forced). Level + mining speed follow this verified number only. */
const { jettonBalance } = require('./ton');
async function refreshOnchain(uid, minAgeSecs, strict = false) {
  const { data: p } = await db().from('profiles').select('wallet_address,onchain_checked_at').eq('id', uid).single();
  if (!p || !p.wallet_address) return;
  if (p.onchain_checked_at && Date.now() - Date.parse(p.onchain_checked_at) < minAgeSecs * 1e3) return;
  try { await rpc('set_onchain', { uid, bal: await jettonBalance(p.wallet_address) }); } catch (e) { if (strict) throw e; console.error('chain refresh failed', e.message); }
}

async function isMember(chat, tgId) {
  const r = await fetch(`https://api.telegram.org/bot${env('BOT_TOKEN')}/getChatMember?chat_id=${encodeURIComponent(chat)}&user_id=${tgId}`);
  const j = await r.json(); if (!j.ok) return false;
  return ['member', 'administrator', 'creator'].includes(j.result.status) || (j.result.status === 'restricted' && j.result.is_member === true);
}

async function tg(method, payload) {
  const r = await fetch(`https://api.telegram.org/bot${env('BOT_TOKEN')}/${method}`, { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify(payload) });
  const j = await r.json(); if (!j.ok) throw new Error('TELEGRAM_ERROR'); return j;
}

/* Route wrapper: POST only, JWT auth, JSON in/out, error codes like ALREADY_CLAIMED become 400 */
const route = (fn, { auth = true } = {}) => async (req, res) => {
  try {
    if (req.method !== 'POST') return res.status(405).json({ error: 'POST only' });
    let uid = null;
    if (auth) { const d = verifyJwt((req.headers.authorization || '').replace('Bearer ', '')); if (!d) return res.status(401).json({ error: 'UNAUTHORIZED' }); uid = d.sub; }
    const body = typeof req.body === 'string' ? JSON.parse(req.body || '{}') : req.body || {};
    res.status(200).json(await fn({ uid, body, req }));
  } catch (e) {
    const m = String(e.message || e), known = /^[A-Z_]{4,}$/.test(m);
    if (!known) console.error(e);
    res.status(known ? 400 : 500).json(known ? { error: m } : { error: 'SERVER_ERROR', detail: process.env.DEBUG_ERRORS ? m.slice(0, 200) : undefined }); // set DEBUG_ERRORS=1 in Vercel only while debugging
  }
};
module.exports = { env, db, rpc, signJwt, verifyJwt, checkInitData, makePayload, checkPayload, getState, refreshOnchain, isMember, tg, route };
