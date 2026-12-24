# Bean Scanner - Changelog

Entries follow the CLAUDE.md doc cap (about 15 lines each; entries that
added or changed a write capability keep their full write-path text). The
long pre-trim entries survive in the "Version archive/BeanScanner Archive"
snapshot of each version.

## v0.14.1 - 2026-12-24 - accented letters in scan results - verify.sh PASS run 1

Base: v0.14.0 (e3c860f). Bugfix, protocol lane.
* A word with an accent or an ae-ligature, or any non-Latin text, came back from a scan as two or
  three wrong characters per letter, on the review page and in the next shot's notes. The APIs
  reply in UTF-8 without naming it, and the app's http package then reads the text as Latin-1.
* Both requests (scan, model list) now ask http for the raw bytes (`-binary 1`) and decode them as
  UTF-8 once, before the text is redacted, shortened or parsed; error replies included.
  Diagnostics' `bytes=` still counts bytes.
* Not repaired: notes already saved with wrong characters keep them.
* Offline: accents_0.14.1_offline.tcl, 90 checks through the real http package (2.9.9, 2.9.1, the
  tablet's 2.9.8) against a local stub; 36 fail on 0.14.0. The four older tests pass unchanged.
* Tablet: the model list loaded fresh through the changed code (8 models, 2026-12-24 12:18). No
  real scan was run (paid): the owner's next scan of a bag with accents is the last check.
* Safety status: no write, hook, network call or permission added or changed. The one data write
  is still DYE's next shot, on Accept.

## v0.14.0 - 2026-12-23 - Anthropic model list from the API, "Latest Opus" (auto) - verify.sh PASS run 3

Base: v0.13.8 (eac351e). Feature, protocol lane (new network call, new saved settings).
* The Anthropic models behind Change come from Anthropic's models list (`GET /v1/models`, docs
  read 2026-12-23), no longer a fixed list: active Claude models that take images, the newest
  two each of Opus, Sonnet, Haiku and Fable, labelled with the API's display names. Until a
  first fetch the old three (Opus 5.5, Sonnet 5.5, Haiku 4.5) are offered.
* New choice "Latest Opus" (`model_anthropic auto`): a scan sends the newest Opus in the cached
  list (release date, else the version in the id; `claude-opus-5-5` with no list). The
  "Sending ... to <model>" line and Diagnostics show the resolved id.
* New installs default to Latest Opus. A saved model is kept as it is, Opus 5.5 included: to
  switch, tap Change in Settings until the Model row reads Latest Opus.
* The fetch is asynchronous: settings page (list older than 10 min), camera / Use Latest Photo
  page (older than a day). A failed or unreadable reply changes nothing. Cached in the plugin's
  settings (`models_anthropic`, `models_anthropic_at`); no save in preload. OpenAI unchanged.
* Offline: models_0.14.0_offline.tcl, 96 checks. Tablet: verify.sh PASS; the real fetch gave 8
  models, newest Opus claude-opus-5-6; Change tapped round the list and back to the saved model
  (screenshot out/BeanScanner_settings_auto_0.14.0.png). Three runs: 1 PASS, but its screenshot
  showed "Newest Opus" wrapping, hence "Latest Opus"; 2 FAIL on a check of mine that needed a
  fresh fetch on every run; 3 PASS with that check corrected. No real scan was run.
* Safety status: no SDB or history access; the one data write is still DYE's next shot on
  Accept. New: one network call, the GET to `api.anthropic.com` over the existing bsapi:// path
  with the key in the x-api-key header, and two keys in the plugin's own settings.

## v0.13.8 - 2026-10-22 - clearer Extensions description (release for de1app PR #374) - verify.sh PASS run 1

Base: v0.13.7 (8982169). Polish, one text change approved by the owner; no behaviour change.
* The description on the app's Extensions page now reads: "Photograph a bean bag; the photo goes
  to Anthropic or OpenAI with your own API key, and the details fill DYE's next shot after you
  confirm. Needs DYE." (it says where the photo goes and whose key pays).
* Owner hand checks on 0.13.7 (2026-10-22): a real camera scan with the Anthropic key worked and
  Diagnostics read "Unchanged by the last request: yes"; Use Latest Photo with a real photo
  worked (photo shown, Send active, review page). OpenAI was not tried.
* Tablet: verify.sh PASS run 1 (2026-10-22 00:17). Extensions page, Bean Scanner row tapped once:
  the description wraps to exactly three lines and clears the Settings label (screenshot
  out/BeanScanner_extensions_0.13.8.png); enabled plugins unchanged; app restarted afterwards
  so the core's remembered row highlight can't turn a later single tap into a toggle.
* Safety status: no write added or changed; no code path changed.

## v0.13.7 - 2026-10-21 - release for de1app PR #374: comment and changelog wording only - verify.sh PASS run 1, owner checks owed

Base: v0.13.6 (b4be2d8). Docs-only, no behaviour change (a seventh review found nits only).
* `_trim_key`'s comment: 0.13.5 trimmed 11 of the 30 characters (not "six"); the ASCII part is
  space, tab, newline, vertical tab, form feed and carriage return; the 30-character list was
  read off Tcl 8.6.18, not separately on the tablet's 8.6.10.
* The 0.13.6 entry below said "fifth review"; it was the sixth.
* Offline: all four harnesses unchanged and passing. Tablet: verify.sh PASS run 1 (2026-10-21).
* Safety status: no write added or changed; no code path changed.

## v0.13.6 - 2026-10-21 - full key trim set, README example (review of 0.13.5) - verify.sh PASS run 1, owner checks owed

Base: v0.13.5 (d7fb617). Bugfix, protocol lane; the two low items of a sixth review
(corrected in 0.13.7: this line first said "fifth").
* `_trim_key` trims all 30 characters of Tcl 8.6's default string-trim set (TIP 318: space,
  tab, newline, vertical tab, form feed, carriage return, NUL, NEL, NBSP, U+1680, U+180E,
  U+2000-U+200B, U+2028/2029, U+202F, U+205F, U+2060, U+3000, BOM), spelled out. 0.13.5 trimmed
  11 of them, so e.g. a trailing narrow no-break space copied from a web page stayed in the key.
  Its comment said the default set varies between 8.6 patch levels; TIP 318 fixed it for 8.6
  (the list was read off 8.6.18).
* README: the over-redaction example is "Whisk-and-Kettle-Roasters" ("Whisk-and-Kettle" is too
  short to be blanked).
* Offline: key/redaction 61 PASS, incl. `_trim_key` == Tcl's default trim for every BMP character
  (0.13.5 differs on 19); import 56, transport 174. Tablet: verify.sh PASS run 1 (2026-10-21 13:45;
  Settings still "From file").
