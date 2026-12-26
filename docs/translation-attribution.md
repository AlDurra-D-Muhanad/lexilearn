# Translation engine and models — attribution

LexiLearn's translator is not the application's own work. It runs an open-source
engine on open language models, and their licences require that both be named.
**The app names them in full, in the app itself:** `المزيد` → `حول التطبيق` →
`المصادر` opens `lib/ui/settings/attribution_screen.dart`, which shows the three
cards below. The facts there are constants in that file, pinned by
`test/ui/attribution_screen_test.dart`; this document records where each one
comes from.

## 1. The runtime — `attribution-motor-card`

| | |
|---|---|
| **Name** | Bergamot Translator |
| **Package** | `@browsermt/bergamot-translator` version `0.4.9` |
| **Licence** | Mozilla Public License 2.0 (`MPL-2.0`) |
| **Upstream** | <https://github.com/browsermt/bergamot-translator> |
| **Bundled in** | `assets/bergamot/translator.js`, `assets/bergamot/worker/translator-worker.js`, `assets/bergamot/worker/bergamot-translator-worker.js`, `assets/bergamot/worker/bergamot-translator-worker.wasm` — copied **unmodified** from the published npm package |
| **Engine underneath** | Marian NMT, used under the MIT licence |

`assets/bergamot/index.html` and `assets/bergamot/app.js` are LexiLearn's own
glue: they load the unmodified runtime inside a hidden Android `WebView` on a
virtual app-served origin and expose a small serialized translate interface to
Flutter. They do not patch the upstream files. `assets/bergamot/NOTICE.md`
carries the same notice next to the files.

## 2. The language models — `attribution-models-card`

| | |
|---|---|
| **Name** | Firefox Translations models from Mozilla |
| **Manifest** | `models.json`, data date **2026-12-13** |
| **Licence** | Creative Commons Attribution 4.0 (`CC-BY 4.0`) |
| **Models repository** | <https://github.com/mozilla/firefox-translations-models> |
| **Project repository** | <https://github.com/mozilla/firefox-translations> |

The app reads the model manifest once at integration time and turns it into
`assets/translation/catalog.json` (54 language bundles, `catalogVersion`
`2026-12-13T00:45:43Z`). Each bundle pairs `<lang> → English` and
`English → <lang>` directions. **Models are downloaded only when the user picks
a language** on `الإعدادات` → `حِزم الترجمة`, and they come from Mozilla's public
model storage; the Arabic–English pair is the one exception, bundled with the
app in `assets/translation/ar/` so it translates with no network at all.

## 3. Texts — `attribution-texts-card`

The application collects no data and sends no text or usage statistics anywhere.
Translation runs on the device inside the app; downloaded language models stay
in the app's private storage and are removed with the app or with `حذف`.

## Where to verify it

- In-app screen: `lib/ui/settings/attribution_screen.dart`
  (`المصادر والتراخيص`, cards `attribution-motor-card`,
  `attribution-models-card`, `attribution-texts-card`).
- Runtime files and their notice: `assets/bergamot/NOTICE.md`.
- Catalog: `assets/translation/catalog.json`.
- Pinned wording: `test/ui/attribution_screen_test.dart`.
