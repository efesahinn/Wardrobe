const MAX_IMAGE_BYTES = 4 * 1024 * 1024;
const MAX_REQUEST_BYTES = 5_700_000;
const MAX_BASE64_LENGTH = Math.ceil(MAX_IMAGE_BYTES / 3) * 4;
const GEMINI_TIMEOUT_MS = 12_000;
const DEFAULT_MODEL = 'gemini-3.5-flash-lite';
const GEMINI_URL = 'https://generativelanguage.googleapis.com/v1beta/interactions';
const ALLOWED_IMAGE_TYPES = new Set([
  'image/jpeg',
  'image/png',
  'image/webp',
  'image/heic',
  'image/heif',
]);
const CATEGORIES = [
  'tops',
  'bottoms',
  'dresses',
  'outerwear',
  'shoes',
  'accessories',
];
const SEASONS = ['spring', 'summer', 'autumn', 'winter', 'allSeasons'];
const metadataSchema = {
  type: 'object',
  additionalProperties: false,
  properties: {
    category: {
      type: 'string',
      enum: CATEGORIES,
      description: 'The closest supported top-level clothing category.',
    },
    subcategory: {
      type: 'string',
      maxLength: 40,
      description: 'A concise subcategory, or an empty string when uncertain.',
    },
    color: {
      type: 'string',
      minLength: 1,
      maxLength: 40,
      description: 'The primary visible color or concise color combination.',
    },
    style: {
      type: 'string',
      maxLength: 40,
      description: 'A concise style, or an empty string when uncertain.',
    },
    season: {
      type: 'string',
      enum: SEASONS,
      description: 'The closest supported season.',
    },
  },
  required: ['category', 'subcategory', 'color', 'style', 'season'],
};
const stylistSchema = {
  type: 'object', additionalProperties: false,
  properties: {outfits: {type: 'array', maxItems: 3, items: {
    type: 'object', additionalProperties: false,
    properties: {
      itemIds: {type: 'array', minItems: 2, maxItems: 5, items: {type: 'string'}},
      explanation: {type: 'string', minLength: 1, maxLength: 160},
    }, required: ['itemIds', 'explanation'],
  }}}, required: ['outfits'],
};

function hasKeys(value, keys) {
  return value && typeof value === 'object' && !Array.isArray(value) &&
    Object.keys(value).length === keys.length && keys.every((key) => Object.hasOwn(value, key));
}

function validateStylistRequest(value) {
  if (!hasKeys(value, ['prompt', 'items', 'weather']) ||
      typeof value.prompt !== 'string' || value.prompt.trim().length < 1 ||
      value.prompt.length > 600 || !Array.isArray(value.items) ||
      value.items.length < 1 || value.items.length > 100) {
    throw new RequestError(400, 'invalid_stylist_request');
  }
  const ids = new Set();
  for (const item of value.items) {
    if (!hasKeys(item, ['id', 'category', 'color', 'season', 'subcategory', 'style']) ||
        typeof item.id !== 'string' || item.id.length < 1 || item.id.length > 80 ||
        ids.has(item.id) || !CATEGORIES.includes(item.category) ||
        !SEASONS.includes(item.season) ||
        ['color', 'subcategory', 'style'].some((key) =>
          typeof item[key] !== 'string' || item[key].length > 40)) {
      throw new RequestError(400, 'invalid_stylist_request');
    }
    ids.add(item.id);
  }
  const weather = value.weather;
  if (weather !== null && (!hasKeys(weather, ['temperatureC', 'precipitationMm', 'weatherCode']) ||
      !Number.isFinite(weather.temperatureC) || weather.temperatureC < -90 || weather.temperatureC > 70 ||
      !Number.isFinite(weather.precipitationMm) || weather.precipitationMm < 0 || weather.precipitationMm > 500 ||
      !Number.isInteger(weather.weatherCode) || weather.weatherCode < 0 || weather.weatherCode > 99)) {
    throw new RequestError(400, 'invalid_stylist_request');
  }
  return {prompt: value.prompt.trim(), items: value.items, weather};
}