* Safety status: no write added or changed.

## v0.13.5 - 2026-10-21 - two 0.13.4 regressions undone (review of 0.13.4) - verify.sh PASS run 1, owner checks owed

Base: v0.13.4 (24732dd). Bugfix, protocol lane; two reviewers, both reproduced offline.
* Key file: 0.13.4 read it as raw bytes, so a UTF-8 BOM (Windows Notepad) or a no-break space
  around the key stayed in it and authentication failed. It is read as UTF-8 text again
  (`_read_utf8`, still closing its channel on a failed read, still isfile/readable first) and
  `_trim_key` strips whitespace, NUL, NEL, no-break space, zero-width space and a BOM at both
  ends, spelled out instead of relying on string trim's default set (it varies across 8.6).
* Key-shaped pattern back to `sk-[A-Za-z0-9_*.-]{12,}`: 0.13.4's narrower one missed real-shaped
  Anthropic/OpenAI project keys whose bodies mix '-' and '_'. A hyphenated word such as
  "Whisk-and-Kettle-Roasters" may be blanked again; that is the accepted trade-off.
* Offline: key/redaction 57 PASS (0.13.4 fails all 8 new cases), import 56, transport 174.
  Tablet: verify.sh PASS run 1 (2026-10-21 02:35; Settings still "From file" with the tablet's
  key file). Safety status: no write added or changed.

## v0.13.4 - 2026-10-21 - key-file read, Send needs the photo attached (review of 0.13.2-0.13.3) - verify.sh PASS run 1, owner checks owed

Base: v0.13.3 (94c59fc). Bugfix, protocol lane; the three low items of a fourth review.
* `_file_key` opens only a readable plain file and reads through `_read_binary`, so a failed
  read no longer leaves its channel open (it runs on every Settings show, Diagnostics refresh and
  `_redact`). A directory in the key file's place is "File empty", with no ERROR line.
  (Raw-byte read withdrawn in 0.13.5: it kept a BOM / no-break space inside the key.)
* The import page reads the photo back from its image item (`dui item cget`) before anything
  else: if it isn't attached, the page says it can't be shown and Send stays disabled.
  `_import_enable` and `_import_send` require import(shown).
* Key-shaped pattern: `sk-`, up to three short prefix segments, then a 20+ character run without
  a hyphen. Real keys and OpenAI's masked echo still go (also after "%3A" or a letter);
  hyphenated words such as "Whisk-and-Kettle-Roasters" stay. (Withdrawn in 0.13.5: it missed
  real-shaped keys whose bodies mix '-' and '_'.)
* Offline: key/redaction 50, import 56, transport 174 PASS; 0.13.3 fails the new cases.
  Tablet: verify.sh PASS run 1 (2026-10-21 02:08; empty camera folder, so the read-back on the
  device is the owner's check). Safety status: no write added or changed.

## v0.13.3 - 2026-10-21 - Send only after the photo is on screen (review of 0.13.0-0.13.1) - verify.sh PASS run 1, owner checks owed

Base: v0.13.2 (b1939a2). Bugfix, protocol lane; two reviewers, confirmed offline.
* The import page enabled Send in the same timer callback that read and decoded the photo, so a
  tap made during the decode (Send still looked disabled) was delivered to the now-enabled button
  before the photo was painted: an upload of a photo nobody saw. Now the fill paints the photo,
  `after 300` enables Send (gen + page guarded), and `_import_send` also requires import(ready).
* No preview, no Send: a photo that can't be decoded, has changed since load (size or mtime) or is
  over the limit is never sendable from this page (0.13.0 still offered Send without a preview).
* A failing scale/copy frees the full-size photo and raises nothing out of the timer callback;
  `_read_binary` closes its channel on a failed read.
* `_on_http_done` clears any TLS reason `_tls_cb` registered that http did not consume.
* Tags: `bsc_import_status`, `bsc_import_cancel` (bsc_ prefix). Not done: hiding Use Latest Photo
  when the import folder is missing (iOS); the page says "Import folder not found" with Send off.
* Offline: import test 54 PASS, transport 174 PASS; 0.13.2 fails both (incl. the queued tap).
  Tablet: verify.sh PASS run 1 (2026-10-21 01:32; empty camera folder, Send disabled as before).
  Safety status: no write added or changed.

## v0.13.2 - 2026-10-21 - redaction order and pattern, empty key file (review of 0.12.3) - verify.sh PASS run 1, owner checks owed

Base: v0.13.1 (737dd23). Bugfix, protocol lane; an independent review of the 0.12.3 key handling.
* `_short` now redacts BEFORE it truncates. "API returned HTTP <code>: <body>" cut the body at
  300 characters first, so a configured key split at that boundary no longer matched the exact
  map and a fragment could survive.
* The key-shaped pattern is `sk-` + 12 or more key characters anywhere: no word boundary any
  more ("%3Ask-..." slipped past `\msk-`), and 12+ keeps "task-1234"/"risk-free" intact.
* An empty or unreadable key file reads "File empty" in Settings and "missing (<path> is empty
  or unreadable)" in Diagnostics; it used to read "From file".
* Wording: the key file is "resolved from the data root, not from [info script]" (on Android the
  data folder IS the code folder); redaction claims narrowed to what the code covers.
* Offline: apikey_0.12.3_offline.tcl extended (boundary cut, %3A prefix, empty file); 0.13.1
  fails it. Tablet: verify.sh PASS run 1 (2026-10-21 01:04).
* Safety status: no write added or changed.

## v0.13.1 - 2026-10-21 - TLS failures named, TLS 1.2 floor back (review of 0.12.2) - verify.sh PASS run 1, owner checks owed

Base: v0.13.0 (364562c). Bugfix, protocol lane; an independent review of the 0.12.2 transport.
* `_api_socket`'s tls::import gets `-command _tls_cb` (the bundled mqtt plugin's tls_callback
  pattern). "verify" returns tls's own verdict unchanged, so the chain check is the same as
  -require 1 alone. "error" hands the TLS reason to `http::registerError`, the hook http 2.9 has
  for TclTLS, so a failed handshake reads e.g. "Could not reach the API: certificate verify
  failed" instead of "failed to use socket". Before, tls raised it as a background error, and the
  app's bgerror passes those on to Tk's modal error dialog (logging.tcl).
* TLS 1.2 or newer again (`-ssl2 0 -ssl3 0 -tls1 0 -tls1.1 0`): the floor v0.12.1 set globally
  with tls::init, which 0.12.2 dropped. A close that fails after a failed import can no longer
  replace the import's error.
