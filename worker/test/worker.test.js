import assert from 'node:assert/strict';
import test from 'node:test';

import worker from '../src/index.js';

const endpoint = 'https://worker.example/analyze';
const token = 'demo-test-token';
const imageBase64 = btoa('fake image');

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

test('forwards a validated image using the configured model and schema', async () => {
  const originalFetch = globalThis.fetch;
  let upstreamRequest;
  globalThis.fetch = async (url, options) => {
    upstreamRequest = {url, options, body: JSON.parse(options.body)};
    return new Response(
      JSON.stringify({
        output_text: JSON.stringify({
          category: 'tops',
          subcategory: 'T-shirt',
          color: 'Blue',
          style: 'Casual',
          season: 'summer',
        }),
      }),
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
  const response = await worker.fetch(
    request({imageBase64, mimeType: 'image/jpeg'}, 'wrong-token'),
    environment(),
  );
  assert.equal(response.status, 401);
  assert.deepEqual(await response.json(), {error: 'unauthorized'});
});

test('rejects unsupported image types and oversized declared requests', async () => {
  const unsupported = await worker.fetch(
    request({imageBase64, mimeType: 'image/gif'}),
    environment(),
  );
  assert.equal(unsupported.status, 400);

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
});

test('enforces the Worker rate-limit binding', async () => {
  const response = await worker.fetch(
    request({imageBase64, mimeType: 'image/jpeg'}),
    environment({allowed: false}),
  );
  assert.equal(response.status, 429);
  assert.deepEqual(await response.json(), {error: 'rate_limited'});
});

test('rejects invalid or out-of-contract Gemini metadata', async () => {
  const originalFetch = globalThis.fetch;
  globalThis.fetch = async () =>
    new Response(
      JSON.stringify({
        output_text: JSON.stringify({
          category: 'tops',
          subcategory: 'T-shirt',
          color: 'Blue',
          style: 'Casual',
          season: 'summer',
          size: 'M',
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
    assert.deepEqual(await response.json(), {error: 'analysis_unavailable'});
  } finally {
    globalThis.fetch = originalFetch;
  }
});
