// delete-account (SNX-31, REQ-03, App Review 5.1.1(v))
//
// Deletes the signed-in user's account and everything they own:
//   1. database rows        — delete_account_data(auth id)  (see migration)
//   2. Storage              — album-covers/<auth id>/…
//   3. the auth user itself
// The caller is identified only by their JWT; no user id is accepted from
// the request body.

import { createClient } from "jsr:@supabase/supabase-js@2";

const admin = createClient(
  Deno.env.get("SUPABASE_URL")!,
  Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
  { auth: { persistSession: false } },
);

const BUCKET = "album-covers";

Deno.serve(async (req) => {
  if (req.method !== "POST") return json({ error: "method not allowed" }, 405);

  const jwt = (req.headers.get("authorization") ?? "").replace(/^Bearer\s+/i, "");
  const { data: auth, error: authError } = await admin.auth.getUser(jwt);
  if (authError || !auth?.user) return json({ error: "not signed in" }, 401);
  const uid = auth.user.id;

  // 1. Database
  const { error: dbError } = await admin.rpc("delete_account_data", { p_auth_id: uid });
  if (dbError) {
    console.error("delete_account_data failed", dbError);
    return json({ error: "Couldn't delete your data. Nothing was removed; please try again." }, 500);
  }

  // 2. Storage: everything under the folder named after the auth id
  //    (e.g. <uid>/covers/…). Folders come back from list() with id = null.
  try {
    const paths = await listFiles(uid);
    for (let i = 0; i < paths.length; i += 100) {
      const { error } = await admin.storage.from(BUCKET).remove(paths.slice(i, i + 100));
      if (error) throw error;
    }
  } catch (e) {
    // Data is already gone; log it so the team can clean up by hand.
    console.error("storage cleanup failed for deleted account", e);
  }

  // 3. Auth user
  const { error: delError } = await admin.auth.admin.deleteUser(uid);
  if (delError) {
    console.error("auth deleteUser failed", delError);
    return json({ error: "Your data was deleted, but signing out of the account failed. Contact support." }, 500);
  }

  return json({ deleted: true });
});

async function listFiles(prefix: string, depth = 0): Promise<string[]> {
  if (depth > 4) return [];
  const out: string[] = [];
  for (let offset = 0; ; offset += 100) {
    const { data, error } = await admin.storage.from(BUCKET).list(prefix, { limit: 100, offset });
    if (error) throw error;
    for (const entry of data ?? []) {
      const path = `${prefix}/${entry.name}`;
      if (entry.id === null) out.push(...await listFiles(path, depth + 1));
      else out.push(path);
    }
    if (!data || data.length < 100) break;
  }
  return out;
}

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), { status, headers: { "content-type": "application/json" } });
}
