# BitChord for iOS

A native SwiftUI + AVFoundation client. Version 0.7 has Home (the same shelves as the Android app: FEmusic_home plus new releases and Explore, with the same de-duplication), album, playlist and artist pages, search, Google sign-in, and the player: radio queue, synced lyrics (YouTube Music, then LRCLIB, as on Android), an Audio output sheet with the device picker, volume and an Audio Pipeline view, background playback and lock-screen controls. A track that is only a music video (no audio release behind it) plays as video, with the picture in place of the cover. English and Indonesian, following the phone's language. Requires iOS 17 or later.

| Folder | What it is |
|---|---|
| `Core/` | `BitChordCore`, a Swift package: InnerTube requests, response parsing, stream selection. No UIKit, so it builds and tests on Linux too. |
| `BitChord/` | The app: Home, album/playlist/artist pages, search, player. `id.lproj` holds the Indonesian strings, taken from the Android app's `values-id`. |
| `project.yml` | XcodeGen spec. The `.xcodeproj` is generated from it and is not committed. |

## How a track plays

Signed out, with a visitor id minted from `sw.js_data` as the Android app does:

1. **VISIONOS player request.** The response has an HLS master. Its audio-only renditions (233 = AAC 48 kbps, 234 = AAC 128 kbps) need no signature, `n` or PO token. The app hands AVPlayer the 234 playlist directly.
2. **No HLS:** the direct itag 140 URL (AAC in MP4) from the same response. googlevideo serves it to the end without the `n` transform.
3. **VISIONOS refused:** the IOS client's HLS.

The master playlist also tells an audio release from a music video: for a catalogue track its video variants are the cover as a square still, for a music video they are widescreen. Widescreen means there is no audio version, so AVPlayer gets the whole master and the player shows the picture.

Opus (itag 251), which the Android app prefers, can't be played by AVPlayer, so iOS stays on AAC. Measured 2026-11-29. `Core/Tests/BitChordCoreTests/LiveTests.swift` re-checks the whole path against YouTube.

## Build

Building needs a Mac. Without one, use CI: the `iOS` workflow (`.github/workflows/ios.yml`) runs on a GitHub macOS runner on every push that touches `ios/`. It tests `BitChordCore`, builds the app unsigned, and uploads `BitChord-unsigned.ipa` as the `BitChord-iOS` artifact. On a fork, enable Actions in the Actions tab first.

On a Mac:

```bash
brew install xcodegen
cd ios && xcodegen generate && open BitChord.xcodeproj
```

The core tests also run on Linux in the official Swift image:

```bash
podman run --rm -v "$PWD/ios/Core":/pkg:Z -w /pkg docker.io/library/swift:6.1 swift test
# against YouTube itself:
podman run --rm -v "$PWD/ios/Core":/pkg:Z -w /pkg -e BITCHORD_LIVE=1 docker.io/library/swift:6.1 swift test
```

## Install on an iPhone from Linux

The `.ipa` is unsigned. A sideloading tool signs it on install with your own Apple ID:

1. Download the `BitChord-iOS` artifact from the latest `iOS` workflow run and unzip it.
2. Install `usbmuxd` (the Linux service that talks to iPhones over USB). Connect the phone and tap **Trust**.
3. Sign and install the `.ipa` with a sideloading tool that runs on Linux, for example [Impactor](https://github.com/khcrysalis/Impactor), or SideStore installed through [iloader](https://github.com/nab138/iloader).
4. On the phone, turn on **Settings › Privacy & Security › Developer Mode**. The phone restarts. Then trust your Apple ID under **Settings › General › VPN & Device Management**.

With a free Apple ID the install lasts 7 days and has to be refreshed after that (SideStore can refresh on the phone itself). A paid developer account makes it a year.

BitChord cannot go through the App Store: a third-party YouTube Music client is against YouTube's terms and Apple's review guideline 5.2.3.

## Equalizer

Songs play from the direct AAC file (itag 140) rather than HLS, because iOS only lets an app process audio (`MTAudioProcessingTap`) on file-based items, not on HLS. Music videos stay on HLS and play without processing.

The chain (`DSPChain` in `Core/Sources/BitChordCore/Equalizer.swift` and `Dynamics.swift`, 64-bit float) is: gain (preamp plus loudness normalization, with a 10 ms ramp), up to 10 biquad filters (peak, low/high shelf, low/high pass, RBJ cookbook as in Equalizer APO), an amp model at 2× oversampling (clean, class A, class AB, single-ended triode, push-pull, output transformer; normalized so quiet passages keep their level), a dynamic bass boost, a compressor (single band, or three bands split at 200 Hz and 3 kHz with Linkwitz-Riley crossovers), then a 3 ms lookahead peak limiter at -0.3 dBFS. Loudness normalization uses YouTube's per-format `loudnessDb`, clamped to -15…+3 dB as the Android app does. Switched off, the samples are not touched at all. Presets import and export the Equalizer APO text that squig.link and AutoEQ use (`Preamp: … / Filter N: ON PK Fc … Gain … Q …`).

## Sign-in

Like the Android app, BitChord shows Google's own sign-in page (`LoginView.swift`) and reads the session from the YouTube Music page it lands on: the cookie, plus `DATASYNC_ID`, `DELEGATED_SESSION_ID`, `SESSION_INDEX` and `VISITOR_DATA` from the page's `ytcfg`. The browser uses a throwaway data store, so nothing from an earlier sign-in carries over. The session is checked against `account/account_menu` before it is kept, and is stored in the Keychain (this device only). Signed-in requests carry `Cookie`, `X-Goog-AuthUser`, `X-Goog-PageId`, `Authorization: SAPISIDHASH …` and `onBehalfOfUser`. Search stays anonymous, as on Android. Playback stays on the signed-out stream path.

## Not ported yet

The Android app does much more. Not in 0.7: the library, account and channel switching, Top Picks, Find Your Mood, Explore and Radio tabs, long-press menus, word-synced lyrics and the other lyrics providers, downloads, crossfade and Automix, Spotify, Discord, scrobbling, CarPlay.