* Offline: https_0.12.2_offline.tcl extended (171 PASS on http 2.9.1/2.9.8/2.9.9): http's real
  Connected path names the reason (reflected channel + the callback); 0.13.0 fails it. A real
  bad certificate was not tried on the tablet. Tablet: verify.sh PASS run 1 (2026-10-21 00:51).
* Safety status: no write added or changed; certificate checking unchanged.

## v0.13.0 - 2026-10-21 - Use Latest Photo shows the photo before sending (John Buckman's review, de1app PR #374) - verify.sh PASS run 1, owner checks owed

Base: v0.12.3 (5e755bc). Feature (new page), protocol lane (point 5).
* Use Latest Photo no longer uploads straight away. It opens BeanScanner_import ("Send this
  photo?"): the newest JPEG in the import folder, with File / Taken / Size / Folder lines and a
  status line. Send (green) uploads exactly the bytes behind the preview; Cancel uploads nothing.
* `_newest_import` replaces import_latest and never sends. Load shows the file facts and a
  "Loading" note; the read and decode follow once the page is on screen (integer subsample into
  a small photo, the full decode deleted at once). A fill queued for an earlier visit is a no-op
  (generation counter + `_page_is_current`); hide drops the bytes and the photo.
* Send refuses while a scan is in flight ("Already working"), so a double tap can't bill twice.
  No preview possible: "Preview unavailable", still an explicit Send (withdrawn in 0.13.3: no
  preview, no Send; 0.13.3 also fixes a tap during the decode reaching Send). Missing folder or no JPEG:
  the reason in the box, Send disabled. Help step 4 and README updated.
* Decode uses `-format {jpeg -fast}`: in AndroWish's tkimg -fast is a bare flag (a value fails).
* Offline: import_0.13.0_offline.tcl 48 PASS (v0.12.3 fails it). Tablet: verify.sh PASS run 1;
  the tablet's /sdcard/DCIM/Camera holds no JPEG, so the run showed the "No JPEG files" state with
  Send disabled; a real photo's decode and Send are proven offline only (owner check).
* Safety status: no write added or changed. Upload happens only after an explicit Send on a page
  that shows the photo.

## v0.12.3 - 2026-10-21 - API key from the data folder, never logged (John Buckman's review, de1app PR #374) - verify.sh PASS run 1, owner scan owed

Base: v0.12.2 (b792e00). Bugfix, protocol lane (point 4; J6 wording).
* The api_key_<provider>.txt file is read from `_data_dir` = the folder of `plugin_settings_file
  BeanScanner` (old core: [homedir]/plugins/BeanScanner; upstream: [data_directory]/plugins/
  BeanScanner), else `_data_root` (copied verbatim from the shared helper) + plugins/BeanScanner.
  Resolved from the data root, not from [info script]. On Android both give the plugin's own
  folder (the data folder IS the code folder there), so no migration: the tablet's key file is
  still found. Read-only: no folder is created. Proven offline on an
  old-core shim and an upstream shim with data_directory != homedir (code-folder key ignored).
* `_redact` on set_stage, set_error (log, toast, screen, last_error), last_raw, the http error
  text, and the whole Diagnostics page: configured keys -> <key>, `sk-...` (incl. OpenAI's masked
  401 echo) -> sk-<redacted>. Diagnostics shows the key source and path, never the key.
* Help, API key page, "No API key" error, README and plugin.tcl now name the data folder. The key
  is still stored in plaintext (README says so).
* Offline: apikey_0.12.3_offline.tcl 38 PASS (v0.12.2 fails it). Tablet: verify.sh PASS run 1;
  Diagnostics "API key: file /storage/emulated/0/de1plus/plugins/BeanScanner/api_key_anthropic.txt",
  settings "From file" (the existing key file); no "sk-ant" on any page or in the log.
* Safety status: no write added or changed (no file, folder or settings write). Reads: the key
  file location only.

## v0.12.2 - 2026-10-20 - HTTPS that leaves the app's https alone (John Buckman's review, de1app PR #374) - verify.sh PASS run 1, owner scan owed

Base: v0.12.1 (22dd9a7, the reviewed commit). Security bugfix, protocol lane.
* Removed: `::http::register https` with only -servername (dropped the app's -require/-cafile
  while a scan ran), the global `::tls::init ... -servername` (changed TLS options and SNI for every
  later tls::socket in the app) and `::http::unregister https` after each request.
* Added: private scheme `bsapi://api.anthropic.com/...` / `bsapi://api.openai.com/...` via
  `::http::register bsapi 443 _api_socket`. `_api_socket` opens a plain socket, then
  `::tls::import -require 1 -cafile [homedir]/allcerts.pem -servername <host>`: main.tcl's own check
  plus SNI (both hosts require it). Same socket + tls::import pattern as the bundled mqtt plugin
  (create_socket). Only those two hosts; no allcerts.pem = nothing sent. tls 1.6.9 checks the chain,
  not the host name. Not -autoservername: AndroWish tls 1.6.9 drops every option on that path.
* ::http::error is read before cleanup. (Corrected in 0.13.1: with the real tls a failed handshake
  still read "failed to use socket" here; only the stub test named it.) A per-request check logs whether the
  app's https handler changed during the request; Diagnostics shows it, tls/http versions, the bundle.
* Offline: https_0.12.2_offline.tcl 150 PASS (http 2.9.1, 2.9.8 AndroWish, 2.9.9); v0.12.1 fails it.
  Tablet: verify.sh PASS run 1 (2026-10-20, run started 23:51); Diagnostics reads tls 1.6.9, http 2.9.8 (the AndroWish
  http.tcl the harness ran), allcerts.pem found, app https handler as main.tcl registers it.
* Safety status: no write behaviour changed, no new write. Network: same two hosts, now certificate-
  checked; the app's https registration and tls defaults are never touched.

## v0.12.1 - 2026-10-12 - model names fit one line - TABLET-VERIFIED (verify.sh PASS run 1)

Base: v0.12.0 (verify PASS run 1; its screenshot showed "Claude Opus 5.5" wrapping to two
lines in the Model row). The row now reads "Opus 5.5" / "Sonnet 5.5" / "Haiku 4.5"; the
Provider row above already says Anthropic. Polish only. Safety status: unchanged, no new write.

## v0.12.0 - 2026-10-12 - Claude Opus 5.5, and the model is chosen on the tablet

Base: v0.11.0. Feature (minor). Owner 2026-10-12: "is beanscanner using opus 5.5?" -- it was not.
* Default Anthropic model `claude-opus-5` -> `claude-opus-5-5` (Claude Opus 5.5). A saved
  `claude-opus-5` is lifted once in apply_defaults: it could not be chosen before, so it is the
  old default, not a choice; any other saved value is kept.
* Settings: the Model row gets a Change button that cycles Opus 5.5, Sonnet 5.5 and Haiku 4.5
  (GPT keeps gpt-4o), saved per provider; the row shows the name ("Claude Opus 5.5").
* Offline: passes/BeanScanner/model_0.12.0_offline.tcl 12 PASS (v0.11.0 fails 5).
* Safety status: unchanged -- the same plugin settings file is written, now also on a model
  change; no new write.

## v0.11.0 - 2026-10-02 - the look batch (F8, F9, F10, F21)

Base: v0.10.1.

* F8: fonts and coordinates share one scale source, dui's canvas size
  (`dui cget screen_size_width/height`, 1340x800), not `winfo
  screenheight` (736 on the Tab A9), so text now renders at its design
  size (title 40 px, body 19, buttons 20; was 37/17/18). Camera preview
  choice unchanged (1600x960 still covers the screen).
* F9: every button reacts to the finger. Each -command goes through
  `_tap` (GrindAdvisor 3.22.0): the face takes its role's press tone at
  once, is restored 120 ms after the command from the CURRENT palette,
  page-scoped; no core -pressfill. Camera chrome has its own tones.
* F10: one primary (green) action per page: Scan Bean Bag, Accept.
* F21: the shared status roles; "will be cleared" uses the family warn
  (#7a4b00 light, #E8B34C dark; adopted Lumen keeps its own warn).
  Display text is picked with `_pick`/`_plural`, never `expr ?:`.
* Harness bsc_v0110_harness.tcl.

**Safety status: no change to data behavior.** Look and tap feedback
only. The only data write remains the DYE next-shot update after you
press Accept. No SQL, no history files, no direct `::settings` writes.

Files: plugin.tcl, BeanScanner.tcl, README.md, CHANGELOG.md, PROJECT_STATE.md.

## v0.10.1 - 2026-10-02 - pages open fresh, never on the last visit (F22)

Base: v0.10.0.

* dui runs a page's show hook only after the page is already on screen,
  so every BeanScanner page briefly showed the previous visit: the camera
  page its last frame, old status and photo count; the review page the
  previous scan; settings, API key and diagnostics their old values.
  Each of these pages now refreshes in a load hook, which dui runs before
  the page appears (mechanism copied from GrindAdvisor 3.17.4: skip until
  set up, log errors, always return 1). Camera page load only blanks the
  old frame, clears the count and sets "Starting the camera..."; the
  camera still opens in show. Every show checks it is still the current
  page before repainting.
* preload no longer saves settings (CLAUDE.md rule); the migrations run
  in memory on every start and persist with the next settings change.
* Harness bsc_v0101_harness.tcl, 250 checks.

**Safety status: no change to data behavior.** The only data write remains
the DYE next-shot update after you press Accept. No SQL, no history files,
no direct `::settings` writes; one fewer settings save (at startup).

Files: plugin.tcl, BeanScanner.tcl, README.md, CHANGELOG.md, PROJECT_STATE.md.

## v0.10.0 - 2026-09-30 - exposure measured on what the screen shows

Base: v0.9.15.

* Owner report: the preview looked overexposed until the bag filled the
  whole screen. Cause: the full-screen preview (since v0.8.3) is centre-
  cropped, so the camera metered about 44% of its view that never reaches
  the screen (front camera, 1600x960 on 1340x800), brightened for the
  dark surroundings there and clipped the label.
* After every preview start the camera now gets ONE metering area
  matching the visible part of the frame (`(-838,-833,838,833,1000)` on the
  Tab A9), one key per call, read back and logged. A sun button left of
  the flash switches to the camera's factory metering (white) and back
  (yellow, default); the choice persists. Diagnostics shows the box and
  the camera's read-back. Both cameras report `max-num-metering-areas` 1.
* Owner-approved amendment of v0.9.12's "no 3A writes": metering-areas
  only. Harness bsc_v0100_harness.tcl, 197 checks.

**Safety status: no change to data behavior.** The only data write remains
the DYE next-shot update after you press Accept. No SQL, no history files,
no direct `::settings` writes. New plugin settings key: `metering`
(screen/camera), saved when the sun button is tapped. New camera parameter
write: `metering-areas` on the open camera only (never persisted).

Files: plugin.tcl, BeanScanner.tcl, README.md, CHANGELOG.md, PROJECT_STATE.md.

## v0.9.15 - 2026-09-30 - polish: shutter bottom-left, Send bottom-right

Base: v0.9.14.

* Capture page bottom row mirrored for two thumbs (owner request): the
  shutter sits in the bottom-left corner with the camera flip beside it;
  Send sits in the bottom-right corner with the trash beside it. Count
  badge stays on the pill's left end (the right thumb covers the plane,
  not the count). Gaps between tap areas grew to 96 virtual (about 7 mm).
* The shutter's tap area now covers the whole white ring, not just the
  disc. Status text says "Tap the shutter" (no control is labelled
  Capture); Help and README name the corners. Top row unchanged.

**Safety status: no change to data behavior.** Layout and copy only. The
only data write remains the DYE next-shot update after you press Accept.
No SQL, no history files, no direct `::settings` writes.

Files: plugin.tcl, BeanScanner.tcl, README.md, CHANGELOG.md, PROJECT_STATE.md.

## v0.9.14 - 2026-09-30 - polish: text contrast (family palette)

Base: v0.9.13.

* Colour tokens only, now the values GrindAdvisor, ShotHistoryEditor and
  MaintenanceTracker share. Light: muted text #666666 -> #595959
  (subtitles, key help, review labels 3.98 -> 4.86:1); value blue #4e85f4
  -> #2753bb (card values 3.51 -> 6.91:1, API key entry text 3.38 ->
  6.65:1). Dark: muted #8d92a0 -> #9aa0ad (4.91 -> 5.82:1); button labels
  #e8e9ee -> #ffffff (6.17 -> 7.48:1). Every text pair of both palettes
  meets WCAG AA at its rendered size. A restart and the sun/moon toggle
  paint the same values. Camera page unchanged.
