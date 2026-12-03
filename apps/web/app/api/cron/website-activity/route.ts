import { timingSafeEqual } from "node:crypto";
import { NextResponse } from "next/server";
import { devnetEnvironmentAllowed } from "@/lib/solana/devnetSafety";
import { getServerConnection, getSupabaseAdmin } from "@/lib/solana/sponsorServer";
import { deliverWebsiteActivity } from "@/lib/telegramActivity/delivery";

export const runtime = "nodejs";
export const dynamic = "force-dynamic";
export const maxDuration = 60;

export async function GET(request: Request): Promise<NextResponse> {
  const secret = process.env.CRON_SECRET;
  const actual = Buffer.from(request.headers.get("authorization") ?? "");
  const expected = Buffer.from(secret ? "Bearer " + secret : "");
  if (!secret || actual.length !== expected.length || !timingSafeEqual(actual, expected)) {
    return NextResponse.json({ error: "unauthorized" }, { status: 401 });
  }
  if (process.env.HEADSTAILS_WEBSITE_ACTIVITY_ENABLED !== "yes") {
    return NextResponse.json({ status: "disabled" });
  }
  const signingSecret = process.env.HEADSTAILS_ECOSYSTEM_EVENTS_SECRET;
  if (!devnetEnvironmentAllowed(process.env) || !signingSecret?.trim() || signingSecret.length < 32) {
    return NextResponse.json({ error: "activity sender unavailable" }, { status: 503 });
  }
  const db = getSupabaseAdmin();
  const { connection } = getServerConnection();
  if (!db || !connection) return NextResponse.json({ error: "activity sender unavailable" }, { status: 503 });
  try {
    const result = await deliverWebsiteActivity(db, connection, process.env.NEXT_PUBLIC_HTS_TOKEN_MINT!, signingSecret);
    return NextResponse.json({ status: "checked", ...result });
  } catch {
    return NextResponse.json({ error: "activity delivery deferred" }, { status: 503 });
  }
}
