# Ported Deterministic Cleanup from EnviousWispr (macOS)

This document records the macOS source provenance, exact commit SHAs, iPhone adaptations, memory-safety omissions, and third-party resource attributions for the deterministic `TextCleanup` pipeline in `Packages/EnviousWisprCore/`.

## Public Entry Point

`Packages/EnviousWisprCore/Sources/EnviousWisprCore/TextCleanup/TextCleanup.swift` exposes a single synchronous, pure-Foundation, `Sendable` API (`CustomWordEntry`, `TextCleanupOptions`, `TextCleanup.clean(_:)`) runnable inside both the containing iOS app and the memory-constrained keyboard extension.

Pipeline order inside `TextCleanup.clean(_:)`:

1. Empty and whitespace-only inputs short-circuit to `""`.
2. Custom dictionary word correction (`WordCorrector`), precomputing `WordCorrector.Lookups` once in `TextCleanup.init(dictionary:options:)`. Canonical tokens from user `CustomWordEntry` items are recorded so filler removal never deletes them.
3. Filler removal (`FillerRemoval.removingFillers`) when `options.removeFillers == true`, keeping the `#2728` digit-unit lookbehind guards (`5 mm`, `10 ah`), language-protected lexical collisions (`de`, `nl`, `da`, `no`, `pt`, `sv`, `sl`, `hr`, `is`, plus all-language protection when `LanguageNormalizer.baseCode(options.language)` is `nil`), and custom dictionary token protections.
4. Inverse text normalization and spoken punctuation (`InverseTextNormalizer`):
   - English route (`baseLanguage == "en"`): `normalize(_:spokenPunctuation:)` when `options.normalizeText == true`, or `normalizeSpokenPunctuationOnly(_:)` when `options.normalizeText == false && options.spokenPunctuation == true`.
   - Non-English or unrecognized route (`baseLanguage != "en"`): `neutralSubset(_:savedAddresses:german:)` when `options.normalizeText == true`, followed by `applyStartWordPunctuation(_:language:startWord:englishPeriodWord:protectedSentinels:)` and sentence-start capitalization when `options.spokenPunctuation == true` and `SpokenPunctuationRules` has a table and non-empty default start word for `baseLanguage` (unsupported or `nil` languages never fall back to English rules).

## Mac Source Provenance Table

All source commit SHAs below were read from `/Users/m4pro_sv/Developer/EnviousLabs/EnviousWispr` (`git log -1 --format=%H -- <path>`).

