# PlateScan: AI Calorie Counter

Point your camera at a meal and get an instant calorie and macro estimate. PlateScan is a native iOS app built in SwiftUI. A Claude Haiku vision call runs behind a Supabase Edge Function, so the API key never ships in the app.

[**Download on the App Store**](https://apps.apple.com/us/app/platescan-calorie-counter/id6791171094) · [Full write-up on jimmylijunyu.com](https://jimmylijunyu.com/projects/platescan)

<p>
  <img src="docs/screenshots/home.jpg" width="200" alt="Home screen with calories left and macro rings">
  <img src="docs/screenshots/scan.jpg" width="200" alt="Camera scan screen">
  <img src="docs/screenshots/macros.jpg" width="200" alt="Meal detail with macros and ingredients">
  <img src="docs/screenshots/analytics.jpg" width="200" alt="Weekly calorie chart and weight trend">
</p>

> **About this repo:** PlateScan is a paid app, so the full iOS source stays private. This repo contains the complete backend (Edge Functions and SQL migrations) and a handful of representative Swift files. Happy to walk through the rest in an interview.

## What it does

- **Photo scanning:** snap a meal and get calories, protein, carbs, fat, fiber, sugar, sodium and an ingredient list. A "Fix results" option lets you correct the estimate in words and re-run it.
- **Barcode scanning:** exact values for packaged food from Open Food Facts, scaled from per-100 g to your actual portion.
- **Food search:** USDA FoodData Central, falling back to Open Food Facts.
- **Goals:** onboarding turns a target weight and timeframe into daily calorie and macro targets.
- **Apple Health:** read-only active energy adds burned calories back to the day's budget.
- **Weight tracking:** a custom ruler control with momentum scrolling, plus trend charts.
- **Subscriptions:** RevenueCat, with A/B-tested paywall designs.

Grew to around 100 users organically through App Store Optimisation (keywords, screenshots, listing copy).

## Architecture

```mermaid
flowchart LR
  subgraph iOS["iOS app (SwiftUI)"]
    Cam[Camera / photo library] --> DS[Downscale to 1280px + JPEG]
    DS --> VS[CalorieVisionService]
    BC[Barcode scanner]
    HK[HealthKit read-only]
    RC[RevenueCat]
  end
  VS -- "publishable key + device id" --> AF
  subgraph Supabase
    AF[Edge Function: analyze-food] --> RL[(Postgres: per-device daily cap)]
    SF[Edge Function: search-foods]
    DA[Edge Function: delete-account]
  end
  AF -- "strict tool call, retry + backoff" --> Claude[Claude Haiku vision API]
  BC --> OFF[Open Food Facts]
  SF --> USDA[USDA FoodData Central]
```

## Engineering decisions

**The API key stays on the server.** Every scan goes through `analyze-food`. The app uploads a photo, and the function calls Claude with a fixed tool schema and returns only the structured result. Transient errors (408/429/5xx/529) are retried with exponential backoff, and each attempt gets its own timeout.

**Cost is capped without forcing sign-in.** Most users never create a backend account (Apple/Google sign-in is local-only), so the scan endpoint can't be gated on a user JWT. Instead, an atomic Postgres function enforces a daily request cap per device ([`0001_analyze_food_rate_limit.sql`](backend/supabase/migrations/0001_analyze_food_rate_limit.sql)). Two scans landing at the same moment can't both slip through.

**"Required" isn't required until you enforce it.** The tool schema marked every nutrient as required, but real responses sometimes came back without fiber, sugar or sodium while still returning 200 OK. That hard-failed the Swift decoder. The fix had two halves:
- Server-side, the tool call now uses **strict mode**, which turns the schema into a guarantee.
- Client-side, a **lenient decoder** ([`CalorieVisionService.swift`](ios-samples/CalorieVisionService.swift)) defaults the three micronutrients to zero. Calories, macros and ingredients stay hard-required, because a response missing those really is broken.

**Downscale before upload.** Camera photos are 12 MP or more, and none of that detail helps the model recognise a plate of food. Resizing to 1280 px on the long edge cuts upload time with no real accuracy cost.

**Account deletion reads identity from the token.** `delete-account` takes the caller's identity from their own auth token, never from a client-supplied ID. Otherwise any signed-in user could delete anyone's account.

**The native feel is why this is Swift and not Expo.** [`RulerSlider.swift`](ios-samples/RulerSlider.swift) is a Canvas-drawn ruler. It has decelerating momentum and snaps exactly to a tenth by rounding to whole tick counts rather than comparing raw decimals. That's what stopped the rolling digit display from blurring mid-drag. The Liquid Glass tab bar, toggles and pickers are SwiftUI's own components.

## What's in this repo

| Path | Contents |
|---|---|
| `backend/supabase/functions/analyze-food` | Vision proxy: strict tool call, retry with backoff, per-device rate limit |
| `backend/supabase/functions/search-foods` | USDA FoodData Central search with fallbacks |
| `backend/supabase/functions/delete-account` | Token-verified self-service account deletion |
| `backend/supabase/migrations` | Rate-limit table + atomic increment function, feedback table |
| `ios-samples/RulerSlider.swift` | Canvas ruler control with momentum and tenth-snapping |
| `ios-samples/CalorieVisionService.swift` | Image downscaling, request, lenient decoding |
| `ios-samples/GoalMath.swift` | Goal weight and timeframe to calorie and macro targets |
| `ios-samples/FoodEntry.swift`, `FoodIngredient.swift` | Data models |

## Running the backend

```bash
cd backend
supabase link --project-ref <your-project-ref>
supabase db push
supabase secrets set ANTHROPIC_API_KEY=<your-key> USDA_FDC_API_KEY=<your-key>
supabase functions deploy analyze-food search-foods delete-account
```

## Tech stack

Swift · SwiftUI · HealthKit · AVFoundation · Claude Haiku (Anthropic API) · Supabase (Edge Functions on Deno, Postgres, Auth) · Open Food Facts · USDA FoodData Central · RevenueCat

---

Built solo by [Jimmy (Junyu) Li](https://jimmylijunyu.com). © 2026, all rights reserved. The code is shared here for reference only.
