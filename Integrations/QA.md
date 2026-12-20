# Optional integrations: device acceptance tests

Build all deployment targets before using these features. Tests require a Mac with Xcode;
Cloud does not have the Swift compiler or Apple SDKs. The unsigned simulator is useful
for UI state and mock content. Use hardware for permission, speech, and location tests.

| Scenario | Expected |
|---|---|
| Fresh install and first launch, including the 300-day demo | No privacy prompts. Nothing is imported or persisted. |
| Calendar chooser, decline, choose again, then grant through Settings | Decline leaves typed note intact. Chooser lists at most 200 recent event titles/dates; only an explicit selection may change the draft. No attendee, location, notes, calendar IDs, links, or account identifiers imported. Cancel changes nothing. |
| Calendar with recurring/all-day events and non-Gregorian date display | Entries remain separately selectable; date is correct locally. Calendar data never goes to Foundation Models. |
| Location, select once using approximate permissions; cancel or decline | One foreground fix, rounded to one decimal place; no continuous/precise history, external geocoder, or write until saving draft. No import on cancellation. |
| Microphone or Speech permission denied; unsupported dictation language; airplane mode | Prompt only on explicit start. Denied/unavailable states preserve typed draft and offer typing. Supported language works offline; no audio files or backend requests. |
| Speak, stop, cancel, reopen, and background mid-take | Stop releases microphone promptly and finalizes text; only an explicit action can insert it. Cancel/background releases microphone and stale callbacks cannot change a new draft. |
| Apple Intelligence disabled, unsupported locale or hardware; then enabled | Original draft stays editable in all cases. On supported device the suggestion opens a separate preview. No application until acceptance, no overwriting text changed while generation was in progress. |
| watchOS real device | Use the native system text entry/dictation afforded by the keyboard for compact note capture; no independent access to these gated APIs in v1. Test iCloud readback once independently enabled and hardware tested. |

For signed macOS sandbox builds, check Audio Input and Calendar entitlements in addition
to the usage descriptions; test location services permission on the actual release build.

Official Apple references:
- https://developer.apple.com/documentation/eventkit/accessing-the-event-store
- https://developer.apple.com/documentation/corelocation/requesting-authorization-to-use-location-services
- https://developer.apple.com/documentation/speech/sfspeechrecognitionrequest/requiresondevicerecognition
- https://developer.apple.com/documentation/foundationmodels/generating-content-and-performing-tasks-with-foundation-models
