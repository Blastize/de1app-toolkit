# Maintenance Tracker - Changelog

Entries follow the CLAUDE.md doc cap (~15 lines each; entries that added or
changed a write capability keep their full write-path description). The long
pre-trim entries survive in the Desktop archive snapshot of each version.

## v0.33.6 - 2026-10-21 - release prep for PR #371 (a final point-by-point check of John's review) - verify.sh PASS run 1 (16:42)

- `_send_profile` re-checks the machine right before `::save_settings_to_de1`: connected and Idle / SchedIdle, or
  the send is held (`_send_pending`, a note and one log line) and goes from the state listener once the machine
  is idle (`_flush_send`, 500 ms after the event). The app's settings file is still saved at once. Before, a
  group-head press inside the 1 s after the switch decision got the profile upload mid-shot (the core's
  de1_send_shot_frames has no state guard). The core also sends the loaded profile on every new connection.
- `_open_ro_db`: read-only only. The plain sqlite handle tried when the -readonly open failed (for any reason)
  is gone; a failure is logged once, Diagnostics shows it, the shot counts read as unavailable.
- Stale comments (plugin.tcl SDB order, the v0.27.0 start-up switch-back note), README Safety (Lumen's banner,
  Start's full refusal list, shots.db fallbacks, the old description quote).
- Tests: pass_46_offline.tcl 29 PASS (send held / flushed / re-checked, read-only open); pass_38-44 PASS
  (pass_39's send pin follows the catch).

**Write paths:** unchanged files (MT's settings.tdb; the app's settings.tdb through ::save_settings). The
profile send can now only be delayed (held until idle), never added; SDB can no longer be opened writable.

## v0.33.5 - 2026-10-21 - copy and doc polish (a review of 0.33.4: no code defects) - TABLET-VERIFIED 15:39 (verify.sh PASS run 1)

- When the user's Switch back now gives up after 10 busy minutes and a deferred automatic reason is about to
  take over (live run), the note reads "Machine busy. It will try again by itself when the machine is idle."
  instead of asking for another tap ("try again", not a promise: that retry still passes _auto_switch_block).
- Docs: CHANGELOG 0.33.4 test count and safety line, README's Start refusal wording, PROJECT_STATE's 0.33.4
  rules and length. Tests: pass_44_offline.tcl 22 PASS (two NOTE checks; v0.33.4 fails the new one); pass_43
  31, 42 49, 41 54, 40 43, 39 92, 38 65 PASS. The note's state needs 10 busy minutes: offline-proven only.

**Safety status unchanged:** copy only; no write, machine or profile action added or changed.

## v0.33.4 - 2026-10-21 - last guard gaps (pass 44, a review of 0.33.3) - TABLET-VERIFIED 14:46 (verify.sh PASS run 1)

- `_run_go_stale` keeps the shot-save wait: if `_flow_pending` was set, it is set again after the timers go and
  the flag-only 20 s `_flow_fallback` is re-armed (a live run giving up inside the window lost the guard).
- `start_profile_run` refuses while `_flow_pending` ("Wait a few seconds while the app saves the shot, then tap
  Start."; Start on another cleaning tracker used to switch and send during the save) and while the plugin is
  disabled (a disabled MT's Steps shows Start over a pending run; the tap used to reload and re-arm). Both come
  before any switch.
- A Switch back now that replaces a pending automatic retry keeps its reason as `_run_deferred`. Note (since
  0.33.3): a deferred reason can start a fresh automatic retry chain after the user's chain gives up, still only
  inside a live run and behind `_auto_switch_block`.
- Tests: pass_44_offline.tcl 20 PASS (v0.33.3 fails 8); pass_43 31 (its two STUCK pins now check "never without
  a clearer"), 42 49, 41 54, 40 43, 39 92, 38 65 PASS. The shot-save wait and both new Start refusals are
  offline-proven only.

**Write paths unchanged** (no write added; two Start refusals added). The one behaviour that can add a machine
action is the deferral: a Switch back now that replaces an automatic retry keeps its reason, and if the tap
gives up that reason can start a fresh automatic retry chain (live run only, behind `_auto_switch_block`).

## v0.33.3 - 2026-10-21 - flow-guard fixes (pass 43, a review of 0.33.2) - TABLET-VERIFIED 13:56 (verify.sh PASS run 1; Extensions description in three lines)

- Stuck flag (CLAUDE.md rule): `_cancel_run_timers` now clears `_flow_pending` (and the new `_run_deferred`)
  with the fallbacks that would have cleared it. In 0.33.2 a new Start or a go-stale inside the 20 s window
  cancelled `_run_ended_fallback`; when no after_flow_complete followed, every later switch, taps included,
  waited until the next Espresso.
- The guard covers stale entries: any Espresso exit with run_restore present and the cleaning profile loaded
  sets `_flow_pending`; a stale entry gets a flag-only 20 s fallback (`_flow_fallback`), no automatic switch.
- An automatic reason ignored for a pending `cancel` chain is kept (`_run_deferred`) and judged when that chain
  ends without switching (refused / gave_up) while the run is live.
- Disabled: `_run_state_for` / `_run_status_role` read run_status (no chip, Steps shows Start); run_status
  blanks outcome / reason / at too. Steps: "when the machine is idle" only with a retry pending. Orphan chip
  suffix after a full stop. Description "(it tries to switch back after)" (154 chars).
- Tests: pass_43_offline.tcl 31 PASS (v0.33.2 fails on the stuck-flag cases); pass_42 49 (version and
  description pins updated), 41 54, 40 43, 39 92, 38 65 PASS. The flow-complete wait is offline-proven only.

**Write paths unchanged** from 0.33.2 (no write or machine action added; the automatic switch-back can now
only be delayed, never forced, and a user tap can no longer be blocked by a stuck flag).

## v0.33.2 - 2026-10-21 - review fixes for the cleaning run (pass 42, two independent reviews of 0.32.0-0.33.1) - TABLET-VERIFIED 02:15 (verify.sh PASS run 1; Extensions description in three lines)

- No switch before the shot is saved: `_flow_pending` is set when a started run's Espresso ends and cleared by
  after_flow_complete or the 20 s fallback (`_run_ended_fallback`); meanwhile every reason, Switch back now
  included, waits like a busy machine. (Before, a tap at Idle right after the pour could switch before the core
  saved the shot file and MT auto-recorded, both reading the profile.) An automatic call never replaces a
  pending `cancel` retry chain (`_run_retry_reason`).
- Stale entries: `_reap_stale_run` (state listener + list / Detail / Steps show hooks, never run_status) drops a
  non-live run_restore once its cleaning profile is no longer loaded, so loading it again by hand shows no run.
- run_status: + outcome (switched | skipped | refused | dropped | gave_up), reason, at; back_at only while the
  timeout is pending and in the future (the busy wait after it reads "when the machine is idle", Steps too);
  state none when the plugin is disabled; `_run_pending` / `_loaded_profile` without catch (Lumen's 200 ms poll).
- Detail's stale line says why; the chip's tap rect is btn_h (60 ref) tall; a deleted / unlinked run tracker's
  chip ends "Tap to switch back now." and its tap calls cancel_profile_run. sdb_path: SDB's db_path, then the
  homedir candidates, then [data_directory]. Description: "(it switches back when safe)" (151 chars, 3 lines).
- Tests: pass_42_offline.tcl 49 PASS (v0.33.1 fails 5); pass_41 54, pass_40 43, pass_39 92, pass_38 65 PASS (old
  pins on the changed order / keys / texts updated). The new switch-back logic is offline-proven only: no
  group-head run on the tablet yet. (0.33.3 fixes a stuck-flag case in it.)

**Write paths (automatic profile write tightened, none added):** MT's own settings.tdb via plugins save_settings
as before; a reaped stale entry clears `run_restore` there (no machine action). App profile, one path
`_switch_profile` (select_profile, then ::save_settings + ::save_settings_to_de1): Start (tap), Switch back now
(tap; also the list chip when the run's tracker is gone, and Lumen's banner) and the automatic switch-back, now
also never before the run's after_flow_complete or the 20 s fallback. Start Clean / Open Descale unchanged.

## v0.33.1 - 2026-10-21 - reads through the core's data root (pass 41, data_directory point of John Buckman's review of de1app PR #371) - TABLET-VERIFIED 00:54 (verify.sh PASS run 1)

- `_data_root` (the review's helper, verbatim: `data_directory`, else `homedir`, else the plugin folder's
  grandparent) and `_profiles_dir` (`[_data_root]/profiles`; "" with neither core proc, offline only).
  `_profile_file_exists` (gates every `select_profile`) and `_profile_bev` (auto-record's beverage type) use
  it, so MT checks the file the core's `select_profile` loads on both cores (upstream vars.tcl:3100, 1.46.1
  vars.tcl:2940). The link refusal's log line names the full path.
- `sdb_path`: `::plugins::SDB::db_path` when the proc AND `settings(db_path)` exist (precondition checks; a
  throw is caught, logged once as -WARN, and falls back), then `[data_directory]/plugins/SDB/shots.db`, then
  the v0.33.0 candidates. `sdb_source` names the one used; Diagnostics puts it in the "Database file" label,
  the value stays the bare path. Upstream SDB still builds db_path from `[homedir]`; MT follows SDB.
- No file moves, no migration (settings.tdb is the core's; on Android data_directory == homedir).
- Tests: pass_41_offline.tcl 53 PASS (scratch tree under TEMP); pass_40 (version check now ">= 0.33.0") 43,
  pass_39 92, pass_38 65 PASS. Tablet (1.46.1, no data_directory): Diagnostics path and counts identical to
  v0.33.0, source "SDB db_path"; Backflush - Water (shots, no auto_src) still AUTO-RECORD, so its profile file
  was read through `_profiles_dir`. A real Start was not run (it loads a cleaning profile; owner's call).

**Safety status unchanged:** no new write and no new machine or profile action; only where two reads look
changed. Writes and machine actions exactly as v0.32.0 (below).

## v0.33.0 - 2026-10-21 - the cleaning run, visible (pass 40, J3 of John Buckman's review of de1app PR #371) - TABLET-VERIFIED 00:37 (verify.sh PASS run 1; armed + stale chip and Detail line seen, dark theme)

- Tracker list: while a cleaning-profile run is armed, running or stale, the subtitle slot is a status chip
  (card face, col_ok text and outline; col_amber once stale), one line: "<clean> loaded . <prev> comes back
  after the run, or at <time>" / "<clean> running . <prev> comes back when it finishes" / "<clean> is still
  loaded . <prev> did not come back. Tap to see why." Its tap (`_tap_art` press tone) opens the run's tracker
  page through open_detail, the card tap's path: Steps' Back unwinds to Detail, so Steps is not opened from
  the list. Chip 58..86 ref, btn_h + lg in from each edge (clear of the theme button), text cut to ~1030
  physical px (worst case, two 32-character titles, ~987 px in the tablet font).
- Detail of the run's tracker: confirm_msg shows the same line (after the hide-cap note and the 4 s note).
- Public `run_status`: dict state (none / armed / running / stale, from the live loaded profile), item,
  clean_fn / clean_title, prev_fn / prev_title, back_at (epoch, armed only), skip_why (stale only). One
  `_run_status_text`; the list joins the action pages refreshed on a run change. No toasts.
- Tests: pass_40_offline.tcl 43 PASS (v0.32.0 fails / stops); pass_39 (version check now ">= 0.32.0") 92 and
  pass_38 65 PASS.

**Safety status unchanged:** display only; no new write and no new machine or profile action. Writes and
machine actions exactly as v0.32.0 (below).

## v0.32.0 - 2026-10-21 - machine actions safe and honest (pass 39, John Buckman's review of de1app PR #371) - TABLET-VERIFIED 00:17 (verify.sh PASS run 1; Extensions description checked: three lines)

- Nothing at start-up: the `after 20000` switch-back in main and its proc are gone. A switch-back left in
  `run_restore` by an earlier session (crash, force-stop, restored backup) never switches by itself: it reads
  "stale" and Steps shows "<cleaning> is still loaded from before the app restarted. Tap Switch back now for
  <yours>." (amber callout, the existing button).
- Automatic switch-backs (run-complete 5 s, run-ended 20 s, 10 min timeout) need `run_live` (memory only: set by
  this session's Start, cleared with the run) and `_auto_switch_block`: connected, Idle or SchedIdle, no unsaved
  profile edits (`::settings(profile_has_changed)`), `plugin_enabled MaintenanceTracker`. Busy: 5 s retries,
  10 min cap. Asleep, disconnected, unsaved edits, disabled or busy past the cap: no switch, a -NOTICE log line,
  `run_live` and `run_started` back to 0 (Lumen's banner stops saying "comes back after the run"), entry kept,
  Steps says why. `_run_on_state` gates only the run start and the scheduling; its other-profile clear still
  forgets stale entries. A new `_restore_profile` call cancels a running retry chain (no second chain).
- Switch back now (the user's tap, also Lumen's banner): DrinkMenu's busy rule as before, now refused over
  unsaved edits with a note. Start refuses disconnected and asleep ("The machine is asleep. Wake it, then tap
  Start.", owner decision 2026-10-20); Start Clean refuses asleep too. SchedIdle rests like Idle everywhere.
- Steps takes the run state from the LIVE loaded profile (`_run_state`): once the cleaning profile is no longer
  loaded the run reads none and Start is back. Inside a core Settings session (Extensions' Settings link leaves
  `::nextpage(machine:off)` on our page) where the loaded profile differs from `::settings_backup`'s, the sub line
  reads "Leave Settings with Ok to keep this profile" in amber. Tablet test 2026-10-20 (Insight, stable 1.46.1):
  Cancel did NOT revert the switch there, because its button passes "Cancel" and the proc tests "cancel";
  upstream de1app 2100dca81 (2026-06-18) fixed that, so upstream Cancel restores the backup and resends it.
- `_switch_profile`'s after-script is `_send_profile`: qualified `::save_settings` + `::save_settings_to_de1`,
  checked to exist, logged. The unused public load-linked-profile proc is removed. Description (147 chars, three
  lines on Extensions: PIL-predicted with the tablet font, then confirmed on a tablet screenshot 2026-10-21) and the plugin.tcl / README safety lists rewritten.
- Tests: pass_39_offline.tcl 92 PASS (v0.31.1 fails / stops at 14); pass_38_offline.tcl PASS.

**Write paths (changed automatic write):** MT's own settings.tdb via `plugins save_settings` as before
(`run_restore` saved at Start, cleared when a run is switched back, dropped or cleared by an other-profile
Espresso; a stale skip changes no file). App profile, one path `_switch_profile`: `::select_profile <fn>`, then
1 s later `::save_settings` (the app's settings.tdb) + `::save_settings_to_de1` (to the machine). Callers: Start
(tap), Switch back now (tap), and the automatic switch-back, which now runs only inside this session's live run
and only connected + Idle/SchedIdle + no unsaved edits + enabled; none at start-up. Start Clean = the core's
`start_cleaning` on a second tap (connected, awake, not busy). Open Descale only opens the app's page. SDB
read-only, profile files read-only, no history/ access, `::settings_backup` only read.

## v0.31.1 - 2026-10-02 - one voice in the words (design review F23 + review fixes, pass 38, copy; no save at start-up) - TABLET-VERIFIED 18:05 (verify.sh PASS run 1; list + Diagnostics checked)

- Sentence case: New tracker, Edit tracker, Delete tracker / Yes, delete tracker, Hide tracker, Undo last record,
  Yes, delete last record, Yes, remove this record, Record maintenance / burr install / water bottle. Steps'
  "Mark done" buttons read "Record" (the list's and Detail's label for the same confirm; built-in steps say
  "Tap Record ...", typed steps untouched). The app's cycles are "clean cycle" / "descale cycle" everywhere
  ("Descale cycle (app)", "Linked: the app's descale cycle."); the action buttons keep Descale / Clean.
- Diagnostics: title "Diagnostics", subtitle "Maintenance Tracker" + middle dot. "Icon: Wrench". A threshold
  of 1 reads "0 / 1 day", "1 of 1 shot since last done" (`_unit_word`).
- No " -- " in visible text (sentence breaks, brackets or the middle dot); Detail asks `_item_detail` for no
  tail instead of cutting at " -- ". Cut text ends in U+2026 (`_u 0x2026`), measured by `_fit_text`.
- Preload no longer calls `plugins save_settings` (CLAUDE.md); defaults and migrations stay in memory, the
  one-shot burr hide re-applies on main's reload (`burr_hide_session`) until the first real save stores it.
- Tests: pass_38_offline.tcl 65 PASS (v0.31.0 fails 49); pass_37 / polish_0291 / superseded pins updated.

**Safety status unchanged, one write fewer:** no new write capability; start-up no longer saves settings.tdb
(the first real change does). The plugin still writes only its own settings file.

## v0.31.0 - 2026-10-02 - design-size text, shared colours, dates and counts (design review F8 + F21, pass 37) - TABLET-VERIFIED 2026-10-02 08:37 (verify.sh PASS run 1, run by Claude; list + Diagnostics screenshots checked)

- F8: fonts follow `dui cget screen_size_height` (800 on the tablet; winfo's 736 drew every font at 92%):
  title 40, primary 22, body 19, button 20, icons 26/24 (caption 16 unchanged). List / Detail card name
  and state lines 24/47 -> 22/48 ref so they keep 6 virtual px apart at 22 px.
- F21 colours: ok / amber / red = the shared roles (dark amber #E8B34C; light #086750 / #7a4b00 / #962219);
  new col_info (#8ab4ff / #2753bb) on the AUTO tags; faces #0a7a5f / #b3261e unchanged. Every role >= 4.5:1
  as text on its surfaces, every plate glyph >= 3.0 on its tint.
- F21 dates: shared _fmt_when / _fmt_time (Lumen's 12/24 h and date order, else enable_ampm): history rows,
  Last done, the Undo / Remove confirm texts, the Steps run hint. Log line and Diagnostics stay ISO.
- F21 counts: "1-5 of 11 trackers" (en dash) on the list; one step-count helper for Steps and the editor.
- Owner rules: no literal non-ASCII (the four middle dots come from _u 0xB7), text picked with if, not
  expr ?:; Diagnostics shows the state word. One-line fits with "...": hidden-tracker chips, Steps title,
  the Edit delete question.
- Tests: pass_37_offline.tcl 51 PASS (v0.30.0 fails 18); pass_36, pass_23, polish_0291 PASS.

**Safety status unchanged:** no new write; display only. The plugin still writes only its own settings file.

## v0.30.0 - 2026-10-02 - every button reacts to the finger (design review F9, batch e) - TABLET-VERIFIED 2026-10-02 06:27 (verify.sh PASS run 1, run by Claude; list screenshot unchanged)

- Every styled button (54 creation sites, about 92 buttons) is created with -command [list _tap $page $tag <cmd>]:
  the face it wears now picks the press tone (normal #5f6a8c / #a6acd1, green #075c48, red #8f1e18),
  painted on this page only (_ids) before the command runs (update idletasks, never update), the
  120 ms restore armed BEFORE the command; the restore puts back the CURRENT palette's face only if
  the button still wears the press tone (a theme switch, arming Undo or a run starting wins).
- Card taps (row<i>_open) and icon picker cells (pick<k>_tap) tint their art (card_press, card_bg
  60% toward the button face, fill only), never the invisible rect; history and step-editor rows
  repaint themselves and stay unwrapped. No core -pressfill (creation-fill restore, global tags).
- Contrast: labels 5.35-8.9:1 pressed; card text 7.5 / 10.3:1 (muted 3.5:1 dark while pressed).
- Tests: passes/MaintenanceTracker/pass_36_offline.tcl 22 PASS (v0.29.3 fails 9); pass_23 and
  polish_0291 PASS; older pass_26..35 / polish_0281 fail exactly as on v0.29.3 (superseded).

**Safety status unchanged:** no new write; files written unchanged.

## v0.29.3 - 2026-09-30 - polish: contrast (WCAG 2.1 at the tablet's rendered sizes)

- Button labels follow the theme: white on dark (7.48:1), #2b2b2b on the light face (8.32:1;
  white was 1.70:1). Muted text is the shared #9aa0ad / #595959 (4.66 / 4.86:1, were 3.93 / 3.10).
- ok/amber/red are per theme in `_apply_palette` (dark #2FD3A4 / #fe7e00 / #ff8a80, light
  #0a7a5f / #a35200 / #b3261e; state words now 4.78-6.39:1); bars, plate tints, counters,
  history rows and the Detail card follow. NEVER RECORDED / NO DATA stay two different greys
  and pass 4.5:1 (dark #c2c6d0 / #aeb3bf, light #747474 / #595959; plates 3.2-5.4:1).
- Primary / danger faces and the step badges: fixed #0a7a5f / #b3261e, white labels 5.30 /
  6.54:1 (were 3.13 / 3.95); armed Undo and the Steps action swap label colour with the face.
- Theme toggle: also repaints button labels and the texts, bullets, cup and step entry it
  missed, and resets `_cfg`'s cache (a toggle left the Detail wear bar empty).
- Offline: contrast table + toggle harness PASS, 243 procs compile, MT POLISH PASS. Advisory
  (non-text): on the dark theme the fixed primary / danger faces stand 2.3-2.9:1 off the card.
- Safety status unchanged from v0.29.2: colour only, no new write capability; the plugin still
  writes only its own settings file and SDB stays read-only.

## v0.29.2 - 2026-09-30 - polish: pager bottom-right (cross-plugin standard)

- Tracker list: Prev/Next move from the top-right toolbar to the bottom-right of the bottom
  bar (owner 2026-09-30: easier to reach), labelled "◀ Prev" / "Next ▶" -- the same place,
  size (Prev 1648-2048, Next 2068-2468 virtual) and disabled-at-the-ends rule as
  ShotHistoryEditor 0.13.1 and GrindAdvisor 3.16.6. Done, New Tracker (now btn_w_std, was the
  wide centre button) and Diagnostics line up from the left with sm gaps. The toolbar keeps
  the count line, now full width. Design-rules header updated.
- Offline: 240 procs compile; bar geometry and toggle box checked (scratchpad harness).
- Safety status unchanged from v0.29.1: layout only, no new write capability; the plugin
  still writes only its own settings file and SDB stays read-only.

## v0.29.1 - 2026-09-26 - polish batch: section cards (owner-approved mockup) - verify.sh PASS run 1; tablet screenshots of all four pages match the mockup

- Detail: a status card with the list card's anatomy (summary + counter, state word + AUTO tag,
  wear bar, last-done caption; the state dot is gone), then History (66%) beside Linked
  profile. History rows 64 ref: date + age left, "recorded ..." right, a chevron; the armed
  row turns red in all three. Linked profile: the link, "Auto-records on" / "Counts
  automatically" with one bulleted line per source (moved off the last-done line), Start.
- Steps: a Steps card (green numbered badges, dividers, height per step count, "N steps");
  the message slot is a callout card (green + cup for the run hint, red for the armed Clean).
- Edit steps: the same card, Up/Down/Remove inside each row; the edit form on its own card.
- New Tracker: three cards (name | counting + Change, hint, due-after stepper on a value
  plate; Icon; Hidden trackers, shown only when any).
- Edit Tracker (owner, same batch): "Tracker: <name>" as the subtitle, then three cards --
  name | link buttons, due-after stepper + Auto-record + the note, Icon; message above the bar.
- `_card_numbers` (moved out of the list refresh, unchanged) feeds both cards.
- polish_0291_offline.tcl: 458 checks incl. card geometry from the real setup calls.

**Safety status: no write behavior changes; layout and display only.**

## v0.29.0 - 2026-09-26 - Pass 35: remove a chosen history record - verify.sh PASS 2026-09-26 on run 1; live: Water's 16:21 row armed (red, "Yes, Remove This Record"), Cancel left everything untouched

Base: v0.28.1. Owner: "Backflush - Water" kept a stray 16:21 record from the Powder run
before v0.24.0; Undo only reaches the newest.

- Detail history rows are 40 ref apart and each a tap zone (the whole row); a caption on the
  title line says "Tap a record to remove it"; the link row moved 476 -> 500 ref.
- Tapping a row arms the confirm mode on THAT record: its line turns red, the message reads
  "Remove the record from <when>? The counter stays as it is.", the button "Yes, Remove
  This Record"; another row re-targets, Cancel / a page show disarms. The newest row (and
  the Undo button) keep the classic Undo wording and path.

Write path (NEW destructive capability, the only one this pass adds): `remove_event id idx`,
reached only by the confirm's second tap, refuses the newest index (Undo's own path) and
anything out of range; escrows {id index event removed} in settings(last_removed_event)
(newest removal only, the last_deleted_custom pattern), `lreplace`s the one event, re-derives
last_done, ONE save_settings (MT's settings.tdb), logs "removed the <when> record of '<id>'
(i of n)". An older ml record never moves the bottle baseline (newest event's ml).

- pass_35_offline.tcl (373 checks) FAILS on v0.28.1, PASSES here.

**Safety status: one new destructive write -- removing one record from a tracker's own event
log in MT's settings.tdb, two-tap, escrowed, logged. Nothing else changes.**

## v0.28.1 - 2026-09-26 - polish batch - verify.sh run 1 FAIL (a device-log check raced MT's 20 s
restart switch-back; the switch-back itself worked, 00:12:44), run 2 PASS; cup compared to the owner's GHC photo

- Steps page hint: the cup is now the DE1 group head's own espresso icon (owner photo: solid
  bowl with a slot under the rim, ring handle, saucer bar), drawn by `_add_ghc_cup` (4 canvas
  parts, the slot repainted with the page background) and larger; the text reads "Press this
  button on the group head to start."
- Detail with nothing selected: the grey icon plate and state dot hid by `det_plate*`, a
  literal compound-widget tag that matches nothing on a plain canvas item; now exact tags.
- PROJECT_STATE.md trimmed to current state (~70 lines).

**Safety status: display-only changes; no write behaviour changes.**

## v0.28.0 - 2026-09-25 - Pass 34: step editor - verify.sh PASS 2026-09-25 on run 1 (six page dumps incl. the editor + logcat clean); live: move + Cancel (nothing saved), edit with the keyboard up + Save ("3 own steps"), Reset to default + Save ("template", key removed)

Base: v0.27.0. Owner: edit the instructions, add steps, "kind of like Drink Menu".

- Steps page: **Edit steps** (header, top right) opens `MaintenanceTracker_stepedit`.
- List mode: up to 8 numbered rows with Up / Down / Remove, tap a row to edit it; bar Cancel /
  Reset to default / Add step / Save (green). Form mode: one entry + Cancel / Save step in the
  keyboard-safe top zone; rows and bar step aside. Form buttons, Save and Cancel hide the keyboard.
- Every control edits a draft (`se_draft`). Text is cleaned (whitespace runs -> one space,
  trimmed, max 120 chars, max 8 steps). An untouched start line keeps the `{start}` token.

Write path (NEW, the only one this pass adds): `se_save` -> the tracker's item dict in MT's own
settings.tdb, `dict set d steps <list>`, or `dict unset d steps` when the draft equals the
built-in template (the tracker then follows the template again), then ONE `save_settings`,
logged "steps saved for '<id>' (...)". Refused with 0 steps or while the form is open.
Nothing else is written; Cancel / Back write nothing.

- pass_34_offline.tcl (345 checks) FAILS on v0.27.0, PASSES here.

**Safety status: one new write -- the tracker's `steps` list in MT's own settings.tdb, only on
the editor's Save. No machine, profile, history or database writes.**

## v0.27.0 - 2026-09-25 - Pass 33: Start loads the cleaning profile and switches back - verify.sh PASS 2026-09-25 on run 1 (five page dumps + logcat clean); live on the tablet: Start armed (x5 loaded, 'Gentle and sweet' remembered), Switch back now restored it, run_restore cleared; a real group-head run is the owner's to close

Base: v0.26.0. Owner: MT should switch to the linked profile, run it, then switch back to the
espresso profile -- fewer decisions, no accidental espresso on the cleaning profile. The
tablet cannot start espresso on a GHC machine (core machine.tcl:936, vars.tcl:3476), so
the page asks for the group head's espresso button (cup glyph + hint).

- Start (profile link, Steps page): refuses when busy, when the cleaning file is missing,
  when the current profile has unsaved edits (`profile_has_changed`), is the cleaning profile
  with nothing pending, or has no file. Otherwise it saves `settings(run_restore)` =
  {prev_fn prev_title clean_fn clean_title item ts} FIRST, then switches (below). A Start
  over a pending one keeps the pending espresso profile as the way back.
- Switch-back triggers: 5 s after the run's after_flow_complete (the core saves the shot file
  and MT auto-records in that event, so the cleaning profile must still be loaded then); 20 s
  after Espresso ends if the run never reached the pour; Switch back now; 10 min after Start
  if no Espresso began; 20 s after app start if one was left pending. Busy -> retry every 5 s
  (give up after 10 min, logged). Dropped without switching if the loaded profile is no
  longer the cleaning one, or an espresso starts with another profile.
- One switch path, `_switch_profile`: file check, the core's `::select_profile`, then after
  1 s the core's `save_settings` + `save_settings_to_de1` (v0.22.0 Load's calls, unchanged).
- pass_33_offline.tcl (289 checks, GFC-style select_profile stub) FAILS on v0.26.0.

**Safety status: NEW AUTOMATIC WRITE. The switch-back changes the app's loaded profile
without a tap -- only back to the profile loaded at Start, only while the cleaning profile
is still loaded and the machine is idle. Writes: the app's settings via the core's
save_settings, the profile to the machine via save_settings_to_de1, and MT's own settings.tdb
(`run_restore`). Never starts a flow; profile files are only read.**

## v0.26.0 - 2026-09-25 - Pass 32: Steps page (instructions + one green action) - verify.sh PASS 2026-09-25 on run 1 (five page dumps incl. Steps + logcat clean; tablet screenshots: Detail Start, linked + unlinked Steps, Back chain)

Base: v0.25.0. Owner: like Open Descale, a page to read the instructions, then run it.

- New `MaintenanceTracker_steps` page: title, "Linked to" line, up to 8 numbered steps, one
  green action (Load profile / Open Descale / Start Clean two-tap / Mark done) and, when
  linked, a secondary Mark done. Mark done is the Record confirm flow, back to Detail.
- Steps: the item's own `steps` list if present (nothing writes it yet; Pass 34), else a
  built-in template chosen by keyword rules on the name (15 templates, owner's wording for
  Cafetto Evo and Rinza); "{start}" becomes the link-aware start line.
- Detail: the link row's button is now a green **Start** (opens Steps); Record back to the
  normal style; the Clean arm and its warning moved to Steps. Armed Undo hides "Linked to:".
- pass_32_offline.tcl (245 checks) FAILS on v0.25.0, PASSES here.

**Safety status: no new write path and no new machine action. The page reuses the
existing Load profile / Open Descale / Start Clean procs and the Record confirm flow.**

## v0.25.0 - 2026-09-25 - Pass 31: list + Detail fixes, Link / Unlink on the Edit page - verify.sh PASS 2026-09-25 on run 2 (four page dumps incl. Edit + logcat clean; tablet screenshots checked: sort, Detail, armed Undo, Edit draft Unlink + Cancel)

Base: v0.24.1. Owner: Unlink sat beside Load profile, same size, easy to hit by mistake.
Tablet captures also showed a cut-off profile name, no Record on Detail, Undo as the page's
big red main button, and "worst first" sorting by status only (Drip tray 71% under Cafiza 5%).

- List: rank, then value / threshold (highest first), then original order (`_worst_first_ids`).
- Detail: link shown in full with its one action; green Record (new `mt_btn_primary`) returns
  to Detail; Undo is a normal button beside Back, red only while armed; header moved up.
- Edit: Link profile / Link Descale / Link Clean / Unlink beside the name entry, as a draft
  (`edit_link`) written by Save in its one save_settings; Cancel drops it. Link profile keeps
  v0.24.1's file check. Link taps hide the keyboard.
- pass_31_offline.tcl (201 checks) FAILS on v0.24.1, PASSES here; caught an undeclared
  `edit_link` in open_edit before the tablet.
- verify.sh run 1 FAILED (Edit: "Linked to:" overlapped "none": `font measure` returns physical px,
  canvas coords are virtual, 1.91x short). Fixed as one "Linked to: <value>" text item + a GEOM guard.

**Safety status: no new write path. Link keys now change only on Edit > Save (same
settings.tdb save as every Edit field); Record is the existing confirm flow.**

## v0.24.1 - 2026-09-25 - Pass 30: Load / Link profile refuse a missing profile file - verify.sh PASS 2026-09-25 on run 1 (three page dumps + logcat clean; owner checklist open)

Base: v0.24.0. Owner, 2026-09-25 16:26: Load profile on "Backflush - Water" (linked
`Cleaning_forward_flush_x5`, no such file) said "Loaded"; the run went out as "Gentle and
sweet". The core's select_profile resets part of ::settings before its file check
(vars.tcl:2932-2960) and Graphical_Flow_Calibrator's wrapper drops its "-1", so MT's
return-value guard never fired and MT saved + sent the half-reset profile.

- New `_profile_file_exists` (`[homedir]/profiles/<fn>.tcl`, the path select_profile loads).
- Load profile: missing file -> note "Profile file missing. Unlink and link it again.", WARN
  log; select_profile is not called, nothing saved or sent, the link is kept for relinking.
- Link profile: a loaded profile without a file is refused ("No saved file for this profile.").
- pass_30_offline.tcl (GFC-style wrapper stub) FAILS on v0.24.0 (12 checks), PASSES here.

**Safety status: no write behavior added; one path removed (Load no longer saves/sends when
the file is missing). Profile files are only tested for existence / read.**

## v0.24.0 - 2026-09-25 - Pass 29: linked cleaning profiles auto-record their tracker - verify.sh PASS 2026-09-25 on run 1 (three page dumps + logcat clean; Cafiza card shows AUTO-RECORD on the tablet; owner checklist open)

Base: v0.23.1. Owner, 2026-09-25 16:18: ran "Cleaning/Forward Flush x5 Powder" (loaded from
"Backflush - Cafiza/Cafetto", linked to it); MT auto-recorded "Backflush - Water" instead. The
cleaning-profile detector sent every cleaning run to all Clean-cycle trackers and never looked
at the link (Cafiza's own Auto source was off).

- A finished cleaning-profile run (gates unchanged: auto_record, >= 15 s, beverage_type
  cleaning) records the trackers linked to the profile loaded at Espresso entry (case-
  insensitive), and only those, even with Auto off. None linked: every Clean-cycle tracker, as
  before. Machine Clean / Descale cycles unchanged.
- Such trackers wear AUTO-RECORD; Detail reads "Auto-records on: <profile>"; Edit's Auto row
  reads "off (linked profile records)". The profile's beverage type is read from its file
  (read-only, cached per session).
- Found, NOT fixed (next pass): Graphical_Flow_Calibrator wraps `::select_profile` and drops
  its return, so Load profile on a link whose file is gone reports success and sends a
  half-reset profile. "Backflush - Water" links `Cleaning_forward_flush_x5`, which does not
  exist -- relink it.

**Safety status: no new write path. Auto events go through the existing `_record_auto` ->
`save_settings` (settings.tdb only). Profile files are only read; nothing else is touched.**

## v0.23.1 - 2026-09-23 - Pass 28: stale show hooks no longer repaint - verify.sh PASS 2026-09-23 on run 1 (three page dumps + logcat clean; list page renders in full; owner re-tap of Open Descale open)

Base: v0.23.0. Owner, tablet screenshot 23:09: Open Descale shows the app's
"Prepare to descale" page with MT's Prev / Next buttons painted on top.

- Cause: dui runs page show hooks `after idle` (dui.tcl ~6705) but sets the
  current page at once (~6487). Leaving for the app's page closes Detail
  (queues the list page's show), closes the list and loads descale_prepare
  in one tap; the queued list show then refreshed and its Prev / Next
  `-state normal|disabled` calls made them visible over the app's page.
  Start Clean shared the path (stray buttons on home after the cycle).
- Fix: the list and Detail `show` hooks still reset their flags, then skip
  the refresh unless their page is current.
- pass_28_offline.tcl replays the tap with an after-idle queue: it FAILS on
  the v0.23.0 archive and PASSES here.

**Safety status: no write behavior changes; display-only guard. Link
writes and the Start Clean confirmation are exactly as in v0.23.0.**

## v0.23.0 - 2026-09-23 - Pass 27: link the app's Descale or Clean action - verify.sh PASS 2026-09-23 on run 1 (settings, detail, diagnostics dumps clean; logcat clean; link row proven offline incl. geometry; owner checklist open)

Base: v0.22.0 (verify.sh PASS, on the tablet). Owner request: a tracker may
link the app's own Descale or Clean (Settings > Machine > Maintenance)
instead of a profile.

- Item dict gains optional `link_kind` descale | clean. Linking any kind
  clears the others; Unlink (`unlink_profile`, name kept) removes
  `profile_fn`, `profile_title` and `link_kind`. `_item_profile` reads ""
  under a Descale / Clean link. `status_summary` unchanged.
- Detail row "Linked to:". Unlinked: value "none" + [Link profile] [Link
  Descale] [Link Clean], all btn_w_std (240-wide ones ran over the value:
  caught by the new offline geometry check). Linked: [Unlink] + the action
  button relabelled (bare tag): Load profile | Open Descale | Start Clean.
- Open Descale: busy guard, leave MT's own dialogs one close_dialog per
  level, then the core's `show_settings descale_prepare` -- the app's own
  descale-warning entry (standard_includes.tcl:32). It backs settings up
  first, so the stock Cancel -> Machine tab -> Cancel restores CURRENT
  settings (a bare page switch would restore a stale backup). The user
  presses the stock "Descale now"; MT never calls `start_decaling`.
- Start Clean: refused unless connected and not busy. First tap arms for
  8 s ("Yes, start Clean" + red reminder); the second leaves MT's dialogs
  and calls the core's `start_cleaning` (the Machine tab Clean button's
  call). Timeout, page show, undo-confirm and Unlink disarm.

**Safety status: FIRST capability in this plugin that starts a machine
cycle -- the clean cycle, via the core's `start_cleaning`, only on the
second tap of an 8 s confirmation, connected and Idle/Sleep/GoingToSleep
only. One new settings.tdb key (`link_kind`), written on the Link Descale /
Link Clean / Unlink taps through the existing `save_settings`. Descale is
never started by MT. SDB stays read-only; history/ untouched.**

Files: plugin.tcl, MaintenanceTracker.tcl, README, CHANGELOG, PROJECT_STATE,
passes/MaintenanceTracker/pass_27.md, pass_27_offline.tcl, pass_27.checks.json.

## v0.22.0 - 2026-09-18 - Pass 26: linked profile per tracker - verify.sh PASS 2026-09-18 12:2x (settings, detail, diagnostics dumps: no text overlap, inside the virtual canvas; logcat clean; tap behaviour proven offline, owner checklist open)

Base: v0.21.3 (tablet-verified). Owner request: a backflush alert should
offer the cleaning profile instead of a trip through the app's chooser.

- Detail page: a "Profile:" row under the history (buttons at 520..580
  ref px, the message slot moved 600 -> 624). Unlinked: "Link current
  profile" stores `::settings(profile_filename)` + `profile_title` in the
  tracker's item dict (DrinkMenu's "use current" capture). Linked: the
  title, "Unlink", and "Load profile" -- DrinkMenu v1.16.0's To-machine
  tap copied: busy guard, `::select_profile <fn>`, `-1` = file missing,
  1 s debounced `save_settings; save_settings_to_de1`. The row's buttons
  hide while an undo is armed. Outcomes show in the message slot for 4 s.
- `status_summary` shape unchanged (entries are built from named keys).

**Safety status: two NEW settings.tdb writes, each on an explicit tap
(Link current profile, Unlink) through the existing `save_settings` path;
Load profile changes the app's loaded profile via the core's own
`select_profile` and never starts a flow. SDB stays read-only; history/
untouched.**

Files: plugin.tcl, MaintenanceTracker.tcl, README, CHANGELOG, PROJECT_STATE,
passes/MaintenanceTracker/pass_26.*.

## v0.21.3 - 2026-09-15 - Pass 25: idempotent SDB close

Base: v0.21.2 (tablet-verified). Tablet log 2026-09-15 21:44:39:
`ERROR: BLE error info invalid command name "::plugins::MaintenanceTracker::sdb"`
while executing `$db_handle close`.

- Cause: `_close_db` ran a bare `catch { $db_handle close }`. The handle
  is closed after every refresh and closed again before every open, so
  the second close failed every refresh; catch swallowed the error but
  left `$::errorInfo` dirty, and the core BLE runner prints `$::errorInfo`
  whenever a queued command returns non-1 (de1_comms.tcl:120).
- Fix: `_close_db` closes only when `info commands $db_handle` exists and
  logs a real close failure via `msg` instead of hiding it. Both close
  sites (before open in `_open_ro_db`, after refresh in `_refresh_status`)
  go through it; no code path touches the handle after close.

**Safety status: no write behavior changes; SDB stays read-only.**

Files: plugin.tcl, MaintenanceTracker.tcl, README, CHANGELOG, PROJECT_STATE.

## v0.21.2 - 2026-09-03 - Pass 24: unique button tags (DrinkMenu press bleed)

Base: v0.21.1 (tablet-verified). Owner report: after visiting DrinkMenu,
MT's Done button wore DrinkMenu's yellow until a theme toggle.

- Cause: Tk canvas tags are canvas-global and the core's press flash
  (dui.tcl:9181) itemconfigures bare `<tag>-btn` -- pressing DrinkMenu's
  `bar_done` (style with -pressfill) repainted every `bar_done-btn` on
  the canvas, including ours, restoring to DrinkMenu's fill.
- Fix: the five tags both plugins used are now mt_-prefixed: mt_done,
  mt_back, mt_cancel, mt_save, mt_hide (creation, retheme list, detail
  mode show/hide, edit-page delete/save toggle). No other tag collides
  with any installed plugin's pressfill-styled buttons.

**Safety status: no write behavior changes; canvas tag rename only.**

Files: plugin.tcl, MaintenanceTracker.tcl, README, CHANGELOG, PROJECT_STATE.

## v0.21.1 - 2026-09-03 - Pass 23: main-page tap responsiveness

Base: v0.21.0. Owner report: buttons lag. Same disease DrinkMenu v0.6.2
measured (~1 ms per `dui item` call; the card refresh made ~330).

- DrinkMenu's cached-canvas mechanism ported: `_ids` (canvas ids resolved
  once), `_set_vis` (raw show/hide keeping `st:hidden` in sync), `_cfg`
  (dedup'd itemconfigure). Settings-page refresh, vector icons and
  `_apply_item_icon` (Detail header too) now render through them.
- SDB schema detection cached per session (`_schema_cache`); dropped and
  re-detected on any read error.
- Main page `show{}` no longer forces a full SDB pass: every mutating path
  already invalidates, machine events too, 600 s TTL backstop. Diagnostics
  keeps fresh-on-open. Timing line behind `debug_timing` (default 0).

**Safety status: no write behavior changes; internal rendering + read-path
caching only. SDB stays read-only SELECT; history files never touched.**

Files: plugin.tcl, MaintenanceTracker.tcl, README, CHANGELOG, PROJECT_STATE.

## v0.21.0 - 2026-09-01 - Pass 22: auto choice at creation + auto-count tags

Base: v0.20.0 (owner-confirmed). Owner follow-ups.

- New Tracker page: header-slot toggle cycles Auto: off -> Clean cycle ->
  Descale cycle; `add_save` stores it, `open_add` resets it; title wrap
  trimmed clear of the button. Source stays editable on the Edit page.
- Card tags via `_item_auto_kind`: AUTO-RECORD (auto source set) vs
  AUTO-COUNT (shots/ml unit counting by itself, recording manual); days +
  no source = no tag. Detail: "Auto-records on: X" / "Counts automatically:
  every espresso shot | all water dispensed".
- Fix: Edit page's Auto-record Change button joined the live retheme list.
- Offline harness: 50 checks, all green.

**Safety status: no new write behavior. `auto_src` chosen at creation rides
the existing add_save settings.tdb write; SDB read-only SELECT COUNT;
history files never touched.**

Files: plugin.tcl, MaintenanceTracker.tcl, README, CHANGELOG, PROJECT_STATE.

## v0.20.0 - 2026-09-01 - Pass 21: relative time + choosable auto-record sources

Base: v0.19.1. Owner requests: minutes/hours/days captions, tell auto and
manual trackers apart, choose auto sources for custom trackers.

- `_fmt_ago`: "just now" / "N minute(s)" / "N hour(s)" / "N day(s) ago" on
  every Last-done line (cards + Detail); day counters unchanged.
- Every item dict gained `auto_src` ("" | clean | descale), validated in
  `apply_defaults`; one-time idempotent migration seeds Backflush <- clean
  and Descale <- descale, everything else off (behavior unchanged until
  edited). The two cycle detectors (Clean-state exit >= threshold, incl.
  cleaning-profile espresso backflush; Descale-state exit >= threshold)
  dispatch via `_record_auto_src` to EVERY subscribed tracker instead of the
  hardwired ids. Hidden trackers still auto-record.
- Edit page "Auto-record" row (Change button cycles off -> Clean -> Descale)
  for ANY tracker, persisted by the ordinary Save (`edit_save` writes
  `auto_src`); no-ops while a delete is armed. New trackers created manual.
- Cards show an accent AUTO tag under the counter; Detail appends
  "Auto-records on: ..."; Diagnostics row shows per-source subscriber counts.
- Offline harness: 45 checks, all green.

**Safety status: no new write behavior. Writes remain confined to the
plugin's own settings.tdb on the existing paths: explicit taps plus one
`source auto` event per completed real cycle, now per subscribed tracker,
still gated by the `auto_record` toggle, the duration thresholds and the
30 s dup guard. SDB read-only SELECT COUNT; history files never touched.**

Files: plugin.tcl, MaintenanceTracker.tcl, README, CHANGELOG, PROJECT_STATE.

## v0.19.1 - 2026-08-28 - dark buttons + a real sun

Base: v0.19.0. Owner follow-ups: buttons should go dark too; better sun icon.

- Dark-mode toggle face is `sun-bright` (owner picked from a rendered sheet;
  plain FA `sun` looks like a shuriken).
- `btn_fill` / `btn_disabled_fill` moved into the palette (dark #4a5473 /
  #3a3e4a). `_retheme_all` restyles every normal-style button live via its
  `${tag}-btn` shape tag (all face segments carry it; `dui item config`
  hits every match). Danger red, white labels and invisible tap zones are
  never touched (explicit per-page button lists).
- Offline harness: 246 checks.

**Safety status: pure UI patch; write behavior identical to v0.19.0.**

Files: plugin.tcl, MaintenanceTracker.tcl, README, CHANGELOG, PROJECT_STATE.

## v0.19.0 - 2026-08-28 - Pass 20: dark mode

Base: v0.18.0. Owner request: sun/moon toggle, instant switch.

- All non-state colors flow from `_apply_palette` (light/dark per
  `settings(theme)`); state tints recompute from the card color. Harness
  enforces each themed literal appears exactly once in the source.
- Sun/moon button (top-right header) -> `toggle_theme`: palette swap ->
  `_retheme_all` repaints every page's static items by bare tag -> main
  page refresh. Other pages repaint on their own show-refresh.
- Identical in both themes: ok/amber/red state colors and button faces
  (buttons followed in v0.19.1).
- Theme persists in `settings(theme)` (default light; unknown heals to light).
- Offline harness: 238 checks.

**Safety status: the ONE new write is `settings(theme)` into the plugin's
own settings.tdb on each explicit toggle tap. SDB read-only; history files
untouched; automatic writes exactly as in v0.13.0.**

Files: plugin.tcl, MaintenanceTracker.tcl, README, CHANGELOG, PROJECT_STATE.

## v0.18.0 - 2026-08-28 - Pass 19: icon names + Detail header icon

Base: v0.17.0. Owner request: name the selected icon; show the icon on Detail.

- 24-entry `icon_labels` table; `_refresh_picker` rewrites the "Icon:" label
  as "Icon:  <name>" (one existing item, no new zone).
- Detail page shows the tracker's icon top-left as a state-tinted plate
  (glyph or vector), aligned with the Edit header slot; hidden on the
  nothing-selected branch.
- Card glyph-vs-vector swap factored into shared `_apply_item_icon`.
- Offline harness: 205 checks.

**Safety status: pure UI pass; no write-behavior changes; SDB read-only,
history files untouched, automatic writes exactly as in v0.13.0.**

Files: plugin.tcl, MaintenanceTracker.tcl, README, CHANGELOG, PROJECT_STATE.

## v0.17.0 - 2026-08-28 - Pass 18: plugin-drawn vector icons

Base: v0.16.0. Owner rejected the FA wand and wanted a flatter gasket; picked
two generated stroke designs from PNG mockups rendered with the tablet font.

- Vector icon mechanism: `vector_defs` (0..100 box, line/oval segments)
  scaled into `L(vec_box_plate|pick)` via a physical->virtual factor so they
  match the physical-px FA glyphs. `canvas_item` rescales coords AND -width
  and honors `-initial_state`.
- Segments carry bare tags `<base>_s<i>`; helpers `_add_vector_icon` /
  `_config_vector_icon` / `_show_vector_icon`. Card plates carry both vector
  icons born hidden; refresh shows at most one and hides the glyph dtext.
- `_item_icon_name` split from `_item_glyph` ("" for vectors, no wrench
  fallback). Picker: steam-wand at slot 8, gasket-flat at slot 20.
- Offline harness: 193 checks.

**Safety status: pure UI pass; no write-behavior changes; SDB read-only,
history files untouched, automatic writes exactly as in v0.13.0.**

Files: plugin.tcl, MaintenanceTracker.tcl, README, CHANGELOG, PROJECT_STATE.

## v0.16.0 - 2026-08-28 - Pass 17: required-meaning icons

Base: v0.15.0. Owner request: meaningful icons for steam wand, drain pipe,
ball joint, gasket.

- Picker slots 8/14/15/20: pump-soap -> wand, coffee-pot -> pipe-section,
  mug-saucer -> circle-dot, brush -> record-vinyl (names verified in the
  app's FA6 table).
- Legacy-icon safety: `open_edit` seeds the STORED icon even off-picker;
  `edit_save` only writes picker-member icons, so an unrelated Save keeps a
  legacy icon instead of swapping it for the wrench fallback.
- Offline harness: 166 checks.

**Safety status: pure UI pass; no write-behavior changes of any kind; SDB
read-only, history files untouched, automatic writes exactly as in v0.13.0.**

Files: plugin.tcl, MaintenanceTracker.tcl, README, CHANGELOG, PROJECT_STATE.

## v0.15.0 - 2026-08-28 - Pass 16: consolidated trackers + button standard

Base: v0.14.0. Owner request: all trackers editable/deletable, one button
standard. Owner decisions: built-ins stay undeletable (Hide is their
reversible retirement; deleting would lose auto-record/burr-offset/water-
meter wiring), Delete moves into the Edit page, hide cap 6.

- Every tracker editable: built-in dicts gained `label` ("" = fixed default)
  and `icon`; `_item_label` / `_item_glyph` prefer the dict. Edit seeds and
  saves name/threshold/icon for built-ins exactly as for customs; unit stays
  locked. Picker swaps screwdriver-wrench -> gears, soap -> droplet-slash so
  every built-in glyph is pickable.
- Every tracker hideable, at most 6 (`hide_max`); Hide disables with a grey
  note at the cap. `apply_defaults` validates hidden_ids against built-ins
  AND customs and truncates overflow; deleting a hidden custom frees its slot.
- Delete relocated to the Edit page (customs only, danger style, bottom-
  center): first tap arms ("Yes, Delete Tracker", Save hides), second tap
  deletes and returns to the card list via `_return_to_page settings`
  (2-level unwind); Cancel disarms first; any page show disarms; edit_save /
  step_click no-op while armed. Detail's delete button and `confirm_delete`
  mode are gone; Detail bar = Back | Hide | Undo for every tracker.
- Wording: "New Tracker" page/button, action button "Save". Button standard
  documented in the .tcl header.
- Offline harness: 149 checks.

**Safety status: no new destructive capability. Deleting remains possible
only for custom trackers (two-tap, escrowed in `last_deleted_custom`), now
reached via Edit. Built-ins, SDB and history files can never be deleted or
altered. SDB read-only; automatic writes exactly v0.13.0's (own settings.tdb).**

Files: plugin.tcl, MaintenanceTracker.tcl, README, CHANGELOG, PROJECT_STATE.

## v0.14.0 - 2026-08-28 - Pass 15: 24-icon picker

Base: v0.13.0 (owner-confirmed). Owner request: 12 more icons.

- `picker_icons` doubles to 24 glyphs in two rows of 12 (new row:
  bottle-water, coffee-pot, mug-saucer, gauge-high, scale-balanced,
  temperature-half, screwdriver-wrench, brush, soap, calendar-check, bell,
  star), all verified against the core FA6 table.
- `_build_picker_row` wraps at `picker_cols`; tags pick0..pick23.
- Add page: validation message moved beside "Icon:", chips moved up; Edit
  page note/error moved below the second row; all clearances kept.
- Offline harness: 94 checks.

**Safety status: pure UI pass; no write behavior added or changed; SDB
read-only, history files untouched; automatic writes exactly v0.13.0's (own
settings.tdb: user taps, auto-record events, water-meter updates).**

Files: plugin.tcl, MaintenanceTracker.tcl, README, CHANGELOG, PROJECT_STATE.

## v0.13.0 - 2026-08-28 - Pass 14: water-bottle tracking in ml

Base: v0.12.0. Owner request: track what is left in the 5-gallon supply bottle.

- Lifetime water meter `settings(water_total_ml)`: `::de1(volume)` holds
  the finished operation's total until the next operation starts, so the
  existing `on_major_state_change` listener harvests it whenever the machine
  LEAVES a water-drawing state (Espresso, Steam, HotWater, HotWaterRinse,
  SteamRinse, Clean, Descale). An armed/cleared flag means a duplicate exit
  or a restart mid-flow can only miss water, never double-count; per-flow
  reads clamped 0-5000 ml; meter monotonic, rounded to 0.1.
- New built-in "Water bottle" tracker (unit ml, threshold 18900): Record =
  fresh bottle attached; the event stores the meter reading as baseline,
  value = meter - newest baseline, so Undo restores the previous baseline
  through the events-are-truth design.
- Bottle confirm page (burr-stepper mechanism, +-100/+-1000, clamp
  500-99999); Confirm writes the size into the item's threshold.
- ml counters render in litres; card caption "About X L left". ml is a
  third custom unit (Add toggle days -> shots -> ml, default 10000).
- Diagnostics: "Water dispensed (lifetime)" row; row-count rows merged.
- Offline harness: 80 checks.

**Safety status: SDB strictly read-only (no new queries); history files
untouched; no popups. The ONE new automatic write is the plugin's own
settings.tdb being saved when a flow/cycle completes (the same
`save_settings` path auto-record already used). The one destructive
capability remains deleting a custom tracker (two-tap, escrowed).**

Files: plugin.tcl, MaintenanceTracker.tcl, README, CHANGELOG, PROJECT_STATE.

## v0.12.0 - 2026-08-27 - Pass 13: edit threshold and icon too

Base: v0.11.0. Owner request extending rename.

- Detail's Rename button became Edit, opening a full Edit page for custom
  trackers: prefilled name entry (top half), unit-scaled threshold steppers
  (clamped 1..99999), icon picker with the current glyph pre-selected.
- Save rewrites only `label`, `threshold`, `icon`; event history, unit and
  id untouched (verified field-by-field). Threshold change invalidates the
  status cache. Unit deliberately NOT editable (would reinterpret history).
- Picker row/refresh factored into shared `_build_picker_row` /
  `_refresh_picker` used by Add and Edit.
- Offline harness: 68 checks.

**Safety status: unchanged - three fields of one dict in the plugin's own
settings.tdb rewritten per explicit Save tap. SDB read-only; no history-file
access; no popups.**

Files: plugin.tcl, MaintenanceTracker.tcl, README, CHANGELOG, PROJECT_STATE.

## v0.11.0 - 2026-08-27 - Pass 12: rename custom trackers

Base: v0.10.1. Owner request: rename a custom tracker without losing anything.

- Rename button top-right on custom Detail pages (title wrap narrowed);
  opens a Rename page with the prefilled entry (top half), note, Cancel/Save.
- Save applies the Add page's validation (collapsed whitespace, non-empty,
  max 40) and rewrites ONLY the `label` field; history, icon, unit,
  threshold, id untouched. Hidden for built-ins and while a confirm is armed.
- Created `-initial_state hidden` with `-initial 1` show/hides.
- Offline harness: 61 checks.

**Safety status: unchanged - one dict field in the plugin's own settings.tdb
rewritten per explicit Save tap. SDB read-only; no history-file access; no
popups.**

Files: plugin.tcl, MaintenanceTracker.tcl, README, CHANGELOG, PROJECT_STATE.

## v0.10.1 - 2026-08-26 - bugfix: one-frame flash of hidden items on page entry

Base: v0.10.0. Owner report: hidden card / blank chips flashed on page entry.

- Root cause: `dui page load` re-shows every incoming item without an
  `st:hidden` tag BEFORE `show{}` runs; plain `dui item show/hide` never
  sets that tag.
- Every dynamic show/hide now passes `-initial 1`; start-hidden contextual
  items (chips, hidden-trackers title, Detail's Undo/Delete/Hide) are
  created `-initial_state hidden`. Harness enforces both.

**Safety status: unchanged - visibility mechanics only.**

Files: plugin.tcl, MaintenanceTracker.tcl, README, CHANGELOG, PROJECT_STATE.

## v0.10.0 - 2026-08-26 - Pass 11: per-item restore for hidden trackers

Base: v0.9.0.

- Add page's Restore All replaced by one chip per hidden tracker (6 fixed
  slots, non-empty creation labels, bare-tag relabels, tap maps through the
  list cached at refresh time). `unhide_all` -> `unhide_item`.
- Offline harness: chip labels/order, tap -> restore -> slide, guards, full
  Pass 10 suite.

**Safety status: unchanged - restoring only removes an id from `hidden_ids`
in the plugin's own settings.tdb, per explicit tap. SDB read-only; no
history-file access; no popups.**

Files: plugin.tcl, MaintenanceTracker.tcl, README, CHANGELOG, PROJECT_STATE.

## v0.9.0 - 2026-08-26 - Pass 10: "Service Bay" card redesign + icon picker

Base: v0.8.0. Owner picked Concept 01 of three mockups.

- Cards: state-tinted icon plate (`_blend` solid tints), name, uppercase
  state word, right-aligned counter, 20-segment wear bar (fill reconfigs
  only) with amber tick, last-done caption.
- Worst-first sorting (red -> amber -> ok -> no-data -> never); rendered
  order cached in `displayed_ids` so taps match the screen.
- Icons from the app's FA6 Pro symbol table (`dui symbol get`, font via
  `dui::font::add_or_get_familyname`); missing font degrades to glyph-less.
- Add page icon picker (12 glyphs); custom `icon` field, default wrench,
  render-time fallback for unknown names.
- Offline harness: 97 procs compiled, 36 checks.

**Safety status: presentation-only pass, zero new write behavior. The only
settings change is the custom-tracker `icon` field written by the same
explicit Add Tracker tap as before. SDB read-only; no history-file access;
no popups.**

Files: plugin.tcl, MaintenanceTracker.tcl, README, CHANGELOG, PROJECT_STATE.

## v0.8.0 - 2026-08-26 - Pass 9: hide/restore built-in trackers

Base: v0.7.1. Owner request: remove burr install; make built-ins hideable.

- Hide Tracker on built-in Detail pages: one tap adds the id to
  `hidden_ids` (validated to built-in ids on load), removing the tracker
  from the card list AND the status rollup; dict, event history and burr
  offset stay untouched in settings.
- Restore All on the Add page (with a hidden-names line) removes every id.
- Burr install starts hidden via a one-shot migration flag `hide_burr_done`
  (a later restore sticks); fresh-install threshold 30000 (stored values kept).
- Detail center slot holds two stacked mutually-exclusive buttons (Delete
  for customs / Hide for built-ins). Diagnostics "Hidden trackers" row.
- Offline harness: 92 procs compiled, 38 checks.

**Safety status: unchanged write surface - only the plugin's own
settings.tdb via `plugins save_settings`. Hiding is non-destructive (list
membership only, all data kept) and reversible via Restore All. The only
destructive capability remains deleting a CUSTOM tracker (two-tap confirm,
escrowed). SDB read-only; no history-file access; no popups.**

Files: plugin.tcl, MaintenanceTracker.tcl, README, CHANGELOG, PROJECT_STATE.

## v0.7.1 - 2026-08-26 - bugfix: Add-page stepper buttons rendered blank

Base: v0.7.0. Owner report: stepper faces empty.

- Root cause: a dbutton created with `-label ""` never gets a label
  sub-item, so later relabels silently no-op inside `catch`. Steppers now
  created with their day-unit labels; the harness stub rejects `-label`
  config on empty-created buttons.

**Safety status: unchanged - creation-label fix only.**

Files: plugin.tcl, MaintenanceTracker.tcl, README, CHANGELOG, PROJECT_STATE.

## v0.7.0 - 2026-08-26 - Pass 8: custom trackers

Base: v0.6.2. Owner request: user-named trackers for extra gear.

- Add Tracker page: name entry (SHE pattern, top half), days/shots unit
  toggle, unit-scaled steppers. Name required, trimmed, collapsed, max 40;
  rejections change nothing.
- Customs ride every existing mechanism (cards, Record/Confirm, event log,
  Detail, Undo, `status_summary` rollup); manual-record only. Shot-unit
  caveat stated in the UI (the DB cannot tell which grinder pulled a shot).
- Delete Tracker (custom only) on the custom Detail page: danger button,
  two-tap confirm (armed delete and armed undo mutually exclusive; Cancel
  or any page switch disarms). The removed dict is kept in
  `settings(last_deleted_custom)` (newest only) for hand recovery.
- Storage: `custom_ids` list + never-reused `custom_next`; ids `custom_<n>`;
  idempotent migration validates and heals. Diagnostics custom-count row.
- Lesson: braced `expr` canonicalizes "+10" to 10; build labels with string
  ops. Offline harness: 87 procs compiled, full flow + geometry audit.

**Safety status: writes remain confined to the plugin's own settings.tdb
via `plugins save_settings`. The ONE destructive capability added this pass
is deleting a CUSTOM tracker - user-created data inside the plugin's own
settings only, behind a two-tap confirm, with the removed dict escrowed in
`last_deleted_custom`. Built-in items cannot be deleted. SDB access
unchanged: read-only handle, SELECT COUNT only. No history-file access. No
popups.**

Files: plugin.tcl, MaintenanceTracker.tcl, README, CHANGELOG, PROJECT_STATE.

## v0.6.2 - 2026-08-26 - bugfix: Undo relabel actually happens on-device

Base: v0.6.1. Owner report: label swap did not show.

- The five bottom-bar relabels used the wildcard tag form, which is proven
  only for show/hide/-state; `-label` config needs the BARE main tag. All
  five now use bare tags; the harness stub rejects wildcard `-label`.

**Safety status: unchanged - tag-form fix only.**

Files: plugin.tcl, MaintenanceTracker.tcl, README, CHANGELOG, PROJECT_STATE.

## v0.6.1 - 2026-08-26 - Undo confirm label spells out the deletion

Base: v0.6.0. Owner request: the button itself carries the warning.

- Confirm-mode label "Yes, Delete Last Record" (was "Confirm Undo"); danger
  button widened to 300 px (`btn_w_xwide`).

**Safety status: unchanged from v0.6.0 - label and width only.**

Files: plugin.tcl, MaintenanceTracker.tcl, README, CHANGELOG, PROJECT_STATE.

## v0.6.0 - 2026-08-26 - Pass 7: auto-recording

Base: v0.5.0. Built from the approved auto-detect discovery report.

- New silent `on_major_state_change` listener: Clean (18) and Descale (10)
  are not flow states, so the after-flow listener never sees them.
  Enter/exit stamps from the event dict's `event_time`; a completed cycle
  appends one `source auto` event: Clean >= 90 s -> backflush, Descale >=
  300 s -> descale. Aborted cycles never count; the enter stamp is
  memory-only, so a restart mid-cycle misses, never double-counts.
- `_on_flow_complete` also detects cleaning-profile blind-basket backflush
  (previous state Espresso + beverage_type "cleaning" + >= 15 s).
- Auto events ride the exact Pass 6 append path (cap 20, `_sync_last_done`,
  save, cache invalidation), show as "recorded automatically", Undo works
  unchanged. A duplicate within 30 s of the newest event is swallowed.
- Settings: `auto_record` (1) master toggle; thresholds `auto_clean_min_s`
  90 / `auto_descale_min_s` 300 / `auto_bf_shot_min_s` 15. Diagnostics
  "Auto-record cycles" row. Handlers never throw into core dispatch.
- Offline harness: 69 procs compiled; full state-machine drive.

**Safety status: writes remain confined to the plugin's own settings.tdb
via `plugins save_settings` - user taps as before, plus one `source auto`
event per completed real maintenance cycle (undoable, and off with
`auto_record 0`). No popups; both listeners are silent. SDB read-only
(SELECT COUNT only); no history-file access.**

Files: plugin.tcl, MaintenanceTracker.tcl, README, CHANGELOG, PROJECT_STATE.

## v0.5.0 - 2026-08-25 - Pass 6: event log + revert

Base: v0.4.0.

- Storage converted to an append-only per-item event log `{ts source
  note}`, newest last, capped at 20; `source` always manual here.
- `last_done` stays in schema and `status_summary` but is derived-and-
  stored via `_sync_last_done` on every mutation. Idempotent migration
  seeds a v0.4.x dict's log from its `last_done`; `events` kept out of the
  defaults list so field-fill cannot plant an empty log over real data.
- Recording appends an event instead of overwriting; Cancel unchanged;
  burr `pre_sdb_offset` untouched by events.
- New Detail page (card text-area tap = invisible clickable rect, disjoint
  from Record): state + counter, 5 newest events, Undo Last Record (danger,
  hidden when empty), in-page confirm by relabel; Confirm Undo pops exactly
  the newest event. Every page show resets the confirm mode.
- `status_summary` shape UNCHANGED (verified key-for-key).
- Offline harness: 66 procs compiled; migration, cap, undo, geometry.

**Safety status: the ONLY writes in this version are to the plugin's own
`settings.tdb` via `plugins save_settings`, each behind an explicit user
tap (Confirm to record, Confirm Undo to remove the single newest record).
No bulk delete or reset exists. SDB access unchanged: read-only handle,
SELECT COUNT / sqlite_master / PRAGMA only. No history-file access. No
popups; the one event listener still only invalidates the counter cache.**

Files: plugin.tcl, MaintenanceTracker.tcl, README, CHANGELOG, PROJECT_STATE.

## v0.4.0 - 2026-08-25 - Pass 5: UI polish + count-query fix

Base: v0.3.0. Root cause from adb screenshots: the tablet's SQLite cannot run
`lower()` (`ICU error: u_strToLower(): link error`).

- Exclusion SQL rewritten lower()-free (`LIKE` / `NOT LIKE '%kw%'`);
  identical results on a copy of the real shots.db (1064 / 7 / 1071).
- Filter failure no longer kills counting: log, count unfiltered, flag on
  the new Diagnostics "Cleaning filter" row; per-item failures caught.
- Diagnostics renders `n/a` instead of blanks (rows 12 -> 13).
- Stale confirm page after the skin's home navigation recovers via Cancel's
  `_return_to_page`; no plugin change needed.

**Safety status: unchanged from v0.3.0 - SDB read-only (SELECT COUNT only),
no history-file access, no popups, the only write is the plugin's own
`settings.tdb` after explicit Confirm.**

Files: plugin.tcl, MaintenanceTracker.tcl, README, CHANGELOG, PROJECT_STATE.

## v0.3.0 - 2026-08-25 - Pass 3: recording + status cards

Base: v0.2.0.

- Main page = standard card list (SHE card system): 5 cards per page,
  Prev/Next paging, state dot (green/amber/red/grey), three text lines,
  Record button.
- Recording flow: Record -> dedicated confirmation page showing the current
  counter -> Confirm writes `last_done = now` into the item's dict in the
  plugin's own settings and saves via `plugins save_settings`; Cancel
  changes nothing. Pending-item flag cleared on every settings-page show.
- Burr install confirmation adds the pre-history shot offset steppers
  (clamped 0..99999); burr counter = offset + shots since install.
- New tokens (toolbar, cards, state colors); `rounded_rect` copied verbatim
  from SHE. Prev/Next disable at the ends; unused rows hidden.
- Offline harness: 56 procs compiled; geometry + flows against stub dui.

**Safety status: the ONLY write in this version - including the new Record
feature - is to the plugin's own `settings.tdb` via `plugins
save_settings`, after an explicit user Confirm. SDB access unchanged from
v0.2.0: read-only handle, SELECT COUNT only. No history-file access. No
popups; the one event listener only invalidates the counter cache.**

Files: plugin.tcl, MaintenanceTracker.tcl, README, CHANGELOG, PROJECT_STATE.

## v0.2.0 - 2026-08-25 - Pass 2: safe data reading

Base: v0.1.0.

- Own read-only SDB connection (`-readonly true`, SHE `_open_ro_db` pattern
  with GrindAdvisor's fallback), opened per refresh, closed immediately.
  Only SQL shapes: `SELECT COUNT(...)`, `sqlite_master` listing,
  `PRAGMA table_info`.
- Dynamic schema detection (shot table, clock/beverage_type/profile_title
  columns by regex); missing optional columns disable only what needs them.
- Defensive cleaning-row exclusion filter built only from existing columns;
  keyword lists shown on Diagnostics.
- Real `status_summary`: per-item ok/amber/red/unset/unknown, worst-state
  rollup, counts as RAW rows (soft-deleted shots still count; SHE's trash
  manifest never read). Burr total = pre_sdb_offset + count since install.
  Cached 10 min; invalidated by a silent `after_flow_complete` listener
  (60 s re-invalidation for SDB sync lag).
- Settings page headline + six status lines; new Diagnostics page (12 rows)
  with Back via `_return_to_page`.
- Offline harness: 40 procs compiled; every generated statement replayed
  via sqlite3.exe against a read-only copy of the real DB (1071 raw / 7).

**Safety status: SDB access is read-only (own `-readonly true` handle,
SELECT COUNT only - verified by replaying every generated statement). No
history-file access. No popups; the one event listener only invalidates
the counter cache. The only file written remains the plugin's own
`settings.tdb` via `plugins save_settings`.**

Files: plugin.tcl, MaintenanceTracker.tcl, README, CHANGELOG, PROJECT_STATE.

## v0.1.0 - 2026-08-25 - Pass 1: minimal loadable plugin

First version: appear in Extensions, load cleanly, navigate, persist settings.

- Manifest with author/version/description and settings defaults (six
  maintenance items as dicts: `last_done`, `note`, `threshold`, `unit`,
  plus `pre_sdb_offset` on `item_burr_install`; `amber_fraction`).
- `apply_defaults` fills missing keys/fields after `plugins load_settings`.
- One fpdialog settings page (`-namespace true -theme default`) with a
  static confirmation, painted background, Done button.
- Layout/font system copied from ShotHistoryEditor v0.7.1 (virtual 2560x1600,
  shared `MT_*` fonts incl. `font_button`). Navigation copied verbatim from
  SHE v0.5.3 (`open_page`, `_capture_return_page`, `_navigate_done`).
- Public API stubs for Lumen: `status_summary` (returns `ok 0`), `open_page`.

**Safety status: no write behavior exists in this version except the
plugin's own `settings.tdb`, written by the app's standard `plugins
save_settings` mechanism. No SDB access of any kind (not even read-only).
No history-file access. No hooks, popups, or automatic triggers.**

Files: plugin.tcl, MaintenanceTracker.tcl, filelist.txt, README, CHANGELOG,
PROJECT_STATE.