function validateStylistOutput(value, items) {
  if (!hasKeys(value, ['outfits']) || !Array.isArray(value.outfits) || value.outfits.length > 3) {
    throw new Error('invalid_stylist_output');
  }
  const owned = new Map(items.map((item) => [item.id, item]));
  const seen = new Set();
  return {outfits: value.outfits.map((outfit) => {
    if (!hasKeys(outfit, ['itemIds', 'explanation']) ||
        !Array.isArray(outfit.itemIds) || outfit.itemIds.length < 2 || outfit.itemIds.length > 5 ||
        typeof outfit.explanation !== 'string' || !outfit.explanation.trim() ||
        outfit.explanation.length > 160) throw new Error('invalid_stylist_output');
    const ids = outfit.itemIds;
    if (new Set(ids).size !== ids.length || ids.some((id) => typeof id !== 'string' || !owned.has(id))) {
      throw new Error('invalid_stylist_output');
    }
    const categories = ids.map((id) => owned.get(id).category);
    const count = (category) => categories.filter((value) => value === category).length;
    const complete = count('shoes') === 1 && count('outerwear') <= 1 &&
      ((count('dresses') === 1 && count('tops') === 0 && count('bottoms') === 0) ||
       (count('dresses') === 0 && count('tops') === 1 && count('bottoms') === 1));
    const signature = [...ids].sort().join('|');
    if (!complete || seen.has(signature)) throw new Error('invalid_stylist_output');
    seen.add(signature);
    return {itemIds: ids, explanation: outfit.explanation.trim()};
  })};
}

class RequestError extends Error {
  constructor(status, code) {
    super(code);
    this.status = status;
    this.code = code;
  }
}

class AnalysisError extends Error {
  constructor(status, code, stage, diagnostics = {}) {
    super(code);
    this.status = status;
    this.code = code;
    this.stage = stage;
    this.upstreamStatus = diagnostics.upstreamStatus;
    this.timeoutMs = diagnostics.timeoutMs;
  }
}

function logFailure(id, stage, code, status, diagnostics = {}) {
  const entry = {
    event: 'clothing_analysis_failure',
    requestId: id,
    stage,
    code,
    status,
  };
  if (Number.isInteger(diagnostics.upstreamStatus)) {
    entry.upstreamStatus = diagnostics.upstreamStatus;
  }
  if (Number.isInteger(diagnostics.timeoutMs)) {
    entry.timeoutMs = diagnostics.timeoutMs;
  }
  console.error(JSON.stringify(entry));
}

function jsonResponse(value, status = 200) {
  return new Response(JSON.stringify(value), {
    status,
    headers: {
      'Content-Type': 'application/json; charset=utf-8',
      'Cache-Control': 'no-store',
      'X-Content-Type-Options': 'nosniff',
    },
  });
}

function bearerToken(request) {
  const authorization = request.headers.get('Authorization') ?? '';
  return authorization.startsWith('Bearer ') ? authorization.slice(7) : '';
}

async function rateLimitKey(token) {
  const bytes = new TextEncoder().encode(token);
  const digest = await crypto.subtle.digest('SHA-256', bytes);
  return Array.from(new Uint8Array(digest), (byte) =>
    byte.toString(16).padStart(2, '0'),
  ).join('');
}

async function readJsonBody(request) {
  if (!request.headers.get('Content-Type')?.toLowerCase().startsWith('application/json')) {
    throw new RequestError(415, 'unsupported_content_type');
  }
  const declaredLength = Number(request.headers.get('Content-Length'));
  if (Number.isFinite(declaredLength) && declaredLength > MAX_REQUEST_BYTES) {
    throw new RequestError(413, 'request_too_large');
  }
  if (request.body == null) throw new RequestError(400, 'invalid_request');

  const reader = request.body.getReader();
  const chunks = [];
  let received = 0;
  while (true) {
    const {done, value} = await reader.read();
    if (done) break;
    received += value.byteLength;
    if (received > MAX_REQUEST_BYTES) {
      await reader.cancel();
      throw new RequestError(413, 'request_too_large');
    }
    chunks.push(value);
  }
  const bytes = new Uint8Array(received);
  let offset = 0;
  for (const chunk of chunks) {
    bytes.set(chunk, offset);
    offset += chunk.byteLength;
  }
  try {
    return JSON.parse(new TextDecoder().decode(bytes));
  } catch {
    throw new RequestError(400, 'invalid_json');
  }
}

