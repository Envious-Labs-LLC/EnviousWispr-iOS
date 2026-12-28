import { ENDINGS, row } from "./row.js";

// A dictation is a few KB, but a snippet can put a long text of the person's own in it.
const LARGEST = 1024 * 1024;
const UUID = /^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/;
const TIME = /^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(\.\d{1,6})?Z$/;
const RESULTS = new Set([...ENDINGS, "polishing"]);
const POSTHOG = "https://us.i.posthog.com/batch/";

// Never says or logs anything about what was sent.
const answer = (status) => new Response(null, { status });

async function isKey(given, key) {
  if (!key || !given) return false;
  const hash = (text) => crypto.subtle.digest("SHA-256", new TextEncoder().encode(text));
  const [a, b] = (await Promise.all([hash(given), hash(key)])).map((sum) => new Uint8Array(sum));
  let difference = 0;
  for (let i = 0; i < a.length; i++) difference |= a[i] ^ b[i];
  return difference === 0;
}

/** The body, or null as soon as it is longer than it may be. */
async function read(request) {
  const chunks = [];
  let length = 0;
  for await (const chunk of request.body ?? []) {
    length += chunk.byteLength;
    if (length > LARGEST) return null;
    chunks.push(chunk);
  }
  return new Blob(chunks).text();
}

function parse(body) {
  let report;
  try {
    report = JSON.parse(body);
  } catch {
    return null;
  }
  const isRight =
    report !== null && typeof report === "object" &&
    UUID.test(report.id) && UUID.test(report.device) &&
    TIME.test(report.endedAt) && !Number.isNaN(Date.parse(report.endedAt)) &&
    RESULTS.has(report.facts?.result);
  return isRight ? report : null;
}

/** Whether PostHog took the row. It answers 200 also when it is over its limit and drops it. */
async function sendRow(report, env) {
  const sent = await fetch(POSTHOG, {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify({ api_key: env.POSTHOG_API_KEY, batch: [row(report)] }),
    signal: AbortSignal.timeout(10_000),
  });
  return sent.ok && !(await sent.json()).quota_limited?.length;
}

/** Keeps a report. A finished one is written once: null, or the answer that says why not. */
async function keep(report, body, bucket) {
  const key = `${report.device}/${report.id}.json`;
  const put = (onlyIf) =>
    bucket.put(key, body, { httpMetadata: { contentType: "application/json" }, onlyIf });
  const isNew = { etagDoesNotMatch: "*" };
  if (report.facts.result === "polishing") {
    // Words from before a polish never replace anything.
    await put(isNew);
    return null;
  }
  const kept = await bucket.get(key);
  if (!kept) return (await put(isNew)) ? null : 503;
  const before = await kept.text();
  if (before === body) return null;
  if (parse(before)?.facts.result !== "polishing") return 409;
  return (await put({ etagMatches: kept.etag })) ? null : 503;
}

export default {
  async fetch(request, env) {
    if (request.method !== "POST" || new URL(request.url).pathname !== "/v1/reports") {
      return answer(404);
    }
    const given = request.headers.get("authorization")?.replace(/^Bearer /, "");
    if (!(await isKey(given, env.REPORT_KEY))) return answer(401);
    const body = await read(request);
    if (body === null) return answer(413);
    const report = parse(body);
    if (!report) return answer(400);
    if (!(await env.PER_DEVICE.limit({ key: report.device })).success) return answer(429);

    try {
      const refused = await keep(report, body, env.REPORTS);
      if (refused) return answer(refused);
      if (report.facts.result !== "polishing" && !(await sendRow(report, env))) return answer(503);
    } catch {
      // The phone keeps the report and sends it again.
      return answer(503);
    }
    return answer(204);
  },
};
