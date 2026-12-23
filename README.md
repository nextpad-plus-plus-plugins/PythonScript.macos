# PythonScript for Nextpad++ (macOS)

macOS port of the [PythonScript](https://github.com/bruderstein/PythonScript)
plugin for Notepad++ by Dave Brotherstone — full Python scripting inside
Nextpad++: the `editor`, `notepad` and `console` objects, script menus, an
interactive console panel, callbacks, and the Boost.Regex-powered
`research`/`rereplace` engine.

Upstream baseline: PythonScript v3.0.27 (bruderstein/PythonScript `999e91d`).
License: GPL-2.0 (see LICENSE).

## What's inside

- **Embedded CPython 3.14** — a self-contained relocatable runtime
  ([python-build-standalone](https://github.com/astral-sh/python-build-standalone))
  bundled in the plugin folder (`python/`). No system Python is used or
  required; `use_environment` is off, so `PYTHONPATH` etc. cannot hijack it.
- **Boost.Python 1.90**, built statically against that runtime.
- The upstream wrapper/binding core compiled nearly verbatim (`src/`), with a
  Win32 shim (`src/stdafx.h` + `mac/MacShimSupport.mm`) and a native AppKit
  platform layer (`mac/`): console panel, Configuration dialog, prompt,
  menus, docking.

## Scripts

- Machine scripts: `<plugins>/PythonScript/scripts/` (ships `startup.py` and
  the upstream `Samples/`).
- User scripts: `<plugins>/Config/PythonScript/scripts/` — this is where
  New Script creates files. User scripts shadow machine scripts of the same
  relative path in the Scripts menu.
- `startup.py` (machine, then user) runs at Python initialisation — LAZY (on
  first use) by default, or ATSTARTUP via Configuration.

## Threading model (same contract as Windows)

Scripts run on a background thread; every `editor`/`notepad` call is
marshalled to the main thread by the host. The port releases the Python GIL
around every host call, so synchronous callbacks on the main thread can run
while a script is mid-call. One visible difference from Windows: while a
modal host dialog is open (save prompt, alerts), a running script pauses at
its next editor/notepad call until the dialog closes — on Windows the modal
pump lets them through.

## Platform differences (deliberate, documented)

- `notepad.getVersion()` returns `(8, 7)` — the host answers NPPM_GETNPPVERSION
  with a fixed plugin-compatibility level, not the Nextpad++ version. Probe
  capabilities, not versions.
- `notepad.createScintilla()`/`destroyScintilla()` raise: this host has no
  hidden-Scintilla surface. Every buffer owns a live editor; a **buffer ID
  works wherever an editor handle does** (background buffers included).
- `notepad.saveAs()` is emulated (the host lacks NPPM_SAVECURRENTFILEAS): the
  buffer text is written to the target, the old identity is closed and the
  file reopened, then a real host save fires so NPPN_FILEBEFORESAVE/FILESAVED
  are delivered. The buffer ID changes across `saveAs()`; the text is written
  as UTF-8. `saveAsCopy()` just writes the file.
- SCN_SAVEPOINTREACHED / SCN_SAVEPOINTLEFT are synthesized by the plugin
  (from `editor.setSavePoint()`, file saves and the first modification after
  a save point) — the host forwards only CHARADDED, MODIFIED, AUTOCSELECTION,
  AUTOCCANCELLED, UPDATEUI, PAINTED, DWELLSTART and DWELLEND. Callbacks for
  other SCN_* codes can be registered but never fire. NPPN_* dormant on this
  host: FILEBEFORECLOSE, FILEBEFOREOPEN, FILEBEFORELOAD, FILELOADFAILED,
  DOCORDERCHANGED, GLOBALMODIFIED, READONLYCHANGED, SHORTCUTREMAPPED,
  SNAPSHOTDIRTYFILELOADED, NATIVELANGCHANGED, TOOLBARICONSETCHANGED.
- `editor.getTextRange` / `findText` / `getStyledText` are kept as aliases of
  the upstream `…Full` variants.
- `editor.setProperty` with a key the current lexer does not declare is a
  no-op — Scintilla 5 stores properties in the lexer instance (identical in
  current Windows builds; the old free-form property bag is gone upstream).
- Windows-only `notepad` methods degrade safely (return 0/None/no-op):
  sessions beyond save/load-current, hideMenu, line-number width mode,
  smooth font, border edge, doc-switcher column toggles, tab color id,
  encode/decodeSci (documents are always UTF-8 here).
- `console.run` executes through `/bin/sh -c`.
- Ctrl-click (or Cmd-click) a script menu item to edit the script instead of
  running it.

## Building

```sh
tools/fetch-python.sh    # relocatable CPython into python-runtime/ (gitignored)
tools/fetch-boost.sh     # full Boost 1.90 headers into vendor/boost-full/ (gitignored)
cmake -S . -B build-rel -DCMAKE_BUILD_TYPE=Release
make -C build-rel -j8
```

Requires the host repo checked out as a sibling (`../../notepad-plus-plus-macos`)
for the plugin-interface and Scintilla/Lexilla headers. arm64 only (the
bundled runtime is arm64).

Install layout: `plugins/PythonScript/{PythonScript.dylib, python/, scripts/,
toolbar.png, toolbar_dark.png}`.

## Testing

The upstream in-app suite lives in `python_tests/`. Current unattended run on
Nextpad++ 1.1.5: **196 tests, 187 pass, 11 skipped**, with the 9 remaining
accounted for by the platform differences above (6× lexer-instance property
semantics, 2× createScintilla, 1× host ANSI-encoding normalization) — the
interactive `notepad.prompt`/`messageBox` dialog tests and the Windows-ctypes
module are excluded from unattended runs.
