// Supabase Edge Function: analyze-food
//
// Proxies a food photo to Claude's vision API and returns structured nutrition
// estimates. The Anthropic API key stays server-side here — never embed it in
// the iOS app.
//
// This endpoint has to stay reachable with just the publishable key: most
// users in this app never get a real Supabase Auth session (Apple/Google
// sign-in are local-only here, only email/password creates one), so gating
// on a user JWT like delete-account does would break scanning for most of
// the install base. Instead, abuse/cost exposure is bounded by a per-device
// daily request cap (see `checkRateLimit` below) keyed on an anonymous
// per-install id the client sends — nothing tied to a real identity.
//
// In the Supabase Dashboard, this function's "Verify JWT with legacy secret"
// setting should be OFF — the publishable/anon key trivially satisfies that
// check anyway, so leaving it on adds no real protection (this is also
// Supabase's own documented recommendation for functions doing their own
// auth/rate-limit logic in code).
//
// Deploy:
//   supabase functions deploy analyze-food
// Configure the secret once, before deploying:
//   supabase secrets set ANTHROPIC_API_KEY=sk-ant-...
// Requires the `analyze_food_usage` table + `increment_analyze_food_usage`
// function — see backend/supabase/migrations for the SQL.

const ANTHROPIC_API_KEY = Deno.env.get("ANTHROPIC_API_KEY");
const SUPABASE_URL = Deno.env.get("SUPABASE_URL");
const SERVICE_ROLE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
const ANTHROPIC_VERSION = "2023-06-01";
const MODEL = "claude-haiku-4-5";
const DAILY_REQUEST_LIMIT = 30;

// Anthropic occasionally returns a transient error (rate limiting, brief
// overload) with no fault of the request itself — retry those instead of
// failing the scan outright. Each attempt also gets its own timeout so a
// hung connection is retried rather than left to block until Deno's own
// function execution ceiling.
const MAX_ANTHROPIC_RETRIES = 2;
const ANTHROPIC_REQUEST_TIMEOUT_MS = 20_000;
const RETRYABLE_STATUS_CODES = new Set([408, 429, 500, 502, 503, 529]);

function sleep(ms: number): Promise<void> {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

/// Calls the Anthropic Messages API with automatic retry (exponential
/// backoff: 500ms, 1500ms) on transient failures — a non-2xx retryable
/// status, a timed-out attempt, or a network error. Returns the last
/// response/error once retries are exhausted so the caller's existing
/// error-handling (status-code checks, catch block) still applies unchanged.
async function callAnthropicWithRetry(body: unknown): Promise<Response> {
  let lastError: unknown;
  for (let attempt = 0; attempt <= MAX_ANTHROPIC_RETRIES; attempt++) {
    const controller = new AbortController();
    const timeoutId = setTimeout(() => controller.abort(), ANTHROPIC_REQUEST_TIMEOUT_MS);
    try {
      const response = await fetch("https://api.anthropic.com/v1/messages", {
        method: "POST",
        headers: {
          "content-type": "application/json",
          "x-api-key": ANTHROPIC_API_KEY!,
          "anthropic-version": ANTHROPIC_VERSION,
        },
        body: JSON.stringify(body),
        signal: controller.signal,
      });
      clearTimeout(timeoutId);
      const isRetryable = RETRYABLE_STATUS_CODES.has(response.status);
      if (response.ok || !isRetryable || attempt === MAX_ANTHROPIC_RETRIES) {
        return response;
      }
      await sleep(500 * 3 ** attempt);
    } catch (error) {
      clearTimeout(timeoutId);
      lastError = error;
      if (attempt === MAX_ANTHROPIC_RETRIES) throw error;
      await sleep(500 * 3 ** attempt);
    }
  }
  throw lastError ?? new Error("Anthropic request failed after retries.");
}

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type, x-device-id",
};

const jsonHeaders = { ...corsHeaders, "Content-Type": "application/json" };