function validateImageRequest(value) {
  if (
    value == null ||
    typeof value !== 'object' ||
    Array.isArray(value) ||
    typeof value.imageBase64 !== 'string' ||
    typeof value.mimeType !== 'string' ||
    !ALLOWED_IMAGE_TYPES.has(value.mimeType)
  ) {
    throw new RequestError(400, 'invalid_image');
  }
  const encoded = value.imageBase64;
  if (
    encoded.length === 0 ||
    encoded.length > MAX_BASE64_LENGTH ||
    encoded.length % 4 !== 0 ||
    !/^[A-Za-z0-9+/]*={0,2}$/.test(encoded)
  ) {
    throw new RequestError(400, 'invalid_image');
  }
  let decoded;
  try {
    decoded = atob(encoded);
  } catch {
    throw new RequestError(400, 'invalid_image');
  }
  if (decoded.length === 0 || decoded.length > MAX_IMAGE_BYTES) {
    throw new RequestError(413, 'image_too_large');
  }
  const signature = Uint8Array.from(
    decoded.slice(0, 64),
    (character) => character.charCodeAt(0),
  );
  if (!matchesImageSignature(signature, value.mimeType)) {
    throw new RequestError(400, 'image_signature_mismatch');
  }
  return {imageBase64: encoded, mimeType: value.mimeType};
}

function matchesBytes(bytes, expected, offset = 0) {
  return (
    bytes.length >= offset + expected.length &&
    expected.every((byte, index) => bytes[offset + index] === byte)
  );
}

function fourCharacterCode(bytes, offset) {
  if (bytes.length < offset + 4) return '';
  return String.fromCharCode(...bytes.slice(offset, offset + 4));
}

function isoBaseMediaBrands(bytes) {
  if (fourCharacterCode(bytes, 4) !== 'ftyp') return [];
  const brands = [fourCharacterCode(bytes, 8)];
  for (let offset = 16; offset + 4 <= bytes.length; offset += 4) {
    brands.push(fourCharacterCode(bytes, offset));
  }
  return brands;
}

function matchesImageSignature(bytes, mimeType) {
  if (mimeType === 'image/jpeg') {
    return matchesBytes(bytes, [0xff, 0xd8, 0xff]);
  }
  if (mimeType === 'image/png') {
    return matchesBytes(bytes, [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]);
  }
  if (mimeType === 'image/webp') {
    return (
      fourCharacterCode(bytes, 0) === 'RIFF' &&
      fourCharacterCode(bytes, 8) === 'WEBP'
    );
  }
  const brands = isoBaseMediaBrands(bytes);
  if (mimeType === 'image/heic') {
    return brands.some((brand) => ['heic', 'heix', 'hevc', 'hevx'].includes(brand));
  }
  if (mimeType === 'image/heif') {
    return brands.some((brand) => ['mif1', 'msf1', 'heif', 'heis'].includes(brand));
  }
  return false;
}

function extractOutputText(value) {
  if (value?.status !== 'completed' || !Array.isArray(value.steps)) return null;
  for (let index = value.steps.length - 1; index >= 0; index--) {
    const step = value.steps[index];
    if (step?.type !== 'model_output' || !Array.isArray(step.content)) continue;
    const text = step.content
      .filter((block) => block?.type === 'text' && typeof block.text === 'string')
      .map((block) => block.text)
      .join('');
    if (text.length > 0) return text;
  }
  return null;
}