* API key entry text has its own token, entry_fg (each palette's value
  blue), never adopted: on Lumen with theme "" it drew Lumen's accent on
  its own near-white box (down to 1.2:1); now 6.65:1 on every Lumen palette.

**Safety status: no change to data behavior.** Colours only. The only
data write remains the DYE next-shot update after you press Accept. No
SQL, no history files, no direct `::settings` writes.

Files: plugin.tcl, BeanScanner.tcl, README.md, CHANGELOG.md, PROJECT_STATE.md.

## v0.9.13 - preview refresh reverted to the classic poll

Base: v0.9.12.

* At the owner's call ("still laggy"), the frame-driven preview (v0.9.0's
  `<<ImageCapture>>` path, adaptive throttle, `preview_min_ms`,
  frame/grab state) is fully removed. The preview polls one frame per
  `preview_poll_ms` (150 ms, ~7 fps) exactly as v0.8.x did: each grab costs
  30-50 ms of UI-thread time on this tablet, so a steady ~7 fps with a
  responsive UI wins. All other v0.9.x gains (full-bleed sharp preview,
  size selection, clean camera automatics, flip/flash) are kept.
* Harness verify_bsc_v0913.tcl, 248 checks.

**Safety status: no change to data behavior.** The only data write remains
the DYE next-shot update after you press Accept. No SQL, no history files,
no direct `::settings` writes. `preview_min_ms` is removed.

