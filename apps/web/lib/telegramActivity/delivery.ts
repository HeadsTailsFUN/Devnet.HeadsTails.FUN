import { request } from "node:https";
import type { Connection } from "@solana/web3.js";
import type { SupabaseClient } from "@supabase/supabase-js";
import { DEVNET_GENESIS, DEVNET_PROGRAM_ID } from "@/lib/solana/devnetSafety";
import { prepareActivityRequest } from "./signing";

const MAX_RESPONSE_BYTES = 16_384;
const DEADLINE_MS = 38_000;
const BATCH_SIZE = 12;

type DeliveryState = "retry" | "accepted" | "zero_xp" | "duplicate" | "quarantined" | "identity_hold";
type Decision = {
  state: DeliveryState;
  http?: number;
  code?: string;
  zeroXpReason?: string;
  retrySeconds?: number;
  pause?: boolean;
};
type Lease = {
  event_id: string;
  lease_token: string;
  serialized_body: string;
  evidence_signatures: string[];
  evidence_slots: number[];
  attempts: number;
};
type Reply = { http: number; body: unknown; retryAfter?: string };
type Sender = (payload: ReturnType<typeof prepareActivityRequest>, eventId: string) => Promise<Reply>;

function codeOf(value: unknown): string | undefined {
  return typeof value === "string" && /^[a-z0-9_]{1,64}$/.test(value) ? value : undefined;
}

function retryDelay(attempts: number): number {
  return Math.min(3600, 15 * 2 ** Math.min(8, Math.max(0, attempts - 1)));
}

export function classifyActivityReply(reply: Reply, eventId: string, attempts: number, now = Date.now()): Decision {
  const body = reply.body as Record<string, unknown> | null;
  const { http } = reply;
  const code = codeOf(body?.code);
  if (http === 200 && body?.ok === true && body.event_id === eventId) {
    const zero = codeOf(body.zero_xp_reason);
    if (body.status === "duplicate" && body.duplicate === true) {
      return { state: "duplicate", http, zeroXpReason: zero };
    }
    if (body.status === "accepted" && body.duplicate === false && Array.isArray(body.awards)) {
      if (zero && body.awards.length === 0) return { state: "zero_xp", http, zeroXpReason: zero };
      if (!zero && body.awards.length > 0) return { state: "accepted", http };
    }
  }
  if (http === 401 || (http === 503 && code === "events_disabled")) {
    return { state: "retry", http, code: code ?? "authentication_failed", pause: true, retrySeconds: retryDelay(attempts) };
  }
  if (http === 403) return { state: "identity_hold", http, code: code ?? "identity_rejected" };
  if (http === 429 || http >= 500 || (http >= 200 && http < 300)) {
    const requested = typeof body?.retry_after === "number" && Number.isFinite(body.retry_after)
      ? Math.ceil(body.retry_after) : 0;
    const header = reply.retryAfter;
    const headerSeconds = header && /^\d+$/.test(header) ? Number(header)
      : header ? Math.ceil((Date.parse(header) - now) / 1000) : 0;
    return {
      state: "retry", http, code: code ?? "unverified_acknowledgment",
      retrySeconds: Math.min(86_400, Math.max(retryDelay(attempts), requested, Number.isFinite(headerSeconds) ? headerSeconds : 0)),
    };
  }
  return { state: "quarantined", http, code: code ?? "unexpected_receiver_response" };
}

function sendActivity(payload: ReturnType<typeof prepareActivityRequest>, eventId: string): Promise<Reply> {
  return new Promise((resolve, reject) => {
    const req = request(payload.url, {
      method: payload.method,
      headers: { ...payload.headers, "X-HeadsTails-Request-Id": eventId },
      signal: AbortSignal.timeout(4500),
    }, (res) => {
      const chunks: Buffer[] = [];
      let bytes = 0;
      res.on("data", (chunk: Buffer) => {
        bytes += chunk.length;
        if (bytes > MAX_RESPONSE_BYTES) res.destroy(new Error("Activity acknowledgment too large"));
        else chunks.push(chunk);
      });
      res.on("error", reject);
      res.on("end", () => {
        let body: unknown = null;
        try { body = JSON.parse(Buffer.concat(chunks).toString("utf8")); } catch { /* Classified as uncertain. */ }
        resolve({ http: res.statusCode ?? 502, body, retryAfter: res.headers["retry-after"] });
      });
    });
    req.on("error", reject);
    req.end(payload.body);
  });
}

async function chooseOutcome(
  db: SupabaseClient,
  connection: Pick<Connection, "getSignatureStatuses">,
  lease: Lease,
  secret: string,
  send: Sender,
): Promise<Decision> {
  try {
    const statuses = (await connection.getSignatureStatuses(lease.evidence_signatures, { searchTransactionHistory: true })).value;
    if (statuses.length !== lease.evidence_slots.length || statuses.some((status, index) =>
      status?.confirmationStatus !== "finalized" || status.err !== null || status.slot !== lease.evidence_slots[index])) {
      return { state: "retry", code: "settlement_finality_unverified", retrySeconds: retryDelay(lease.attempts) };
    }
    const { data, error } = await db.rpc("confirm_website_activity_event", { p_event: lease.event_id, p_lease: lease.lease_token });
    if (error) throw new Error("Authorization check unavailable");
    if (data !== true) return { state: "retry", code: "identity_or_delivery_gate_changed", retrySeconds: 60 };
    const prepared = prepareActivityRequest(lease.serialized_body, Math.floor(Date.now() / 1000).toString(), secret);
    return classifyActivityReply(await send(prepared, lease.event_id), lease.event_id, lease.attempts);
  } catch {
    return { state: "retry", code: "delivery_unconfirmed", retrySeconds: retryDelay(lease.attempts) };
  }
}

export async function deliverWebsiteActivity(
  db: SupabaseClient,
  connection: Pick<Connection, "getGenesisHash" | "getSignatureStatuses">,
  mint: string,
  secret: string,
  send: Sender = sendActivity,
): Promise<{ staged: number; processed: number }> {
  const until = Date.now() + DEADLINE_MS;
  if (secret.length < 32 || await connection.getGenesisHash() !== DEVNET_GENESIS) throw new Error("Activity sender unavailable");
  const stage = { p_program: DEVNET_PROGRAM_ID, p_mint: mint };
  const staged = await db.rpc("stage_website_activity_events", { ...stage, p_batch: 100 });
  if (staged.error || typeof staged.data !== "number") throw new Error("Activity staging unavailable");
  let processed = 0;
  for (; processed < BATCH_SIZE && Date.now() < until; processed++) {
    const claim = await db.rpc("claim_website_activity_event", stage);
    if (claim.error) throw new Error("Activity lease unavailable");
    const lease = (claim.data as Lease[] | null)?.[0];
    if (!lease) break;
    const decision = await chooseOutcome(db, connection, lease, secret, send);
    const result = await db.rpc("finish_website_activity_event", {
      p_event: lease.event_id, p_lease: lease.lease_token, p_state: decision.state,
      p_http: decision.http ?? null, p_code: decision.code ?? null, p_zero_xp: decision.zeroXpReason ?? null,
      p_retry_seconds: decision.retrySeconds ?? 0, p_pause: decision.pause ?? false,
    });
    if (result.error || result.data !== true) throw new Error("Activity receipt not recorded");
    if (decision.pause || decision.http === 429) { processed++; break; }
  }
  return { staged: staged.data, processed };
}