| Mac Source Path | Commit SHA | Destination Path (`Packages/EnviousWisprCore/`) | Adaptation / Notes |
|---|---|---|---|
| `Sources/EnviousWisprPipeline/FillerRemovalStep.swift` | `11a5c30ae184750ea298d1c3cc2a0b01ff22fbb4` | `Sources/EnviousWisprCore/TextCleanup/FillerRemoval.swift` | Ported `fillerPattern`, `#2728` unit guards, `languageProtectedTokens`, and `removingFillers`; stripped `AppLogger`, `OSLog`, and async `TextProcessingStep`; added `extraProtectedTokens` and `[ \t]{2,}` space collapse to keep intentional line breaks. |
| `Sources/EnviousWisprCore/LanguageTypes.swift` | `4dc839fcf57a918fbad5847ecf027f606ee5633f` | `Sources/EnviousWisprCore/TextCleanup/LanguageTypes.swift` | Ported `LanguageNormalizer.baseCode(_:)` and `LanguageScriptGuardrail`; omitted `FoundationModels` helper and Whisper/session-memory types not used by `TextCleanup`. |
| `Sources/EnviousWisprCore/CustomWord.swift` | `dc6771b181c148624661f5a7e30846b2e3551a28` | `Sources/EnviousWisprCore/TextCleanup/CustomWord.swift` | Ported internal `CustomWord` model (`package` visibility), backed by public `CustomWordEntry`. |
| `Sources/EnviousWisprPostProcessing/WordCorrector.swift` | `dc6771b181c148624661f5a7e30846b2e3551a28` | `Sources/EnviousWisprCore/TextCleanup/WordCorrector.swift` | Ported 6-pass matcher, `#3893` punctuation/stopword guards, `#638` scale/length thresholds, and `#5177` `LevenshteinScratch` (`package` visibility). Stripped `os` `Logger` and `#if DEBUG` logger blocks; inlined `isLatin(_:)` from `CorrectionCandidateFilter.swift` (`808e684af2ac5651d21ca966663eab3da286dc62:428-438`); compared space-joined `raw` against `owner.canonical` in `compoundMatch` / `ownerIntercepts` so spaced capitalized compounds (`Open A I` -> `OpenAI`) join cleanly. |
| `Sources/EnviousWisprPostProcessing/InverseTextNormalizerSupport.swift` | `e7dd1f5867719b63d81627c3feff0b8a4db893ad` | `Sources/EnviousWisprCore/TextCleanup/InverseTextNormalizerSupport.swift` | Ported verbatim (internal helpers, `RegexCache`, `NSRegularExpression` wrappers). |
| `Sources/EnviousWisprPostProcessing/InverseTextNormalizer.swift` | `edb6b7d8dbb55c6e84d3e670510432e0732fd90b` | `Sources/EnviousWisprCore/TextCleanup/InverseTextNormalizer.swift` | Ported core English ITN + `applyPunct` (`package` visibility); added `normalizeSpokenPunctuationOnly` and `capitalizingSentenceStarts` for `normalizeText == false` mode. |
| `Sources/EnviousWisprPostProcessing/InverseTextNormalizer+FirstNames.swift` | `808e684af2ac5651d21ca966663eab3da286dc62` | `Sources/EnviousWisprCore/TextCleanup/InverseTextNormalizer+FirstNames.swift` | Ported verbatim (embedded Swift `Set<String>`; does not bundle `given-names.txt`). |
| `Sources/EnviousWisprPostProcessing/InverseTextNormalizer+FullNameAddresses.swift` | `6c97428cb68682182596ac27479ef612c6b7ecb2` | `Sources/EnviousWisprCore/TextCleanup/InverseTextNormalizer+FullNameAddresses.swift` | Ported verbatim (`import EnviousWisprCore` removed). |
| `Sources/EnviousWisprPostProcessing/InverseTextNormalizer+JoinedAddresses.swift` | `6c97428cb68682182596ac27479ef612c6b7ecb2` | `Sources/EnviousWisprCore/TextCleanup/InverseTextNormalizer+JoinedAddresses.swift` | Ported verbatim (`import EnviousWisprCore` removed). |
| `Sources/EnviousWisprPostProcessing/InverseTextNormalizer+JoinedNeutralAddresses.swift` | `808e684af2ac5651d21ca966663eab3da286dc62` | `Sources/EnviousWisprCore/TextCleanup/InverseTextNormalizer+JoinedNeutralAddresses.swift` | Ported verbatim. |
| `Sources/EnviousWisprPostProcessing/InverseTextNormalizer+LostAtSign.swift` | `6c97428cb68682182596ac27479ef612c6b7ecb2` | `Sources/EnviousWisprCore/TextCleanup/InverseTextNormalizer+LostAtSign.swift` | Ported verbatim (`import EnviousWisprCore` removed). |
| `Sources/EnviousWisprPostProcessing/InverseTextNormalizer+NeutralAddresses.swift` | `4d3014c893cbafdcf35b589602f82ea9dfc7c65c` | `Sources/EnviousWisprCore/TextCleanup/InverseTextNormalizer+NeutralAddresses.swift` | Ported verbatim. |
| `Sources/EnviousWisprPostProcessing/InverseTextNormalizer+RecognizerMarks.swift` | `03eb3fc0e1d7cda7bb6a2be6907bd607497ced0d` | `Sources/EnviousWisprCore/TextCleanup/InverseTextNormalizer+RecognizerMarks.swift` | Ported verbatim (`import EnviousWisprCore` removed; `var chars` changed to `let chars`). |
| `Sources/EnviousWisprPostProcessing/InverseTextNormalizer+SpokenCodes.swift` | `edb6b7d8dbb55c6e84d3e670510432e0732fd90b` | `Sources/EnviousWisprCore/TextCleanup/InverseTextNormalizer+SpokenCodes.swift` | Ported verbatim (`package` visibility on `normalizeLanguageNeutral`). |
| `Sources/EnviousWisprPostProcessing/InverseTextNormalizer+SpokenSymbols.swift` | `03eb3fc0e1d7cda7bb6a2be6907bd607497ced0d` | `Sources/EnviousWisprCore/TextCleanup/InverseTextNormalizer+SpokenSymbols.swift` | Ported verbatim (`import EnviousWisprCore` removed). |
| `Sources/EnviousWisprPostProcessing/InverseTextNormalizer+StartWordPunctuation.swift` | `12619114258d20ea07d7442b932556ddbb33b7df` | `Sources/EnviousWisprCore/TextCleanup/InverseTextNormalizer+StartWordPunctuation.swift` | Ported verbatim (`import EnviousWisprCore` removed). |
| `Sources/EnviousWisprPostProcessing/InverseTextNormalizer+StreetAddresses.swift` | `056e786ea5254af2cd304cd2546ba7b73d0f5723` | `Sources/EnviousWisprCore/TextCleanup/InverseTextNormalizer+StreetAddresses.swift` | Ported verbatim. |
| `Sources/EnviousWisprPostProcessing/SavedEmailAddress.swift` | `6c97428cb68682182596ac27479ef612c6b7ecb2` | `Sources/EnviousWisprCore/TextCleanup/SavedEmailAddress.swift` | Ported (`import EnviousWisprCore` removed; inlined private `editDistance(_:_:cap:)` from `CustomWordsImportCompareEngine.swift`). |
| `Sources/EnviousWisprCore/PersonalMailHosts.swift` | `6c97428cb68682182596ac27479ef612c6b7ecb2` | `Sources/EnviousWisprCore/TextCleanup/PersonalMailHosts.swift` | Ported verbatim. |
| `Sources/EnviousWisprCore/SpokenPunctuationRules.swift` | `11a5c30ae184750ea298d1c3cc2a0b01ff22fbb4` | `Sources/EnviousWisprCore/TextCleanup/SpokenPunctuationRules.swift` | Ported verbatim. |
| `Sources/EnviousWisprCore/SpokenPunctuationSettings.swift` | `11a5c30ae184750ea298d1c3cc2a0b01ff22fbb4` | `Sources/EnviousWisprCore/TextCleanup/SpokenPunctuationSettings.swift` | Ported (`package` visibility). |
| `Sources/EnviousWisprPostProcessing/OrdinaryEnglishWords.swift` | `4d3014c893cbafdcf35b589602f82ea9dfc7c65c` | `Sources/EnviousWisprCore/TextCleanup/OrdinaryEnglishWords.swift` | Ported with `Data(contentsOf: url, options: [.mappedIfSafe])` byte-slice binary search (zero eager `Set<String>` heap allocation) and `package` visibility. |
| `Sources/EnviousWisprPostProcessing/Resources/ordinary-words.txt` | `4d3014c893cbafdcf35b589602f82ea9dfc7c65c` | `Sources/EnviousWisprCore/Resources/ordinary-words.txt` | Copied verbatim (`1,157,520` bytes, sorted lowercase ASCII list). |
| `Sources/EnviousWisprPostProcessing/Resources/scowl-LICENSE.txt` | `4d3014c893cbafdcf35b589602f82ea9dfc7c65c` | `Sources/EnviousWisprCore/Resources/scowl-LICENSE.txt` | Copied verbatim (`12,159` bytes). |

