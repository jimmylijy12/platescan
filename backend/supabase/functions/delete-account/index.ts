// Supabase Edge Function: delete-account
//
// Lets a signed-in user permanently delete their own Supabase Auth account.
// Required for Apple App Review Guideline 5.1.1(v): apps that support
// account creation must offer in-app account deletion, not just sign-out.
// This must run server-side because deleting a user requires the service
// role key, which must never be embedded in the iOS app.
//
// Only applies to email/password accounts — that's the only sign-in method
// that creates a real server-side Supabase account in this app. Apple/Google
// sign-in build a local-only identity with no server record to delete.
//
// Deploy:
//   supabase functions deploy delete-account
// No secrets need to be set — SUPABASE_URL, SUPABASE_ANON_KEY, and
// SUPABASE_SERVICE_ROLE_KEY are injected automatically into every function.

const SUPABASE_URL = Deno.env.get("SUPABASE_URL");
const SERVICE_ROLE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
const ANON_KEY = Deno.env.get("SUPABASE_ANON_KEY");

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
};
const jsonHeaders = { ...corsHeaders, "Content-Type": "application/json" };

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }

  if (!SUPABASE_URL || !SERVICE_ROLE_KEY || !ANON_KEY) {
    return new Response(
      JSON.stringify({ error: "Server is missing required Supabase environment variables." }),
      { status: 500, headers: jsonHeaders },
    );
  }

  const authHeader = req.headers.get("authorization");
  if (!authHeader?.startsWith("Bearer ")) {
    return new Response(
      JSON.stringify({ error: "Missing bearer token." }),
      { status: 401, headers: jsonHeaders },
    );
  }
  const userToken = authHeader.replace("Bearer ", "");

  // Resolve the caller's own user id from their token — never trust a
  // client-supplied id, or any signed-in user could delete anyone's account.
  const whoResponse = await fetch(`${SUPABASE_URL}/auth/v1/user`, {
    headers: { Authorization: `Bearer ${userToken}`, apikey: ANON_KEY },
  });
  if (!whoResponse.ok) {
    return new Response(
      JSON.stringify({ error: "Could not verify the calling user." }),
      { status: 401, headers: jsonHeaders },
    );
  }
  const who = await whoResponse.json();
  const userId = who.id;
  if (!userId) {
    return new Response(
      JSON.stringify({ error: "Token did not resolve to a user." }),
      { status: 401, headers: jsonHeaders },
    );
  }

  const deleteResponse = await fetch(`${SUPABASE_URL}/auth/v1/admin/users/${userId}`, {
    method: "DELETE",
    headers: { Authorization: `Bearer ${SERVICE_ROLE_KEY}`, apikey: SERVICE_ROLE_KEY },
  });

  if (!deleteResponse.ok) {
    const errorBody = await deleteResponse.text();
    return new Response(
      JSON.stringify({ error: `Failed to delete account: ${errorBody}` }),
      { status: 502, headers: jsonHeaders },
    );
  }

  return new Response(JSON.stringify({ deleted: true }), { headers: jsonHeaders });
});
