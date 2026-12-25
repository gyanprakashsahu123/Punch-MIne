const { db, rpc, tg, env, refreshOnchain } = require('./core');
const { friendly } = require('./ton');
const fmt = n => Math.round(Number(n)).toLocaleString('en-US');

async function load(wid) {
  const { data: w, error } = await db().from('withdrawals').select('*').eq('id', wid).single();
  if (error) throw new Error(error.message);
  return w;
}
async function holding(w) {
  await refreshOnchain(w.user_id, 0, true);
  const { data: p, error } = await db().from('profiles').select('telegram_id,username,first_name,wallet_address,onchain_balance').eq('id', w.user_id).single();
  if (error) throw new Error(error.message);
  const { data: c } = await db().from('config').select('value').eq('key', 'withdraw_hold_pct').single();
  // the same wallet must still be linked and hold enough
  return { p, ok: p.wallet_address === w.address && Number(p.onchain_balance) >= Number(w.amount) * Number(c.value) / 100 };
}
/* Runs the second check once the 60 s are over, then notifies the admin group. */
async function finishCheck(wid) {
  const w = await load(wid);
  if (w.status !== 'Checking' || Date.parse(w.check_after) > Date.now()) return;
  const { p, ok } = await holding(w);
  if (!(await rpc('finish_check', { wid, passed: ok })) || !ok) return;
  await notify(wid);
}
/* Sends the request to the admin group; if that fails the user is refunded. */
async function notify(wid) {
  const w = await load(wid);
  const { data: p, error } = await db().from('profiles').select('telegram_id,username,first_name,onchain_balance').eq('id', w.user_id).single();
  if (error) throw new Error(error.message);
  const text = `💸 Withdrawal request #${wid}\n\nUser: ${p.username ? '@' + p.username : p.first_name} (ID ${p.telegram_id})\nAmount: ${fmt(w.amount)} PUNCH\nWallet: ${friendly(w.address)}\nOn-chain holding: ${fmt(p.onchain_balance)} PUNCH\n\nTap "I'll pay" BEFORE sending any tokens.`;
  try {
    await tg('sendMessage', { chat_id: Number(env('ADMIN_GROUP_ID')), text, reply_markup: { inline_keyboard: [[{ text: "🙋 I'll pay", callback_data: `wd:pay:${wid}` }, { text: '❌ Reject', callback_data: `wd:no:${wid}` }]] } });
  } catch (e) { await rpc('fail_withdrawal', { wid }); console.error('admin group message failed, refunded', wid); throw new Error('ADMIN_UNREACHABLE'); }
}
module.exports = { load, holding, finishCheck, notify, fmt };
