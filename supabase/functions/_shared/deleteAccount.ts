// Shared by delete-account (SNX-31) and admin-delete-user (SNX-106):
// removes a Sonex account's database rows, Storage files and auth user.

import { createClient } from "jsr:@supabase/supabase-js@2";

export const admin = createClient(
  Deno.env.get("SUPABASE_URL")!,
  Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
  { auth: { persistSession: false } },
);

const BUCKET = "album-covers";

export type DeleteResult = { ok: true } | { ok: false; stage: "database" | "auth"; error: unknown };

/** Deletes everything owned by the auth user `uid`. */
export async function deleteAccount(uid: string): Promise<DeleteResult> {
  // 1. Database
  const { error: dbError } = await admin.rpc("delete_account_data", { p_auth_id: uid });
  if (dbError) return { ok: false, stage: "database", error: dbError };

  // 2. Storage: everything under the folder named after the auth id.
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
  if (delError) return { ok: false, stage: "auth", error: delError };
  return { ok: true };
}

/** The signed-in caller's auth id, from their JWT only. */
export async function callerAuthId(req: Request): Promise<string | null> {
  const jwt = (req.headers.get("authorization") ?? "").replace(/^Bearer\s+/i, "");
  const { data, error } = await admin.auth.getUser(jwt);
  return error || !data?.user ? null : data.user.id;
}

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

export function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), { status, headers: { "content-type": "application/json" } });
}
