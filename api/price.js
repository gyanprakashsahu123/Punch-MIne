/* Price, volume and chart for the PUNCH token from GeckoTerminal (free, no key). Results are cached so many users cost few requests. */
const { route } = require('../lib/core');
const G = 'https://api.geckoterminal.com/api/v2/networks/ton';
const TF = { '1d': ['minute', 30, 48], '7d': ['hour', 4, 42], '30d': ['hour', 12, 60], All: ['day', 1, 90] }; // [unit, aggregate, candles]
const cache = {};
async function get(url) {
  const r = await fetch(url, { headers: { accept: 'application/json' } });
  if (!r.ok) { console.error('GeckoTerminal', r.status, url); throw new Error('PRICE_UNAVAILABLE'); }
  return r.json();
}
async function cached(key, ttl, fn) {
  const c = cache[key];
  if (c && Date.now() - c.t < ttl) return c.v;
  try { const v = await fn(); cache[key] = { t: Date.now(), v }; return v; } catch (e) { if (c) return c.v; throw e; } // on failure keep showing the last data
}
async function getPrice(period) {
  const token = process.env.JETTON_MASTER, tf = TF[period] || TF['1d'];
  if (!token) return { live: false };
  const info = await cached('info', 30000, async () => {
    const j = await get(`${G}/tokens/${token}`), a = j.data.attributes;
    let top = j.data.relationships && j.data.relationships.top_pools && j.data.relationships.top_pools.data[0], price = Number(a.price_usd);
    if (!top || !price) { // fall back to the pool list of the token
      const p = await get(`${G}/tokens/${token}/pools?page=1`), pool = p.data && p.data[0];
      if (!pool) return { live: false };
      top = { id: pool.id }; price = price || Number(pool.attributes.base_token_price_usd);
    }
    if (!price) return { live: false };
    return { live: true, pool: String(top.id).replace(/^ton_/, ''), price, mcap: Number(a.market_cap_usd || a.fdv_usd) || null, vol: Number(a.volume_usd && a.volume_usd.h24) || 0, liq: Number(a.total_reserve_in_usd) || 0 };
  });
  if (!info.live) return { live: false };
  const series = await cached('ohlcv:' + period, 60000, async () => {
    const j = await get(`${G}/pools/${info.pool}/ohlcv/${tf[0]}?aggregate=${tf[1]}&limit=${tf[2]}&currency=usd`);
    return j.data.attributes.ohlcv_list.map(c => Number(c[4])).reverse(); // closes, oldest first
  });
  return { live: true, price: info.price, mcap: info.mcap, vol: info.vol, liq: info.liq, series, dex: `https://app.ston.fi/swap?ft=TON&tt=${token}` };
}
module.exports = route(async ({ body }) => getPrice(String(body.period || '1d')));
module.exports.getPrice = getPrice;
