# Bergamot translator runtime — attribution

`assets/bergamot/` bundles the browser runtime of
[`@browsermt/bergamot-translator`](https://www.npmjs.com/package/@browsermt/bergamot-translator)
version **0.4.9**, the WebAssembly build of the Bergamot Translator engine
used by Mozilla Firefox Translations.

- Upstream project: <https://github.com/browsermt/bergamot-translator>
- Published package: `@browsermt/bergamot-translator@0.4.9`
- License: Mozilla Public License 2.0 (MPL-2.0), <https://www.mozilla.org/MPL/2.0/>

The following files are copied unmodified from the published npm package:

- `translator.js`
- `worker/translator-worker.js`
- `worker/bergamot-translator-worker.js`
- `worker/bergamot-translator-worker.wasm`

`index.html` and `app.js` are LexiLearn's own glue code. They load the
unmodified runtime inside a hidden WebView on a virtual, app-served origin and
expose a small serialized translate interface to Flutter; they do not patch
the upstream files.