Files: plugin.tcl, BeanScanner.tcl, README.md, CHANGELOG.md, PROJECT_STATE.md.

## v0.9.12 - the freeze saga closes (v0.9.1 -> v0.9.12)

Base: v0.9.11 (test-tablet only).

* v0.9.1-v0.9.11 chased a once-a-second preview freeze through every
  Camera1 parameter (fps ranges, focus modes, scene modes, antibanding,
  stabilization, focus/metering areas), each dump-verified as applied,
  none curative. The clean baseline (v0.9.11: zero parameter writes) still
  froze. Verdict: **the stall is the tablet camera firmware's own behavior
  when a bright light source dominates the frame in a dark room.** Both
  cameras, below anything Camera1/AndroWish can reach, never on a lit bag,
  never in captured photos. Documented in README and Help.
* Kept: frame-driven preview with a bounded adaptive throttle (3x measured
  grab cost, capped 250 ms); factory automatics untouched - the plugin sets
  only preview/capture sizes and the flash.
* v0.9.6-v0.9.11 were diagnostic iterations pushed only to the test
  tablet; their details live in the archive snapshots. Harness 256 checks.

**Safety status: no change to data behavior.** The only data write remains
the DYE next-shot update after you press Accept. No SQL, no history files,
no direct `::settings` writes. All temporary diagnostics (`camera_debug
.txt`, on-screen frame stats) are removed; `capture_focus_ms` and the
unused stat state are gone.

Files: plugin.tcl, BeanScanner.tcl, README.md, CHANGELOG.md, PROJECT_STATE.md.

## v0.9.5 - back-camera freeze: it was the exotic preview mode

Base: v0.9.4.

* The v0.9.4 experiment showed the freeze persisted with the lens parked,
  so autofocus was innocent. The remaining difference from the smooth
  front camera was the preview mode: the back ran the screen-exact
  1340x800 (width not 8-pixel aligned). Preview-size selection now prefers
  hardware-aligned modes (both dimensions divisible by 8), landing the
  back camera on 1600x960.
* Park-and-scan focus reverted: continuous-video CAF again, instant
  capture. Harness verify_bsc_v095.tcl, 257 checks.

**Safety status: no change to data behavior.** The only data write remains
the DYE next-shot update after you press Accept. No SQL, no history files,
no direct `::settings` writes. `capture_focus_ms` (added in v0.9.4) is
removed again.

Files: plugin.tcl, BeanScanner.tcl, README.md, CHANGELOG.md, PROJECT_STATE.md.

## v0.9.4 - back-camera freeze, endgame: park-and-scan focus

Base: v0.9.3.

* v0.9.3's resets all applied yet the freeze survived; suspect by
  elimination: the continuous-AF re-scan cycle. AndroWish has no manual
  focus trigger, so the plugin parks focus ("auto") during the preview
  and does one scan at capture: switch to continuous-picture, show
  "Focusing...", wait `capture_focus_ms`, shoot, re-park. Trade-off: soft
  live preview up close; captures are the sharp ones.
* Harness verify_bsc_v094.tcl, 259 checks.

**Safety status: no change to data behavior.** The only data write remains
the DYE next-shot update after you press Accept. No SQL, no history files,
no direct `::settings` writes. New settings key: `capture_focus_ms`
(focus-lock wait before a back-camera shot, default 900 ms).

Files: plugin.tcl, BeanScanner.tcl, README.md, CHANGELOG.md, PROJECT_STATE.md.

## v0.9.3 - back-camera freeze, round two

Base: v0.9.2.

* The v0.9.2 focus-mode change applied but the freeze survived. The full
  parameter dump revealed two anomalies the plugin never set, normalized
  right after the preview starts: `video-stabilization` forced on although
  reported unsupported (switched off); `focus-areas`/`metering-areas`
  carried a custom box (reset to `(0,0,0,0,0)`).
* Learned: camera 0 = back with AF, camera 1 = front, fixed focus.
  Harness verify_bsc_v093.tcl, 255 checks.

**Safety status: no change to data behavior.** The only data write remains
the DYE next-shot update after you press Accept. No SQL, no history files,
no direct `::settings` writes. The `camera_debug.txt` diagnostic stays
until the freeze is confirmed gone.

Files: plugin.tcl, BeanScanner.tcl, README.md, CHANGELOG.md, PROJECT_STATE.md.

## v0.9.2 - no more once-a-second preview freezes

Base: v0.9.1.

* The back camera froze for a beat every second. Diagnosis (inferred):
  continuous-picture autofocus pauses the preview during every refocus
  scan; the fixed-focus front never does. When supported, focus mode is
  switched to `continuous-video` (logged; rejection non-fatal).
* Harness verify_bsc_v092.tcl, 252 checks.

**Safety status: no change to data behavior.** The only data write remains
the DYE next-shot update after you press Accept. No SQL, no history files,
no direct `::settings` writes. The temporary `camera_debug.txt`
diagnostic returns (plugin folder only, never shipped) until the freeze
diagnosis is confirmed on-device.

Files: plugin.tcl, BeanScanner.tcl, README.md, CHANGELOG.md, PROJECT_STATE.md.

## v0.9.1 - the back camera no longer crawls in dim light

Base: v0.9.0.

* Back camera preview ran at ~1 fps: Camera1 defaults to a variable
  fps range and dim scenes ride its floor. The plugin now pins an explicit
  `preview-fps-range` from the camera's own list - floor >= 15 fps with
  the most exposure headroom (15-20 fps on the Tab A9 back camera).
  Logged; rejection non-fatal. Trade-off: darker rather than slower
  previews in dim light; stills keep their own exposure.
