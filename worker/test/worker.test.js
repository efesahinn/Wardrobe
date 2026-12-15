import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import test from 'node:test';

import worker from '../src/index.js';

const endpoint = 'https://worker.example/analyze';
const token = 'demo-test-token';
const base64Bytes = (bytes) => btoa(String.fromCharCode(...bytes));
const imageBase64 = base64Bytes([0xff, 0xd8, 0xff, 0xd9]);
const pngBase64 = base64Bytes([
  0x89,
  0x50,
  0x4e,
  0x47,
  0x0d,
  0x0a,
  0x1a,
  0x0a,
]);

function geminiInteraction(metadata) {
  return {
    id: 'interaction-test-id',
    status: 'completed',
    steps: [
      {type: 'thought', signature: 'test-signature'},
      {
        type: 'model_output',
        content: [{type: 'text', text: JSON.stringify(metadata)}],
      },
    ],
    object: 'interaction',
    model: 'gemini-3.5-flash-lite',
  };
}

function environment({allowed = true} = {}) {
  return {
    GEMINI_API_KEY: 'worker-secret-only',
    GEMINI_MODEL: 'gemini-3.5-flash-lite',
    DEMO_ACCESS_TOKEN: token,
    ANALYSIS_RATE_LIMITER: {
      async limit() {
        return {success: allowed};
      },
    },
  };
}

function request(body, accessToken = token) {
  return new Request(endpoint, {
    method: 'POST',
    headers: {
      Authorization: `Bearer ${accessToken}`,
      'Content-Type': 'application/json',
    },
    body: JSON.stringify(body),
  });
}

async function captureFailure(run) {
  const originalError = console.error;
  const failures = [];
  console.error = (message) => failures.push(JSON.parse(message));
  try {
    const response = await run();
    assert.equal(failures.length, 1);
    const failure = failures[0];
    assert.match(
      failure.requestId,
      /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i,
    );
    const serialized = JSON.stringify(failure);
    for (const forbidden of [
      token,
      'worker-secret-only',
      imageBase64,
      'Authorization',
      'headers',
      'imageBase64',
      'body',
    ]) {
      assert.equal(serialized.includes(forbidden), false);
    }
    return {response, failure};
  } finally {
    console.error = originalError;
  }
}

test('forwards a validated image using the configured model and schema', async () => {
  const originalFetch = globalThis.fetch;
  let upstreamRequest;
  globalThis.fetch = async (url, options) => {
    upstreamRequest = {url, options, body: JSON.parse(options.body)};
    return new Response(
      JSON.stringify(
        geminiInteraction({
          category: 'tops',
          subcategory: 'T-shirt',
          color: 'Blue',
          style: 'Casual',
          season: 'summer',
        }),
      ),
      {status: 200, headers: {'Content-Type': 'application/json'}},
    );
  };
  try {
    const response = await worker.fetch(
      request({imageBase64, mimeType: 'image/jpeg'}),
      environment(),
    );
    assert.equal(response.status, 200);
    assert.deepEqual(await response.json(), {
      category: 'tops',
      subcategory: 'T-shirt',
      color: 'Blue',
      style: 'Casual',
      season: 'summer',
    });
    assert.equal(
      upstreamRequest.url,
      'https://generativelanguage.googleapis.com/v1beta/interactions',
    );
    assert.equal(upstreamRequest.options.headers['x-goog-api-key'], 'worker-secret-only');
    assert.equal(upstreamRequest.body.model, 'gemini-3.5-flash-lite');
    assert.equal(upstreamRequest.body.store, false);
    assert.equal(upstreamRequest.body.input[1].data, imageBase64);
    assert.equal(upstreamRequest.body.response_format.mime_type, 'application/json');
    assert.equal(
      Object.hasOwn(upstreamRequest.body.response_format.schema.properties, 'size'),
      false,
    );
  } finally {
    globalThis.fetch = originalFetch;
  }
});

test('rejects missing demo access before calling Gemini', async () => {
  const {response, failure} = await captureFailure(() =>
    worker.fetch(
      request({imageBase64, mimeType: 'image/jpeg'}, 'wrong-token'),
      environment(),
    ),
  );
  assert.equal(response.status, 401);
  assert.deepEqual(await response.json(), {error: 'unauthorized'});
  assert.equal(failure.stage, 'authentication');
  assert.equal(failure.code, 'unauthorized');
  assert.equal(failure.status, 401);
});

