'use strict';
// Load the resolved binary directly. Requiring the package facade would submit
// recursively to another process pool instead of running the synchronous body.
const addon = require(process.argv[2]);
let busy = false;
process.on('disconnect', () => process.exit(0));
process.on('message', message => {
  if (busy || !message || !Number.isSafeInteger(message.id) || typeof message.name !== 'string' || !Array.isArray(message.args)) process.exit(2);
  busy = true;
  let result;
  try {
    if (typeof addon['__napi_mbt_snapshot_' + message.name] !== 'function') throw new TypeError('Unregistered worker task');
    result = { id: message.id, ok: true, value: addon[message.name](...message.args) };
  } catch (error) {
    let name = 'Error', text = 'Worker task failed', stack, code, data;
    try {
      name = String(error.name || name); text = String(error.message || error);
      stack = typeof error.stack === 'string' ? error.stack : undefined;
      code = typeof error.code === 'string' || typeof error.code === 'number' ? error.code : undefined;
      if (error && typeof error === 'object' && error.data !== undefined) data = error.data;
    } catch (_) { /* hostile thrown values are still reported */ }
    result = { id: message.id, ok: false, error: { name, message: text, stack, code, data } };
  }
  busy = false;
  try {
    process.send(result, error => { if (error) process.exit(3); });
  } catch (_) {
    if (result && result.error && result.error.data !== undefined) {
      result.error.data = undefined;
      process.send(result, error => { if (error) process.exit(3); });
    } else {
      process.exit(3);
    }
  }
});
process.send({ ready: true });