/// Atomically increments today's request count for this device via a
/// Postgres RPC (avoids a select-then-update race across concurrent
/// requests) and returns the new count. Returns null if the check couldn't
/// run (e.g. Supabase env vars missing) — callers should fail open in that
/// case rather than block real usage over an infra hiccup.
async function checkRateLimit(deviceId: string): Promise<number | null> {
  if (!SUPABASE_URL || !SERVICE_ROLE_KEY) return null;
  try {
    const response = await fetch(`${SUPABASE_URL}/rest/v1/rpc/increment_analyze_food_usage`, {
      method: "POST",
      headers: {
        "content-type": "application/json",
        apikey: SERVICE_ROLE_KEY,
        Authorization: `Bearer ${SERVICE_ROLE_KEY}`,
      },
      body: JSON.stringify({ p_device_id: deviceId }),
    });
    if (!response.ok) return null;
    const count = await response.json();
    return typeof count === "number" ? count : null;
  } catch {
    return null;
  }
}

// `strict: true` (+ `additionalProperties: false` at every object level,
// including the `ingredients` items schema) makes this a guarantee rather
// than a hint: Anthropic's grammar-constrained sampling forces every
// required field to actually be present, with the right type. Without
// this, `required` here was purely advisory — confirmed by calling the
// deployed function directly and seeing real responses omit fiberGrams/
// sugarGrams/sodiumMg entirely (every scan was either failing to decode,
// or after a client-side leniency fix, silently showing 0/0/0 for all
// three). Haiku 4.5 supports strict tool use directly on the Claude API,
// no beta header required.
const analyzeFoodTool = {
  name: "log_food",
  description: "Log the estimated nutrition information for the food shown in the photo, broken down by individual ingredient.",
  strict: true,
  input_schema: {
    type: "object",
    properties: {
      name: {
        type: "string",
        description: "Short, natural name for the food/meal, e.g. 'Grilled Chicken Salad'.",
      },
      calories: { type: "integer", description: "Estimated total calories, summed across all ingredients." },
      proteinGrams: { type: "integer", description: "Estimated total grams of protein, summed across all ingredients." },
      carbGrams: { type: "integer", description: "Estimated total grams of carbohydrates, summed across all ingredients." },
      fatGrams: { type: "integer", description: "Estimated total grams of fat, summed across all ingredients." },
      fiberGrams: { type: "integer", description: "Estimated total grams of dietary fiber. Always give your best-guess estimate — never skip this." },
      sugarGrams: { type: "integer", description: "Estimated total grams of sugar. Always give your best-guess estimate — never skip this." },
      sodiumMg: { type: "integer", description: "Estimated total milligrams of sodium. Always give your best-guess estimate — never skip this." },
      ingredients: {
        type: "array",
        description: "Every distinct component visible in the photo (e.g. lettuce, croutons, dressing), each with its own estimated portion and nutrition. Break down even simple single-food items into their real components where meaningful (e.g. bread + filling for a sandwich). Must sum to the totals above.",
        items: {
          type: "object",
          properties: {
            name: { type: "string", description: "e.g. 'Lettuce', 'Grilled chicken', 'Croutons'." },
            quantity: { type: "string", description: "Estimated portion as shown to the user, e.g. '1.5 cups', '3 oz', '2 slices'." },
            calories: { type: "integer" },
            proteinGrams: { type: "integer" },
            carbGrams: { type: "integer" },
            fatGrams: { type: "integer" },
          },
          required: ["name", "quantity", "calories", "proteinGrams", "carbGrams", "fatGrams"],
          additionalProperties: false,
        },
      },
    },
    required: ["name", "calories", "proteinGrams", "carbGrams", "fatGrams", "fiberGrams", "sugarGrams", "sodiumMg", "ingredients"],
    additionalProperties: false,
  },
};

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }

  if (!ANTHROPIC_API_KEY) {
    return new Response(
      JSON.stringify({ error: "ANTHROPIC_API_KEY is not configured on the server." }),
      { status: 500, headers: jsonHeaders },
    );
  }

  let image: unknown;
  let correction: unknown;
  try {
    const body = await req.json();
    image = body.image;
    correction = body.correction;
  } catch {
    return new Response(
      JSON.stringify({ error: "Request body must be JSON." }),
      { status: 400, headers: jsonHeaders },
    );
  }

  if (typeof image !== "string" || !image.startsWith("data:image/")) {
    return new Response(
      JSON.stringify({ error: "Request body must include a base64 data URL under `image`." }),
      { status: 400, headers: jsonHeaders },
    );
  }

  // Required, not optional: omitting this header used to skip the rate
  // limit check entirely, letting a scripted caller bypass it for free.
  // This doesn't stop a determined scripted attacker from minting a fresh
  // device id per request (no App Attest/DeviceCheck here) — that's a
  // known residual gap, not something this check alone closes — but it
  // does close the trivial "just don't send the header" bypass.
  const deviceId = req.headers.get("x-device-id");
  if (!deviceId) {
    return new Response(
      JSON.stringify({ error: "Missing device identifier." }),
      { status: 400, headers: jsonHeaders },
    );
  }
  const count = await checkRateLimit(deviceId);
  if (count !== null && count > DAILY_REQUEST_LIMIT) {
    return new Response(
      JSON.stringify({ error: "Daily scan limit reached. Try again tomorrow." }),
      { status: 429, headers: jsonHeaders },
    );
  }

  const [meta, base64Data] = image.split(",");
  const mediaType = meta.match(/data:(.*);base64/)?.[1] ?? "image/jpeg";

  try {
    const anthropicResponse = await callAnthropicWithRetry({
      model: MODEL,
      // Cheap insurance against truncation on meals with an unusually
      // large number of distinct ingredients — 1024 was never confirmed
      // to actually cut a response short, but doubling the ceiling costs
      // nothing on a typical response (well under 1024 tokens) and closes
      // off the risk for the rare dense-plate case.
      max_tokens: 2048,
      tools: [analyzeFoodTool],
      tool_choice: { type: "tool", name: "log_food" },
      messages: [
        {
          role: "user",
          content: [
            {
              type: "image",
              source: { type: "base64", media_type: mediaType, data: base64Data },
            },
            {
              type: "text",
              text: typeof correction === "string" && correction.trim().length > 0
                ? `Identify the food in this photo and estimate its nutrition, broken down by individual ingredient/component. The user has reviewed a previous estimate and left this correction — take it into account and produce an updated, corrected result: "${correction.trim()}"`
                : "Identify the food in this photo and estimate its nutrition. If multiple items are visible, treat it as one combined meal, but break it down into its individual ingredients/components (e.g. a salad's lettuce, protein, toppings, dressing) rather than just one lump total. Give your best single estimate even if you're uncertain.",
            },
          ],
        },
      ],
    });

    if (!anthropicResponse.ok) {
      const errorBody = await anthropicResponse.text();
      return new Response(
        JSON.stringify({ error: `Vision model request failed: ${errorBody}` }),
        { status: 502, headers: jsonHeaders },
      );
    }

    const result = await anthropicResponse.json();
    const toolUse = result.content?.find(
      (block: { type: string }) => block.type === "tool_use",
    );

    if (!toolUse) {
      return new Response(
        JSON.stringify({ error: "Model did not return structured food data." }),
        { status: 502, headers: jsonHeaders },
      );
    }

    return new Response(JSON.stringify(toolUse.input), { headers: jsonHeaders });
  } catch (error) {
    return new Response(
      JSON.stringify({
        error: `Unexpected error: ${error instanceof Error ? error.message : String(error)}`,
      }),
      { status: 500, headers: jsonHeaders },
    );
  }
});