* Harness verify_bsc_v091.tcl, 250 checks.

**Safety status: no change to data behavior.** The only data write remains
the DYE next-shot update after you press Accept. No SQL, no history files,
no direct `::settings` writes. No settings changes.

Files: plugin.tcl, BeanScanner.tcl, README.md, CHANGELOG.md, PROJECT_STATE.md.

## v0.9.0 - smooth preview (frame-driven, up to ~25 fps)

Base: v0.8.4.

* The preview updates at the camera's own frame rate: AndroWish fires
  `<<ImageCapture>>` per ready frame; the plugin binds it once and
  refreshes per frame, throttled by `preview_min_ms` (default 40 ms).
  The old poll loop remains as a watchdog (polls only after 1 s without
  a frame event; keeps the fetch-within-5-seconds rule satisfied).
* Dump findings: back camera offers a native 1340x800 preview, 30 fps,
  picture 2560x1920, no flash-mode-values. Harness 244 checks.

**Safety status: no change to data behavior.** The only data write remains
the DYE next-shot update after you press Accept. No SQL, no history files,
no direct `::settings` writes. New settings key: `preview_min_ms`
(frame throttle, default 40 ms ~ 25 fps). The temporary v0.8.4
`camera_debug.txt` diagnostic is removed - it answered its question.

Files: plugin.tcl, BeanScanner.tcl, README.md, CHANGELOG.md, PROJECT_STATE.md.

## v0.8.4 - clean camera flips

Base: v0.8.3.

* Flipping cameras left garbage on screen: one Tk photo was reused across
  cameras, shrank in place, and the canvas never repainted the vacated
  area. Every camera (re)start now deletes and recreates the photos.
* Display maths use the preview size the camera actually accepted (read
  back after setting), so a silently rejected size cannot break layout.
* Harness verify_bsc_v084.tcl, 236 checks (plugin_dir redirected so the
  debug file never lands in the real plugin folder during tests).

**Safety status: no change to data behavior.** The only data write remains
the DYE next-shot update after you press Accept. No SQL, no history files,
no direct `::settings` writes. One temporary diagnostic file is written:
`camera_debug.txt` inside the plugin's own folder (the last-opened
camera's full Camera.Parameters list, overwritten on every camera open;
never shipped, to be removed once the back-camera preview question is
settled).

Files: plugin.tcl, BeanScanner.tcl, README.md, CHANGELOG.md, PROJECT_STATE.md.

## v0.8.3 - sharp full-screen preview, higher-res captures

Base: v0.8.2.

* The preview was pixelated: Tk's `image copy -zoom -subsample` drops
  pixels before enlarging, collapsing 640x480 to an effective 160x120.
  Fractional scaling is gone: the plugin asks for the smallest preview
  size that COVERS the screen and shows it 1:1, centre-cropped. Integer
  x2 zoom remains only for cameras that report no size list.