test('rejects unsupported, mismatched, and oversized image requests', async () => {
  const originalFetch = globalThis.fetch;
  let upstreamCalls = 0;
  globalThis.fetch = async () => {
    upstreamCalls++;
    throw new Error('Gemini should not be called');
  };
  try {
    const unsupported = await worker.fetch(
      request({imageBase64, mimeType: 'image/gif'}),
      environment(),
    );
    assert.equal(unsupported.status, 400);

    const mismatched = await worker.fetch(
      request({imageBase64: pngBase64, mimeType: 'image/jpeg'}),
      environment(),
    );
    assert.equal(mismatched.status, 400);
    assert.deepEqual(await mismatched.json(), {error: 'image_signature_mismatch'});

    const oversized = new Request(endpoint, {
      method: 'POST',
      headers: {
        Authorization: `Bearer ${token}`,
        'Content-Type': 'application/json',
        'Content-Length': '6000000',
      },
      body: '{}',
    });
    const oversizedResponse = await worker.fetch(oversized, environment());
    assert.equal(oversizedResponse.status, 413);
    assert.equal(upstreamCalls, 0);
  } finally {
    globalThis.fetch = originalFetch;
  }
});

test('enforces the Worker rate-limit binding', async () => {
  const response = await worker.fetch(
    request({imageBase64, mimeType: 'image/jpeg'}),
    environment({allowed: false}),
  );
  assert.equal(response.status, 429);
  assert.deepEqual(await response.json(), {error: 'rate_limited'});
});

test('fails closed with sanitized diagnostics when the rate limiter fails', async () => {
  const originalFetch = globalThis.fetch;
  let upstreamCalls = 0;
  globalThis.fetch = async () => {
    upstreamCalls++;
    throw new Error('Gemini must not be called');
  };
  const env = environment();
  env.ANALYSIS_RATE_LIMITER.limit = async () => {
    throw new Error(`Rate limiter failed for ${token}`);
  };

  try {
    const {response, failure} = await captureFailure(() =>
      worker.fetch(request({imageBase64, mimeType: 'image/jpeg'}), env),
    );
    assert.equal(response.status, 503);
    assert.deepEqual(await response.json(), {error: 'rate_limiter_unavailable'});
    assert.equal(failure.stage, 'rate_limit');
    assert.equal(failure.code, 'rate_limiter_unavailable');
    assert.equal(failure.status, 503);
    assert.equal(upstreamCalls, 0);
  } finally {
    globalThis.fetch = originalFetch;
  }
});

test('rejects invalid or out-of-contract Gemini metadata', async () => {
  const originalFetch = globalThis.fetch;
  globalThis.fetch = async () =>
    new Response(
      JSON.stringify(
        geminiInteraction({
          category: 'tops',
          subcategory: 'T-shirt',
          color: 'Blue',
          style: 'Casual',
          season: 'summer',
          size: 'M',
        }),
      ),
      {status: 200},
    );
  try {
    const response = await worker.fetch(
      request({imageBase64, mimeType: 'image/jpeg'}),
      environment(),
    );
    assert.equal(response.status, 502);
    assert.deepEqual(await response.json(), {error: 'upstream_metadata_invalid'});
  } finally {
    globalThis.fetch = originalFetch;
  }
});

test('validates required metadata keys and normalized text limits', async () => {
  const metadata = {
    category: 'accessories',
    subcategory: ' ',
    color: 'Blue',
    style: ` ${'x'.repeat(40)} `,
    season: 'allSeasons',
  };
  let reply = metadata;
  const originalFetch = globalThis.fetch;
  globalThis.fetch = async () =>
    Response.json(geminiInteraction(reply));
  const analyze = () =>
    worker.fetch(request({imageBase64, mimeType: 'image/jpeg'}), environment());

  try {
    const response = await analyze();
    assert.equal(response.status, 200);
    assert.deepEqual(await response.json(), {
      ...metadata,
      subcategory: '',
      style: 'x'.repeat(40),
    });

    const missingSubcategory = {...metadata};
    delete missingSubcategory.subcategory;
    for (const invalid of [
      missingSubcategory,
      {...metadata, color: ' '},
      {...metadata, style: 'x'.repeat(41)},
    ]) {
      reply = invalid;
      const {response, failure} = await captureFailure(analyze);
      assert.equal(response.status, 502);
      assert.equal(failure.stage, 'gemini_metadata_validation');
      assert.deepEqual(await response.json(), {error: 'upstream_metadata_invalid'});
    }
  } finally {
    globalThis.fetch = originalFetch;
  }
});

