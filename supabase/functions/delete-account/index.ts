// delete-account (SNX-31, REQ-03, App Review 5.1.1(v))
//
// Deletes the signed-in user's account and everything they own (database
// rows, Storage, auth user; see ../_shared/deleteAccount.ts). The caller is
// identified only by their JWT; no user id is accepted from the request body.

import { callerAuthId, deleteAccount, json } from "../_shared/deleteAccount.ts";

Deno.serve(async (req) => {
  if (req.method !== "POST") return json({ error: "method not allowed" }, 405);
  const uid = await callerAuthId(req);
  if (!uid) return json({ error: "not signed in" }, 401);

  const result = await deleteAccount(uid);
  if (!result.ok) {
    console.error(`delete-account failed at ${result.stage}`, result.error);
    return json({
      error: result.stage === "database"
        ? "Couldn't delete your data. Nothing was removed; please try again."
        : "Your data was deleted, but signing out of the account failed. Contact support.",
    }, 500);
  }
  return json({ deleted: true });
});
