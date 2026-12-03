import assert from "node:assert/strict";
import { createHmac } from "node:crypto";
import { test } from "node:test";
import { MAX_ACTIVITY_BODY_BYTES, prepareActivityRequest } from "./signing";

const secret = "local-fixture-secret-that-never-leaves-test";

test("each attempt signs the original UTF-8 bytes, including formatting and non-ASCII", () => {
  const original = '{\n  "event_id":"fixture", "text":"تست 🪙"\n}';
  const first = prepareActivityRequest(original, "1796299200", secret);
  const retry = prepareActivityRequest(original, "1796299220", secret);
  assert.deepEqual(first.body, Buffer.from(original));
  assert.deepEqual(retry.body, first.body);
  assert.equal(first.headers["Content-Length"], String(Buffer.byteLength(original)));
  assert.equal(first.headers["X-HeadsTails-Key-Id"], "v1");
  const reference = createHmac("sha256", secret).update("1796299200." + original).digest("hex");
  assert.equal(first.headers["X-HeadsTails-Signature"], "v1=" + reference);
  assert.notEqual(retry.headers["X-HeadsTails-Signature"], first.headers["X-HeadsTails-Signature"]);
});

test("rejects byte overflow, missing credentials, and invalid header values", () => {
  const max = "ژ".repeat(MAX_ACTIVITY_BODY_BYTES / 2);
  assert.equal(prepareActivityRequest(max, "1796299200", secret).body.length, MAX_ACTIVITY_BODY_BYTES);
  assert.throws(() => prepareActivityRequest(max + "ژ", "1796299200", secret), /size limit/);
  assert.throws(() => prepareActivityRequest("{}", "1796299200", "short"), /secret/);
  assert.throws(() => prepareActivityRequest("{}", "x\r\nInjected: x", secret));
});
