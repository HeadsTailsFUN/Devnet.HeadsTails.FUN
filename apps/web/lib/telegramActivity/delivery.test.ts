import assert from "node:assert/strict";
import { createHmac } from "node:crypto";
import { test } from "node:test";
import type { Connection } from "@solana/web3.js";
import type { SupabaseClient } from "@supabase/supabase-js";
import { DEVNET_GENESIS } from "@/lib/solana/devnetSafety";
import { classifyActivityReply, deliverWebsiteActivity } from "./delivery";

const eventId = "fixture_game_0001";
const body = '{"version":"1", "event_id":"fixture_game_0001"}';
const secret = "synthetic-test-secret-operates-only-in-memory";
const lease = {
  event_id: eventId, lease_token: "synthetic-lease", serialized_body: body,
  evidence_signatures: ["synthetic-settlement"], evidence_slots: [42], attempts: 1,
};

test("classifies exact durable acknowledgments, zero XP, and duplicates without counting awards", () => {
  const good = { ok: true, status: "accepted", event_id: eventId, duplicate: false, awards: [{ role: "member", xp: 2 }] };
  assert.equal(classifyActivityReply({ http: 200, body: good }, eventId, 1).state, "accepted");
  const zero = { ...good, awards: [], zero_xp_reason: "cap_reached" };
  assert.equal(classifyActivityReply({ http: 200, body: zero }, eventId, 1).state, "zero_xp");
  assert.equal(classifyActivityReply({ http: 200, body: { ...zero, status: "duplicate", duplicate: true } }, eventId, 1).state, "duplicate");
  assert.equal(classifyActivityReply({ http: 200, body: { ...good, event_id: "wrong-id" } }, eventId, 1).state, "retry");
  assert.equal(classifyActivityReply({ http: 204, body: null }, eventId, 1).state, "retry");
});

test("duration, disabled, conflicts and invalid identities are distinguished", () => {
  assert.equal(classifyActivityReply({ http: 429, body: { code: "rate_limited", retry_after: 29 } }, eventId, 1).retrySeconds, 29);
  assert.equal(classifyActivityReply({ http: 429, body: null, retryAfter: "60" }, eventId, 1).retrySeconds, 60);
  assert.equal(classifyActivityReply({ http: 503, body: { code: "events_disabled" } }, eventId, 1).pause, true);
  assert.equal(classifyActivityReply({ http: 401, body: { code: "invalid_signature" } }, eventId, 1).pause, true);
  assert.equal(classifyActivityReply({ http: 409, body: { code: "activity_conflict" } }, eventId, 1).state, "quarantined");
  assert.equal(classifyActivityReply({ http: 403, body: { code: "identity_outside_link" } }, eventId, 1).state, "identity_hold");
});

function fixture(finalized = true, genesis = DEVNET_GENESIS, identityCurrent = true) {
  const receipts: Record<string, unknown>[] = [];
  const calls: string[] = [];
  let claimed = false;
  const db = {
    async rpc(name: string, args: Record<string, unknown>) {
      calls.push(name);
      if (name === "stage_website_activity_events") return { data: 1 };
      if (name === "claim_website_activity_event") {
        if (claimed) return { data: [] };
        claimed = true;
        return { data: [lease] };
      }
      if (name === "confirm_website_activity_event") return { data: identityCurrent };
      assert.equal(name, "finish_website_activity_event");
      receipts.push(args);
      return { data: true };
    },
  } as unknown as SupabaseClient;
  const connection = {
    getGenesisHash: async () => genesis,
    getSignatureStatuses: async () => ({
      context: { slot: 43 }, value: [{ slot: 42, confirmations: null, err: null, confirmationStatus: finalized ? "finalized" : "confirmed" }],
    }),
  } satisfies Pick<Connection, "getGenesisHash" | "getSignatureStatuses">;
  return { db, connection, receipts, calls };
}

test("restart retries identical bytes with fresh HMAC after an ambiguous response", async (t) => {
  t.mock.timers.enable({ apis: ["Date"], now: 1796299200000 });
  const first = fixture();
  let firstSignature = "";
  await deliverWebsiteActivity(first.db, first.connection, "fixture-mint", secret, async payload => {
    assert.equal(payload.body.toString("utf8"), body);
    firstSignature = payload.headers["X-HeadsTails-Signature"];
    throw new Error("ambiguous transport");
  });
  assert.equal(first.receipts[0].p_state, "retry");
  t.mock.timers.tick(20_000);
  const restarted = fixture();
  await deliverWebsiteActivity(restarted.db, restarted.connection, "fixture-mint", secret, async (payload, id) => {
    assert.equal(id, eventId);
    assert.deepEqual(payload.body, Buffer.from(body));
    const timestamp = payload.headers["X-HeadsTails-Timestamp"];
    const expected = createHmac("sha256", secret).update(timestamp + ".").update(payload.body).digest("hex");
    const reencoded = createHmac("sha256", secret).update(timestamp + ".").update(JSON.stringify(JSON.parse(body))).digest("hex");
    assert.equal(payload.headers["X-HeadsTails-Signature"], "v1=" + expected);
    assert.notEqual(expected, reencoded);
    assert.notEqual(payload.headers["X-HeadsTails-Signature"], firstSignature);
    return { http: 200, body: { ok: true, status: "duplicate", duplicate: true, event_id: id } };
  });
  assert.equal(restarted.receipts[0].p_state, "duplicate");
});

test("non-finalized evidence or changed identity prevents outbound delivery", async () => {
  for (const check of [fixture(false), fixture(true, DEVNET_GENESIS, false)]) {
    const send = async () => { assert.fail("Cannot submit an unchecked event"); };
    await deliverWebsiteActivity(check.db, check.connection, "fixture-mint", secret, send);
    assert.equal(check.receipts[0].p_state, "retry");
    assert.notEqual(check.receipts[0].p_code, "delivery_unconfirmed");
  }
  const wrong = fixture(true, "wrong-genesis");
  await assert.rejects(deliverWebsiteActivity(wrong.db, wrong.connection, "fixture-mint", secret));
  assert.deepEqual(wrong.calls, []);
});
