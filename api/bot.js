// Telegram webhook: withdrawal buttons, only in ADMIN_GROUP_ID and only for ADMIN_IDS.
const { env, rpc, tg } = require('../lib/core');
const { friendly } = require('../lib/ton');
const { load, holding, fmt } = require('../lib/withdrawals');
const { toUser, welcome } = require('../lib/notify');
const ERRORS = { NOT_PENDING: 'Already processed', CLAIMED_BY_OTHER: 'Another admin is handling this', ALREADY_YOURS: 'You already claimed this', CLAIM_FIRST: 'Tap "I\'ll pay" first' };
module.exports = async (req, res) => {
  try {
    if (req.method !== 'POST') return res.status(405).end();
    if (req.headers['x-telegram-bot-api-secret-token'] !== env('TG_WEBHOOK_SECRET')) return res.status(401).end();
    const msg = (req.body || {}).message; // /start in a private chat -> welcome message
    if (msg && msg.chat && msg.chat.type === 'private' && /^\/start/.test(msg.text || '')) await welcome(msg.chat.id);
    const q = (req.body || {}).callback_query, group = Number(env('ADMIN_GROUP_ID'));
    const admins = env('ADMIN_IDS').split(',').map(s => Number(s.trim()));
    const m = q && q.message && q.message.chat.id === group && /^wd:(pay|ok|no):(\d+)$/.exec(q.data || '');
    if (m) {
      const answer = text => tg('answerCallbackQuery', { callback_query_id: q.id, text });
      if (!admins.includes(q.from.id)) await answer('You are not allowed to do this');
      else {
        const act = m[1], wid = Number(m[2]), who = q.from.username ? '@' + q.from.username : q.from.first_name;
        try {
          await rpc('admin_withdrawal', { wid, admin: q.from.id, act });
          await answer('Done');
          let note, keys = [];
          const w = await load(wid);
          if (act === 'pay') {
            note = `🙋 ${who} is paying this.`;
            try { if (!(await holding(w)).ok) note += '\n⚠️ WARNING: user no longer holds 25% or changed wallet. Do not send; consider Reject.'; }
            catch (e) { note += '\n⚠️ Could not re-check the holding.'; }
            keys = [[{ text: '✅ Success', callback_data: `wd:ok:${wid}` }, { text: '❌ Reject', callback_data: `wd:no:${wid}` }]];
          } else if (act === 'ok') {
            note = `✅ Paid, marked by ${who}`;
            const a = friendly(w.address);
            try { await tg('sendMessage', { chat_id: process.env.PAYOUT_CHANNEL || '@punch_withdrawals', text: `✅ Withdrawal paid\nAmount: ${fmt(w.amount)} PUNCH\nWallet: ${a.slice(0, 4)}…${a.slice(-4)}` }); }
            catch (e) { note += '\n⚠️ Payout channel post failed.'; }
            await toUser(w.user_id, `✅ Your withdrawal of ${fmt(w.amount)} PUNCH has been paid to your wallet.`);
          } else { note = `❌ Rejected and refunded by ${who}`; await toUser(w.user_id, `❌ Your withdrawal of ${fmt(w.amount)} PUNCH was rejected. The amount is back in your app balance.`); }
          await tg('editMessageText', { chat_id: group, message_id: q.message.message_id, text: q.message.text + '\n\n' + note, reply_markup: { inline_keyboard: keys } });
        } catch (e) { if (!ERRORS[e.message]) throw e; await answer(ERRORS[e.message]); }
      }
    }
  } catch (e) { console.error(e); }
  res.status(200).json({ ok: true });
};
