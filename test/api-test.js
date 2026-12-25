// Handler tests with Supabase, Telegram, TON Center and STON.fi mocked (no network).
Object.assign(process.env, { APP_JWT_SECRET: 's', BOT_TOKEN: '1:T', SUPABASE_URL: 'http://x', SUPABASE_SERVICE_ROLE_KEY: 'k', ADMIN_TELEGRAM_ID: '999', TG_WEBHOOK_SECRET: 'wh',
  JETTON_MASTER: 'EQCXY', JETTON_DECIMALS: '9', APP_DOMAIN: 'app.test' });
const assert = require('assert'), calls = [], rpcLog = [];
let tgFail = false, rpcErr = null;
const prof = { telegram_id: 5, username: 'ann', first_name: 'Ann', wallet_address: '0:' + 'ab'.repeat(32), onchain_checked_at: null };
const chain = d => { const c = { select: () => c, eq: () => c, single: async () => ({ data: d }), maybeSingle: async () => ({ data: d }) }; return c; };
require.cache[require.resolve('@supabase/supabase-js')] = { exports: { createClient: () => ({
  from: () => chain(prof),
  rpc: async (fn, args) => { rpcLog.push([fn, args]); if (rpcErr && rpcErr[0] === fn) return { error: { message: rpcErr[1] } };
    if (fn === 'app_state') return { data: { profile: { telegram_id: 5, onchain_balance: 4000, level: 4 } } };
    if (fn === 'request_withdrawal') return { data: 77 }; return { data: null }; } }) } };
global.fetch = async (u, o = {}) => { u = String(u); calls.push([u, o.body && JSON.parse(o.body)]);
  const ok = b => ({ ok: true, json: async () => b });
  if (u.includes('toncenter')) return ok({ jetton_wallets: [{ balance: '4000500000000' }] });
  if (u.includes('api.telegram.org')) return tgFail ? ok({ ok: false }) : ok({ ok: true, result: { message_id: 1 } });
  if (u.includes('ston')) return ok({ ask_units: '2000000000000', min_ask_units: '1980000000000', price_impact: '0.002', fee_units: '1000' });
  throw new Error('unexpected fetch ' + u); };
const core = require('../lib/core'), mk = body => ({ method: 'POST', headers: { authorization: 'Bearer ' + core.signJwt('u1') }, body });
const run = async (h, req) => { let out; await h(req, { status: c => ({ json: j => (out = [c, j]), end: () => (out = [c]) }) }); return out; };
(async () => {
  const W = require('../api/withdraw'), B = require('../api/bot'), M = require('../api/market');
  // withdraw: fresh chain balance -> SQL request -> admin message with buttons + required details
  let [c, j] = await run(W, mk({ amount: 10000 })); assert.equal(c, 200); assert.equal(j.id, 77);
  assert(rpcLog.some(([f]) => f === 'set_onchain'), 'fresh on-chain refresh first');
  const sent = calls.find(([u]) => u.includes('sendMessage'))[1];
  assert.equal(sent.chat_id, 999); assert(/@ann/.test(sent.text) && /ID 5/.test(sent.text) && /10,000 KRG/.test(sent.text) && /4,000 KRG/.test(sent.text) && /Level: 4/.test(sent.text) && /UQ|EQ/.test(sent.text));
  assert.deepEqual(sent.reply_markup.inline_keyboard[0].map(b => b.callback_data), ['wd:ok:77', 'wd:no:77']);
  // admin unreachable -> request refunded, user told
  tgFail = true; rpcLog.length = 0; [c, j] = await run(W, mk({ amount: 10000 }));
  assert.equal(c, 400); assert.equal(j.error, 'ADMIN_UNAVAILABLE'); assert(rpcLog.some(([f]) => f === 'fail_withdrawal')); tgFail = false;
  // SQL rule errors surface as codes
  rpcErr = ['request_withdrawal', 'HOLDING_TOO_LOW']; [c, j] = await run(W, mk({ amount: 10000 })); assert.equal(j.error, 'HOLDING_TOO_LOW'); rpcErr = null;
  assert.equal((await run(W, { method: 'POST', headers: {}, body: { amount: 1 } }))[0], 401);
  // bot webhook
  const upd = (id, data, chat = 999) => ({ method: 'POST', headers: { 'x-telegram-bot-api-secret-token': 'wh' }, body: { callback_query: { id: 'cq', from: { id }, data, message: { chat: { id: chat }, message_id: 9, text: 'req' } } } });
  assert.equal((await run(B, { method: 'POST', headers: {}, body: {} }))[0], 401, 'bad secret');
  rpcLog.length = 0; await run(B, upd(123, 'wd:ok:77')); assert(!rpcLog.length, 'non-admin ignored');
  await run(B, upd(999, 'wd:ok:77')); assert.deepEqual(rpcLog.at(-1), ['complete_withdrawal', { wid: 77, hash: null }]);
  assert(calls.some(([u, b]) => u.includes('editMessageText') && /SUCCESS/.test(b.text) && !b.reply_markup.inline_keyboard.length));
  await run(B, upd(999, 'wd:no:78')); assert.deepEqual(rpcLog.at(-1), ['fail_withdrawal', { wid: 78 }]);
  rpcErr = ['complete_withdrawal', 'NOT_PENDING']; calls.length = 0; await run(B, upd(999, 'wd:ok:77'));
  assert(calls.some(([u, b]) => u.includes('answerCallbackQuery') && /Already/.test(b.text)) && !calls.some(([u]) => u.includes('editMessageText')), 'idempotent'); rpcErr = null;
  // market
  [c, j] = await run(M, mk({ from: 'KRG', amount: 1000 })); assert.equal(c, 200); assert.equal(j.out, 2000); assert.equal(j.price, 2);
  assert(/app\.ston\.fi\/swap\?ft=EQCXY&tt=TON&fa=1000/.test(j.link));
  const su = calls.find(([u]) => u.includes('swap/simulate'))[0]; assert(/offer_units=1000000000000/.test(su));
  // pre-launch mode: no token configured
  delete process.env.JETTON_MASTER;
  assert.equal((await run(M, mk({ from: 'TON', amount: 1 })))[1].error, 'NOT_LISTED');
  assert.equal((await run(W, mk({ amount: 10000 })))[1].error, 'WITHDRAW_DISABLED');
  assert.equal(await require('../lib/ton').jettonBalance('0:aa'), 0);
  console.log('ALL API TESTS PASSED');
})().catch(e => { console.error(e); process.exit(1); });
