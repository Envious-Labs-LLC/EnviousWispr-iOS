// The one PostHog row of a finished dictation. Only a field named here, with a value of its kind,
// leaves for PostHog. The dictated words are in `words`, which this file never reads.

const number = (value) => typeof value === "number" && Number.isFinite(value);
const flag = (value) => typeof value === "boolean";
const like = (pattern) => (value) => typeof value === "string" && pattern.test(value);
const oneOf = (...values) => (value) => values.includes(value);

const look = oneOf(
  "ready", "off", "waiting", "noRoom", "stoppedHere", "notReady", "cancelled", "held");

/** How a dictation can end. A report from before the end says "polishing" instead. */
export const ENDINGS = ["failed", "cancelled", "typed", "waiting"];

// The names and values are those of DictationReport in the app.
const FIELDS = {
  result: oneOf(...ENDINGS),
  problem: oneOf(
    "cannotRecord", "notEnoughMemory", "microphoneRefused", "microphoneSilent", "nothingHeard",
    "languageNotReady", "languageNotSupported", "transcriptionFailed"),
  origin: oneOf("keyboard", "in_app", "external_intent"),
  on_clipboard: flag,
  language: like(/^[a-z]{2,3}([-_][A-Za-z0-9]{2,8}){0,3}$/),
  speech_engine: oneOf("SpeechTranscriber", "DictationTranscriber"),
  seconds_recorded: number,
  seconds_to_write: number,
  seconds_to_polish: number,
  characters_before: number,
  characters_after: number,
  text_changed: flag,
  polish_route: oneOf("none", "eg1", "ownKey"),
  polish_skip: oneOf("tooShort", "onlySnippets", "gaveUp", "draftNotSaved", "choiceChanged"),
  polish_ran: flag,
  polish_accepted: flag,
  polish_fallback: oneOf(
    "emptyInput", "invalidConfiguration", "apiKeyMissing", "apiKeyUnreadable", "apiKeyRejected",
    "accessDenied", "modelUnavailable", "rateLimited", "outOfCredits", "inputTooLong",
    "contentBlocked", "outputTruncated", "emptyResponse", "badRequest", "redirectBlocked",
    "providerServerError", "timedOut", "cancelled", "networkError", "invalidResponse",
    "outputRejected"),
  polish_guard: oneOf(
    "snippets", "empty", "tooLong", "tooShort", "answeredAQuestion", "lostASymbol",
    "loneListItem", "code_shape_guard", "structured_output_guard", "imperative_execution_guard",
    "length_guard", "aggressive_shortening_guard"),
  eg1_at_start: look,
  eg1_at_start_free_mb: number,
  eg1_at_polish: look,
  eg1_at_polish_free_mb: number,
  eg1_closures: number,
  device_model: like(/^(iPhone|iPad|iPod)\d{1,3},\d{1,3}$/),
  os_version: like(/^\d{1,3}(\.\d{1,3}){0,3}$/),
  memory_gb: number,
  app_version: like(/^\d{1,4}(\.\d{1,4}){0,3}$/),
  app_build: like(/^\d{1,8}(\.\d{1,8}){0,2}$/),
  app_language: like(/^[a-z]{2,3}([-_][A-Za-z0-9]{2,8}){0,3}$/),
  full_access: flag,
  microphone_allowed: flag,
  keyboard_on: flag,
  eg1_downloaded: flag,
  eg1_prepared: flag,
  eg1_choice: oneOf("off", "waiting", "on"),
  polish_provider: oneOf("off", "claude", "gemini", "openAI"),
  cleanup_on: flag,
  own_words: number,
  snippets: number,
  free_mb: number,
  keyboard_in_use_mb: number,
  keyboard_most_mb_since_install: number,
  keyboard_limit_mb_since_install: number,
  memory_warnings: number,
  heat: oneOf("nominal", "fair", "serious", "critical"),
  low_power: flag,
  battery_percent: number,
  charging: flag,
  network: oneOf("wifi", "cellular", "other", "offline"),
  seconds_since_start: number,
  reports_left_out: number,
};

export const fieldNames = Object.keys(FIELDS);

export function row(report) {
  const facts = report.facts ?? {};
  const properties = {};
  for (const [name, isRight] of Object.entries(FIELDS)) {
    if (Object.hasOwn(facts, name) && isRight(facts[name])) properties[name] = facts[name];
  }
  return {
    event: "dictation.terminal",
    // The same report sent twice is the same row: its id, its device and its own time.
    uuid: report.id,
    distinct_id: report.device,
    timestamp: report.endedAt,
    properties: {
      ...properties,
      app: "enviouswispr-ios",
      environment: "testflight",
      take_id: report.id,
      $process_person_profile: false,
      $geoip_disable: true,
    },
  };
}