test('rejects SDK convenience output that is absent from raw REST responses', async () => {
  const originalFetch = globalThis.fetch;
  globalThis.fetch = async () =>
    new Response(
      JSON.stringify({
        status: 'completed',
        output_text: JSON.stringify({
          category: 'tops',
          subcategory: 'T-shirt',
          color: 'Blue',
          style: 'Casual',
          season: 'summer',
        }),
      }),
      {status: 200},
    );
  try {
    const response = await worker.fetch(
      request({imageBase64, mimeType: 'image/jpeg'}),
      environment(),
    );
    assert.equal(response.status, 502);
    assert.deepEqual(await response.json(), {error: 'upstream_response_invalid'});
  } finally {
    globalThis.fetch = originalFetch;
  }
});

test('distinguishes sanitized upstream authentication and quota failures', async () => {
  const originalFetch = globalThis.fetch;
  try {
    for (const scenario of [
      {
        upstreamStatus: 401,
        responseStatus: 502,
        code: 'upstream_authentication_failed',
        stage: 'gemini_authentication',
      },
      {
        upstreamStatus: 429,
        responseStatus: 503,
        code: 'upstream_quota_exceeded',
        stage: 'gemini_quota',
      },
    ]) {
      globalThis.fetch = async () => new Response('', {status: scenario.upstreamStatus});
      const {response, failure} = await captureFailure(() =>
        worker.fetch(
          request({imageBase64, mimeType: 'image/jpeg'}),
          environment(),
        ),
      );
      assert.equal(response.status, scenario.responseStatus);
      assert.deepEqual(await response.json(), {error: scenario.code});
      assert.equal(failure.stage, scenario.stage);
      assert.equal(failure.upstreamStatus, scenario.upstreamStatus);
    }
  } finally {
    globalThis.fetch = originalFetch;
  }
});

test('distinguishes sanitized response parsing and timeout failures', async () => {
  const originalFetch = globalThis.fetch;
  try {
    globalThis.fetch = async () => new Response('not-json', {status: 200});
    const parsing = await captureFailure(() =>
      worker.fetch(
        request({imageBase64, mimeType: 'image/jpeg'}),
        environment(),
      ),
    );
    assert.equal(parsing.response.status, 502);
    assert.deepEqual(await parsing.response.json(), {
      error: 'upstream_response_invalid',
    });
    assert.equal(parsing.failure.stage, 'gemini_response_parse');

    globalThis.fetch = async () => {
      const error = new Error('synthetic timeout');
      error.name = 'AbortError';
      throw error;
    };
    const timeout = await captureFailure(() =>
      worker.fetch(
        request({imageBase64, mimeType: 'image/jpeg'}),
        environment(),
      ),
    );
    assert.equal(timeout.response.status, 504);
    assert.deepEqual(await timeout.response.json(), {error: 'upstream_timeout'});
    assert.equal(timeout.failure.stage, 'gemini_timeout');
    assert.equal(timeout.failure.timeoutMs, 12_000);
  } finally {
    globalThis.fetch = originalFetch;
  }
});

test('enables persistent invocation logging in Wrangler configuration', () => {
  const config = readFileSync(new URL('../wrangler.toml', import.meta.url), 'utf8');
  assert.match(config, /\[observability\][\s\S]*enabled = true/);
  assert.match(config, /\[observability\.logs\][\s\S]*invocation_logs = true/);
  assert.match(config, /\[observability\.logs\][\s\S]*head_sampling_rate = 1/);
});

