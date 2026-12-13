'use strict';
const assert = require('node:assert/strict');
const path = require('node:path');
const addon = require(path.resolve(process.argv[2]));

async function main() {
  // Constants & Namespaces
  assert.equal(addon.API_VERSION, 7);
  assert.equal(addon.math.MAX_LIMIT, 100);

  // camelCase struct + js_name + batch define
  assert.deepEqual(
    addon.echoConfig({ maxRetries: 3, customKey: 'abc' }),
    { maxRetries: 3, customKey: 'abc' }
  );

  // Flat named-payload enum + custom tag + rename_all
  assert.deepEqual(addon.echoAction({ type: 'Idle' }), { type: 'Idle' });
  assert.deepEqual(
    addon.echoAction({ type: 'MoveTo', targetX: 10, targetY: -4 }),
    { type: 'MoveTo', targetX: 10, targetY: -4 }
  );

  // number_enum
  assert.equal(addon.echoLevel(0), 0);
  assert.equal(addon.echoLevel(1), 1);
  assert.throws(() => addon.echoLevel(99), { code: 'ERR_NAPI_ENUM_TAG' });

  // CST callback returning type ending in 'raise' (Appraise)
  assert.deepEqual(addon.runAppraise(() => ({ score: 99 })), { score: 99 });

  // suberror structured error + isMathErr guard + @napi result
  assert.equal(addon.math.checkedDiv(10, 2), 5);
  let caught = null;
  try {
    addon.math.checkedDiv(200, 2);
  } catch (err) {
    caught = err;
  }
  assert.ok(caught instanceof Error);
  assert.equal(addon.isMathErr(caught), true);
  assert.equal(addon.isMathErr(new Error('other')), false);
  assert.equal(caught.code, 'MathErr::Overflow');
  assert.deepEqual(caught.data, { tag: 'Overflow', limit: 100 });

  assert.deepEqual(addon.math.safeDiv(10, 2), { ok: true, value: 5 });
  assert.deepEqual(addon.math.safeDiv(10, 0), { ok: false, error: { tag: 'DivZero' } });
  assert.deepEqual(addon.math.safeDiv(200, 2), { ok: false, error: { tag: 'Overflow', limit: 100 } });

  // Single-constructor suberror (0-arg)
  let emptyErr = null;
  try {
    addon.failEmpty();
  } catch (err) {
    emptyErr = err;
  }
  assert.ok(emptyErr instanceof Error);
  assert.equal(addon.isEmptyErr(emptyErr), true);
  assert.equal(emptyErr.code, 'EmptyErr::EmptyErr');
  assert.deepEqual(emptyErr.data, { tag: 'EmptyErr' });

  // Factory-only class, bare self, Self, @napi finalize, Symbol.dispose
  assert.throws(() => new addon.Handle(), err => err instanceof TypeError && err.code === 'ERR_NAPI_CONSTRUCTOR');
  const beforeFin = addon.getFinalizedCount();
  {
    const h = addon.Handle.fromSeed(10);
    assert.equal(h.bumpBy(5), 15);
    const cloned = h.cloneHandle();
    assert.equal(cloned.bumpBy(1), 16);
    h[Symbol.dispose]();
    // Repeated dispose must not double-finalize
    h.dispose();
    assert.equal(addon.getFinalizedCount(), beforeFin + 1);
    cloned.dispose();
    assert.equal(addon.getFinalizedCount(), beforeFin + 2);
  }

  // TypedArray direct write + indexing + iter
  const bumped = addon.bumpI16(new Int16Array([1, 2, -3]));
  assert.ok(bumped instanceof Int16Array);
  assert.deepEqual([...bumped], [12, 3, -2]);
  assert.equal(addon.sumU8(new Uint8Array([10, 20, 30])), 60);

  // BufferView multi-byte LE load/store + blit_to_bytes
  const buf = Buffer.alloc(12);
  buf.writeInt32LE(42, 0);
  buf.writeDoubleLE(3.5, 4);
  const [readI32, readF64, slice] = addon.mutateBufferView(buf);
  assert.equal(readI32, 42);
  assert.equal(readF64, 3.5);
  assert.equal(buf.readUInt32LE(0), 47);
  assert.equal(buf.readDoubleLE(4), 7.0);
  assert.equal(slice.readUInt32LE(0), 47);

  // NapiSet::contains + iter
  assert.deepEqual(addon.setHasAndSum(new Set([2, 4, 6]), 4), [true, 12]);
  assert.deepEqual(addon.setHasAndSum(new Set([2, 4, 6]), 5), [false, 12]);

  // Closure & Iterator Symbol.dispose
  const adder = addon.makeAdder(5);
  assert.equal(adder(7), 12);
  assert.equal(typeof adder[Symbol.dispose], 'function');
  adder[Symbol.dispose]();
  assert.throws(() => adder(1), { code: 'ERR_NAPI_DISPOSED' });

  const iter = addon.countIter(3);
  assert.equal(typeof iter[Symbol.dispose], 'function');
  assert.deepEqual(iter.next(), { done: false, value: 0 });
  iter[Symbol.dispose]();
  assert.deepEqual(iter.next(), { done: true });

  // Decoded NapiTypedThreadsafeFunction
  const decoded = await new Promise(resolve => {
    addon.fireDecodedTsfn(payload => resolve(payload), 12345);
  });
  assert.deepEqual(decoded, { decoded: 12345 });

  console.log('All optimization features passed at runtime!');
}

main().catch(err => {
  console.error(err);
  process.exitCode = 1;
});
