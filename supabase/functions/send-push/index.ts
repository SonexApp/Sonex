// send-push (SNX-25, REQ-16)
//
// Called only by the database (enqueue_push via pg_net) with {kind, id} and
// the x-push-secret header. Loads the row with the service role, picks the
// recipient, skips blocked pairs, and sends an APNs alert to each of the
// recipient's device tokens. Tokens APNs reports as dead are deleted.
//
// Secrets (set with `supabase secrets set` or in the dashboard):
//   APNS_KEY_P8     contents of the .p8 auth key (including BEGIN/END lines)
//   APNS_KEY_ID     the key's 10-character ID
//   APNS_TEAM_ID    Apple Developer team ID
//   APNS_BUNDLE_ID  optional, defaults to com.IYA.Capstone.SonexTeamApp
// SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY are provided by the platform.

import { createClient } from "jsr:@supabase/supabase-js@2";

const supabase = createClient(
  Deno.env.get("SUPABASE_URL")!,
  Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
  { auth: { persistSession: false } },
);

const BUNDLE_ID = Deno.env.get("APNS_BUNDLE_ID") ?? "com.IYA.Capstone.SonexTeamApp";

type Push = { userId: string; title: string; body: string; threadId: string; data: Record<string, string> };

Deno.serve(async (req) => {
  if (req.method !== "POST") return new Response("method not allowed", { status: 405 });

  // 1. Only the database knows this secret.
  const { data: secret } = await supabase.rpc("push_webhook_secret");
  const given = req.headers.get("x-push-secret") ?? "";
  if (!secret || !timingSafeEqual(given, secret as string)) {
    return new Response("forbidden", { status: 403 });
  }

  let payload: { kind?: string; id?: string };
  try { payload = await req.json(); } catch { return new Response("bad request", { status: 400 }); }
  if (!payload.id || !/^[0-9a-f-]{36}$/.test(payload.id)) return new Response("bad request", { status: 400 });

  try {
    const push = payload.kind === "message" ? await messagePush(payload.id)
               : payload.kind === "rsvp"    ? await rsvpPush(payload.id)
               : null;
    if (!push) return json({ sent: 0, reason: "nothing to send" });
    const sent = await deliver(push);
    return json({ sent });
  } catch (e) {
    console.error("send-push failed", e);
    return json({ error: "internal" }, 500);
  }
});

// MARK: - Building notifications

async function messagePush(id: string): Promise<Push | null> {
  const { data: m } = await supabase.from("messages")
    .select("sender_id, reciever_id, exchange_id, body, is_system, created_at").eq("id", id).maybeSingle();
  if (!m || await blocked(m.sender_id, m.reciever_id)) return null;

  const sender = await username(m.sender_id);
  let text = (m.body ?? "").trim();
  if (m.is_system) {
    // A new offer's first message is written in the same transaction (same
    // created_at) and gets no push of its own (push_on_message), so include
    // it here: one notification per new offer.
    const { data: note } = await supabase.from("messages")
      .select("body").eq("exchange_id", m.exchange_id).eq("sender_id", m.sender_id)
      .eq("created_at", m.created_at).eq("is_system", false).limit(1).maybeSingle();
    const extra = (note?.body ?? "").trim();
    if (extra) text = `${text}\n“${extra}”`;
  }
  return {
    userId: m.reciever_id,
    // System messages are the offer changes: "Offered…", "Countered…", "Accepted!…"
    title: m.is_system ? `Exchange update from @${sender}` : `@${sender}`,
    body: truncate(text || "New message", 180),
    threadId: `exchange-${m.exchange_id}`,
    data: { type: "exchange", exchange_id: m.exchange_id },
  };
}