const stylistItems = [
  {id: 'top-1', category: 'tops', color: 'Blue', season: 'summer', subcategory: 'T-shirt', style: 'casual'},
  {id: 'bottom-1', category: 'bottoms', color: 'Black', season: 'allSeasons', subcategory: '', style: ''},
  {id: 'shoe-1', category: 'shoes', color: 'White', season: 'allSeasons', subcategory: '', style: ''},
];
const stylistBody = {prompt: 'Bugün rahat bir kombin istiyorum', items: stylistItems,
  weather: {temperatureC: 25, precipitationMm: 0, weatherCode: 1}};
function stylistRequest(body = stylistBody, accessToken = token) {
  return new Request('https://worker.example/stylist', {
    method: 'POST',
    headers: {'Authorization': `Bearer ${accessToken}`, 'Content-Type': 'application/json'},
    body: JSON.stringify(body),
  });
}

test('stylist sends metadata only and returns owned complete outfits', async () => {
  const originalFetch = globalThis.fetch;
  let upstream;
  globalThis.fetch = async (_url, options) => {
    upstream = JSON.parse(options.body);
    return new Response(JSON.stringify(geminiInteraction({outfits: [{
      itemIds: ['top-1', 'bottom-1', 'shoe-1'], explanation: 'Rahat ve serin tutar.',
    }]})), {status: 200});
  };
  try {
    const response = await worker.fetch(stylistRequest(), environment());
    assert.equal(response.status, 200);
    assert.equal((await response.json()).outfits[0].itemIds[0], 'top-1');
    assert.equal(upstream.store, false);
    assert.equal(upstream.input.length, 1);
    const sent = JSON.stringify(upstream);
    for (const forbidden of ['imageBase64', 'image_reference', 'calendar', 'size']) {
      assert.equal(sent.includes(forbidden), false);
    }
  } finally { globalThis.fetch = originalFetch; }
});

test('stylist rejects extra personal data and unauthorized requests before Gemini', async () => {
  const originalFetch = globalThis.fetch;
  globalThis.fetch = async () => { throw new Error('Gemini must not be called'); };
  try {
    assert.equal((await worker.fetch(stylistRequest({...stylistBody, imageBase64}), environment())).status, 400);
    assert.equal((await worker.fetch(stylistRequest(stylistBody, 'wrong'), environment())).status, 401);
    assert.equal((await worker.fetch(stylistRequest(), environment({allowed: false}))).status, 429);
  } finally { globalThis.fetch = originalFetch; }
});

test('stylist rejects invented and incomplete outfits without logging prompts', async () => {
  const originalFetch = globalThis.fetch;
  const originalError = console.error;
  const logs = [];
  console.error = (message) => logs.push(message);
  try {
    for (const itemIds of [['invented', 'bottom-1', 'shoe-1'], ['top-1', 'shoe-1']]) {
      globalThis.fetch = async () => new Response(JSON.stringify(geminiInteraction({outfits: [{
        itemIds, explanation: 'Looks good',
      }]})), {status: 200});
      const response = await worker.fetch(stylistRequest(), environment());
      assert.equal(response.status, 502);
      assert.deepEqual(await response.json(), {error: 'upstream_metadata_invalid'});
    }
    assert.equal(logs.some((entry) => entry.includes(stylistBody.prompt)), false);
  } finally { globalThis.fetch = originalFetch; console.error = originalError; }
});

test('stylist rejects owned outfits with invalid category combinations', async () => {
  const originalFetch = globalThis.fetch;
  const extra = [
    {...stylistItems[2], id: 'shoe-2'},
    {...stylistItems[0], id: 'top-2'},
    {...stylistItems[0], id: 'dress-1', category: 'dresses'},
  ];
  const body = {...stylistBody, items: [...stylistItems, ...extra]};
  try {
    for (const itemIds of [
      ['top-1', 'bottom-1', 'shoe-1', 'shoe-2'],
      ['top-1', 'top-2', 'bottom-1', 'shoe-1'],
      ['dress-1', 'top-1', 'shoe-1'],
    ]) {
      globalThis.fetch = async () => new Response(JSON.stringify(geminiInteraction({outfits: [{
        itemIds, explanation: 'Looks good',
      }]})), {status: 200});
      const response = await worker.fetch(stylistRequest(body), environment());
      assert.equal(response.status, 502);
      assert.deepEqual(await response.json(), {error: 'upstream_metadata_invalid'});
    }
  } finally { globalThis.fetch = originalFetch; }
});
