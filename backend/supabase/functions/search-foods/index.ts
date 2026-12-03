// Free food-name search backed by USDA FoodData Central.
// Set a free production key with:
//   supabase secrets set USDA_FDC_API_KEY=...
// DEMO_KEY keeps local/testing builds functional but is heavily rate limited.

const USDA_FDC_API_KEY = Deno.env.get("USDA_FDC_API_KEY") ?? "DEMO_KEY";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
};
const jsonHeaders = { ...corsHeaders, "Content-Type": "application/json" };

type Nutrient = { nutrientName?: string; name?: string; unitName?: string; value?: number; amount?: number };

function nutrientValue(nutrients: Nutrient[] | undefined, names: string[]): number {
  const wanted = names.map((name) => name.toLowerCase());
  const match = nutrients?.find((nutrient) => {
    const name = (nutrient.nutrientName ?? nutrient.name ?? "").toLowerCase();
    return wanted.some((candidate) => name === candidate || name.startsWith(candidate));
  });
  return Number(match?.value ?? match?.amount ?? 0);
}

function rounded(value: number): number {
  return Math.max(0, Math.round(Number.isFinite(value) ? value : 0));
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") {
    return new Response(JSON.stringify({ error: "Use POST." }), { status: 405, headers: jsonHeaders });
  }

  let query = "";
  try {
    const body = await req.json();
    query = typeof body.query === "string" ? body.query.trim() : "";
  } catch {
    return new Response(JSON.stringify({ error: "Request body must be JSON." }), { status: 400, headers: jsonHeaders });
  }

  if (query.length < 2 || query.length > 120) {
    return new Response(JSON.stringify({ error: "Enter between 2 and 120 characters." }), { status: 400, headers: jsonHeaders });
  }

  try {
    const response = await fetch(`https://api.nal.usda.gov/fdc/v1/foods/search?api_key=${encodeURIComponent(USDA_FDC_API_KEY)}`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        query,
        pageSize: 25,
        dataType: ["Survey (FNDDS)", "Foundation", "SR Legacy", "Branded"],
      }),
    });

    if (!response.ok) {
      const status = response.status === 429 ? 429 : 502;
      const message = response.status === 429
        ? "Food search is busy right now. Try again shortly."
        : "The USDA food database could not be reached.";
      return new Response(JSON.stringify({ error: message }), { status, headers: jsonHeaders });
    }

    const payload = await response.json();
    const foods = Array.isArray(payload.foods) ? payload.foods : [];
    const results = foods.map((food: any) => {
      const nutrients: Nutrient[] = Array.isArray(food.foodNutrients) ? food.foodNutrients : [];
      return {
        id: String(food.fdcId),
        source: "USDA FoodData Central",
        name: String(food.description ?? "Food").replace(/\s+/g, " ").trim(),
        brand: food.brandOwner ?? food.brandName ?? null,
        dataType: food.dataType ?? null,
        servingQuantity: 100,
        servingUnit: "g",
        calories: rounded(nutrientValue(nutrients, ["Energy"])),
        proteinGrams: rounded(nutrientValue(nutrients, ["Protein"])),
        carbGrams: rounded(nutrientValue(nutrients, ["Carbohydrate, by difference", "Carbohydrate"])),
        fatGrams: rounded(nutrientValue(nutrients, ["Total lipid (fat)", "Total fat"])),
        fiberGrams: rounded(nutrientValue(nutrients, ["Fiber, total dietary", "Fiber"])),
        sugarGrams: rounded(nutrientValue(nutrients, ["Sugars, total including NLEA", "Total sugars", "Sugars"])),
        sodiumMg: rounded(nutrientValue(nutrients, ["Sodium, Na", "Sodium"])),
      };
    }).filter((food: any) => food.name.length > 0 && food.calories > 0);

    return new Response(JSON.stringify({ results, source: "USDA FoodData Central" }), { headers: jsonHeaders });
  } catch {
    return new Response(JSON.stringify({ error: "No internet connection. Try again when you're online." }), { status: 503, headers: jsonHeaders });
  }
});
