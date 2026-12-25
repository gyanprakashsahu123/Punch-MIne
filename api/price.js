/* PUNCH price card. Price, volume and liquidity come from DexScreener (falling back to GeckoTerminal); the chart comes from GeckoTerminal.
   Results are cached, and a failed lookup never breaks the card: the app shows the reason instead. */
const { route } = require('../lib/core');
const GT = 'https://api.geckoterminal.com/api/v2/networks/ton';
const TF = { '1d': ['minute', 30, 48], '7d': ['hour', 4, 42], '30d': ['hour', 12, 60], All: ['day', 1, 90] }; // [unit, aggregate, candles]
const cache = {};
async function get(url, tag) {
  const r = await fetch(url, { headers: { accept: 'application/json' } });
  if (!r.ok) { console.error(tag, r.status, url); throw new Error(tag + '_' + r.status); }
  return r.json();
}
async function cached(key, ttl, fn) {
  const c = cache[key];
  if (c && Date.now() - c.t < ttl) return c.v;
  try { const v = await fn(); cache[key] = { t: Date.now(), v }; return v; } catch (e) { if (c) return c.v; throw e; } // on failure keep the last data
}
async function viaDex(token) {
  const j = await get(`https://api.dexscreener.com/latest/dex/tokens/${token}`, 'DEX');
  const p = (j.pairs || []).filter(x => x.chainId === 'ton').sort((a, b) => ((b.liquidity && b.liquidity.usd) || 0) - ((a.liquidity && a.liquidity.usd) || 0))[0];
  if (!p || !Number(p.priceUsd)) return null;
  return { live: true, pool: p.pairAddress, price: Number(p.priceUsd), mcap: Number(p.marketCap || p.fdv) || null, vol: Number(p.volume && p.volume.h24) || 0, liq: Number(p.liquidity && p.liquidity.usd) || 0 };
}
async function viaGecko(token) {
  const j = await get(`${GT}/tokens/${token}`, 'GT'), a = j.data.attributes;
  let top = j.data.relationships && j.data.relationships.top_pools && j.data.relationships.top_pools.data[0], price = Number(a.price_usd);
  if (!top || !price) {
    const p = await get(`${GT}/tokens/${token}/pools?page=1`, 'GT'), pool = p.data && p.data[0];
    if (!pool) return null;
    top = { id: pool.id }; price = price || Number(pool.attributes.base_token_price_usd);
  }
  if (!price) return null;
  return { live: true, pool: String(top.id).replace(/^ton_/, ''), price, mcap: Number(a.market_cap_usd || a.fdv_usd) || null, vol: Number(a.volume_usd && a.volume_usd.h24) || 0, liq: Number(a.total_reserve_in_usd) || 0 };
}
async function getPrice(period) {
  const token = process.env.JETTON_MASTER, tf = TF[period] || TF['1d'];
  if (!token) return { live: false };
  const info = await cached('info', 20000, async () => {
    let r = null, err;
    try { r = await viaDex(token); } catch (e) { err = e; }
    if (!r) { try { r = await viaGecko(token); } catch (e) { err = err || e; } }
    if (!r && err) throw err;
    return r || { live: false };
  });
  if (!info.live) return { live: false };
  let series = [];
  try {
    series = await cached('ohlcv:' + period, 60000, async () => {
      const j = await get(`${GT}/pools/${info.pool}/ohlcv/${tf[0]}?aggregate=${tf[1]}&limit=${tf[2]}&currency=usd`, 'GT');
      return j.data.attributes.ohlcv_list.map(c => Number(c[4])).reverse(); // closes, oldest first
    });
  } catch (e) { /* no chart this time, the price still shows */ }
  return { live: true, price: info.price, mcap: info.mcap, vol: info.vol, liq: info.liq, series, dex: `https://app.ston.fi/swap?ft=TON&tt=${token}` };
}
module.exports = route(async ({ body }) => { try { return await getPrice(String(body.period || '1d')); } catch (e) { return { live: false, err: e.message }; } });
module.exports.getPrice = getPrice;
