# Live Clothing Analysis

Wardrobe+ can optionally send a user-selected clothing photo to a small Cloudflare Worker. The Worker calls Gemini and returns five editable suggestions: category, subcategory, color, style, and season. Clothing size is deliberately excluded from the request, response schema, and review flow.

This integration is not deployed by the repository. Without runtime configuration, when consent is declined, or when any request fails, the existing manual metadata review remains available.

## Model choice

The proposed default is the stable `gemini-3.5-flash-lite` model. Google's official model documentation describes it as a low-latency, cost-effective multimodal model, confirms image input and structured-output support, and identifies that exact stable model code:

- [Gemini 3.5 Flash-Lite model documentation](https://aistudio.google.com/docs/models/gemini-3.5-flash-lite)
- [Gemini structured outputs](https://aistudio.google.com/docs/structured-output)
- [Gemini inline image input](https://aistudio.google.com/docs/image-understanding#inline-image)

The model is configured through `GEMINI_MODEL` in `worker/wrangler.toml`; it is not hardcoded into the mobile client.

## Data flow and privacy boundary

1. The app runs the existing local image-quality checks.
2. Before any remote request, the app explains that the photo will be sent to the Wardrobe+ demo Worker and Google Gemini and asks for explicit consent.
3. If consent is granted, the app sends the image and MIME type over HTTPS to the Worker.
4. The Worker validates authorization, request size, declared image type, actual image signature, and its rate limit before calling Gemini with inline image data, `store: false`, and a strict JSON schema.
5. The app validates the returned values again and displays an editable review screen. Saving still requires explicit confirmation.

The Worker has no database or object-storage binding and contains no photo logging. It processes the image only in request memory. Every Gemini Interactions API request explicitly sets `store: false`, opting out of storing the Interaction resource for server-side state. Google still processes the request to produce the result, and its API terms must be reviewed before a real deployment.

Persistent Worker invocation logs are enabled for diagnostics. Failure entries contain only a generated request ID, a bounded failure stage and code, the Worker response status, and—when applicable—the Gemini HTTP status or timeout duration. Secrets, authorization headers, images, request bodies, Gemini response bodies, and user-entered metadata are never logged.

## Worker setup

Prerequisites are a Cloudflare account, Wrangler 4.36 or newer, and a Gemini API key. From `worker/`:

```sh
npx wrangler secret put GEMINI_API_KEY
npx wrangler secret put DEMO_ACCESS_TOKEN
npx wrangler deploy
```

`GEMINI_API_KEY` and `DEMO_ACCESS_TOKEN` must remain Worker secrets. Do not place either value in `wrangler.toml`, source control, Flutter assets, or Dart source. For local Worker development, keep local secret values in an untracked `.dev.vars` file.

Before deploying, replace the example rate-limit `namespace_id` in `wrangler.toml` with a positive integer unique within the Cloudflare account. The included binding permits 10 `/analyze` or `/stylist` attempts per 60 seconds for the shared demo credential in each Cloudflare location. Cloudflare documents this binding as an approximate, location-scoped limit; it is a demo safeguard, not a strict global quota.

Run the mocked Worker tests without making Gemini requests:

```sh
cd worker
npm test
```

## Flutter configuration

After deploying the Worker, start or build the app with the Worker HTTPS endpoint and a revocable demo token:

```sh
flutter run \
  --dart-define=WARDROBE_ANALYSIS_URL=https://YOUR-WORKER.workers.dev/analyze \
  --dart-define=WARDROBE_DEMO_TOKEN=YOUR_DEMO_ACCESS_TOKEN
```

The demo token is shipped to the client when supplied with `--dart-define`, so it must not be treated as a private credential. It only gates a limited demonstration and should be rotated or replaced with real user authentication before production. The Gemini API key never leaves the Worker secret store.

Only HTTPS endpoints are accepted, except `http://localhost` and `http://127.0.0.1` for local development. If either Dart definition is missing or invalid, live analysis is disabled automatically and manual entry continues to work.

## AI Stylist (Phase 6.1)

The same Worker also serves `POST /stylist`, using the existing demo token, rate limiter, model setting, and Gemini secret. The Home card accepts Turkish or English requests and asks for explicit consent before sending anything. The request contains only the prompt, owned clothing IDs and category/color/season/subcategory/style metadata, and current temperature, precipitation, and weather code when available. Clothing photos, sizes, image paths, and calendar titles are excluded. The Worker rejects unexpected fields and validates that every returned outfit is complete and uses only supplied item IDs. Flutter validates again and displays the results in the existing outfit cards, including Smart Quick Swap, Favorites, and Wear History controls.

`WARDROBE_STYLIST_URL` is optional: by default Flutter replaces `/analyze` in `WARDROBE_ANALYSIS_URL` with `/stylist`. Without configuration, when consent is declined, or when AI times out or returns invalid data, the app shows local rule-based recommendations. The Worker sends text only to Gemini with `store: false`; sanitized failure logs never contain prompts or response bodies. No Worker deployment or live Gemini call is part of this phase.

## Failure behavior and limits

- Maximum decoded image size: 4 MiB.
- Accepted types: JPEG, PNG, WebP, HEIC, and HEIF.
- Worker-to-Gemini timeout: 12 seconds; Flutter photo-analysis HTTP timeout: 30 seconds; Flutter AI Stylist HTTP timeout: 25 seconds, with a 27-second screen-level safeguard.
- Clothing analysis shows a longer-wait notice after 8 seconds. A failed attempt offers a manual retry (with fresh upload consent) or manual metadata entry. AI Stylist distinguishes access, quota, timeout, invalid response, and service failures while retaining local outfit fallback.
- Flutter debug diagnostics include only the feature, failure category, HTTP status, safe Worker error code, elapsed time, and manual fallback reason. They never include request bodies, prompts, images, tokens, or personal metadata.
- The selected photo is used unchanged for wardrobe storage. Images over 4 MiB remain unsupported for AI upload; no image resizing is performed by this change.
- Unsupported, oversized, timed-out, unauthorized, rate-limited, malformed, or out-of-contract responses fall back to manual metadata entry.
- Diagnostic stages distinguish demo authentication, Worker rate limiting, request parsing/validation, Gemini authentication, Gemini quota, upstream HTTP/transport, response parsing, metadata validation, and timeout failures without recording payloads.
- The Worker parses the documented raw REST `steps` response and does not rely on SDK-only `output_text` convenience properties.
- Existing metadata is shown unchanged while editing. The user must select **Apply AI suggestions** and then **Confirm metadata** before suggested replacements can be saved.
- No live deployment, paid request, Firebase integration, or cloud photo persistence is included in this change.
