import assert from "node:assert/strict";
import { afterEach, beforeEach, test } from "node:test";
import worker from "../src/index.js";
import { fieldNames } from "../src/row.js";

const id = "0b6f1c3e-8a52-4a7e-9d0c-5f3e2b1a4c6d";
const device = "3f9a1c00-1111-4222-8333-444455556666";
let stored, writes, rows, posthog, allowed, r2;
const realFetch = globalThis.fetch;

beforeEach(() => {
  stored = new Map();
  writes = 0;
  rows = [];
  posthog = () => new Response("{}");
  allowed = true;
  r2 = () => {};
  globalThis.fetch = async (url, options) => {
    assert.equal(url, "https://us.i.posthog.com/batch/");
    const answer = posthog();
    if (answer.ok) rows.push(...JSON.parse(options.body).batch);
    return answer;
  };
});
afterEach(() => { globalThis.fetch = realFetch; });

const env = {
  REPORT_KEY: "right",
  POSTHOG_API_KEY: "phc",
  PER_DEVICE: { limit: async () => ({ success: allowed }) },
  REPORTS: {
    put: async (key, body, options) => {
      r2();
      const { etagDoesNotMatch, etagMatches } = options.onlyIf ?? {};
      if (etagDoesNotMatch === "*" && stored.has(key)) return null;
      if (etagMatches !== undefined && etagMatches !== stored.get(key)) return null;
      stored.set(key, body);
      writes += 1;
      return {};
    },
    get: async (key) => {
      const body = stored.get(key);
      return body === undefined ? null : { etag: body, text: async () => body };
    },
  },
};

const report = (facts = {}, more = {}) => ({
  id, device, endedAt: "2026-12-28T23:59:59.500Z",
  words: { heard: "zebra one", before: "zebra two", after: "zebra three" },
  facts: { result: "typed", ...facts }, ...more,
});

async function send(body, { key = "right", method = "POST", path = "/v1/reports" } = {}) {
  const request = new Request(`https://example.test${path}`, {
    method, headers: { authorization: `Bearer ${key}` },
    body: method === "POST" ? (typeof body === "string" ? body : JSON.stringify(body)) : undefined,
  });
  return (await worker.fetch(request, env)).status;
}

test("a report is kept whole, and its row has no words", async () => {
  assert.equal(await send(report({ memory_gb: 8, polish_route: "eg1" })), 204);
  assert.match(stored.get(`${device}/${id}.json`), /zebra three/);
  assert.equal(rows.length, 1);
  assert.equal(rows[0].properties.memory_gb, 8);
  assert.equal(rows[0].properties.app, "enviouswispr-ios");
  assert.equal(rows[0].properties.$process_person_profile, false);
  assert.equal(rows[0].properties.$geoip_disable, true);
  assert.doesNotMatch(JSON.stringify(rows), /zebra/);
});

test("words in any field, known or not, never reach the row", async () => {
  const facts = Object.fromEntries(fieldNames.map((name) => [name, "zebra"]));
  assert.equal(await send(report({ ...facts, result: "typed", zebra: 1, note: "zebra" })), 204);
  assert.doesNotMatch(JSON.stringify(rows), /zebra/);
  assert.equal(rows[0].properties.result, "typed");
});

test("the same report again is the same row", async () => {
  await send(report());
  await send(report());
  const [first, second] = rows;
  assert.deepEqual(first, second);
  assert.equal(writes, 1);
  assert.equal(first.uuid, id);
  assert.equal(first.distinct_id, device);
  assert.equal(first.timestamp, "2026-12-28T23:59:59.500Z");
});

test("a checkpoint makes no row and never replaces the finished report", async () => {
  const early = report({ result: "polishing" }, { words: { before: "early" } });
  assert.equal(await send(early), 204);
  assert.equal(rows.length, 0);
  assert.match(stored.get(`${device}/${id}.json`), /early/);
  assert.equal(await send(report()), 204);
  assert.equal(await send(early), 204);
  assert.doesNotMatch(stored.get(`${device}/${id}.json`), /early/);
  assert.equal(rows.length, 1);
});

test("a finished report is never replaced by another", async () => {
  await send(report());
  assert.equal(await send(report({ result: "cancelled" })), 409);
  assert.match(stored.get(`${device}/${id}.json`), /"typed"/);
  assert.equal(rows.length, 1);
});

test("a wrong key, a wrong shape and too much are refused", async () => {
  assert.equal(await send(report(), { key: "wrong" }), 401);
  assert.equal(await send(report(), { key: "" }), 401);
  assert.equal(await send("not json"), 400);
  assert.equal(await send("null"), 400);
  assert.equal(await send(report({}, { id: "../other" })), 400);
  assert.equal(await send(report({}, { device: "x" })), 400);
  assert.equal(await send(report({}, { endedAt: "today" })), 400);
  assert.equal(await send(report({ result: "zebra" })), 400);
  assert.equal(await send(report({}, { words: "a".repeat(1025 * 1024) })), 413);
  assert.equal(stored.size, 0);
});

test("nothing can be read back", async () => {
  await send(report());
  assert.equal(await send(null, { method: "GET" }), 404);
  assert.equal(await send(null, { method: "GET", path: `/${device}/${id}.json` }), 404);
  assert.equal(await send(report(), { path: "/" }), 404);
});

test("when a place fails the phone keeps the report", async () => {
  posthog = () => new Response("", { status: 500 });
  assert.equal(await send(report()), 503);
  posthog = () => new Response('{"status":1,"quota_limited":["events"]}');
  assert.equal(await send(report()), 503);
  rows = [];
  posthog = () => { throw new Error("no network"); };
  assert.equal(await send(report()), 503);
  posthog = () => new Response("{}");
  stored.clear();
  r2 = () => { throw new Error("down"); };
  assert.equal(await send(report()), 503);
  assert.equal(rows.length, 0);
});

test("a device that sends too much is told to wait", async () => {
  allowed = false;
  assert.equal(await send(report()), 429);
  assert.equal(stored.size, 0);
});
