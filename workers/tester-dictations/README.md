# Reports of tester builds

A Cloudflare Worker that takes the reports of tester builds of the iPhone app. App Store builds do not contain the code that sends them.

`POST /v1/reports`, with `Authorization: Bearer <REPORT_KEY>` and up to 64 KB of JSON:

- `id`: the dictation's id, a lowercase UUID
- `device`: a random id the tester build made for this iPhone, a lowercase UUID
- `endedAt`: when the dictation ended, in UTC
- `words`: what was heard, and the text before and after polish
- `facts`: everything else, by the names in `src/row.js`

What it does with one:

1. Writes it whole, once, to the private R2 bucket `ew-ios-tester-dictations`, as `<device>/<id>.json`. The bucket deletes it after 30 days.
2. Sends one `dictation.terminal` row to PostHog for a finished dictation. Only the fields `src/row.js` names can be in it, never the words.

It answers 204 when both are done and 503 when either failed, and then the iPhone sends the report again. A finished report is never replaced: another one with its id gets 409. There is no way to read a report back through it, and it keeps no logs.

## Test

`node --test`, in this folder.

## Set up, once

In this folder, signed in to Cloudflare:

    npx wrangler r2 bucket create ew-ios-tester-dictations
    npx wrangler r2 bucket lifecycle add ew-ios-tester-dictations delete-after-30-days --expire-days 30
    npx wrangler deploy
    npx wrangler secret put REPORT_KEY
    npx wrangler secret put POSTHOG_API_KEY

Until `REPORT_KEY` is there it takes nothing. PostHog answers 200 to a wrong key, so after setting or changing `POSTHOG_API_KEY`, send a made-up finished report and find its row in PostHog by `take_id`. Then delete that report from the bucket.

`npx wrangler deploy` again for each change.
