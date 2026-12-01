const MAX_IMAGE_BYTES = 4 * 1024 * 1024;
const MAX_REQUEST_BYTES = 5_700_000;
const MAX_BASE64_LENGTH = Math.ceil(MAX_IMAGE_BYTES / 3) * 4;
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
const METADATA_KEYS = new Set([
  'category',
  'subcategory',
  'color',
  'style',
  'season',
]);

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

class RequestError extends Error {
  constructor(status, code) {
    super(code);
    this.status = status;
    this.code = code;
  }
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
  const padding = encoded.endsWith('==') ? 2 : encoded.endsWith('=') ? 1 : 0;
  const decodedBytes = (encoded.length * 3) / 4 - padding;
  if (decodedBytes <= 0 || decodedBytes > MAX_IMAGE_BYTES) {
    throw new RequestError(413, 'image_too_large');
  }
  try {
    atob(encoded);
  } catch {
    throw new RequestError(400, 'invalid_image');
  }
  return {imageBase64: encoded, mimeType: value.mimeType};
}

function extractOutputText(value) {
  if (typeof value?.output_text === 'string') return value.output_text;
  if (typeof value?.interaction?.output_text === 'string') {
    return value.interaction.output_text;
  }
  if (typeof value?.interaction?.outputText === 'string') {
    return value.interaction.outputText;
  }
  return null;
}

function validateMetadata(value) {
  if (
    value == null ||
    typeof value !== 'object' ||
    Array.isArray(value) ||
    Object.keys(value).length !== METADATA_KEYS.size ||
    Object.keys(value).some((key) => !METADATA_KEYS.has(key)) ||
    !CATEGORIES.includes(value.category) ||
    !SEASONS.includes(value.season)
  ) {
    throw new Error('invalid_metadata');
  }
  const normalized = {};
  for (const field of ['subcategory', 'color', 'style']) {
    if (typeof value[field] !== 'string') throw new Error('invalid_metadata');
    normalized[field] = value[field].trim();
    if (normalized[field].length > 40) throw new Error('invalid_metadata');
  }
  if (normalized.color.length === 0) throw new Error('invalid_metadata');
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
  const timer = setTimeout(() => controller.abort(), 12_000);
  try {
    const response = await fetch(GEMINI_URL, {
      method: 'POST',
      signal: controller.signal,
      headers: {
        'Content-Type': 'application/json',
        'x-goog-api-key': env.GEMINI_API_KEY,
        'Api-Revision': '2026-05-20',
      },
      body: JSON.stringify({
        model: env.GEMINI_MODEL || DEFAULT_MODEL,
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
    if (!response.ok) throw new Error('upstream_error');
    const payload = await response.json();
    const outputText = extractOutputText(payload);
    if (outputText == null) throw new Error('invalid_upstream_response');
    return validateMetadata(JSON.parse(outputText));
  } finally {
    clearTimeout(timer);
  }
}

export async function handleRequest(request, env) {
  const url = new URL(request.url);
  if (request.method === 'GET' && url.pathname === '/health') {
    return jsonResponse({status: 'ok'});
  }
  if (request.method !== 'POST' || url.pathname !== '/analyze') {
    return jsonResponse({error: 'not_found'}, 404);
  }
  if (!env.GEMINI_API_KEY || !env.DEMO_ACCESS_TOKEN || !env.ANALYSIS_RATE_LIMITER) {
    return jsonResponse({error: 'service_not_configured'}, 503);
  }

  const token = bearerToken(request);
  if (token.length === 0 || token !== env.DEMO_ACCESS_TOKEN) {
    return jsonResponse({error: 'unauthorized'}, 401);
  }
  const limit = await env.ANALYSIS_RATE_LIMITER.limit({
    key: await rateLimitKey(token),
  });
  if (!limit.success) return jsonResponse({error: 'rate_limited'}, 429);

  try {
    const input = validateImageRequest(await readJsonBody(request));
    const metadata = await analyzeWithGemini(input, env);
    return jsonResponse(metadata);
  } catch (error) {
    if (error instanceof RequestError) {
      return jsonResponse({error: error.code}, error.status);
    }
    return jsonResponse({error: 'analysis_unavailable'}, 502);
  }
}

export default {fetch: handleRequest};

export {metadataSchema};
