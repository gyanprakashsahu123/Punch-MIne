const { beginCell } = require('@ton/core');
const { db, rpc, getState, route } = require('../lib/core');
const { findPayment } = require('../lib/fee');
const nano = p => BigInt(Math.round(Number(p) * 1e9));
module.exports = route(async ({ uid, body }) => {
  if (!process.env.FEE_WALLET) throw new Error('FEE_NOT_CONFIGURED');
  if (body.action === 'order') {
    const { data: p } = await db().from('profiles').select('wallet_address,mining_paid_at').eq('id', uid).single();
    if (!p.wallet_address) throw new Error('WALLET_REQUIRED');
    if (!p.mining_paid_at) throw new Error('NEED_FEE');
    const { data: m } = await db().from('miners').select('id,price').eq('id', String(body.miner)).maybeSingle();
    if (!m) throw new Error('NO_MINER');
    const { data: o, error } = await db().from('miner_orders').insert({ user_id: uid, miner: m.id }).select('id').single();
    if (error) throw new Error(error.message);
    const comment = 'M' + o.id.replace(/-/g, '');
    return { order: o.id, address: process.env.FEE_WALLET, amount: String(nano(m.price)), payload: beginCell().storeUint(0, 32).storeStringTail(comment).endCell().toBoc().toString('base64') };
  }
  if (body.action === 'verify') { // the payment is confirmed on the blockchain, never by the phone
    const { data: o } = await db().from('miner_orders').select('id,miner,user_id,status').eq('id', String(body.order)).maybeSingle();
    if (!o || o.user_id !== uid) throw new Error('NO_ORDER');
    let paid = o.status === 'paid';
    if (!paid) {
      const { data: m } = await db().from('miners').select('price').eq('id', o.miner).single();
      const hash = await findPayment('M' + o.id.replace(/-/g, ''), nano(m.price));
      if (hash) { await rpc('confirm_order', { oid: o.id, hash }); paid = true; }
    }
    return { paid, state: await getState(uid) };
  }
  throw new Error('BAD_ACTION');
});
