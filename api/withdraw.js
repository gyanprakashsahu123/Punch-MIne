const { db, rpc, getState, refreshOnchain, env, route } = require('../lib/core');
const { finishCheck, notify } = require('../lib/withdrawals');
module.exports = route(async ({ uid, body }) => {
  if (body.action === 'check') {
    const { data, error } = await db().from('withdrawals').select('id').eq('user_id', uid).eq('status', 'Checking');
    if (error) throw new Error(error.message);
    for (const w of data) await finishCheck(w.id);
    return { state: await getState(uid) };
  }
  if (!process.env.JETTON_MASTER) throw new Error('WITHDRAW_DISABLED');
  env('ADMIN_GROUP_ID'); // fail before touching the balance if the group is not configured
  const amt = Number(body.amount); if (!(amt > 0) || !isFinite(amt)) throw new Error('BAD_AMOUNT');
  await refreshOnchain(uid, 0, true);
  const id = await rpc('request_withdrawal', { uid, amt }); // holding was just re-read from the chain
  await notify(id);
  return { id, state: await getState(uid) };
});
