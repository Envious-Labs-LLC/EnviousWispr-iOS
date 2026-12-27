## Summary
<!-- What does this PR do and why? For partial work on an issue, write "Part of #N" or "Updates #N" instead of "Closes #N". -->

## Changes
<!-- Bullet list of key changes. -->

-

## iOS Proof & Simulator vs Real-iPhone Honesty
- **HEAD SHA:** `<sha>`
- **Commands run:**
  - `<command> -> <PASS/FAIL + scope>`
- **Simulator-proven (state device model & iOS version when Simulator ran):**
  -
- **Unverified on physical iPhone hardware (state explicitly unless proven on TestFlight or Corellium Solo):**
  - Keyboard extension dynamic Jetsam headroom, Apple Neural Engine speed, thermal/battery impact, VoiceOver live audio, AirPods/Bluetooth routing, and live Action Button behavior.

## Codex Review & Catalog Status
- [ ] Codex diff review verdict: `<CLEAN / exempt reason per GR-REVIEW-GATE>` at `<SHA>` (receipt: `<artifact run path>`)
- [ ] Product catalog status (`~/.claude/knowledge/enviouswispr/`): `<added/updated row for user-visible change | N/A (internal/CI/docs only)>`

## Known limits
<!-- Leftovers this PR does not fix: what it is, why it is not fixed here, and which follow-up owns it. Write "None" when there are none. -->

-

## Pre-Merge Checklist
- [ ] `xcrun swift-format lint --strict` passes on changed Swift files
- [ ] Zero hardcoded API keys, secrets, or private files (`.claude/`, `CLAUDE.md`, `AGENTS.md`, `docs/internal/`)
- [ ] Zero AI attribution trailers (`Co-Authored-By:` AI or `Generated with`) and zero literal em/en dashes (`U+2014`/`U+2013`) in public copy
