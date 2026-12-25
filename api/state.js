const { getState, refreshOnchain, route } = require('../lib/core');
module.exports = route(async ({ uid }) => { return { state: await getState(uid) }; });
