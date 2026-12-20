# Happiness Wall

A little wall for the good things you might otherwise forget. Write or dictate a sticky note, pick its paper and ink, and turn it over to find the date and any context you chose to add. Browse the whole wall, explore by date, or narrow it with search and color. As notes age, the paper curls a little.

The Xcode project has an iPhone/iPad app, Mac and Watch apps, and a native visionOS app. On Vision Pro the wall can be placed on a detected vertical surface; physical placement stays on that device. The simulator includes a room-relative preview. Inspired by [human1011's Happiness Wall](https://youtube.com/shorts/V5fT-1YMtlw).

## Build and try the demo

Install Xcode with the desired platform SDK and [XcodeGen](https://github.com/yonaskolb/XcodeGen). Run `xcodegen generate`, open `HappinessWall.xcodeproj`, and select the matching scheme. The visionOS scheme is `HappinessWallVision`.

Add `--demo-wall` as a launch argument to see 300 days of fictional memories without reading or writing personal content. Add `--tour-wall` for a guided simulator recording. Without these flags the app begins with a blank wall.

## Privacy and device setup

Notes are local by default. The app asks only when you use optional calendar, location or microphone features. Calendar and place details are attached only if you choose them. Dictation is on device when supported; Apple Intelligence can suggest an edit for you to accept or discard when the on-device model is available. The optional widget preview uses the shared local app group. iCloud sync is opt-in and uses a private CloudKit database.

See [signing and capabilities](Configuration/APPLE-CAPABILITIES.md) for provisions and tests needed on an Apple developer team. This repository does not include credentials, device data, personal notes, or provisioning profiles.
