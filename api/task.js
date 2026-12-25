const { db, rpc, getState, isMember, refreshOnchain, tg, route } = require('../lib/core');
module.exports = route(async ({ uid, body }) => {
  const id = String(body.id || ''), { data: t } = await db().from('tasks').select('*').eq('id', id).eq('active', true).maybeSingle();
  if (!t) throw new Error('NO_TASK');
  const { data: p } = await db().from('profiles').select('telegram_id,first_name,wallet_address,mining_paid_at').eq('id', uid).single();
  if (t.kind === 'telegram') { // bot must be an admin of the channel/group
    if (!(await isMember(t.target, p.telegram_id))) throw new Error('NOT_VERIFIED');
  } else if (t.kind === 'wallet') {
    if (!p.wallet_address) throw new Error('NEED_WALLET');
  } else if (t.kind === 'name') { // current Telegram name must contain the tag (falls back to the name saved at last login)
    const c = await tg('getChat', { chat_id: p.telegram_id }).then(j => j.result).catch(() => null);
    const name = c ? `${c.first_name || ''} ${c.last_name || ''}` : p.first_name || '';
    if (!name.toLowerCase().includes(String(t.target).toLowerCase())) throw new Error('NAME_MISSING');
  } else if (t.kind === 'refs') { // verified = the friend paid the mining fee
    const { count } = await db().from('profiles').select('id', { count: 'exact', head: true }).eq('referred_by', uid).not('mining_paid_at', 'is', null);
    if ((count || 0) < Number(t.target)) throw new Error('NEED_MORE_FRIENDS');
  } else if (t.kind === 'level') { // level comes from the real on-chain holding, and needs the fee paid
    if (!p.mining_paid_at) throw new Error('NEED_FEE');
    if (!p.wallet_address) throw new Error('NEED_WALLET');
    await refreshOnchain(uid, 10);
    const { data: q } = await db().from('profiles').select('onchain_balance').eq('id', uid).single();
    const { data: lv } = await db().from('levels').select('level').lte('hold', q.onchain_balance).order('level', { ascending: false }).limit(1);
    if (!lv || !lv[0] || lv[0].level < Number(t.target)) throw new Error('LEVEL_TOO_LOW');
  } // kind 'link' is honor-based: there is no way to verify an external click
  return { reward: await rpc('claim_task', { uid, tid: id }), state: await getState(uid) };
});
