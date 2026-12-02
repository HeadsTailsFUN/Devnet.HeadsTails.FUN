import { createHmac } from "node:crypto";
import { validateHeaderValue } from "node:http";

export const ACTIVITY_EVENT_ENDPOINT = "https://headstails-runtime.vercel.app/api/ecosystem/events";
export const MAX_ACTIVITY_BODY_BYTES = 16_384;

/**
 * Build one HTTP attempt from the immutable serialized body. The receiver
 * adapter supplies its exact timestamp representation on each attempt.
 */
export function prepareActivityRequest(serializedBody: string, timestamp: string, secret: string) {
  if (secret.length < 32 || !secret.trim()) throw new Error("Activity signing secret is unavailable");
  if (!timestamp || timestamp.trim() !== timestamp) throw new Error("Invalid activity authentication timestamp");
  validateHeaderValue("X-HeadsTails-Timestamp", timestamp);

  const body = Buffer.from(serializedBody, "utf8");
  if (body.length === 0 || body.length > MAX_ACTIVITY_BODY_BYTES) {
    throw new Error("Activity body is outside the receiver's size limit");
  }
  const signature = createHmac("sha256", secret).update(timestamp + ".", "utf8").update(body).digest("hex");
  return {
    url: ACTIVITY_EVENT_ENDPOINT,
    method: "POST" as const,
    headers: {
      "Content-Type": "application/json",
      "Content-Length": body.length.toString(),
      "X-HeadsTails-Key-Id": "v1",
      "X-HeadsTails-Timestamp": timestamp,
      "X-HeadsTails-Signature": "v1=" + signature,
    },
    body,
  };
}
