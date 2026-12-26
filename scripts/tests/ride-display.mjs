import assert from "node:assert/strict";
import { rideDisplay } from "../../Platforms/web/session.js";

class ScreenLock extends EventTarget {
  released = false;
  async release() {
    this.released = true;
    this.dispatchEvent(new Event("release"));
  }
}

const requests = [];
const keepAwake = rideDisplay({
  request(type) {
    assert.equal(type, "screen");
    const pending = Promise.withResolvers();
    requests.push(pending);
    return pending.promise;
  }
});

// Duplicate updates while acquiring and after success keep just one lock.
const starting = keepAwake(true);
await keepAwake(true);
const first = new ScreenLock();
requests[0].resolve(first);
await starting;
await keepAwake(true);
assert.equal(requests.length, 1);
await keepAwake(false);
assert.ok(first.released);

// A tab can hide and return before the first request resolves.
const leaving = keepAwake(true);
const hidden = keepAwake(false);
const returning = keepAwake(true);
const stale = new ScreenLock(), live = new ScreenLock();
requests[2].resolve(live);
requests[1].resolve(stale);
await Promise.all([leaving, hidden, returning]);
assert.ok(stale.released);
assert.ok(!live.released);
await keepAwake(true);
assert.equal(requests.length, 3);

// Browser revocation and denial must allow a future attempt.
await live.release();
const denied = keepAwake(true);
requests[3].reject(new Error("Low battery"));
await denied;
const retry = keepAwake(true);
const last = new ScreenLock();
requests[4].resolve(last);
await retry;
await keepAwake(false);
assert.ok(last.released);
await rideDisplay(undefined)(true);
