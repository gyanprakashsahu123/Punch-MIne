const { beginCell } = require('@ton/core');
const { findFee, FEE } = require('../lib/fee');
const { db, env, rpc, makePayload, checkPayload, getState, refreshOnchain, route } = require('../lib/core');
const { proofOrThrow, jettonBalance } = require('../lib/ton');
module.exports = route(async ({ uid, body }) => {
  switch (body.action) {
    case 'fee': case 'verify_fee': {
      const { data: p, error } = await db().from('profiles').select('telegram_id,wallet_address,mining_paid_at').eq('id', uid).single();
      if (error) throw new Error(error.message);
      if (!p.wallet_address) throw new Error('WALLET_REQUIRED');
      if (p.mining_paid_at) return { paid: true, state: await getState(uid) };
      if (!process.env.FEE_WALLET) throw new Error('FEE_NOT_CONFIGURED');
      const comment = 'PUNCH-' + p.telegram_id, hash = await findFee(comment);
      if (hash) await rpc('confirm_fee', { uid, hash });
      if (hash || body.action === 'verify_fee') return { paid: !!hash, state: await getState(uid) };
      return { address: process.env.FEE_WALLET, amount: String(FEE), payload: beginCell().storeUint(0, 32).storeStringTail(comment).endCell().toBoc().toString('base64') };
    }
    case 'payload': return { payload: makePayload(uid) };
    case 'connect': {
      const { account, proof } = body;
      if (!account || !proof) throw new Error('PROOF_BAD_FORMAT');
      if (!checkPayload(uid, proof.payload)) throw new Error('PROOF_PAYLOAD_EXPIRED'); // challenge older than 10 min, or not issued to this user
      const addr = proofOrThrow({ account, proof }, env('APP_DOMAIN'));
      await rpc('set_wallet', { uid, addr, bal: await jettonBalance(addr) });
      return { state: await getState(uid) };
    }
    case 'refresh': await refreshOnchain(uid, 30, true); return { state: await getState(uid) };
    case 'disconnect': await rpc('clear_wallet', { uid }); return { state: await getState(uid) };
    default: throw new Error('BAD_ACTION');
  }
});
