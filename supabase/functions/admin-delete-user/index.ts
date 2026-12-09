// admin-delete-user (SNX-106): a Sonex admin deletes a reported user's account.
//
// Body: { "user_id": "<public.users.id of the account to delete>" }
// The admin is identified only by their JWT. admin_prepare_user_deletion
// checks is_admin, refuses self and other admins, writes the admin_actions
// audit row and resolves the user's open reports, then the shared routine
// deletes the account exactly like the user's own Delete Account.

import { admin, callerAuthId, deleteAccount, json } from "../_shared/deleteAccount.ts";

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

Deno.serve(async (req) => {
  if (req.method !== "POST") return json({ error: "method not allowed" }, 405);
  const adminAuthId = await callerAuthId(req);
  if (!adminAuthId) return json({ error: "not signed in" }, 401);

  let target: unknown;
  try { target = (await req.json())?.user_id; } catch { /* handled below */ }
  if (typeof target !== "string" || !UUID.test(target)) return json({ error: "user_id is required" }, 400);

  const { data: targetAuthId, error } = await admin.rpc("admin_prepare_user_deletion", {
    p_admin_auth_id: adminAuthId, p_target_user_id: target,
  });
  if (error || typeof targetAuthId !== "string") {
    const forbidden = error?.code === "42501";
    return json({ error: forbidden ? "admins only" : (error?.message ?? "user not found") }, forbidden ? 403 : 400);
  }

  const result = await deleteAccount(targetAuthId);
  if (!result.ok) {
    console.error(`admin-delete-user failed at ${result.stage}`, result.error);
    return json({ error: `Deleting the account failed at the ${result.stage} step. Check the function logs.` }, 500);
  }
  return json({ deleted: true });
});
