const { getState, refreshOnchain, route } = require('../lib/core');
module.exports = route(async ({ uid }) => { await refreshOnchain(uid, 300); return { state: await getState(uid) }; });
