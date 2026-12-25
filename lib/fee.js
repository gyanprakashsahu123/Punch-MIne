/* Finds a user's mining-fee payment among the latest transfers into FEE_WALLET (TON Center v3). */
const FEE = 75000000n; // 0.075 TON in nanotons
async function findPayment(comment, min = FEE) {
  const u = new URL('/api/v3/transactions', process.env.TON_API_BASE || 'https://toncenter.com');
  u.searchParams.set('account', process.env.FEE_WALLET); u.searchParams.set('limit', '256'); u.searchParams.set('sort', 'desc');
  const r = await fetch(u, { headers: process.env.TONCENTER_API_KEY ? { 'X-API-Key': process.env.TONCENTER_API_KEY } : {} });
  if (!r.ok) throw new Error('CHAIN_UNAVAILABLE');
  const t = ((await r.json()).transactions || []).find(t => { const m = t.in_msg;
    return m && m.source && !(m.bounce && t.description && t.description.aborted) && m.message_content?.decoded?.comment === comment && BigInt(m.value || 0) >= min; });
  return t ? t.hash : null;
}
module.exports = { findFee: c => findPayment(c), findPayment, FEE };
