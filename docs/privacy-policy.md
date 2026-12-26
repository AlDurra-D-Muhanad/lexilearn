# Privacy policy — LexiLearn

**Last verified: 26 December 2026, against the 2.2.0 release build made that day.**

## The short version

**LexiLearn translates on your device. It has no accounts, no analytics, no tracking,
no advertising and no storage permissions. The one permission it requests — internet
access — exists for a single, optional job: downloading the language bundles you choose.**

- **Translation stays on the device.** The Arabic–English pair ships inside the
  application and translates with the network switched off, in airplane mode, or on a
  device that has never been online. Every other language bundle, once downloaded, also
  translates fully offline. Your typed text is never sent to a server.
- **One permission, one purpose.** The merged `AndroidManifest.xml` inside the release
  APK declares `android.permission.INTERNET` (used only to download the language bundles
  you pick) and AndroidX's own `DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION` (an internal,
  signature-level permission that grants access to nothing outside the app). It does
  **not** declare `ACCESS_NETWORK_STATE`, `READ_EXTERNAL_STORAGE`, `WRITE_EXTERNAL_STORAGE`
  or `MANAGE_EXTERNAL_STORAGE`. The app never checks your connectivity, never reads your
  files outside its own sandbox, and never asks for storage access.
- **No accounts.** There is no sign-in, no registration, no email address and no user
  identifier. The app cannot know who you are because it never asks.
- **No analytics, no telemetry, no crash reporting, no advertising.** Nothing is
  collected, and no usage statistics leave the device.
- **The only outbound traffic is a bundle download you start.** When you tap `تنزيل` on
  a language in `الإعدادات` → `حِزم الترجمة`, the app fetches that language's model files
  from Mozilla's public model storage. Nothing about you is attached to the request. If
  you never download a language, the app makes no network request at all. Handing an
  `https` link (the Telegram contact) to another application uses the platform's own
  intent mechanism: it is a request to *another* app, not a request from this one.

## What stays on your device

Everything, and it is all local to the application's private storage:

| | |
|---|---|
| **Your progress** | which words you have practised, and which you have mastered |
| **Your favourites** | the words you have starred |
| **Your settings** | the theme you chose, your current translation language, and the pack you are reading |
| **Your custom dictionary** | the words and meanings you wrote yourself |
| **Downloaded language bundles** | the translation models you chose to download, in the app's private files directory |
| **Bundled Arabic–English models** | shipped inside the application, ready offline |

**None of it is transmitted, uploaded, backed up to a server, or synchronised between
devices.** The Arabic–English translator works with the network switched off. A
downloaded bundle is verified against the catalog's recorded size and SHA-256 hash
before it is used.

## What you can do with your data

- **Export it.** The backup feature produces a JSON file on your device, containing your
  favourites, custom words and progress. You can read it, copy it, or delete it.
- **Delete downloaded languages.** In `الإعدادات` → `حِزم الترجمة`, every bundle you
  added has a `حذف` button that removes its files from the device. The bundled Arabic
  pair cannot be removed and never needs the network.
- **Delete it all.** Uninstalling the application removes the application database, the
  custom dictionary and every downloaded bundle with it. Nothing is left behind on a
  server, because there is no server.

## The translation engine and models

The translator is not the application's own work. It runs the open-source **Bergamot
Translator** engine (`@browsermt/bergamot-translator` 0.4.9, MPL-2.0, built on Marian NMT
under MIT) on **Firefox Translations models from Mozilla** (CC-BY 4.0, `models.json`
data of 2026-12-13). **The application names both in full, in the app itself**, under
`المزيد` → `حول التطبيق` → `المصادر` (`المصادر والتراخيص`): the engine's package, version,
licence and repository, the models' source, licence and repository, and the statement
that no text leaves the device.

The full attribution, with every upstream link, is in
[`docs/translation-attribution.md`](translation-attribution.md).

## How this was verified

The network and storage claims are legal claims, so they are checked against the
artefact that ships and not against the source tree.

`tool/verify_release_offline.ps1` builds the arm64 release APK, then reads the **merged**
`AndroidManifest.xml` from inside it, by **two independent measurements**:

1. `aapt2 dump permissions` — authoritative, parsed from the binary AXML; the reported
   permission set must be exactly `INTERNET` plus AndroidX's internal receiver permission;
2. a raw UTF-16LE byte scan of the APK — which needs no SDK at all, must find
   `INTERNET`, and must find none of `ACCESS_NETWORK_STATE`, `READ_EXTERNAL_STORAGE`,
   `WRITE_EXTERNAL_STORAGE`, `MANAGE_EXTERNAL_STORAGE`.

Both must pass. A single parser can be wrong in a way that agrees with itself; these two
cannot agree by accident.

The gate fails in both directions: it exits non-zero if `INTERNET` is absent from the
manifest (observed on the first run of the fixed scan, before the manifest entry was
inflated from the APK zip) and if any forbidden permission is present or any permission
outside the allowed set is reported. **A check that cannot fail is not a check.**

The result of the last run, against the 2.2.0 release build of 26 December 2026:

```
APK        : app-arm64-v8a-release.apk
size       : 73,437,651 B = 70.04 MiB = 73.44 MB
budget     : 120.00 MB -> within

check 1    : aapt2 dump permissions
             android.permission.INTERNET  [allowed]
             com.lexilearn.lexilearn.DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION  [allowed]
check 2    : raw UTF-16LE byte scan of the decompressed AndroidManifest.xml
             inflated AndroidManifest.xml: 8152 bytes
             none of the forbidden permissions appear in the manifest
             android.permission.INTERNET present

RELEASE GATE PASSED
```

The arm32 APK passed the same gate (70,932,197 B = 67.65 MiB = 70.93 MB, budget
120.00 MB -> within), and `aapt2 dump badging` on both reports `versionName='2.2.0'`.

The only permissions the merged manifest carries are `INTERNET` and AndroidX's own
`DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION`, a self-scoped internal permission that lets
a library receive its own broadcasts. **It grants access to nothing outside the
application.**

## If you have a question

The developer's contact is in the app under `المزيد` → `حول التطبيق`
(`المطور: Muhanad`, `تيليغرام: MUHANAD_D@`).