function validateMetadata(value) {
  if (
    value == null ||
    typeof value !== 'object' ||
    Array.isArray(value) ||
    Object.keys(value).length !== metadataSchema.required.length ||
    metadataSchema.required.some((field) => !Object.hasOwn(value, field)) ||
    !CATEGORIES.includes(value.category) ||
    !SEASONS.includes(value.season)
  ) {
    throw new Error('invalid_metadata');
  }
  const normalized = {};
  for (const field of ['subcategory', 'color', 'style']) {
    if (typeof value[field] !== 'string') throw new Error('invalid_metadata');
    normalized[field] = value[field].trim();
    if (normalized[field].length > metadataSchema.properties[field].maxLength) {
      throw new Error('invalid_metadata');
    }
  }
  if (normalized.color.length < metadataSchema.properties.color.minLength) {
    throw new Error('invalid_metadata');
  }
  return {
    category: value.category,
    subcategory: normalized.subcategory,
    color: normalized.color,
    style: normalized.style,
    season: value.season,
  };
}

async function analyzeWithGemini(image, env) {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), GEMINI_TIMEOUT_MS);
  try {
    let response;
    try {
      response = await fetch(GEMINI_URL, {
        method: 'POST',
        signal: controller.signal,
        headers: {
          'Content-Type': 'application/json',
          'x-goog-api-key': env.GEMINI_API_KEY,
          'Api-Revision': '2026-05-20',
        },
        body: JSON.stringify({
          model: env.GEMINI_MODEL || DEFAULT_MODEL,
          store: false,
          input: [
            {
              type: 'text',
              text: 'Analyze the single clothing item in this photo. Return only the requested metadata. Choose only from the provided category and season values. Use an empty string for an uncertain subcategory or style. Do not infer, mention, or return clothing size.',
            },
            {
              type: 'image',
              data: image.imageBase64,
              mime_type: image.mimeType,
            },
          ],
          response_format: {
            type: 'text',
            mime_type: 'application/json',
            schema: metadataSchema,
          },
        }),
      });
    } catch (error) {
      if (controller.signal.aborted || error?.name === 'AbortError') {
        throw new AnalysisError(504, 'upstream_timeout', 'gemini_timeout', {
          timeoutMs: GEMINI_TIMEOUT_MS,
        });
      }
      throw new AnalysisError(502, 'upstream_unavailable', 'gemini_transport');
    }
    if (!response.ok) {
      const upstreamStatus = response.status;
      if (upstreamStatus === 401 || upstreamStatus === 403) {
        throw new AnalysisError(
          502,
          'upstream_authentication_failed',
          'gemini_authentication',
          {upstreamStatus},
        );
      }
      if (upstreamStatus === 429) {
        throw new AnalysisError(
          503,
          'upstream_quota_exceeded',
          'gemini_quota',
          {upstreamStatus},
        );
      }
      throw new AnalysisError(502, 'upstream_request_failed', 'gemini_http', {
        upstreamStatus,
      });
    }
    let metadata;
    try {
      const outputText = extractOutputText(await response.json());
      if (outputText == null) throw new SyntaxError('Missing Gemini output');
      metadata = JSON.parse(outputText);
    } catch {
      throw new AnalysisError(
        502,
        'upstream_response_invalid',
        'gemini_response_parse',
      );
    }
    try {
      return validateMetadata(metadata);
    } catch {
      throw new AnalysisError(
        502,
        'upstream_metadata_invalid',
        'gemini_metadata_validation',
      );
    }
  } finally {
    clearTimeout(timer);
  }
}