async function rsvpPush(id: string): Promise<Push | null> {
  const { data: r } = await supabase.from("event_rsvps")
    .select("user_id, status, event_id").eq("id", id).maybeSingle();
  if (!r) return null;
  const { data: post } = await supabase.from("discover_posts")
    .select("author_id, title, type").eq("id", r.event_id).maybeSingle();
  if (!post?.author_id || post.author_id === r.user_id) return null;
  if (await blocked(r.user_id, post.author_id)) return null;

  const who = await username(r.user_id);
  const what = post.title?.trim() || "your post";
  return {
    userId: post.author_id,
    title: "New RSVP",
    body: truncate(`@${who} is ${r.status === "going" ? "going to" : "interested in"} ${what}`, 180),
    threadId: `post-${r.event_id}`,
    data: { type: "post", post_id: r.event_id },
  };
}

async function username(userId: string): Promise<string> {
  const { data } = await supabase.from("users").select("username").eq("id", userId).maybeSingle();
  return data?.username ?? "someone";
}

async function blocked(a: string, b: string): Promise<boolean> {
  const { data } = await supabase.rpc("is_blocked_between", { p_a: a, p_b: b });
  return data === true;
}

// MARK: - APNs

async function deliver(push: Push): Promise<number> {
  const { data: tokens } = await supabase.from("device_tokens")
    .select("apns_token, environment").eq("user_id", push.userId);
  if (!tokens?.length) return 0;

  const jwt = await apnsJWT();
  const body = JSON.stringify({
    aps: { alert: { title: push.title, body: push.body }, sound: "default", "thread-id": push.threadId },
    ...push.data,
  });

  let sent = 0;
  for (const t of tokens) {
    const host = t.environment === "sandbox" ? "api.sandbox.push.apple.com" : "api.push.apple.com";
    const res = await fetch(`https://${host}/3/device/${t.apns_token}`, {
      method: "POST",
      headers: {
        authorization: `bearer ${jwt}`,
        "apns-topic": BUNDLE_ID,
        "apns-push-type": "alert",
        "apns-priority": "10",
        "content-type": "application/json",
      },
      body,
    });
    if (res.ok) { sent++; continue; }
    const reason = (await res.json().catch(() => ({}))).reason ?? res.status;
    if (res.status === 410 || reason === "BadDeviceToken" || reason === "Unregistered") {
      await supabase.from("device_tokens").delete().eq("apns_token", t.apns_token);
    } else {
      console.warn("APNs rejected push", reason);
    }
  }
  return sent;
}

// Provider token, reused for 50 minutes (APNs allows up to 60).
let cachedJWT: { token: string; at: number } | null = null;

async function apnsJWT(): Promise<string> {
  const now = Math.floor(Date.now() / 1000);
  if (cachedJWT && now - cachedJWT.at < 3000) return cachedJWT.token;

  const keyId = Deno.env.get("APNS_KEY_ID"), teamId = Deno.env.get("APNS_TEAM_ID");
  const p8 = Deno.env.get("APNS_KEY_P8");
  if (!keyId || !teamId || !p8) throw new Error("APNs secrets are not configured");

  const der = Uint8Array.from(atob(p8.replace(/-----[^-]+-----/g, "").replace(/\s+/g, "")), (c) => c.charCodeAt(0));
  const key = await crypto.subtle.importKey("pkcs8", der, { name: "ECDSA", namedCurve: "P-256" }, false, ["sign"]);
  const enc = (o: unknown) => b64url(new TextEncoder().encode(JSON.stringify(o)));
  const unsigned = `${enc({ alg: "ES256", kid: keyId })}.${enc({ iss: teamId, iat: now })}`;
  const sig = await crypto.subtle.sign({ name: "ECDSA", hash: "SHA-256" }, key, new TextEncoder().encode(unsigned));
  const token = `${unsigned}.${b64url(new Uint8Array(sig))}`;
  cachedJWT = { token, at: now };
  return token;
}

// MARK: - Helpers

function b64url(bytes: Uint8Array): string {
  return btoa(String.fromCharCode(...bytes)).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

function timingSafeEqual(a: string, b: string): boolean {
  if (a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return diff === 0;
}

function truncate(s: string, n: number): string {
  return s.length <= n ? s : s.slice(0, n - 1) + "…";
}

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), { status, headers: { "content-type": "application/json" } });
}
