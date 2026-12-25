const { rpc, getState, route } = require('../lib/core');
module.exports = route(async ({ uid }) => ({ amount: await rpc('claim_mining', { uid }), state: await getState(uid) }));
