import { row } from "./row.js";

const LARGEST = 64 * 1024;
const UUID = /^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/;
const TIME = /^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(\.\d{1,6})?Z$/;
const RESULTS = new Set(["failed", "cancelled", "typed", "waiting", "polishing"]);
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

    const isFinal = report.facts.result !== "polishing";
    try {
      await env.REPORTS.put(`${report.device}/${report.id}.json`, body, {
        httpMetadata: { contentType: "application/json" },
        // Words from before a polish never replace the finished report.
        ...(isFinal ? {} : { onlyIf: { etagDoesNotMatch: "*" } }),
      });
      if (isFinal) {
        const sent = await fetch(POSTHOG, {
          method: "POST",
          headers: { "content-type": "application/json" },
          body: JSON.stringify({ api_key: env.POSTHOG_API_KEY, batch: [row(report)] }),
          signal: AbortSignal.timeout(10_000),
        });
        if (!sent.ok) return answer(503);
      }
    } catch {
      // The phone keeps the report and sends it again. Both writes may be repeated.
      return answer(503);
    }
    return answer(204);
  },
};
