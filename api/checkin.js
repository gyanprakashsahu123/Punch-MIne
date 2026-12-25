const { rpc, getState, route } = require('../lib/core');
module.exports = route(async ({ uid }) => ({ amount: await rpc('claim_checkin', { uid }), state: await getState(uid) }));