## Intentionally Excluded from iPhone V1 `EnviousWisprCore` (`PR B`)

To keep `EnviousWisprCore` zero-dependency, `UIKit`-free, and well under the iOS keyboard extension memory ceiling (`<= 35 MB` idle, `<= 55 MB` peak):

- **PhoneNumberKit and locale grammar packs:** `InverseTextNormalizer+Language.swift`, `LanguagePhoneMetadata.swift`, `LanguagePhonePrefixPass.swift`, `LanguagePhonePrefixRules.swift`, `LanguageClockIdiomPass.swift`, `LanguageNumber*.swift`, `LanguageOrdinalPass.swift`, `LanguageRuleSet.swift`, `LanguageRuleRegistry.swift`, `Generated/*.swift`, and the `PhoneNumberKit` package dependency. Non-English normalization uses `InverseTextNormalizer.neutralSubset` plus `SpokenPunctuationRules` start-word punctuation.
- **Large static resource tables:** `british-spelling.json`, `emoji-dictionary.json`, `Resources/Packs/*.json`, and `given-names.txt`.
- **Mac-only / later-PR components:** `Screen*` (`ScreenGivenNames`, `ScreenNames`, `ScreenWordKnowledge`, `ScreenNameCheck`), `SeamCasingOracleRuntime` (`NSSpellChecker`), `EditAlignment`, `LookAlikeMisheard`, `RepeatShapeGuard`, `OutputClassifier*`, persistent dictionary/history stores (`CustomWordsManager`, `CustomWordsFileStore`, `VocabularyPackStore`), BYOK cloud polish clients, and `KeychainManager`.

## Third-Party Resource Attribution (SCOWL)

`Packages/EnviousWisprCore/Sources/EnviousWisprCore/Resources/ordinary-words.txt` is a filtered, lower-cased English word list derived from Kevin Atkinson's **Spell Checker Oriented Word Lists (SCOWL)** (`2020.12.07`, Copyright 2000-2018 Kevin Atkinson, permissive notice; full license text preserved alongside the resource at `Packages/EnviousWisprCore/Sources/EnviousWisprCore/Resources/scowl-LICENSE.txt`). It is mapped read-only via `Data(contentsOf:options:[.mappedIfSafe])` and queried in place by binary search without allocating a `Set<String>` in heap memory.