async function styleWithGemini(input, env) {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), GEMINI_TIMEOUT_MS);
  try {
    let response;
    try {
      response = await fetch(GEMINI_URL, {
        method: 'POST', signal: controller.signal,
        headers: {
          'Content-Type': 'application/json',
          'x-goog-api-key': env.GEMINI_API_KEY,
          'Api-Revision': '2026-05-20',
        },
        body: JSON.stringify({
          model: env.GEMINI_MODEL || DEFAULT_MODEL,
          store: false,
          input: [{type: 'text', text:
            'You are a clothing stylist. Use only the owned item IDs supplied below. ' +
            'Suggest up to three complete, distinct outfits matching the user request and weather. ' +
            'A complete outfit needs shoes plus a dress, or shoes plus a top and bottom. ' +
            'Return short explanations in the user request language. Never invent items.\n' +
            JSON.stringify(input)}],
          response_format: {type: 'text', mime_type: 'application/json', schema: stylistSchema},
        }),
      });
    } catch (error) {
      if (controller.signal.aborted || error?.name === 'AbortError') {
        throw new AnalysisError(504, 'upstream_timeout', 'gemini_timeout', {timeoutMs: GEMINI_TIMEOUT_MS});
      }
      throw new AnalysisError(502, 'upstream_unavailable', 'gemini_transport');
    }
    if (!response.ok) {
      const upstreamStatus = response.status;
      if (upstreamStatus === 401 || upstreamStatus === 403) {
        throw new AnalysisError(502, 'upstream_authentication_failed', 'gemini_authentication', {upstreamStatus});
      }
      if (upstreamStatus === 429) {
        throw new AnalysisError(503, 'upstream_quota_exceeded', 'gemini_quota', {upstreamStatus});
      }
      throw new AnalysisError(502, 'upstream_request_failed', 'gemini_http', {upstreamStatus});
    }
    let output;
    try {
      const text = extractOutputText(await response.json());
      if (text == null) throw new SyntaxError('Missing Gemini output');
      output = JSON.parse(text);
    } catch {
      throw new AnalysisError(502, 'upstream_response_invalid', 'gemini_response_parse');
    }
    try {
      return validateStylistOutput(output, input.items);
    } catch {
      throw new AnalysisError(502, 'upstream_metadata_invalid', 'gemini_metadata_validation');
    }
  } finally {
    clearTimeout(timer);
  }
}

async function handleRequest(request, env) {
  const id = crypto.randomUUID();
  const url = new URL(request.url);
  if (request.method === 'GET' && url.pathname === '/health') {
    return jsonResponse({status: 'ok'});
  }
  if (request.method !== 'POST' || !['/analyze', '/stylist'].includes(url.pathname)) {
    return jsonResponse({error: 'not_found'}, 404);
  }
  if (!env.GEMINI_API_KEY || !env.DEMO_ACCESS_TOKEN || !env.ANALYSIS_RATE_LIMITER) {
    logFailure(id, 'configuration', 'service_not_configured', 503);
    return jsonResponse({error: 'service_not_configured'}, 503);
  }

  const token = bearerToken(request);
  if (token.length === 0 || token !== env.DEMO_ACCESS_TOKEN) {
    logFailure(id, 'authentication', 'unauthorized', 401);
    return jsonResponse({error: 'unauthorized'}, 401);
  }
  let allowed;
  try {
    const limit = await env.ANALYSIS_RATE_LIMITER.limit({
      key: await rateLimitKey(token),
    });
    if (typeof limit?.success !== 'boolean') {
      throw new Error('Invalid rate limit result');
    }
    allowed = limit.success;
  } catch {
    logFailure(id, 'rate_limit', 'rate_limiter_unavailable', 503);
    return jsonResponse({error: 'rate_limiter_unavailable'}, 503);
  }
  if (!allowed) {
    logFailure(id, 'rate_limit', 'rate_limited', 429);
    return jsonResponse({error: 'rate_limited'}, 429);
  }

  try {
    const stylist = url.pathname === '/stylist';
    const input = stylist
      ? validateStylistRequest(await readJsonBody(request))
      : validateImageRequest(await readJsonBody(request));
    const metadata = stylist
      ? await styleWithGemini(input, env)
      : await analyzeWithGemini(input, env);
    return jsonResponse(metadata);
  } catch (error) {
    if (error instanceof RequestError) {
      const stage = error.code === 'invalid_json' ? 'request_parsing' : 'request_validation';
      logFailure(id, stage, error.code, error.status);
      return jsonResponse({error: error.code}, error.status);
    }
    if (error instanceof AnalysisError) {
      logFailure(id, error.stage, error.code, error.status, {
        upstreamStatus: error.upstreamStatus,
        timeoutMs: error.timeoutMs,
      });
      return jsonResponse({error: error.code}, error.status);
    }
    logFailure(id, 'internal', 'analysis_unavailable', 502);
    return jsonResponse({error: 'analysis_unavailable'}, 502);
  }
}

export default {fetch: handleRequest};