* Captures are validated against `picture-size-values`: smallest supported
  size >= the setting (or the camera's largest), logged. Harness 233 checks.

**Safety status: no change to data behavior.** The only data write remains
the DYE next-shot update after you press Accept. No SQL, no history files,
no direct `::settings` writes. Settings: the shipped `capture_size`
default rises to 1600x1200, and an install still on the old 1280x960
default is lifted once (any other explicit choice is kept).

Files: plugin.tcl, BeanScanner.tcl, README.md, CHANGELOG.md, PROJECT_STATE.md.

## v0.8.2 - capsule pills, borderless preview

Base: v0.8.1.

* No black border: the display copy uses the smallest zoom/subsample
  ratio that covers the screen (9/8 for 1280x720), overflow clipped -
  aspect-fill. Captured JPEGs unaffected.
* True capsules: dui round dbutton corner circles have diameter = radius
  argument, and the smooth-polygon helper renders ~half its radius; the
  Send pill passes a height-sized radius and the status pill is built
  from two end ovals plus a rect. Smaller, centred paper plane.
* Harness verify_bsc_v082.tcl, 227 checks.

**Safety status: no change to data behavior.** The only data write remains
the DYE next-shot update after you press Accept. No SQL, no history files,
no direct `::settings` writes. No settings changes.

Files: plugin.tcl, BeanScanner.tcl, README.md, CHANGELOG.md, PROJECT_STATE.md.

## v0.8.1 - match the approved mock exactly

Base: v0.8.0.

* The preview really fills the screen: v0.8.0 read a non-existent key
  (`preview-sizes`); Camera1 publishes `preview-size-values`. Both keys
  read, choice logged; with only a small preview available the on-screen
  copy is integer-zoomed 2x.
* Send pill carries the dark count badge (left, shown once a photo exists)
  and a paper-plane icon (right); taps on both go to Send. Flip icon is
  the plain two-arrow loop; status pill slimmer; flip circle moved out.
* Harness verify_bsc_v081.tcl, 222 checks.

**Safety status: no change to data behavior.** The only data write remains
the DYE next-shot update after you press Accept. No SQL, no history files,
no direct `::settings` writes. No settings changes.

Files: plugin.tcl, BeanScanner.tcl, README.md, CHANGELOG.md, PROJECT_STATE.md.

## v0.8.0 - full-screen camera redesign

Base: v0.7.0.

* The capture page is a camera app: full-screen preview on black (largest
  preview size fitting the physical screen), circular shutter, flip
  circle, lightning flash icon top-right with off/on/auto states (auto
  only where the camera has a real auto mode; dimmed = no flash), Send
  pill with count bottom-left, trash Clear circle, X Cancel top-left,
  status in a dark pill top-centre.
* The screen flash never fires on the back camera; hardware flash "on" is
  a steady torch, "auto" the camera's own. Fixed dark chrome in both
  themes, excluded from the light/dark repaint. Icons from the app's Font
  Awesome font with text stand-ins. Harness verify_bsc_v080.tcl, 208 checks.

**Safety status: no change to data behavior.** The only data write remains
the DYE next-shot update after you press Accept. No SQL, no `history/` or
`history_v2/` access, no direct `::settings` writes. Settings change:
`flash_mode` (off/on/auto) replaces the boolean `flash_enabled`, migrated
automatically (enabled -> on).

Files: plugin.tcl, BeanScanner.tcl, README.md, CHANGELOG.md, PROJECT_STATE.md.

## v0.7.0 - camera flip on the capture page

Base: v0.6.0.

* A Front Cam / Back Cam button on the capture page flips the camera in
  place: the camera restarts, the new camera's flash hardware is
  re-detected (torch vs screen flash switches by itself), photos already
  taken are kept with the count. A flip during a pending screen flash
  cancels it cleanly (brightness restored, no late capture). The choice
  persists and stays in sync with the settings page's Camera row.
* Harness verify_bsc_v070.tcl, 187 checks.

**Safety status: no change to data behavior.** The only data write remains
the DYE next-shot update after you press Accept. No SQL, no `history/` or
`history_v2/` access, no direct `::settings` writes. No new settings keys -
the flip reuses `camera_pref`, shared with the settings page.

Files: plugin.tcl, BeanScanner.tcl, README.md, CHANGELOG.md, PROJECT_STATE.md.

## v0.6.0 - multi-photo scans and a flash

Base: v0.5.0.

* Multiple photos per scan: each Capture adds a photo (preview resumes),
  Send ships all of them as one request, Clear drops them; up to 6
  (`max_photos`). The pending set (runtime-only) survives a network error
  and is cleared on success, Cancel, and every fresh capture-page entry.
* Flash toggle (persists): back camera = steady torch via `flash-mode`;
  front camera = full-screen white plus max brightness for
  `screen_flash_ms` (600 ms), restored on every path incl. flush/rinse
  interruption. Diagnostics reports flash setting and modes.
* Over-sized photos are rejected without aborting the scan. Harness 166
  checks.

**Safety status: no change to data behavior.** The only data write remains
the DYE next-shot update after you press Accept. No SQL, no `history/` or
`history_v2/` access, no direct `::settings` writes. New settings keys:
`flash_enabled`, `max_photos`, `screen_flash_ms`.

Files: plugin.tcl, BeanScanner.tcl, README.md, CHANGELOG.md, PROJECT_STATE.md.

## v0.5.0 - dark mode

Base: v0.4.2.

* Sun/moon toggle top-right of the settings page switches all six pages
  between light and dark instantly; persists across restarts.
* Three theme modes: "" keeps the pre-v0.5.0 look (stock light, adopting
  the active skin's palette when published, e.g. Lumen); "light"/"dark"
  override adoption. The toggle direction follows the effective look
  (background luminance).
* Every colour token lives in `_apply_palette` (harness enforces no
  literal elsewhere); buttons and labels retheme live. Harness 66 checks.

**Safety status: no change to data behavior.** The only data write remains
the DYE next-shot update after you press Accept. The one new settings key
is `theme`, saved when you tap the new toggle.

Files: plugin.tcl, BeanScanner.tcl, README.md, CHANGELOG.md, PROJECT_STATE.md.

## v0.4.2 - repository renamed

Base: v0.4.1.

* The GitHub repository was renamed from `Blastize/BeanScanner` to
  `Blastize/de1app-plugin-BeanScanner`; README clone URL and plugin.tcl
  `contact` URL updated. GitHub redirects the old URLs.

**Safety status: no change.** No code behavior changed in this version. The
only write remains the DYE next-shot update after you press Accept. No
database, no history files.

Files: plugin.tcl, README.md, CHANGELOG.md, PROJECT_STATE.md.

## v0.4.1 - the longest capture size no longer wraps

Base: v0.4.0.

* "Capture size" wrapped at `2048x1536` and collided with the row below:
  the value column (after label column and button) was ~121 physical px,
  the longest value needs ~120. `sec_label_w` 220 -> 180 gives ~163 px.
* Tablet-verified: v0.4.1 renders on one line; v0.4.0's palette adoption
  confirmed on real hardware; v0.3.0's deep link confirmed via Lumen's
  "Scan bag" button. All three navigation routes exercised and the
  `_entered_at_subpage` flag does not leak: deep link + Cancel -> Lumen
  home; settings -> Scan -> Cancel -> plugin settings; settings + Done ->
  Extensions dialog.

**Safety status: no change.** The only write remains the DYE next-shot
update after you press Accept. No database, no history files.

Files: plugin.tcl, BeanScanner.tcl, README.md, CHANGELOG.md, PROJECT_STATE.md.

## v0.4.0 - adopts the active skin's palette

Base: v0.3.0.

* `_adopt_skin_palette`, called at the end of layout init, maps a skin's
  published colour array onto the plugin's tokens so every page follows
  the skin. Only `::lumen::C` is recognised; the contract is a plain array
  of `#RRGGBB` values with keys `bg glass glass_2 glass_brd ink ink_3
  crema warn`, so other skins can opt in.
* Defensive: each token is overwritten only when the skin provides a valid
  value (no skin / partial palette -> stock look / partial adoption). The
  plugin still paints its own page background. Text tokens come from the
  skin's panel inks, since body text sits on cards.
* Verified under tclsh (four palette states); not tablet-tested until v0.4.1.

**Safety status: no change.** The only write remains the DYE next-shot
update after you press Accept. No database, no history files.

Files: plugin.tcl, BeanScanner.tcl, README.md, CHANGELOG.md, PROJECT_STATE.md.

## v0.3.0 - sub-pages can return where you came from

Base: v0.2.0.

* Fixed a dead Done button when the plugin was entered at a sub-page (as
  Lumen's "Scan bag" does): `_settings_return_page` and
  `_entered_at_subpage` now have namespace-level defaults, so
  `_exit_settings` can no longer throw on an unset variable.
* Added `::plugins::BeanScanner::set_return_page <page>` for deep-link
  callers; refuses empty, transient and BeanScanner_* pages (returns 0).
  `_exit_subpage` returns to that page when entered at a sub-page; the
  settings page clears the flag in its own `show`.
* Six navigation scenarios verified under tclsh; not tablet-tested until
  v0.4.1.

**Safety status: no change.** The only write remains the DYE next-shot
update after you press Accept. No database, no history files.

Files: plugin.tcl, BeanScanner.tcl, README.md, CHANGELOG.md, PROJECT_STATE.md.

## v0.2.0 - 2026-07-25 (write semantics changed - read this entry)

Base: v0.1.3.

**Safety status: the write path is unchanged in scope - still only
`::plugins::DYE::shots::source_next_from`, still only from the review page's
Accept button, still no SQL and no `history/` access. What changed is *what*
that write contains: with "Overwrite existing" on, an enabled field the bag
does not state is now written as EMPTY instead of being skipped.**

### Fixed

* **A blank field kept the previous bag's value.** Reported from the first
  real end-to-end scan: a bag with no roaster name printed on it inherited
  the previous bag's roaster, so the next shot recorded the new bean under
  the old roaster - a bag that never existed, saved into shot history.
  A scan describes one bag, so with "Overwrite existing" on every enabled
  field is now written, blanks included. Verified against DYE first:
  `source_next_from` assigns `settings(next_$field)` and `::settings($field)`
  unconditionally (`plugins/DYE/DYE.tcl:1615`), and its zero-coercion special
  case applies only to `number` fields - all five bean fields are
  category/text/long_text, so an empty value genuinely clears rather than
  being dropped or turned into 0.
  With "Overwrite existing" **off** the intent is the opposite (fill only
  what is blank), so nothing is ever cleared in that mode.

### Added

* **Guard against a destructive no-op:** if the scan recognized nothing at
  all, no write happens and the user is told to retake the photo - a failed
  read can never wipe the next-shot description.
* **The review page shows what will be cleared.** Each blank field that
  currently holds a value is marked "- will be cleared" in a warning colour,
  and the subtitle states which mode is active. Accept never clears anything
  silently. The applied-fields log line names the cleared fields.

Files: plugin.tcl, BeanScanner.tcl, README.md, CHANGELOG.md, PROJECT_STATE.md.

## v0.1.3 - 2026-07-25 (tablet-verified)

Base: v0.1.2.

* Capture page: status text overlapped the preview (a Tk photo whose
  physical height is unknown at layout time, so nothing below it is
  safe). Status now sits above the preview, in the toolbar band.
* Diagnostics: dead space between title and body removed.
* Tablet-verified: plugin loads and `main()` runs clean; Diagnostics
  reports `numcameras: 2`, CAMERA declared and granted, DYE loaded; the
  capture page opens a live front-camera preview; leaving the page
  releases the camera. Not yet exercised end to end at this version.

**Safety status: no write behavior exists beyond the DYE next-shot update
behind Accept**, unchanged.

Files: plugin.tcl, BeanScanner.tcl, README.md, CHANGELOG.md, PROJECT_STATE.md.

## v0.1.2 - 2026-07-25 (the button-render bugfix)

Base: v0.1.1.

* No button had a background and card labels were invisible. Root cause
  (found by instrumenting the running app): `dui aspect set` writes into
  the CURRENT theme, which the skin has switched to `DSx2` by the time
  `preload` runs, while the pages are created with `-theme default`;
  aspect lookup never falls back toward a named theme, so the `bsc_btn`
  style was never found. Fix: `dui aspect set -theme default`.
* The page background is now painted by the plugin (`_page_bg`), so
  contrast is deterministic on any skin; all colours route through tokens.

**Safety status: no change** - no write behavior added or altered; the only
write remains the DYE next-shot update behind the review page's Accept.

Files: plugin.tcl, BeanScanner.tcl, README.md, CHANGELOG.md, PROJECT_STATE.md.

## v0.1.1 - 2026-07-25 (first tablet run: visual fixes)

Base: v0.1.0.

* Invisible buttons: a custom style defining only `shape`/`radius`
  resolves fill to empty (`de1app-core/dui.tcl:10070`), not to
  `default.dbutton.fill`. `bsc_btn` now sets `fill`, `disabledfill` and a
  `dbutton_label` fill explicitly.
* Near-invisible text on the dark fpdialog background: explicit colour
  tokens (`fg_title/fg_body/fg_muted`, `on_card_title/label/value`)
  introduced and every item routed through them.
* Wrapped value text: button-less rows now span to the card edge.

**Safety status: no write behavior was added or altered in this version** -
the only write remains the DYE next-shot update behind the review page's
Accept button.

Files: plugin.tcl, BeanScanner.tcl, README.md, CHANGELOG.md, PROJECT_STATE.md.

## v0.1.0 - 2026-07-25 (superseded by v0.1.1)

First version. Camera capture, AI vision recognition, review page, and a
confirmed write into DYE's next shot.

**Safety status:** the only write this version performs is
`::plugins::DYE::shots::source_next_from`, reached solely from the review
page's Accept button. There is no SQL of any kind, no `history/` or
`history_v2/` access, no direct `::settings` write, and no raw sensor data is
read or displayed. The plugin writes one file only if the user types an API
key into the settings page (the framework's own plugin settings store).

### Added

* **Camera capture** via AndroWish `borg camera` - open / start / live
  preview polled into a Tk photo / `takejpeg` + `jpeg` byte retrieval, with
  configurable preview and capture resolution and a front/back/auto camera
  preference (front by default).
* **Import fallback** - "Use Latest Photo" picks the newest JPEG from
  `/sdcard/DCIM/Camera` (read only), for builds without the CAMERA permission.
* **Two switchable vision providers** - Anthropic Messages API (base64
  image block) and OpenAI Chat Completions (`image_url` data URI), each
  with its own model id and API key.
* **Asynchronous HTTPS** - `http::geturl -command` over TLS 1.2 so the UI
  never freezes during upload.
* **Strict JSON extraction** - the prompt forbids guessing and requires
  `null` for anything not legible; the parser strips fences and prose,
  tolerates a leading thinking block, and maps null-ish values to empty.
* **Review page** - shows roaster, beans, roast date, roast level and
  composed notes before anything is written. Accept / Rescan / Cancel.
* **DYE integration (the write path)** - builds on
  `::plugins::DYE::shots::get_next`, sets `clock` to 0 (DYE compares it
  numerically and `get_next` leaves it empty), and calls
  `source_next_from` with only enabled, non-empty fields (`bean_brand`,
  `bean_type`, `roast_date`, `roast_level`, `bean_notes`); DYE then sets
  its `next_<field>` settings and `::settings(<field>)`, saves, and
  refreshes the next-shot description. With "Overwrite existing" off,
  already-filled next-shot fields are left alone.
* **API key from file** - `api_key_anthropic.txt` / `api_key_openai.txt`
  next to the plugin (read only, never shipped).
* **Diagnostics page** - camera probe (`numcameras`, `state`, CAMERA
  permission declared/granted), provider / model / key source, DYE
  availability, last capture size, last HTTP result, last error, truncated
  last raw response. **Help page** covering setup and capture technique.

### Notes

* Navigation uses the app's own mechanism: the true return page is captured
  in each page's `show{}`, transient and own pages are skipped, Done loads a
  verified registered page or falls back to `dui page close_dialog`;
  failures are logged via `msg`, never swallowed.
* The capture page's `hide{}` always releases the camera, so a flush /
  rinse / steam interruption cannot leave it held.
* No output-token cap is sent to OpenAI (parameter name differs across
  model generations; the expected reply is a short JSON object).

Files: plugin.tcl, BeanScanner.tcl, filelist.txt, README.md, CHANGELOG.md,
PROJECT_STATE.md.
