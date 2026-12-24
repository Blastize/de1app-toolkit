# Grind Advisor - Changelog

Entries follow the CLAUDE.md doc cap (about 15 lines each; entries that added or changed a write
capability keep their full write-path description). The long pre-trim entries survive in the
Desktop archive snapshot of each version ("GrindAdvisor Archive/GrindAdvisor vX.Y.Z").

## v3.38.0 (one dial inside a bag) - 2026-12-24 - TABLET-VERIFIED (verify.sh PASS run 1; log clean; the current bag still 13.6 -> 13.5; the new path only checked offline, no bag spans an entry)

Base: v3.37.2 (archived, on the tablet). Minor, protocol lane (engine). Review 2026-12-24 finding GA-002. The owner was
asked "After a mid-bag recalibration, should GrindAdvisor read the whole bag on one dial?" and answered 2026-12-24:
"Yes, one dial". This replaces v3.26.0's "a bag reads the dial as recorded" for bags on both sides of a logged entry.
- Bug: recalibrate mid-bag by +5, log it, pull at 8.9: old and new numbers were fitted together, "3.5, finer by 5.4".
- `_bag_on_dial` (new): the judged shot's bag on THAT shot's dial (every logged jump between an older shot and it), for
  `_forecast_rec`, the channel warning and the confidence. "?" entries are not measured here: only the shots since count.
  A bag on one side of every entry gets its rows back untouched. The range bounds (3.37.1) still come from the raw dial.
- New rec key `dial`, only when it happens; Why? row "Dial" (`_dial_txt`). Shown grinds, History, SDB, Bag stats as
  recorded. Grinder recalibrated: page texts corrected; Save / Remove drop the cached per-bag answers.
- Replay (2026-12-24 history, 325 shots on 29 bags, v3.37.2 archive vs 3.38.0): no line changes; no bag has shots on both
  sides of the 27 Sep entry (14 before, 15 after). A made-up entry inside one bag changes that bag's lines only.
- Tests: pass_3.38.0_offline.tcl 42 PASS (v3.37.2 archive fails); pass_3.26.0's per-shot SAME -> v3.37.2 archive.
- Safety status: no write added, moved or removed; GA writes only its settings and last_recommendation.tdb.

## v3.37.2 (a choke stopped early) - 2026-12-24 - TABLET-VERIFIED (verify.sh PASS run 1; log clean; the new words only checked offline, no such shot in the history)

Base: v3.37.1 (archived, on the tablet). Patch, protocol lane (engine). Review 2026-12-24 finding GA-001.
- Bug: a new bag chokes and is stopped at 22 s with 3 g of 38 g. It ended before the target, so it is no choke
  (3.25.0); `_norm_time` drops the 3 g; the single-shot fallback read 22 s as a fast shot: "finer by 1.0".
- Rule, only in that fallback (`_stopped_info`, new): the cup was refused as implausible, the shot is no choke and
  no variant, and its average flow is under GA_STOPPED_FLOW_FRAC 0.25 of set yield / target time. The grind stays;
  an older choke's floor can still raise it. 14 g at 10 s says finer, 3 g at 34 s is a choke, 0 g (no scale) as before.
- Words: "Stopped early: 3 g of 38 g, not judged" on the popup, tile, toast and plain dialog, without "check puck
  prep"; History "22 s (stopped early: 3 g of 38 g)"; a Why? row and a Calculation details line. New rec key
  `stopped` {time yield set_yield}, only when it happens. Lumen contract unchanged.
- Replay (2026-12-24 history, 325 shots on 29 bags, v3.37.1 archive vs 3.37.2): no line changes.
- Tests: pass_3.37.2_offline.tcl 44 PASS (v3.37.1 archive fails); pass_3.37.1 SAME judges its own archive.
- Safety status: no write added, moved or removed; GA writes only its settings and last_recommendation.tdb.

## v3.37.1 (a grinder outside the set range) - 2026-12-24 - TABLET-VERIFIED (verify.sh PASS run 1; log clean; the amber line itself only checked offline, the tablet has no grind outside 0-50)

Base: v3.37.0 (archived, on the tablet). Patch, protocol lane (engine). Review 2026-12-24 finding GA-003.
- Bug: every answer was clamped to the Grinder range setting (default 0-50): a first shot at 65 got "65 -> 50,
  finer by 15", a choke at 60 "finer", 152 / 156 / 160 "finer by 110" and "out of reach". Nothing named the range.
- Rule: a bound that a grind pulled on the bag already breaks is dropped for that bag (no clamp to it, no reach
  test against it); the other bound holds. `_range_out` / `_open_range` (new) at every caller: forecast rungs,
  choke floor, `_reach`, Bag stats' ideal and starting_estimate. Judged on what the dial read, never on a grind
  translated to today's dial.
- Popup and plain dialog: one amber line, "Your grinder range is set to 0-50. Change it in Grind Advisor."
  (`_range_line`). New keys only when it happens: rec `range_out`, `plain.range`, bag `range_out`. Lumen reads none.
- Replay (2026-12-24 history, 325 shots on 29 bags, v3.37.0 archive vs 3.37.1): no line changes.
- Tests: pass_3.37.1_offline.tcl 61 PASS (v3.37.0 archive fails); pass_3.18.2 COARSE and pass_3.37.0 SAME -> v3.37.0
  archive. New passes/GrindAdvisor/replay_compare.tcl (read-only, no shot data in it).
- Safety status: no write added, moved or removed; GA writes only its settings and last_recommendation.tdb.

## v3.37.0 (30 g shots count, converted to the usual yield) - 2026-12-20 - TABLET-VERIFIED (verify.sh PASS run 1, and run 2 after the final-review fixes; device History p3: 12-13 "29.3 s (4 s slow for 30 g out)" 13.2 coarser by 0.2, 12-12 "28.3 s (4 s slow for 30 g out)" 13.2 finer by 0.1)

Base: v3.36.1 (archived, on the tablet). Minor, protocol lane (engine). Owner 2026-12-20: "Yes, count 30 g now"
(yield-variants design 5.4 step 2, for 30 g only; 20 g and 50-60 g stay behind the real-shot gate).
- `_counts_converted` (new): an off-yield shot (`_is_off_yield`, 3.36.1's `_is_variant` test) whose set yield is
  within GA_COUNT_BAND_G 2.0 of GA_COUNT_YIELD_G 30.0 and set dose within GA_COUNT_DOSE_G 1.0 of its family's usual
  dose (`_usual_dose`, new: median dose at the usual yield, same window). `_norm_time` converts it after the
  weighing correction: t x (usual + 28) / (set + 28). `_is_variant` = off-yield and not counted, so the fit,
  ladder, n, `_calibration_confidence` (converted time), Bag stats and recal take it. Constants, never settings.
- Rec: counted 1, counted_as, cup_yield / cup_expect / usual_yield, no `variant` (new keys; Lumen reads none).
  Words via `_counted_how`: popup "22 s for 30 g out (expect about 25 s): 3 s fast, finer by 0.3", tile "22 s
  for 30 g out, expect about 25 s: go finer", History "22 s (3 s fast for 30 g out)", Why? Cup "30 g out, expect
  24.6 s; counted as 25.0 s at 38 g". Lumen contract (reason, literals, confidence_band) unchanged.
- Replay (2026-12-20 pull, v3.36.1 archive vs 3.37.0): 48 POS change, all on the 7 bags with a 28-32 g shot;
  against the next 38 g shot 18 better, 8 worse, 1 tie (pass_3.37.0.md lists every one).
- Final review fixes: a counted shot in a same-grind run says the average; an outlier 30 g shot is not marked
  counted; a 30 g choke is judged against its cup's ~25 s, not 28 s (`_choke_info`). Replay unchanged.
- Tests: pass_3.37.0_offline.tcl 73 PASS (v3.36.1 archive fails); 30 g "not counted" pins -> v3.36.1 archive.
- Safety status: no write added, moved or removed; GA writes only its settings and last_recommendation.tdb.

## v3.36.1 (polish: a not-counted card says "back to 13.3") - 2026-12-20 - TABLET-VERIFIED (verify.sh PASS run 1; log clean; device History after the run: 12-13 copy "13.3, back to 13.3", 12-12 "keep this grind", 12-09 1:1 "back to 15.8"; counted shots unchanged)

Base: v3.36.0 (archived, on the tablet). Patch, polish lane (copy only). Owner 2026-12-20: 'Say "back to 13.3"'.
- A shot at another yield (not counted, rec key `variant`) pulled at another grind than the bag's next said
  "coarser by 0.3" beside "not counted, grind stays 13.3". `_plain_words` now sets its `move` to "back to
  <next>" (popup, History card, toast, Lumen's tile via `plain.move`); "keep this grind" when it was pulled at
  the bag's grind; a choke keeps its words (it sets a real bound). Supernatural: 12-13 x2 "back to 13.3",
  12-09's 1:1 "back to 15.8". Lumen contract (reason, method, confidence_band) and every rec key unchanged.
- Tests: pass_3.36.1_offline.tcl 17 PASS (v3.36.0 archive fails 8); pass_3.35.1's two card pins -> its archive.
- Safety status: no write added, moved or removed; GA writes only its settings and last_recommendation.tdb.

## v3.36.0 (the evidence hold widens to a full step after two same-way misses) - 2026-12-20 - TABLET-VERIFIED (verify.sh PASS run 1; log clean; the widened step itself is owed by the owner's next Competicion shot)

Base: v3.35.1 (archived). Minor, protocol lane (engine). Owner 2026-12-20: "build the creep fix after 3.35.1".
- Problem: `_limit_to_evidence` held every answer to the tried range +/- GA_EXTRAP_MARGIN 0.5, so a bag whose
  ideal lay several settings away crept 0.5 per shot: Competicion 10.2 9.7 9.2 8.7 8.2 7.7, all 5-10 s fast.
- Rule: when the newest GA_EXTRAP_STREAK (2) shots each set a new end of the range toward the ideal and each
  missed the target that same way by > GA_ON_TARGET_TOL, the hold is GA_EXTRAP_WIDE (1.0). New proc
  `_extrap_streak`; `_limit_to_evidence` returns {value limited widened}; fc / rec get `widened 1` only when it
  happened (new key, Lumen reads none). Constants, never settings. Reason words unchanged.
- Backtest (2026-12-20 pull, closed loop over the 20 trusted bags): mean shots to target 4.93 -> 4.58 (noise
  2 s), 5.26 -> 5.09 (3.5 s); Competicion 8.5 -> 6.6; slow-overshoot rate +4 %. Replay vs the v3.35.1 archive:
  13 of 316 POS change (Competicion x4, White bag, Bam Bam x2, Las Brumas x2, Chelchele, Origin Colombia BOP
  x3); none of Las Brumas' 3.x positions (the 3.6 -> 2.3 jump stays closed).
- Tests: pass_3.36.0_offline.tcl 39 PASS (v3.35.1 archive fails 21); pass_3.18.2 / 3.19.1 / 3.20.0 / 3.31.5 /
  3.35.1 fixtures pin the 0.5 hold (streak off), pass_3.35.1 SAME pinned to its archive. Chain green.
- Safety status: no write added, moved or removed; GA writes only its settings and last_recommendation.tdb.

## v3.35.1 (the yield takeover rule is dropped: an off-yield shot never moves the grind, on any bag) - 2026-12-20 - TABLET-VERIFIED (verify.sh PASS run 1; log clean; device History page 3 read after the run: 12-12 "28.3 s (30 g out, not counted)", 13.3, "keep this grind"; 12-13 "29.3 s (30 g out, not counted)", 13.3, "coarser by 0.3")

Base: v3.35.0 (archived, on the tablet). Patch, bugfix. Protocol lane (engine). Owner decision 2026-12-20: drop it.
- Bug (found on a read-only tablet pull, 2026-12-20): `_bag_takeover` judged a bag "as before" once it held >= 3
  shots at one other yield and more than at the usual one. With 3.34.0's families the owner's Supernatural bag
  (2 x 38 g, then G&S R1.6 / R1 copies) crossed it on 12-12: History read a 30 g shot at 28.3 s (expected about
  25 s) as "on target" and "finer by 0.3"; 12-13's 29.3 s as "on target", and its on-time 1:1 (19.1 s, about
  20 s expected) as 8.9 s fast, "finer by 0.1": the design's named anti-goal. The design said the owner's
  history would never trigger it.
- Fix: `_variant_skip` is `_is_variant` (arguments kept, the six callers unchanged); `_bag_takeover` and
  `GA_TAKEOVER_MIN` are removed. A bag pulled mostly at another yield waits for step 2's conversion.
- Replay (`backtest_reach.py --book --var`, 2026-12-20 19:34 pull, v3.35.0 archive vs 3.35.1): 4 of 292 POS change,
  all Supernatural: 12-12, 12-13 x2 become variants, next 13.3 (the bag's previous next); 12-14 (38 g) fitted on its
  3 38 g shots, next 13.0 -> 13.1. Without the book: identical.
- Cards: the two 12-13 copies (pulled at 13.0) read "not counted" with "coarser by 0.3" back to the bag's 13.3;
  12-14 reads "low confidence, 3 of 9 shots" (it counts that bag's 38 g shots only).
- Tests: pass_3.35.1_offline.tcl 37 PASS on the owner's real Supernatural rows (v3.35.0 archive fails 13);
  pass_3.33.0 TAKEOVER / RULES, pass_3.34.0 TAKEOVER2 and pass_3.35.0 SAME / RULES pinned to their archives.
- Safety status: no write added, moved or removed; GA writes only its settings and last_recommendation.tdb.

## v3.35.0 (say it before the shot: the loaded cup's expected time, and which yield the target is for) - 2026-12-20 - TABLET-VERIFIED (verify.sh PASS run 2 with the final-review fixes; run 1 also PASS on the pre-review build; log clean; the main page reads "28 s is for 38 g out, your usual" under the target; the tile line with a copy loaded is owed by the owner)

Base: v3.34.0. Minor, protocol lane (what the tile reads). Yield-variants design, step 1 pass 4 (the last).
- `_loaded_cup`: the loaded settings_2a espresso profile's live set yield (`final_desired_shot_weight`) more
  than 1 g from its family's usual yield -> {yield expect usual}. `recommendation_for_current_bag` returns
  the bag's rec through `_loaded_cup_rec`: a COPY whose `plain.short` is "20 g out loaded: expect about 20 s"
  (outside 15-60 g "65 g out loaded: 28 s is for 38 g out") plus the new key `loaded_cup`; next, move,
  reason, method and confidence_band are the bag's. Unchanged: the empty-key fallback, a choke line, and a rec
  about the very cup loaded (the 1:1 just pulled keeps "not counted"; final review).
- Main page: `ga_target_note` under the target stepper ("28 s is for 38 g out, your usual. Loaded: 20 g out,
  about 20 s"; empty without a usual yield). `_target_note`: load fills it from the cached usual table only,
  show after the gauge's read; the target stepper runs `step_target` so it follows. Grinder rows and Actions
  move down 36 px (ref).
- The usual table on the home tick: one SDB window read after a shot, and after a profile switch while a copy
  is not yet in the book; none with an empty view; with no shot source retried every 30 s (GA_LOADED_RETRY_S).
  The caption notes the loaded profile itself (any skin). Replay (2026-12-20 pull, `--var`, with and without
  the book): byte-identical. Tests: pass_3.35.0_offline.tcl 82 PASS; pass_3.34.0's three changed pins on its archive.
- Safety status: no write added, moved or removed; the copy is never saved (the .tdb and bag cache keep the bag's rec).

## v3.34.0 (profile families: copies of your usual profile share its bag) - 2026-12-05 - TABLET-VERIFIED (verify.sh PASS run 1; log clean; the tablet's book still holds only Gentle and sweet, so its screens read as 3.33.0's until the owner loads G&S R1 / R1.6 once)

Base: v3.33.0. Minor, protocol lane (bag key). Yield-variants design, step 1 pass 3. Binding line amended:
"Bag key includes the profile family (3.34.0)".
- `_same_family`: two settings_2a book entries with equal signatures and equal stages, or the same stock parent
  and goal-pressure curves (`_goal_pressure_curve`: 4.5 s ramp, hold, decline) over 30 s within 5 % (GA_FAMILY_*,
  GA_PI_MODEL_S). G&S R1.6 / G&S R1 vs Gentle and sweet: 1.6 %. The tablet's 15 stock profiles never link.
- `_family_base` (the member named like the parent, else the first by title: never SDB on the key path;
  memoized, from the stored book plus the loaded title's note) goes where `_compose_bag_key` wrote the title:
  base keys byte-identical, copies share the bag. Usual yield, takeover, Bag stats label (`_family_title`: the
  most-pulled) and starting estimate by family; rec key `family` on a copy's rec. `run` notes the loaded profile
  before analysing (a copy never seen on the home screen joins at its first shot). `segment_by_profile` 0:
  families unused. The home-screen path reads nothing new (final review fixed both).
- Replay (fresh pull; tablet book has no copy yet): byte-identical. With a book seeded from the copies' shot
  files: 11 of 292 POS lines change, all copy positions, each `variant 1` keeping the family bag's grind
  (2026-11-29 1:1: 8.8 -> 11.0). Tests: pass_3.34.0_offline.tcl 83 PASS (archive fails 28); pass_3.33.0 pinned.
- Safety status: no write added, moved or removed; GA writes only its settings and last_recommendation.tdb.

## v3.33.0 (same title, other yield: a ristretto or lungo on the usual profile never moves the grind) - 2026-12-05 - TABLET-VERIFIED (verify.sh PASS run 1; log clean; the newest shot is a 38 g one, so the popup and History read as 3.32.0's; the stepped-yield live check is owed by the owner)

Base: v3.32.0. Minor, protocol lane (engine). Yield-variants design, step 1 pass 2.
- `_usual_yield`: a settings_2a book title's most-pulled whole-gram set yield in the newest GA_FETCH_LIMIT rows
  (>= 4 shots, >= 2x the runner-up; one SELECT, memoized until `invalidate_bag_rec_cache`, none with an empty
  book). A shot > 1 g from it is a variant, expected at target x (Y + 28) / (usual + 28) for 15-60 g.
- `_variant_skip` beside `_is_outlier` in `_bag_forecast_shots`, `_calibration_confidence`, `_bag_data`,
  `_recal_side_pts`, `_recal_slope_prior`. Its `next` is the bag's forecast without it (its own grind on a bag
  with no counted shot); a variant choke still sets the floor. `_bag_takeover` (>= 3 at one other yield, more
  than at the usual, and at least one usual shot) judges a bag as before. New rec keys `variant`, `cup_yield`,
  `cup_expect`, `usual_yield`; reason, method and confidence_band unchanged.
- Words: popup "15 s for 20 g out (expect about 20 s): not counted, grind stays 12.6"; tile "20 g out, expect
  about 20 s: not counted"; History "15 s (20 g out, not counted)"; Why? Cup row. Usual shots: 3.32.0's words.
- Replay (`backtest_reach.py --book`, 2026-12-05 pull): 8 of 292 POS lines change, all on Bam Bam and Espresso
  Reshad (the bags with an off-yield shot); at all five off-yield positions `next` = the bag's previous one.
  Reshad's card -> "No ideal yet"; Coffee Collective's start estimate 13.4 -> 12.2. Without the book: identical.
- Tests: pass_3.33.0_offline.tcl 98 PASS (3.32.0 archive fails 23); pass_3.32.0 SAME/RULES pinned to its archive.
- Safety status: no write added, moved or removed; GA writes only its settings and last_recommendation.tdb.

## v3.32.0 (the profile book, listed in Diagnostics; no recommendation changes) - 2026-12-05 - TABLET-VERIFIED (verify.sh PASS run 1; log clean; the run's Shot analysis overlay saved the first entry: the tablet's settings now hold `profile_book` with Gentle and sweet, signature as the offline fixture, every other key kept; Diagnostics page 1 unchanged, the book is on page 2)

Base: v3.31.6 (archived, on the tablet). Minor: a new persisted setting. Protocol lane. First of four
step 1 passes of the yield-variants design (owner picked approach C, 2026-12-05): ristretto and lungo
copies of the usual profile will share its bag; this pass only records profiles so pass 3 can link them.
- `_profile_entry`: per title, type (settings_2a espresso only; 2b, 2c, cleaning and incomplete settings
  give none), pour signature (preinfusion flow and stop pressure, espresso and end pressure, the flow
  limiter, its range only while on, the pause, which stages exist; every number %.2f), stage lengths and
  the stock parent (read_only_backup's profile_title). Temperature and yield are not in the signature:
  the owner's Gentle and sweet, G&S R1.6 and G&S R1 share one, Best overall pressure profile does not.
- Diagnostics ends with "Profile book (N profiles):", one line per profile sorted by title, an "empty"
  line, and "Not saved yet (next shot or Recalculate): <title>" for a noted profile. Lines fit 115 chars.
- Write path (new): settings key `profile_book`, a dict of book key (the bag key's lowercased title) ->
  entry, saved through the core's plugin settings (`save_settings`, the same file as every GA setting).
  `_book_note_loaded` (called by current_bag_key on the home-screen path and by run after the shot is
  analysed) reads ::settings only and holds a changed entry in memory; it never saves. `_book_persist`
  is the only writer: called by save_last_recommendation after its file write and by refresh_from_history
  right after step 2 (enabled branch), it returns at once while GA is disabled (entries stay held) or
  nothing is held, merges the held entries (newest signature wins; other titles and a later version's
  extra keys are kept), sets `settings(profile_book)` and calls `save_settings` once, only when an entry
  changed. So a save can follow any save_last_recommendation caller: a shot (run, present_result), the
  quiet save at start-up or re-enable (_mark_latest_shown), a manual Show, Recalculate and
  ShotHistoryEditor's refresh. The core saves GA's whole settings array, so the first book save also
  stores GA's in-memory defaults (as any settings change does). Never in preload. A corrupt stored value
  reads as empty (logged once a session) and is replaced at the next write. No file is opened by the
  book code; no new trace or timer. Values are read with `scan` ("08" is 8, never an octal error).
- Replay (backtest_reach.py, fresh 2026-12-05 pull, archive 3.31.6 vs 3.32.0): 404 lines (292 POS, 31
  BAG, 25 CARD, 56 EST), byte-identical. Tests: pass_3.32.0_offline.tcl 90 PASS (the 3.31.6 archive
  fails 9); pass_3.31.6 CODE pinned to its archive; pass_3.27.0's settings-write count reads the 3.31.6
  archive (this pass adds the one write on purpose); chain green. A pre-tablet review found the octal
  throw and the blank beverage_type (the core loads a missing one as {}); both fixed with tests.
- Safety status: one write capability added: GA's own settings key `profile_book` (above). GA still
  writes only its settings and last_recommendation.tdb. Read-only on SDB and history; no profile,
  history or shot file is read.

## v3.31.6 (no clamped ideal from a fit that does not track the grind) - 2026-12-05 - TABLET-VERIFIED (verify.sh PASS run 2; run 1 failed only on a stale "Grind Advisor 3.31.5" page pin in checks.json; log clean; the run's Bag stats capture shows the White bag as "No ideal yet" / "times not tracking grind", now 5 shots after the owner's 12-05 shot, R2 0.00)

Base: v3.31.5 (archived, on the tablet). Patch, bugfix. Protocol lane (Bag stats + starting estimate).
- Bug (found 2026-12-05): Bag stats read the White bag (The Coffee, Gentle and sweet) as "0.0 ideal
  grind". Its 4 shots fit Theil-Sen -0.55 s/grind at R2 0.03; the trend ideal -3.07 misses the target
  by 1.69 s at 0.0, under GA_REACH_TOL, so v3.18.1's "times not tracking grind" (out-of-reach only) did
  not apply and the clamped end showed. `starting_estimate` used it too: a new bag from The Coffee
  would have started "~0.0".
- Fix: `_bag_data` sets the new key `reach_untracked 1` for a trusted fit whose ideal lies outside the
  range, within GA_REACH_TOL, at R2 below GA_R2_MIN; the card reads "No ideal yet" / "times not
  tracking grind" and `starting_estimate` skips it. In-range ideals keep their number at any R2 (a
  plain R2 gate would also blank Malawi, Las Brumas, Pink Bourbon, Bl Blend and Baba Budan).
- Replay (backtest_reach.py, new `--ga`, CARD and EST lines; 2026-12-05 pull, archive 3.31.5 vs
  3.31.6): 291 POS and 31 BAG lines identical; 1 of 25 cards changes (White); 12 of 56 estimates: The
  Coffee ~0.0 -> 12.2 (this profile), five other roasters' profile estimates 12.1 -> 12.2.
- Tests: pass_3.31.6_offline.tcl 39 PASS (archived 3.31.5 fails 6); pass_3.31.5 CODE pinned to the
  3.31.5 archive; pass_3.26.0's byte check drops only `reach_untracked 0`; chain green.
- Safety status: no write added, moved or removed; GA still writes only its settings and
  last_recommendation.tdb. Read-only on SDB and history.

## v3.31.5 (a coarser grind never runs slower: a rising fit is refused) - 2026-12-05 - TABLET-VERIFIED (verify.sh PASS run 1; log clean; the run's History capture shows the White bag 2026-12-01 card as 10.5, finer by 0.5)

Base: v3.31.4 (archived, on the tablet). Patch, bugfix. Protocol lane (engine). Owner 2026-12-05: "Yes, fix it".
- Bug (owner report, White bag 2026-12-01 16:43): 15.1 s against 28 s was told 11.0 -> 12.5, "coarser by
  1.5". Three shots (12.0 at 24.7 s, 11.4 at 15.0 s, 11.0 at 15.2 s, normalized) fitted +9.55 s/grind at
  R2 0.83; `_compute_forecast` tested only |m| and R2, never the sign (v3.0.0: "direction learned").
- Fix: GUARD 1b in `_compute_forecast`, after the R2 guard: m > 0 hands the shots to `_ladder_small` as
  `regression_untrusted` (no new literal), reason "Shot times got slower as the grind got coarser on this
  bag (slope +9.55 s/grind over 3 shots), so the fit was not used"; r2, m, b stay empty so the Curve view
  never words a refused fit. That shot now reads 10.5, finer by 0.5 (the evidence limit: finest tried - 0.5).
- Replay (backtest_reach.py on the 2026-12-04 tablet pull): 1 of 291 positions changes, that one; the four
  older rising fits stay with the R2 guard, byte for byte. A second rule (never answer against the newest
  shot) was backtested and rejected: worse twice as often as better on resampled shots.
- README: a higher number is assumed coarser; a third refusal guard. Tests: pass_3.31.5_offline.tcl 20
  PASS (archived 3.31.4 fails 9); pass_3.31.4 CODE / VERSION pinned to the 3.31.4 archive; chain green.
- Safety status: no write added, moved or removed; GA still writes only its settings and
  last_recommendation.tdb. Read-only on SDB and history.

## v3.31.4 (release of the de1app review work: comments, wording, screenshots) - 2026-10-21 - TABLET-VERIFIED (verify.sh PASS run 1 started 16:36 before the subtitle change, run 2 started 16:50 after it; startup mark logged, log clean; the toggle itself is the owner's check)

Base: v3.31.3 (archived, on the tablet). Patch. Polish (comments, one UI string), no behaviour change; one version so the
workspace, the archive and the public release are the same files (owner 2026-10-21: prep the PR #370 release).
- Source comments: plugin.tcl's header (traces come off at the next idle; the enabled-list watcher
  stays for the session) and main's, `_mark_latest_shown`'s (the quiet save runs whenever the newest valid
  espresso's id differs from the saved rec's).
- One UI string (owner 2026-10-21): the settings page subtitle "... the next grind. Read-only." now ends
  "Never edits your shots." (GA writes its own file and Recalculate makes SDB resync). Every other
  code line and proc body is 3.31.3's once comments are stripped.
- README: timing ("a moment later", not "at once"), the watcher that stays, Settings > Ok's restart.
  Carries the README / CHANGELOG / PROJECT_STATE edits made after the 3.31.3 archive.
- docs/*.png (owner 2026-10-21): popup, curve, settings, Bag stats and History are run 2's captures on the
  tablet (real shot data); lumen_grind_tile.png is cropped (668x206, as before) from that day's 16:35
  Lumen home capture (GA 3.31.3 then; the tile's code is unchanged in 3.31.4).
- Tests: pass_3.31.4_offline.tcl 10 PASS (archived 3.31.3 fails 7); pass_3.31.3 SAME / VERSION pinned; chain green.
- Safety status: no write added, moved or removed; identical behaviour to v3.31.3.

## v3.31.3 (the tile follows a shot pulled while GA was off) - 2026-10-21 - TABLET-VERIFIED (verify.sh PASS run 1, started 14:49; log "newest shot marked as shown (ts:1792498428)" and no quiet save, as the saved rec was already the newest shot; the toggle itself is the owner's check)

Base: v3.31.2 (archived, on the tablet). Patch. Protocol lane (popup dedup + an existing write's new
caller). Review of 3.31.2; owner 2026-10-21: "Save it quietly".
- `_mark_latest_shown` (at main, at a toggle's re-arm): whenever the newest valid espresso's id differs
  from the saved rec's (a shot pulled while GA was off, or a saved rec that a Recalculate / SHE refresh
  left on an older shot), it saves the newest one quietly, so Lumen's tile and Shot analysis show it at
  once (3.31.2 kept the older numbers until the next shot). It now returns while GA is disabled; its pending idle / retry
  call is kept in `_mark_after` and cancelled by `unhook`. The `_sdb_busy` wait's comment is corrected
  (GA's Recalculate yields mid-sync; SDB 1.26's startup populate does not).
- Docs: README, reply draft (point 3 is 3.31.0-3.31.3; only DevBridge overlays ran on the tablet),
  CHANGELOG 3.31.2 below.
- Tests: pass_3.31.3_offline.tcl 17 PASS (archived 3.31.2 fails 9); pass_3.31.1 / 3.31.2 flush checks
  now snapshot the .tdb after the (re-)enable, which may save; pass_3.31.2 SAME / VERSION pinned; chain
  green; Lumen pass_16 identical.
- Safety status, write path: last_recommendation.tdb is written by save_last_recommendation as before
  (same file `[_data_root]/plugins/GrindAdvisor/`, same proc, mkdir + logged failure). New caller:
  `_mark_latest_shown`. When: at idle after every main (app start, or the first enable in a session)
  and at a toggle's re-arm (re-enable), at most once each; only while GA is enabled; never with a
  popup. What: analyze_latest_shot's rec for the newest VALID espresso (its gate drops rinse, flush,
  clean, steam, hot water and shots under 5 s, so none of those is ever saved), only when its id
  differs from the saved rec's. Nothing new in history/, history_v2/ or SDB.
- Deferred, then done in 3.31.4 (source comments, no behaviour): the `_mark_latest_shown` comment and
  main's comment in plugin.tcl said "a shot pulled while GA was off" / "an older newest shot"; the code
  saves whenever the ids differ.

## v3.31.2 (only shots after GA starts can pop) - 2026-10-21 - TABLET-VERIFIED (verify.sh PASS run 1, started 13:50; log "newest shot marked as shown (ts:1792498428)" 15 s after "started", no warning; the toggle itself is the owner's check)

Base: v3.31.1 (archived, on the tablet). Bugfix, patch. Protocol lane (popup dedup). Review of 3.31.1.
- Bug: 3.31.1's seed covered only a GA already loaded this session. GA disabled at app start and then
  ticked (the core's enable runs load -> main; the watcher is installed in main, too late) or an app
  restart after a re-enable seeded the dedup from the OLD saved rec, so the first flush popped and saved
  the shot pulled while GA was off. Now main schedules `_mark_latest_shown` at idle: only shots that
  finish after GA starts can pop (generalises load_last_recommendation's startup seed). It logs
  "GrindAdvisor: newest shot marked as shown (<id>)"; a read that throws is a warning (no shot yet: silent).
  The mark waits (retry in 2 s) while an SDB sync runs (reason corrected in 3.31.3).
- Known gap (documented): with visualizer_upload on, SDB records a shot when its upload ends (up to ~27 s),
  so a shot finished just before a re-enable can still pop once.
- Docs: the cache-drop comment, README and reply draft no longer claim the loaded bag refreshes (the saved
  rec wins for it) or that a late pop can never happen.
- Tests: pass_3.31.2_offline.tcl 20 PASS (archived 3.31.1 fails 11), the core's peek / load / enable /
  init mirrored incl. load -> main; pass_3.31.1 SAME / VERSION adapted; chain green; Lumen pass_16 identical.
- Safety status: no write added or moved; while GA is disabled last_recommendation.tdb is never written.

## v3.31.1 (re-enable never pops a shot pulled while disabled) - 2026-10-21 - TABLET-VERIFIED 02:10 (verify.sh PASS run 1; every GA page and overlay, startup hooks logged, log clean; the toggle itself is the owner's check)

Base: v3.31.0 (archived, on the tablet). Bugfix, patch. Protocol lane (popup dedup). Review 2026-10-21.
- Bug: after a same-session re-enable, the next flush / rinse / steam popped and saved the espresso
  pulled while GA was disabled (`run` returns at its `_active` gate before the dedup). Now a toggle
  sets `_seed_on_rearm`, and `_sync_hooks`' re-arm marks the newest shot as shown via `_mark_latest_shown`
  (analyze_latest_shot, the id `run` dedups on; nothing pops or saves). Not on the listener's
  safety-net re-arm, where the newest shot may be the one just pulled. (3.31.2: also at every main.)
- refresh_from_history drops the in-memory per-bag cache while disabled too; still no recompute, no
  save. (Other bags only: the loaded bag keeps its saved rec, see 3.31.2.)
- Docs: README disable wording (the listener stays), the GrindAdvisor.tcl header, v3.31.0 trimmed; it also
  carried the review corrections to the v3.30.0 entry (tablet test scope, refresh callers, db_path).
- Tests: pass_3.31.1_offline.tcl 16 PASS (archived 3.31.0 fails 9: its flush popped the old shot);
  pass_3.31.0 SAME pinned to its own diff, VERSION >= 3.31.0; pass_3.25.0 RULES allow the third
  cache-drop line (same proc); chain green; Lumen pass_16 identical.
- Safety status: no write added or moved; while GA is disabled last_recommendation.tdb is never written.

## v3.31.0 (traces off when GA is disabled) - 2026-10-21 - TABLET-VERIFIED 00:35 (verify.sh PASS run 1; startup log "hooked via ...after_flow_complete_add" + the upload trace, no "disabled" line; popup "15.3 -> 15.1" as 3.30.0; the live Extensions toggle is the owner's check)

Base: v3.30.0. Protocol lane (hooks), pass B of John's PR #370 review; owner decisions 2026-10-21.
- The core calls nothing on disable. GA traces ::settings(enabled_plugins): every write schedules
  `_sync_hooks` (after idle) -> public `unhook` (uploadShotData + page_display_change leave traces, the
  ::de1(state) trace, a pending run, its read-only SDB handle; "GrindAdvisor: disabled, traces
  removed") or a re-arm ("enabled again, traces re-armed"), no restart. Hooks and `run` check `_active`.
- Stays for the session: the after_flow_complete listener (no remove in event.tcl; does nothing while
  disabled) and the watcher. Deleted: the ::save_this_espresso_shot and state-variable fallbacks.
- uploadShotData trace only while visualizer_upload is enabled (enabled on the tablet: unchanged there).
- While disabled: the four popup openers toast "Grind Advisor is disabled (Settings > Extensions)";
  refresh_from_history resyncs SDB and recomputes nothing. Lumen's tile still reads.
- Tests: pass_3.31.0_offline.tcl 35 PASS (archived 3.30.0 fails 24), the core's enable/disable mirrored.
- Safety status: no write added. While disabled last_recommendation.tdb is never written; the settings
  page (reachable from Extensions until a restart) saves only settings you change there.

## v3.30.0 (data paths: SDB asked, user data under the data root) - 2026-10-21 - TABLET-VERIFIED 00:11 (verify.sh PASS run 1; Diagnostics line 1 "SDB source: SDB connection ::db", history check active; popup "15.3 -> 15.1" as 3.29.0; a read-only adb stat at 00:12, no file kept, showed the tablet's last_recommendation.tdb rewritten 00:11:37 by the run's Show next grind, same folder, no save error)

Base: v3.29.0 (archived, on the tablet). Protocol lane, pass A of John Buckman's de1app PR #370 review
(2026-10-15; triage passes/GrindAdvisor/john_review_2026-10-15.json). Minor bump: it moves an existing write.
- SDB lookup: `_sdb_db_path` = `::plugins::SDB::db_path` when that proc and SDB's `settings(db_path)` exist
  (a throw is logged as a warning), else SDB's default `[homedir]/plugins/SDB/shots.db`. Not the data
  root: SDB still roots shots.db at homedir, even upstream. The glob of homedir, its db/ and data/
  folders and `[file dirname [homedir]]` is gone (`_candidate_sdb_files` deleted). Connection: SDB's own
  `db` (resolved from SDB's namespace) when `plugins loaded SDB` and that command answers, instead of six
  guessed handle names; else GA's own handle on that one file. `_open_readonly` opens `-readonly true`
  only: the read-write retry is dropped (owner 2026-10-20), a failure is logged and nothing is read.
  Deliberate (differs from the triage's J1 plan): when db_path names a missing file GA reads nothing and
  does not fall back to the default, which could be a stale file; SDB's check_settings resets a missing
  db_path to its default at SDB's preload anyway.
- Diagnostics line 1: "SDB source: SDB connection ::db" / "read-only file <path>" / "not found (<path>)" /
  "could not open <path> read-only" / "no shot table in <path>".
- `_data_root` (the shared helper, verbatim): `[data_directory]` if the core has it, else `[homedir]`.
  `_history_dirs` (deleted-shot check, existence tests only) = `[_data_root]/history`, `/history_archive`.
- plugin.tcl header and Extensions description no longer claim "strictly READ-ONLY ... never writes"
  (139 chars; 3 lines is an offline estimate from font metrics calibrated to a real Extensions capture,
  not yet seen on the tablet: owner check); README Safety + SDB section rewritten.
- Tests: pass_3.30.0_offline.tcl 39 PASS (archived 3.29.0 fails 14); every other proc byte-identical to
  3.29.0; pass_3.19.1 BACKFILL and pass_3.24.0 F26 adapted (scratch homedir copy, plugin_directory stub);
  chain green; Lumen pass_16 output identical on 3.29.0 and 3.30.0. On the tablet SDB is loaded, so only
  the SDB-connection branch ran there; the db_path, default-file and read-only-open branches and the
  data_directory branch ran offline only, with stubs (the tablet's core, v1.46.1, has no data_directory).
- Safety status, write path MOVED (the only write change): `save_last_recommendation` writes
  last_recommendation.tdb (one rec dict, plain text, overwritten; callers unchanged: `run` after an
  espresso shot, `present_result` for every popup it shows, Lumen's and Settings' buttons included, and
  `refresh_from_history` on Recalculate and after every ShotHistoryEditor edit or delete, through
  SHE's `_refresh_grind_advisor`).
  Old path: `[file join $plugin_dir last_recommendation.tdb]`, plugin_dir = `[file dirname [info script]]`
  (the code folder), with a cwd-relative `plugins/GrindAdvisor/...` fallback. New path:
  `[file join [_data_root] [plugin_directory] GrindAdvisor last_recommendation.tdb]`, folder made first
  (`file mkdir`), path built inside the catch, failures logged as -ERROR (no bare catch). On Android and
  the tablet's core the two paths are the same file (`<homedir>/plugins/GrindAdvisor/`), so nothing
  moves and there is no migration. Read once at startup by `load_last_recommendation` (same path).
  No other write added or changed: SDB SELECT only; settings through the core's plugin settings; SDB's
  own resync (it rewrites shots.db) on Recalculate and SHE's refresh, as before. GA itself writes
  nothing in history/, history_v2/ or SDB.

## v3.29.0 (the start estimate no longer uses origin) - 2026-10-20 - TABLET-VERIFIED 22:40 (verify.sh PASS run 1; popup "15.3 -> 15.1" and Bag stats read, no origin wording)

Base: v3.28.0 (archived, on the tablet). Protocol lane (engine): a removal, minor bump (never a re-push
of 3.27.0 over the tablet's 3.28.0). Owner decision 2026-10-16: "Grind size estimation is not based on
country or origin at all", then "Remove origin from GA".
- GrindAdvisor.tcl is byte for byte the archived v3.27.0. The whole 3.27.0 -> 3.28.0 diff was the
  origin rung: `_origin_of` + GA_ORIGIN_WORDS / GA_ORIGIN_SKIP / GA_EST_ORIGIN_MIN, the bean-notes column
  in `_fetch_recent` / `_bag_data`, the `same_origin` rung and its wording, `_est_sd`, rec key `origin`.
  New bags start as in 3.27.0 (same coffee, same roaster, else the recent bags on today's dial).
- Tests: pass_3.29.0_offline.tcl 7 PASS (identity with v3.27.0, no origin code, version); pass_3.28.0
  superseded; the chain green. Lumen's pass_17_offline.tcl (P17-PRE/NOTES/POPUP/EDIT) needs the archived v3.28.0
  as ga_dir (see PROJECT_STATE).
- Safety status: no write behavior added or removed. SDB SELECT only (one column fewer read); GA writes
  only its own settings and last_recommendation.tdb.

## v3.28.0 (a new bag starts from coffees of the same origin) - 2026-10-16 - TABLET-VERIFIED 13:06 (verify.sh PASS run 1; popup and Bag stats screenshots read: Goji 13.0 -> 14.7 as 3.27.0, no estimate card since Goji has shots)

Base: v3.27.0 (archived, on the tablet). Feature, minor. Protocol lane. Owner 2026-10-16: Ethiopians settle
at 12-14 on today's dial; Goji's "Start ~7.9" (all-bag median) choked, 13.0 then ran 28.6 s.
- starting_estimate: rung `same_origin` between same_roaster and same_profile. `_origin_of` = the ONE
  country bean name + notes name in GA_ORIGIN_WORDS (fixed ASCII places; no varietal or tasting word,
  "Brazil nut" / "goji berry" skipped, accents folded; a blend has none). Fires only when GA_EST_ORIGIN_MIN
  2+ same-origin bags span <= the profile window's band (2 x GA_Z80 x `_est_sd`, 3.26.0's rule, shared).
  rung_txt "same origin (Ethiopia, 3 bags)"; new key `origin`; old keys and label / reason byte-stable.
- `_bag_data 1` reads `bean_notes` (`_fetch_recent`'s new `extra`); Bag stats and every recommendation
  read what 3.27.0 read. Forward test (2026-10-16 pull, Goji unscored): 2.37 -> 2.30 steps, synthetic
  2.93 -> 2.90, no new 2+ step finer miss; ungated it broke Colombia (17.7 vs 7.0). Thin: the scored gain
  is Reshad alone (needs the station word "chelchele"); Goji is a soft check.
- Tests: pass_3.28.0_offline.tcl 41 PASS (+5 REAL: only Reshad 7.0 -> 8.0 and Goji 7.9 -> 13.1 move;
  3.27.0 fails 18); chain green, 3.26.0 / 3.27.0 adapted; backtest byte-identical. Review (1 agent):
  adjacent "Brazil nut" pair fixed; meru, kilimanjaro, caldas, rwenzori, mexican, yunnan, bare salvador out.
- Safety status: no write behavior added. SDB SELECT only (plus PRAGMA table_info); GA writes only its
  own settings and last_recommendation.tdb, as in 3.27.0.

## v3.27.0 (a choke is never "a few seconds slow"; repeats are averaged) - 2026-10-16 - TABLET-VERIFIED 12:37 (verify.sh PASS run 1; popup, Why?, History, Curve, Help screenshots read: Goji 8.6 / 12.4 / 13.1 / 14.7)

Base: v3.26.0 (archived, on the tablet). Feature, minor. Protocol lane (engine).
Owner finding 2026-10-16: Goji choked at 7.9 (1.3 g of 38 g, stopped at 34.6 s) and GA said 9.0, because
the n=1 step read the stop time as a 38 g shot 6.6 s slow; the owner went to 13.0 (28.6 s), then 47.6 s at
the same 13.0, and GA said 16.2 from the newest shot alone.
- `_choke_judged`: a choke counts as max(stop time, target x (GA_CHOKE_TIME_MULT 2.0 - delivered share)),
  in the n=1 fallback and the choke floor's step. Goji 7.9 -> 12.4 (was 9.0), 4.2 -> 8.6 (was 7.9); Reshad
  keeps 50.1 s and 9.2. Why? / Calculation details: "counted as 55s". Still never evidence.
- `_grind_run`: when the newest grind was pulled 2+ times in a row and the newest shot was off target,
  the first-shot step from that run's mean (no 2-shot slope from a run). Goji 13.0 pair -> 14.7 (was
  16.2). New rec key `same_grind`; plain "38 s on average over 2 shots at 13.0"; warning "Same grind ran
  28.6 s and 47.6 s: check puck prep" (GA_SAME_GRIND_SPREAD 10 s, only when the newest shot is the far
  one). Why? "Shot average" row; Curve line through the average; History keeps each shot's own time and
  labels the verdict "(avg 38 s: 10 s slow)". Help: "it counts as a long shot".
- Review (2 agents): on-target newest shots are never pulled (Baba Budan 5.6 stays), the warning does
  not repeat on later shots, a held step's Why? names the choke it counted. Mostly acts on noisy bags
  (regression not trusted / fallback). Steep bag + shallow choke can overshoot into a gusher once.
- Backtest (2026-10-16 pull): 19 of 201 positions move; 16 with a known ideal: mean miss 0.94 -> 0.45,
  13 better, 3 worse (1 > 0.5 step, Pink Bourbon, fragile truth); all 191: 0.57 -> 0.53. Tests:
  pass_3.27.0_offline.tcl 42 PASS (3.26.0 fails 22); 3.20.0 / 3.25.0 / 3.26.0 adapted (intended).
- Safety status: no write behavior added. SDB SELECT only; GA writes only its own settings and
  last_recommendation.tdb, as in 3.26.0.

## v3.26.0 (new bags start on today's dial) - 2026-10-15 - TABLET-VERIFIED 22:57 (verify.sh PASS run 1; Advanced, Grinder recalibrated with the seed entry, Bag stats, popup screenshots read)

Base: v3.25.0 (archived, on the tablet). Feature, minor. Protocol lane (engine, a settings write, a page).
Owner finding 2026-10-15: Goji's "Start ~4.2" was the median of 6 bags, 4 on the dial before the 2026-10-01
Niche re-index (+5); the shot choked. 7-agent study (adversarial check): put all history on one dial.
- `settings(grinder_recal)` = list of {after_clock D}, D a number or "?" (after_clock = last shot on the old
  dial). Owner seed GA_RECAL_SEED {1790516284 5.0} (27 Sep 17:38 Las Brumas) applies while the key was never
  written AND that exact shot is in the rows (inert elsewhere). Never hand-edit grinds for a re-index again.
- `_recal_onedial` (cross-bag only, `_bag_data 1` from starting_estimate): g + sum of D over every entry after
  the shot. "?" -> `_recal_estimate`: common-slope changepoint fit (CP-OLS, slope prior = median trusted
  slope of one-dial bags, sig 3 s) on bags spanning it, outliers / chokes / gushers < 15 s / plateau pairs /
  puck-noise shots out, >= 1 usable shot a side (>= 3 preferred), median; none -> epoch cut; nothing left ->
  {} + `starting_estimate_note` "Start unknown: ...". History, SDB, Bag stats, `_forecast_rec`: untouched.
- starting_estimate: same rungs and median; `grind` aimed GA_EST_AIM_S 2 s finer (median - 2/a_bar on the
  Niche). Old keys and label / reason formats byte-stable; new keys median, aim, slope, band_lo, band_hi
  (median -+ 1.28 x max(1.4826 MAD, 1.0), 2.5 under 3 bags), recal, recal_txt. GA's popup adds
  "Likely between X and Y."; Bag stats' estimate card the same after the rung.
- Page GrindAdvisor_recal (Advanced > Shot data > Grinder recalibrated): Earlier / Later, a -20..+20 0.1
  stepper, Not sure, Save (primary, only when changed), Remove (second tap within 5 s), pager, Back one level.
  Advanced's Settings card stretches so both columns end level.
- Tests: pass_3.26.0_offline.tcl 80 PASS (+5 REAL on the 2026-10-15 22:33 pull: Goji median 8.2, start 7.9,
  band 6.4-9.9; empty log 4.2 -> 3.9; a synthetic +5.0 on the real shots measured 5.2). Backtest byte-
  identical to 3.25.0 (198 positions, 17 bags). Chain adapted: 3.17.3, 3.20.0, 3.22.0, 3.25.0 (intended).

**Safety status:** one new write, the plugin's OWN settings only: `grinder_recal` is set by the Grinder
recalibrated page's Save (a changed entry) and its confirmed Remove, each followed by `plugins save_settings
GrindAdvisor` (settings.tdb, as every GA settings change). Back, taps, the seed and the estimate write nothing.
SELECT only on SDB; history files and SDB are never written; translation is an in-memory copy.

## v3.25.0 (a choked shot counts) - 2026-10-15 - TABLET-VERIFIED 17:27 (verify.sh PASS run 2; run 1 lost DevBridge mid-overlays while the Lumen session's verify overlapped; History + popup screenshots read)

Base: v3.24.0 (on the tablet). Feature, minor. Protocol lane (engine). Owner finding 2026-10-15: Hai Goji Hambela at 4.2
ran 50.1 s for 2.1 g of 38 g; _is_outlier dropped it, so GA never learned "4.2 choked" (the gusher -> choke loop).
- `_choke_info`: actual > GA_OUTLIER g under the set yield AND (under GA_CHOKE_YIELD_FRAC 0.5 of it, or below ratio_min x
  dose when the set is not) AND time >= target. Intentional short yields / ristrettos never fire. A GA_* constant.
- `_bag_choke_floor` + `_forecast_rec`: the coarsest choked grind on the bag that no eligible shot at or finer refutes is
  a floor; when the ladder or fit lands on or under it, halfway to the finest grind that flowed (fast or on target),
  else the first-shot step from the choke (Reshad 2026-08-23). Never evidence: n, slope, reason format and the five
  method literals unchanged; regression's predicted_time follows the held `next`. New keys `choke_floor`, `choke`.
- Plain words: time_line / short "Choked: only 2.1 g of 38 g in 50.1 s, go coarser" (popup, toast, Lumen tile);
  History "(choked: 2.1 g of 38 g)"; Why? "Choke" row; Calculation details "Choke:" line; Help one sentence.
- Backtest (fresh pull 17:17): 198 positions + 17 Bag stats lines byte-identical to 3.24.0; chokes only Goji, Reshad.
- Tests: pass_3.25.0_offline.tcl 47 PASS (v3.24.0 fails 27); the chain unchanged.

**Safety status:** no new write; files written unchanged. SELECT only (actual yield read only to classify).

## v3.24.0 (one way of writing, a next step under Confidence, F23 + F24 + F26) - 2026-10-02 - TABLET-VERIFIED 17:50 (verify.sh PASS run 2; run 1 failed only on a checks.json encoding slip, see below)

Base: v3.23.0 (on the tablet). Feature, minor (the F24 line is new). Protocol lane (preload's settings write goes). Batch F23-F26.
- F23 copy: sentence case on every title, button and label (Shot settings, Bag stats, History display options and its 11 rows,
  Dose / yield source, Source mode, Shot data, Recalculate from history, Calculation details, Latest calculation, Detected
  fields, Recent shot history, Calibration curve); a bag reads "Bean · Roaster · Profile" (was an em dash before the profile);
  Advanced's subtitle "Grind Advisor 3.24.0  ·  tuning and tools"; "Reading…" / "Working…" / "Reading the shot database…"
  from one `_char ellipsis` helper (also `_fit_text`); Why? "Medium (40%)" (was "40% (medium)"); ": " for a state and its
  reason ("New bag: pull a shot…", "Failed: see the app log", Diagnostics' "(stale: …)"); en-dash ranges in Diagnostics; the
  trace's " | " is a middle dot and its "->" the arrow, as in the toast; no shouting ("SDB resync failed", "out of the grinder
  range"). Help names the new labels.
- F24: under Confidence, below High only, one caption line from facts GA computes for the latest shot's bag: out of reach ->
  "28 s is out of reach by grind: change dose or yield."; fewer than GA_FIT_MIN_SHOTS 4 eligible shots (Bag stats' own minimum,
  now one constant) -> "Pull N more shots on this bag for a steadier fit."; else, another bag loaded, or no bag: nothing. The
  Recommendation card grows one caption line (conf_step_h 40); the right column still ends above the left.
- F26: preload no longer calls `plugins save_settings`; the first real change saves every default with it.
- Verify run 1 failed only because the checks.json was re-saved with a raw middle dot that checks.py reads in the Windows
  code page; the file is ASCII again (· escapes). Screens checked on run 2.
- Tests: pass_3.24.0_offline.tcl (v3.23.0 fails 31); updated 3.16.8, 3.17.3, 3.17.4, 3.18.2, 3.19.1, 3.20.0, 3.21.0, 3.23.0.

**Safety status:** no new write; files written unchanged (settings.tdb now only on a real change). SELECT only.

## v3.23.0 (full-size text, shared status colours, dates and counts, F8 + F21) - 2026-10-02 - TABLET-VERIFIED 2026-10-02 08:36 (verify.sh PASS run 1, run by Claude; main, History Options, Help, History, Bag Stats, glass popup screenshots checked)

Base: v3.22.0 (on the tablet). Feature, minor. Protocol lane (layout init, a new page-note colour state). Batch F8 + F21.
- F8: page fonts scale from `dui cget screen_size_height` (800; coordinates use it too), never `winfo screenheight`
  (736: every page font at 92%); "" / missing / non-number -> 800. Title 37->40, body 17->19, button 18->20, icon 24->26.
  _pgeom's last resort is the same source (else 1340x800). Overlays were already at 1.0: unchanged.
- F21 colours: one `_status_roles` table (ok #2FD3A4/#086750, warn #E8B34C/#7a4b00, danger #ff8a80/#962219, info
  #8ab4ff/#2753bb) read by _apply_palette and all four `_colors` families; good -> ok, the Curve's green accent -> info;
  value_blue and the gauge fill = info (light gauge 2.85 -> 5.53:1). A failed Recalculate paints its note danger.
- F21 dates: shared _fmt_when / _fmt_day / _fmt_time / _fmt_ago (Lumen 12/24 h + dmy/mdy, else enable_ampm) replace
  _format_clock and _bag_date_short; History l2 + a "4 days ago" column (ends on one column, `_draw_card_page`);
  Bag Stats ranges date-only with an en dash; Calculation Details trace.
- F21 counts: _plural / _range_count / _page_count: "1-5 of 25 shots" (en dash), "No bags", "Page 1 of 3", "1 outlier".
- Owner rules: 0 literal non-ASCII lines (was 14); no `expr ?:` picks text (24 text sites + 11 colour/font/key
  picks -> if; numeric ternaries stay); bare catches in _apply_palette / _theme_button_face -> info exists.
- Tests: pass_3.23.0_offline.tcl 71 PASS (v3.22.0 fails 24; mutations caught); updated 3.17.4, 3.19.0/.1, 3.20.0, 3.21.0.

**Safety status:** no new write; files written unchanged. SELECT only.

## v3.22.0 (buttons react to your finger; one primary, F9 + F10) - 2026-10-02 - TABLET-VERIFIED 2026-10-02 06:24 (verify.sh PASS run 1, run by Claude; main page screenshot checked)

Base: v3.21.0 (on the tablet). Feature, minor. Protocol lane (every button's command path). Batch e.
- F9: every labelled dui button (47 incl. steppers and pagers) is created with -command
  [list _tap $page $tag <cmd>]: the face (<tag>-btn, page-scoped) takes the role's press tone, is
  painted at once (update idletasks), the 120 ms restore is armed BEFORE the command runs, and the
  restore repaints through `_paint_btn` from the palette and role at restore time (a tap that switches
  the theme restores in the new one). No core -pressfill (creation-fill restore, canvas-global tags).
  The 11 History Display Options rows (invisible tap rects) are not wrapped; their glyph flips.
- Overlays: the shape carries ${tag}_face; touch-down tints it (btnpress in all four `_colors`
  families), release restores it and runs the action as before; a 2 s safety restore covers a touch
  Android cancels. Tones keep labels >= 7.7:1 pressed (glass) / >= 5.35:1 (pages).
- F10: "Show next grind" is the one primary (ga_btn_primary, MaintenanceTracker's green #0a7a5f with a
  white label, pressed #075c48). No danger role: GA deletes nothing. `_retheme_all` paints by role.
- Review (9 agents, one round): the dui path clean; 1 confirmed (low) -- an opaque overlay button
  kept its resting 2 px outline while pressed; the outline now takes the tone where it matches the
  fill (glass keeps its border).
- Tests: pass_3.22.0_offline.tcl 32 PASS (v3.21.0 fails 12; 10 mutations each caught); pass_3.17.3 and
  pass_3.21.0 compare the command _tap wraps.

**Safety status:** no new write; files written unchanged. SELECT only.

## v3.21.0 (Help in plain words, one tap from the main page, F17) - 2026-10-02 - TABLET-VERIFIED 2026-10-02 05:20 (verify.sh PASS run 1; Help, main page, Advanced, Bag Stats screenshots checked)

Base: v3.20.0 (on the tablet). Feature, minor. Protocol lane (navigation: Help's parent changes). Batch f.
- Help: three sections, one per page, the section name as the card title ("What it does", "Daily use",
  "If something looks wrong"); paragraphs wrapped at <= 90 characters (`_wrap_text`, was 130-160); no
  rungs, damping, decay or formulas (README + Why? / Calculation Details keep them; README gains the
  reason-line names). A section that outgrows the card continues as "<title> (2)". Page title "Help".
- Main page: Help button in the bottom bar, one slot an md gap left of Advanced (tag ga_help, unique;
  rethemed). Help's Back = `_exit_subpage` (one load of the main page, Advanced's proven Back).
- Advanced Inspect: Help / Guide removed (one parent); Bag Stats takes its slot under Diagnostics.
- Polish from the 3.20.0 screenshot: Bag Stats dates end on one column (`datebw`, the page's widest
  right block via the new shared `_card_block` / `_card_maxbw`).
- Review (12 agents; navigation clean): 4 copy fixes -- Help now says to enter the grind in the app too
  (GA learns from the saved grind), that grinds read lower = finer (no false "learns the direction"),
  that bean, roaster, roast date and profile make a bag, and that shots without grind / dose / yield are
  skipped; README's reason-line list is complete.
- Tests: pass_3.21.0_offline.tcl (v3.20.0 fails 15; 9 mutations each caught); pass_3.17.2 (Help Back to
  the main page; FAILURE via Diagnostics), pass_3.17.3 (eleven Advanced buttons, Inspect three).

**Safety status:** no new write; files written unchanged. SELECT only.

## v3.20.0 (History / Bag Stats cards lead with the number, F16) - 2026-10-02 - TABLET-VERIFIED 2026-10-02 04:41 (verify.sh PASS run 1; History, Bag Stats, options screenshots checked)

Base: v3.19.1. Feature, minor. Protocol lane (a new persisted setting). Design review F16, batch f.
- One card renderer `_draw_card` for both lists: the number LARGE on the right (a word at primary size),
  its caption under it; left lines l1 bold / l2 body / l3 caption stacked with no hole, cut with an
  ellipsis an xl gap short of it; amber warnings are budgeted first (max 60% of the row).
- History: "5.2" / "finer by 0.5"; "Grind 5.7 . 15.5 s (12.5 s fast)" from the time the engine judged
  ("yield-adjusted" when it was), "on target" = the shared GA_ON_TARGET_TOL 2 s that Bag Stats counts;
  date and recipe; bag name, "shot 5 on this bag", "medium confidence"; channeling + out-of-reach in amber.
- Bag Stats: ideal / "ideal grind", or "Out of reach" (amber) / "trend ideal -4.0", or "No ideal yet"
  (muted) / the reason; bag name + dates; shots to target + count; slope, drift, fit. Estimate card "~4.8".
- History Display Options: "Bag Name" (history_show_bag_name, default on), the Shot card's 4th row. Both
  lists use the 1.0 page type scale (`_pfonts H 1.0`; at popup scale 1.5 the lines stacked).
- Reviews: 20 agents (6 confirmed: no `expr ?:` on caption text, "0715" drew as 461; verdict vs move;
  the 2 s window; no time in the caption; "Start ~5.0"; PROJECT_STATE) and 15 on the fixes (8: Bag Stats
  judges the same time, verdict at the printed 0.1 s, "shot 1" said once, a warning takes a free row
  or a short form, confidence read only when shown, comments, checklist).
- Tests: pass_3.20.0_offline.tcl 181 PASS (v3.19.1 fails 76; 16 mutations each caught); pass_3.18.2
  reads dict cards; pass_3.17.1 knows eleven settings.

**Safety status:** no new write; files written unchanged (settings gain one display key). SELECT only.

## v3.19.1 (plain-voice review fixes) - 2026-10-02 - TABLET-VERIFIED 2026-10-02 02:57 (verify.sh PASS run 1, owner from Git Bash; popup glass + opaque, Why? checked)

Base: v3.19.0 (archived, never on the tablet). Bugfix, protocol lane. 27-agent review, every finding
checked by a skeptic.
- The composed "finer by 0.5 . (dot) medium confidence" line gets a 3 px seam: Tk pads each text bbox
  1 px a side, and verify.sh's overlay overlap rule (no tolerance) would have failed both popups.
- Grinds keep ".0" (`_grind_fmt`: "3.5 -> 3.0" as the mock, "coarser by 1.0"); the count says "4 of 5
  shots" when an off-target shot was left out (the recipe line says "shot 5 on this bag"); Why?'s
  Confidence row uses the popup's word ("40% (medium)"); plain.short says "yield-adjusted" when the time
  was; channeling reads "Much faster than recent shots at this grind: check puck prep".
- load_last_recommendation words a saved pre-3.19 rec once (`plain`), so Lumen's tile is plain right
  after the upgrade. Tk fallback keeps the recipe line; the last-resort toast is plain; the gauge
  placeholder is "Reading..." (it wrapped); Help no longer says the popup shows the dose/yield source.
- Tests: pass_3.19.1_offline.tcl 120 PASS with checks.py's exact overlap rule (3.19.0 fails 25); it
  supersedes the 3.19.0 file. Checks: no data-bound "Confidence" on Why?, the glass popup opened with
  ga_latest on page off plus a ga_last card that asserts only OK / History.

**Safety status:** no new write; files written unchanged. SELECT only.

## v3.19.0 (plain words up front, F15) - 2026-10-02

Base: v3.18.2. Feature, minor. Protocol lane (new rec key Lumen reads). Owner 2026-10-02 (batch f): "Plain,
tile too", "Both popups"; mock "Next grind / 3.5 -> 3.0 / finer by 0.5 . low confidence, 2 shots / 22.1 s
against a 28 s target / [Why?]".
- Popup (glass and opaque): title "Next grind" (was the check-mark "Shot Saved"), NEUTRAL hero (green read
  as "all good"), "finer by 0.5 . (dot) medium confidence, 4 shots" under it (dot = status colour), one plain
  time line ("yield-adjusted" when normalization moved it 0.5 s+), warnings in amber with a warning sign (the
  3.18 out-of-reach sentence lands here), a recipe caption (16 px floor). The 5-row grid, the technical reason
  and "Calibration: N% - Band" left; Why? keeps the reason and gains a "Confidence" row with the score.
- New `_plain_words` -> rec key `plain` {move conf band time_line reach warning short}, set in _decorate_rec
  (saved rec, per-bag recs): Lumen's tile reads `short`. `reason`, method literals, confidence_band unchanged.
- `_colors` gains warn / good in all four palettes (light amber #7a4b00: Lumen's #B4761A is 3.8:1 on white).
- Hero and move via _fmt_num (a 0.25 step showed 3.25 as "3.2"). Tk fallback dialog: same words, neutral.
- Main page: "Show next grind", gauge "Confidence" reading Low / Medium / High / Very high ("Too few shots");
  Help matches. pass_3.17.4_offline's gauge check accepts the new word.
- Tests: pass_3.19.0_offline.tcl 105 PASS (real popup on Tk: opaque dark/light, glass dark/light, scales
  0.8-1.5, both warnings; v3.18.2 fails 11); all earlier tests PASS. Non-ASCII lines still 18.

**Safety status:** no new write; files written unchanged (last_recommendation.tdb now also holds `plain`).

## v3.18.2 (second review: Bag Stats grind gate) - 2026-10-02 - TABLET-VERIFIED 2026-10-02 02:07 (verify.sh PASS run 1; live Bam Bam: Why? reach row, Bag Stats, Calculation Details)

Base: v3.18.1 (archived, never on the tablet). Bugfix, protocol lane (starting_estimate input).
- Bag Stats applies GA_REACH_MIN_GRINDS too: 4 shots at 2 grinds passed its trust gate and read "Out of
  reach by grind (trend ideal -15.5)" while Why? said "not assessed". Such a trend is now
  `reach_unassessed`: the card says "Fit not reliable (fewer than 3 different grinds)" (never the clamped
  "Ideal 0.0"), and starting_estimate skips it like an out-of-reach bag.
- Tests: pass_3.18.2_offline.tcl 59 PASS (v3.18.1 fails 2); supersedes the 3.18.0 / 3.18.1 files.

**Safety status:** no new write; files written unchanged. SELECT only.

## v3.18.1 (out-of-reach review fixes) - 2026-10-02

Base: v3.18.0 (archived, never on the tablet). Bugfix, protocol lane. 21-agent review, every finding
checked by a skeptic; all real ones fixed here.
- `reach` gains two gates (`_reach {fc shots gmin gmax}`, shared `_reach_miss`): out only when the line
  still misses the target by more than GA_REACH_TOL 2.0 s at the range end (an ideal of -0.2 said "change
  dose or yield" while `next` was 0.0), and only with GA_REACH_MIN_GRINDS 3 different grinds (3 shots at 2
  grinds are pair evidence). New key `assessed`. Bam Bam still flags (7.6 / 10.3 s short); backtest unchanged.
- Bag Stats: same test and tolerance on its own Theil-Sen trend, labelled "trend ideal"; a trend with R2
  below 0.30 says "Fit not reliable (times not tracking grind)". The "same rule" comment and README fixed.
- Why?: the row reads "change dose or yield (ideal X)" (the advice was clipped from popup_font_scale 1.25);
  overflow past the H-40 cap now comes out of the row pitch, not the gap above Back / OK (scale 1.4+).
- Calculation Details: "at the grinder's end ... within 2s" / "not assessed (...)" lines;
  `_paginate_text` never starts a page with a blank line.
- Tests: pass_3.18.1_offline.tcl 54 PASS (v3.18.0 fails 15); it supersedes pass_3.18.0_offline.tcl.

**Safety status:** no new write; files written unchanged (last_recommendation.tdb, settings). SELECT only.

## v3.18.0 (say when grind cannot reach the target) - 2026-10-02

Base: v3.17.4. Protocol lane (changes what the recommendation reports); queued 2026-10-01 by the
owner ("yes, add that as a GrindAdvisor pass"), built in design review batch f ("go with batch f").
- The rec gains `reach` {out g_target limit t_at_limit}, built in `_forecast_rec` from the
  regression rung only: out when the unclamped ideal (target - b) / m lies outside grinder
  min / max. first_shot, two_shot and both fallbacks never flag. Method literals, `reason` and
  `next` unchanged (Lumen parses them); a saved pre-3.18 rec reads as not out (`_reach_out`).
- No steps constant: the read-only backtest (new tools/backtest_reach.py, 2026-10-02 copy of
  shots.db) flags only Bam Bam's two positions out of 93 with the range rule; any "N steps finer
  than tried" threshold below 6.5 also flagged early n=3 fits that converged later.
- Why? adds a "Grind reach" row when out; Calculation Details a "Grind reach" line (inside / OUT
  with the fit's time at the range end); Bag Stats says "Out of reach by grind (ideal X)" instead
  of the clamped "Ideal 0.0" (new `ideal_raw`, `reach_out`); starting_estimate skips such bags
  (3.17.4 seeded a new Lykke bag at 0.0 from Bam Bam). The popup line and the tile come in F15.
- Offline: pass_3.18.0_offline.tcl 33 PASS (v3.17.4 fails 10; real Why? rendered on Tk);
  3.16.8-3.17.4 offline and check_guards still PASS. Non-ASCII lines still 18.

**Safety status:** no new write. Files written are unchanged (last_recommendation.tdb now also
holds `reach`; settings). SQL is SELECT only; the backtest opens a COPY with mode=ro&immutable=1.

## v3.17.4 (pages never show the last visit, F22) - 2026-10-01 - TABLET-VERIFIED 2026-10-01 (verify.sh PASS)

Base: v3.17.3. Protocol lane (page hooks), design review F22; owner 2026-10-01: "go with batch d
next", "Placeholder, then fill".
- dui page load runs a page's `load` synchronously BEFORE the page appears and `show` after idle,
  once the last visit is already painted (dui.tcl ~6448, ~6700). Six pages get a `load` through
  `_page_load` (skips until setup, logs any error with msg -ERROR, ALWAYS returns 1 -- a 0 would
  cancel the open): main page (values; the SDB gauge parked on "Reading shots..."), Advanced
  (note + values, also on every Back), Help (page 1), Dose / Yield Source (mode + bounds),
  Diagnostics and Calculation Details ("Reading the shot database..."). No -state in load.
- Every one of those shows is guarded by `_page_is_current` (MaintenanceTracker's, verbatim); the
  main page captures its return page first. SDB is still read once per arrival, in show.
- Multi-lens review (real dui on a Tk canvas: the first painted frame is load's content on every
  page; no defect). Polish taken: stepper ends and pager ends are written with -initial 1 in load
  (`_stepper_refresh`, `_pager_initial`), so the first frame is greyed right too.
- Offline: pass_3.17.4_offline.tcl 21 PASS (v3.17.3 fails 6); the 3.17.0 and 3.16.8 tests now make
  the page current before calling show (as dui does). All GA tests and check_guards PASS.
- Safety status: unchanged -- no new write; SDB still read-only apart from the v3.9.0 Recalculate.

## v3.17.3 (Advanced grouped by purpose, F18) - 2026-10-01 - TABLET-VERIFIED 2026-10-01 (verify.sh PASS)

Base: v3.17.2. Polish lane (layout only: same buttons, tags and commands), design review F18;
owner 2026-10-01: "go with batch c next".
- The six-button full-width Tools card is gone. Left: **Settings** (popup delay and font scale
  steppers, then Dose / Yield Source and History Display Options, full card width). Right:
  **Shot Data** (Recalculate, unchanged) and under it **Inspect**, a 2x2 grid of Diagnostics,
  Calculation Details, Help / Guide and Bag Stats.
- Shot Data keeps its natural height again (3.17.0 stretched it level with the stepper card).
  The card tags (sec_ptun, sec_data, sec_tools) are kept, so the light/dark retheme is unchanged.
- Offline: pass_3.17.3_offline.tcl (v3.17.2 fails the grouping checks); the 3.17.0 test's
  Advanced layout check now asserts the invariant (no card overlap, clear of the bar).
- Safety status: unchanged -- writes only its own settings and last_recommendation.tdb; SDB
  is still read-only apart from the v3.9.0 Recalculate resync.

## v3.17.2 (Back goes back one page, F13) - 2026-10-01 - TABLET-VERIFIED 2026-10-01 (verify.sh PASS)

Base: v3.17.1. Protocol lane (navigation), design review F13; owner 2026-10-01: "go with batch
c next".
- Bug: the five Tools pages' Done jumped to the main page, two levels up in one `dui page load`.
  The core removes only one stacked level per load (`dict unset` with two keys, dui.tcl ~6470),
  so page_stack kept Advanced and the tool page; a later close_dialog fallback from the main
  page landed in Advanced instead of leaving.
- Now: the Tools pages' button reads Back and goes to Advanced (`_back_to_advanced`, a logged
  one-level `dui page load`, close_dialog fallback logged too); Advanced reads Back and goes to
  the main page (`_exit_subpage`, one level); the main page keeps Done (unchanged). Titles
  already met F13 (40 px + one-line subtitle on all seven pages). Saves on Back unchanged.
- Offline: pass_3.17.2_offline.tcl 6 PASS (v3.17.1 fails 3); the 3.17.1, 3.17.0 and 3.16.8
  tests, check_guards and the overlay harness PASS.
- Safety status: unchanged -- writes only its own settings and last_recommendation.tdb; SDB
  is still read-only apart from the v3.9.0 Recalculate resync.

## v3.17.1 (History Display Options as full-row toggles, F19) - 2026-09-30 - TABLET-VERIFIED 2026-09-30 (verify.sh PASS)

Base: v3.17.0. Polish lane (same ten settings, same save on tap), design review F19.
- The ten 20 px dcheckboxes (box and label separate targets, no cards) are three cards in one
  row -- Grind, Dose and yield, Shot -- of 60 px rows: label left, a Font Awesome square /
  square-check glyph right (value blue on, muted off; On / Off text without the icon font), and
  one invisible core dbutton over the whole row (MaintenanceTracker's card-tap mechanism, no
  press fill). The page's `render` paints the glyphs on show, on each tap and in `_retheme_all`.
- No "Bag name" option: it belongs to F16, not in this batch. `col2_x` removed (unused).
- Offline: pass_3.17.1_offline.tcl 18 PASS (v3.17.0 fails 9); the 3.17.0 test still PASS.
- Safety status: unchanged -- writes only its own settings (the same ten keys) and
  last_recommendation.tdb; SDB is still read-only apart from the v3.9.0 Recalculate resync.

## v3.17.0 (every number setting is a stepper, F5) - 2026-09-30 - TABLET-VERIFIED 2026-09-30 (verify.sh PASS)

Base: v3.16.8. Protocol lane (settings persistence), design review F5. Owner 2026-09-30: "go
with the touch batch next", steppers for all nine numbers (not typed entries for the rare six).
- The nine typed entries (target time, grinder min/max; popup delay and font scale; dose and
  ratio bounds) are [-] value [+] steppers: 60 px ga_btn buttons (MaintenanceTracker's threshold
  stepper with one step size), value in value blue on an outlined plate, steps and wide ranges
  in `num_spec`. The end that can do nothing is disabled via dui's enable_or_disable (a late show
  hook cannot un-hide it), a pair keeps one step apart while in order (equal included), quick
  taps go x5 / x10 (Lumen's `_accel_step`, 350 ms). No keyboard left.
- `_num_value` reads stored text: "28,5" -> 28.5 (was silently 28), junk, NaN or "08" -> the
  default, out of range -> clamped; sensible old values (grinder 0.5, 65 s, 32 g) do not move.
  apply_defaults stores the canonical text and logs any value it changes; `after` and the popup
  fonts read through it, so a blank delay no longer stops the popup (2026-09-17 item).
- Settings: History | Bag Stats share the Actions card's second row, making room for the rows.
- Review (independent, before the push): equal pairs, the late show hook, narrow ranges, "1,500"
  ms and the invisible light plate fixed. Offline: pass_3.17.0_offline.tcl 44 PASS (v3.16.8
  fails 15); check_guards, overlay harness, the F4 test and SHE's check_refresh PASS.
- Safety status: writes only its own settings (numbers now stored canonical) and
  last_recommendation.tdb; SDB is still read-only apart from the v3.9.0 Recalculate resync.

## v3.16.8 (Recalculate runs one sync at a time, F4) - 2026-09-30 - TABLET-VERIFIED 2026-09-30 (verify.sh PASS)

Base: v3.16.7. Protocol lane (guards the one indirect database-write path), design review F4.
Bug: SDB::populate yields with `update` every ten files and never checks its own busy flag, so a
second tap on Recalculate from History (or ShotHistoryEditor's refresh after an edit) started a
second populate on top of the first, which then resumed from a stale list of the database rows.
- `_sdb_busy`: busy only while SDB's `updating_db` is 1 AND an SDB populate / create / upgrade is
  on the call stack (`info frame`; a mid-sync tap runs inside populate's `update`). SDB leaves the
  flag at 1 when a populate fails, so the flag alone (SDB's own Resync rule, "Database busy. Try
  later") would lock Recalculate out for the session; a stale flag is logged and ignored, and the
  next successful run clears it (which frees SDB's own Resync as well).
- `refresh_from_history` returns a busy note naming Advanced > Recalculate from History, without
  syncing or recomputing; `recalculate` refuses with a note, ignores a tap during its own run
  (`recalc_running`, cleared first in `finally`), disables the button for the run and shows SDB's
  `progress_msg` through a variable trace removed at the end. Back on Advanced mid-run: still grey.
- Offline: pass_3.16.8_offline.tcl 26 PASS against a stub that fails like SDB (flag left at 1);
  v3.16.7 and a flag-only guard both FAIL it. check_guards, overlay harness, SHE check_refresh PASS.
- Write path (unchanged in what it writes): Advanced > Shot Data > Recalculate from History ->
  refresh_from_history -> ::plugins::SDB::populate "" "" 1 (SDB's public resync; SDB writes its
  own shots.db) -> save_last_recommendation (last_recommendation.tdb). Button press only, now at
  most one sync at a time. No other write exists; SDB is still read-only from GrindAdvisor.

## v3.16.7 (contrast pass: readable labels and captions) - 2026-09-30 - TABLET-VERIFIED 2026-09-30 (verify.sh PASS)

Base: v3.16.6. Polish lane, owner 2026-09-30 ("go with contrast first"): WCAG 2.1 at the tablet's
rendered sizes, same values as ShotHistoryEditor, MaintenanceTracker and BeanScanner.
- Light: button labels #2b2b2b on the periwinkle (were white, 1.7:1) -- pages through
  `_apply_palette` btn_label_fill and the ga_btn label aspect, overlays through `_colors` btntext;
  muted #595959 (was #666666, 4.0:1); value blue #2753bb (was #4e85f4, 3.4:1 in the entries).
  Dark: muted #9aa0ad (was #8d92a0, 3.9:1 on cards); labels stay white.
- `_retheme_all` repaints every button's `-lbl` too (theme toggle icon included).
- History Display Options checkboxes get text_hi / text_body at creation: the preload retheme runs
  before `dui setup_ui` creates them, so every restart showed the framework #7f879a label (2.5:1
  light) and a black box (1.4:1 dark).
- Glass palettes byte-identical. 16 failing text pairs -> 0; 221 procs compile; overlay harness,
  53-check wiring harness (26 fail on v3.16.6) and check_guards PASS.
- Safety status: unchanged -- SDB read-only SELECTs only; no write behavior added (the v3.9.0
  Recalculate button stays the one SDB resync); colours only.

## v3.16.6 (overlays on the shared plugin palette, one pager) - 2026-09-30 - TABLET-VERIFIED 2026-09-30 (verify.sh PASS)

Base: v3.16.5. Polish lane, owner 2026-09-30: History "has a different design, with a black
background" -- it should be the same dark as the other plugins.
- `_colors`: OPAQUE draws (History, Bag Stats, the popup opened from Settings, Curve/Why
  without glass) use the shared plugin page palette -- page #23252e, cards #32353f/#464b58,
  filled #4a5473 buttons with white labels, text #e8e9ee/#c2c5cf/#8d92a0 (popup_theme light =
  the page light palette). Was black #000000 + iOS greys. GLASS draws keep their v3.14
  palettes byte for byte (the Lumen glass popup is unchanged).
- History / Bag Stats get the GA page chrome (`_overlay_chrome`): 40 px title at y 28 +
  subtitle, Done bottom-left, and the cross-plugin pager bottom-right ("◀ Prev" / "Next ▶" on
  the Help page's exact pixels); the unavailable end is disabled (`_obutton` enabled 0 = grey,
  no binding). Card line 2 uses text_body like ShotHistoryEditor's cards.
- Help / Diagnostics / Calculation Details: Prev sits an sm gap from Next (was lg); the ends
  disable (`_pager_state`). Settings: theme toggle at y 11 ref, the MT/BS/SHE box (7 px up).
- Offline: 219 procs compile; overlay/pager/palette harness PASS (fails on v3.16.5);
  check_guards PASS.
- Safety: unchanged -- SDB read-only SELECTs only; nothing in history/, history_v2/ or SDB is
  written, moved, renamed or deleted.

## v3.16.5 (popup closes for the tank-empty page) - 2026-09-26

Base: v3.16.4. Owner bug, tablet screenshot 2026-09-26 12:52: the Shot Saved popup stayed
over the app's fill-water-tank page (glass card over the Lumen refill page, its Exit App / Ok
around it; the popup's grab holds the taps).

- `_flow_active` now also matches Refill (core state 17, which loads "tankempty",
  gui.tcl:63). The existing `::de1(state)` trace therefore closes the popup and cancels a
  pending auto-popup on Refill, and `run` opens no auto-popup while the tank is empty.
- `_nav_page_change` (leave trace on page_display_change) closes a popup still up when the
  page that loaded is `tankempty` or Lumen's `refill` (new `_on_refill_page`).
- passes/GrindAdvisor/pass_3.16.5_offline.tcl: 18 checks, 8 fail on v3.16.4.

**Safety status: read-only, unchanged. No write behavior exists in this version beyond the
v3.9.0 Recalculate button (SDB's own resync). Popup close path only.**

## v3.16.4 (only espresso counts: beverage-type whitelist) - 2026-09-25

Base: v3.16.3.

- The validity gate rejected non-espresso rows only by keyword (rinse, flush, clean, water,
  steam, ...). The core's other beverage types (pourover, tea, tea_portafilter, manual) carry
  none of them, so a "Pour Over 15g" or tea row with grind/dose/yield passed as espresso into
  the popup, history, calibration and recommendations. Found by the 2026-09-17 review.
- New `_bev_type_is_espresso`: a SET beverage type must be `espresso` (case/space-insensitive);
  a blank one is still accepted (older untagged shots, as DYE does). `_row_is_valid_espresso`
  applies it beside the keyword reject, which stays. No bev_type column => unchanged.
- tools/check_guards.tcl: 10 new assertions through the real gate; the 4 non-espresso cases
  fail on v3.16.3 and pass here.

**Safety status: read-only, unchanged. No write behavior exists in this version beyond the
v3.9.0 Recalculate button (SDB's own resync). Filter only.**

## v3.16.3 (popup timer vs Visualizer upload race) - 2026-09-17

Base: v3.16.2.

- With visualizer_upload enabled, SDB inserts a shot on the LEAVE of
  `::plugins::visualizer_upload::uploadShotData` (SDB.tcl:107-109), not in its own listener. The
  upload is a synchronous http::geturl that keeps the event loop running, so a slow or failing
  upload (retries, up to ~27 s) outlasted after_flow_complete (+5 s) plus popup_delay_ms; `run`
  read the previous id, returned without marking, and the espresso popup surfaced after the NEXT
  flow event (flush / steam / rinse). Found by the 2026-09-17 review.
- New `_install_upload_trace` (own `upload_traced` guard, called beside `_install_nav_watch`) adds
  a leave trace on that proc; `_upload_trace` calls `_schedule_run any`. The handler only schedules
  an `after`, so SDB's synchronous insert is always done before the timer fires. No upload proc =>
  no trace, no error. The after_flow_complete path is unchanged (covers the no-Visualizer install).
- Offline: 4 procs byte-compiled, trace install/idempotence/fire/no-proc asserted in tclsh.

**Safety status: read-only, unchanged. No write behavior exists in this version beyond the
v3.9.0 Recalculate button (SDB's own resync). Hook registration only.**

Files: GrindAdvisor.tcl, plugin.tcl, docs.

## v3.16.2 (History back to opaque - owner preference) - 2026-09-03 - TABLET-VERIFIED 2026-09-03 (dark theme: History renders the flat v3.15.x page again, popup->History->Done clean, no glass/fallback/error lines)

Base: v3.16.1.

- Review + DevBridge re-verification 2026-09-17: all 7 fpdialog pages pass (text, overlap, bounds),
  hook/start lines present, no Tcl errors; README version header corrected from v3.15.0 to v3.16.2.
  No code change, no version bump. Read-only status unchanged.
- Owner verdict on the v3.16.0 glass History: "doesn't have to be glass" - reverted.
  `_render_history_dialog` is the opaque v3.15.x draw again (popup_theme scrim + flat cards);
  the `_glass_dim` / `_glass_panel` helpers and the dim loading are removed (History was their
  only consumer; they live on in the v3.16.1 archive if ever wanted back).
- The popup, Curve and Why? keep their glass; the v3.16.1 draw-before-place flash fix stands.
- Offline: 175 procs byte-compiled; asserted History references no glass, Why?/Curve/popup
  still do, and the flash-fix ordering is intact.

**Safety status: read-only, unchanged. Presentation only.**

Files: GrindAdvisor.tcl, plugin.tcl, docs.

## v3.16.1 (glass draws before the canvas is placed - kills the black flash) - 2026-09-03 - TABLET-VERIFIED 2026-09-03 (dark theme: Why? glass card, History glass over dim art incl. Next re-render and Done, Curve->Back regression clean, no fallback or error lines; flash gone by construction, owner to confirm by eye)

Base: v3.16.0 (below; never shipped alone).

- Owner report on v3.15.0: Curve -> Back flashed a glitchy black square slightly larger than
  the popup for a frame. That square is the overlay canvas: placed at card+ring size while its
  background was still the bare scrim (black in the dark material), before the art was drawn.
- `_glass_present` now draws the ring, card and border FIRST and places the canvas LAST; the
  popup/Curve/Why? dialogs leave the canvas unplaced in glass mode until then (opaque keeps the
  immediate full-screen place); History places only after its dim base layer exists.
- Offline: 177 procs byte-compiled; ordering asserted (place after border / after dim) in all
  four overlays.

**Safety status: read-only, unchanged. Draw-order only.**

Files: GrindAdvisor.tcl, plugin.tcl, docs.

## v3.16.0 (Why? and History go glass - every overlay now) - 2026-09-03 - shipped inside v3.16.1

Base: v3.15.0.

- Why? card: the exact popup/Curve path (`_glass_setup`, draw-scoped `_colors_override`,
  shared `_present_card`; opaque v3.13.x card on any failure).
- History keeps its full-screen page layout, so its glass is different: the skin's baked DIM
  art (the modal scrim, unconsumed until now - new lazy `_glass_dim` loader, strict size check)
  as the base layer, each shot card cut from the slab by new `_glass_panel` (corner rounding
  and double-radius border copied verbatim from `_glass_present`); per-card and whole-draw
  opaque fallbacks.
- All four overlays (popup, Curve, Why?, History) now glass; opaque fallbacks follow popup_theme.
- Offline: 177 procs byte-compiled clean; body assertions for both dialogs' glass wiring.

**Safety status: read-only, unchanged. Presentation only.**

Files: GrindAdvisor.tcl, plugin.tcl, docs.

## v3.15.0 (the Calibration Curve goes glass) - 2026-09-03 - TABLET-VERIFIED 2026-09-03 (dark theme, Lumen 0.41.0: tile->Curve->OK and popup->Curve->Back->OK, glass both times, no fallback or errors in the log)

Base: v3.14.5.

- `_show_curve_dialog` now runs the exact glass-or-opaque path the after-shot popup proved in
  v3.14.x: `_glass_setup`, the draw-scoped `_colors_override` (so `_obutton` and the plot wear
  the material's palette), and the shared `_present_card` call site (card + 24px art ring,
  Tk grab, opaque v3.13.x card on ANY glass failure). No new mechanism, no layout change.
- Why?/History overlays intentionally stay opaque; comments updated to say so.
- Offline harness: sourced + all 175 procs byte-compiled clean; curve body asserted to use
  `_glass_setup`/`_present_card` and to have dropped its own `_opoly` panel.

**Safety status: read-only, unchanged. Presentation only; no write behavior exists beyond the
v3.9.0 button-gated SDB resync.**

Files: GrindAdvisor.tcl, plugin.tcl, docs.

## v3.14.5 (the glass draw's palette reaches the buttons too) - 2026-09-01 - TABLET-VERIFIED 2026-09-01 (closes the glass-popup feature: both themes, grab modality, live page around the card, seam-free ring)

Base: v3.14.4.

- Owner's light-theme screenshot: the light material card rendered DARK buttons, because
  `_obutton` fetches its own colors and got the popup_theme palette.
- The theme override is now a draw-scoped variable consulted by `_colors` itself:
  `_show_overlay_dialog` sets it for a glass draw and clears it on exit (`_close_dialog`
  clears it again), so every helper in that draw wears the material's palette while the
  Why?/Curve/History overlays keep following the Popup theme setting.
- Harness 98 checks.

**Safety status: read-only, unchanged. Palette plumbing only.**

Files: GrindAdvisor.tcl, plugin.tcl, docs.

## v3.14.4 (seam-free art ring: stop guessing edge colors) - 2026-09-01 - superseded by v3.14.5 before tablet sign-off

Base: v3.14.3.

- Owner zoomed screenshot: the card boundary still read as a hard cliff on ALL edges. Every
  approach so far guessed a boundary color; any guessed color mismatches the live page somewhere.
- Overlay now extends a 24px art ring beyond the card; its whole base layer is the skin's PLAIN
  page background (new required `bg` material key, Lumen 0.39.1) cropped at identical screen
  coordinates, so the canvas boundary lands on pixel-identical art and disappears.
- Corner-rect and sampled-bg guessing removed; a material without `bg` falls back to the opaque
  popup; margin clamps at screen edges; text coords shift via the single `_present_card` call site.
- Harness 93 checks (two crops, base-layer order, margin placement, no-guessed-colors assertion).

**Safety status: read-only, unchanged.**

Files: GrindAdvisor.tcl, plugin.tcl, docs.

## v3.14.3 (per-corner blending softens the card's lower edges) - 2026-09-01 - superseded by v3.14.4 before tablet sign-off

Base: v3.14.2.

- Owner review of v3.14.2 ("much better"): lower corners read as sharp dark notches, because the
  canvas background was sampled once from the slab's top-left.
- Each corner gets its own small rect under the card image, filled with the slab's pixel at that
  corner, so all four corners blend.
- Paired with a Lumen bake-recipe tune (dark tint 0.34->0.20, blur 20->16, brightness 1.22->1.28);
  asset change only.

**Safety status: read-only, unchanged. Four canvas rects.**

Files: GrindAdvisor.tcl, plugin.tcl, docs.

## v3.14.2 (place merges options: the card-only overlay was oversized) - 2026-09-01 - superseded by v3.14.3 before tablet sign-off

Base: v3.14.1.

- On the tablet everything right and below the card's top-left corner was black.
- Root cause: Tk `place` merges options across calls and sums `-width` with `-relwidth`; re-placing
  the full-screen overlay at the card rect left the rel options standing, so the canvas was
  screen+card sized at the card's position.
- `place forget` before each re-place, in both directions (card placement and the glass-failure
  full-screen restore). Two harness checks pin the forget-first ordering; 90 checks total.

**Safety status: read-only, unchanged. Two `place forget` calls.**

Files: GrindAdvisor.tcl, plugin.tcl, docs.

## v3.14.1 (glass popup shows the LIVE page around it) - 2026-09-01 - superseded by v3.14.2 before tablet sign-off

Base: v3.14.0.

- Owner report: the area around the glass card showed empty blocks. The full-screen scrim was the
  skin's baked art, which contains no live text/chart; nothing can photograph the live screen
  (checked core + AndroWish).
- The overlay now covers only the card; the real live page stays visible around it. Card itself
  unchanged (slab crop, transparent corners, double-radius border).
- Modality via Tk grab (owner's pick): released explicitly in `_close_dialog` (only our own grab),
  by widget destroy, and by `_nav_state_change`'s flow-start close; grab retried on the 200/600 ms
  raise ticks, degrades to non-modal if it never lands.
- Corners sit on a canvas bg sampled from the slab's corner pixel; the `dim` asset is no longer
  consumed (still contract-validated); any glass failure restores the full-screen opaque popup.
- Harness 88 checks.

**Safety status: read-only, unchanged. Display/input-shape only; no math, hooks or popup guarding touched.**

Files: GrindAdvisor.tcl, plugin.tcl, docs.

## v3.14.0 (frosted-glass popup on skins that provide the material) - 2026-09-01 - superseded by v3.14.1 before tablet sign-off

Base: v3.13.1.

- Owner request ("iOS 27 liquid glass"): when the skin offers a glass material, the after-shot
  popup renders as a frosted translucent card.
- Consumes `::lumen::glass_material` (Lumen 0.39.0): a pre-blurred full-screen slab cropped to the
  card rect (`photo copy -from`), corners rounded by transparent pixels, hairline border poly at
  double radius (the `-smooth 1` half-curvature lesson).
- Opaque fallback is the rule: no proc, `{}`, unreadable files, size mismatch or any error mid-draw
  renders the exact v3.13.x popup; one shared `_card_backdrop` call site per card.
- Glass text follows the material's theme via a `_colors` override; Why?/Curve/History stay opaque.
  Both cards (result and error/estimate) get glass. Photos tracked per draw and deleted on close.
- Harness 80 checks (gating, lifecycle, photo-leak, corner math, glass-vs-fallback).

**Safety status: read-only, unchanged. No write behavior exists beyond the v3.9.0 SDB resync button. Display-only.**

Files: GrindAdvisor.tcl, plugin.tcl, docs.

## v3.13.1 (a cleaning profile no longer blanks the recommendation) - 2026-08-31 - TABLET-VERIFIED 2026-08-31

Base: v3.13.0.

- Owner report: the "Cleaning/Forward Flush x5" profile made the skin's grind tile drop to "-".
  With segmentation on, `current_bag_key` composed bean + cleaning profile, a bag with no shots.
- `current_bag_key` now answers "" (identity indeterminate) when segmentation is on and the live
  `profile_title` matches the existing `_text_is_nonespresso` gate; consumers fall back to their
  fail-safes (saved rec stays on the tile, `starting_estimate` silent). Segmentation-off untouched.
- Known corner: Recalculate under a cleaning profile reports "no bean set, nothing to recompute".
- Harness 58 checks incl. the exact tablet profile string and a v3.12.0 repro.

**Safety status: read-only, unchanged. No write behavior exists beyond the v3.9.0 SDB resync button. One identity guard; no recommendation math touched.**

Files: GrindAdvisor.tcl, plugin.tcl, docs.

## v3.13.0 (new-bag starting estimate) - 2026-08-29 - TABLET-VERIFIED 2026-08-29

Base: v3.12.0.

- Owner-decision reversal, recorded: reverses the 2026-08-15 "reset only, never seed a guessed
  grind" decision (owner, v3.13.0 pass spec). The v3.7.0 bag-key reset itself stays.
- New public `starting_estimate`: display-only starting grind for a bag with NO shots, from bags
  whose Bag Stats Theil-Sen fit converged (v3.5.0 trust gate) on the same profile. Ladder:
  same_coffee -> same_roaster (median) -> same_profile (median of 6 most recent bags) -> {}.
  Median, rounded to increment, clamped.
- Not evidence: never enters the regression, n, slope or Calibration Accuracy. Only callers are
  `show_last_recommendation` ("Start ~X (est. from N bags)", ok-0 card, never saved) and
  `show_bag_stats` (leading source card, excluded from the bag counter). Help paragraph added.
- Plumbing: `_bag_cards_data` split into `_bag_data` + renderer (byte-identical cards vs v3.12.0);
  `current_bag_key` split into `_current_bag_values`/`_current_profile`.
  `recommendation_for_current_bag` still returns {} for a shotless bag (Lumen tile: later pass).
- Harness verify_ga_v3130.tcl: 47 checks incl. nothing-new sweeps for SQL writes and file writes.

**Safety status: read-only, unchanged. No write behavior exists beyond the v3.9.0 SDB resync button; the estimate path issues only the existing Bag Stats SELECTs.**

Files: GrindAdvisor.tcl, plugin.tcl, docs.

## v3.12.0 (page dark mode) - 2026-08-28

Base: v3.11.1.

- Sun/moon button top-right of the settings page switches all seven dui pages between a light and
  a dark palette instantly; the choice persists across restarts. Separate from Popup theme, which
  keeps governing the after-shot popup and the History/Bag Stats overlays.
- Every page color moved into one `_apply_palette` proc (harness enforces no palette literal
  elsewhere; the popup's independent `_colors` dict excluded). `_retheme_all` repaints backgrounds,
  section cards, texts, the nine entries, the ten checkboxes, the gauge and every button face.
  A restart in dark runs one retheme pass after page creation.
- Harness verify_ga_v3120.tcl, 75 checks. Tablet-verified 2026-08-29.

**Safety status: read-only, unchanged. The one new persisted value is `theme` (light | dark) in the plugin's own settings, saved on each explicit toggle tap.**

Files: GrindAdvisor.tcl, plugin.tcl, docs.

## v3.11.1 (normalization only trusts plausible actuals) - 2026-08-24

Base: v3.11.0.

- Caught live during v3.11.0 verification: recommendation 5.5 -> 23.7. `_norm_time` normalized by
  a 13.9g actual yield the engine's own yield-source logic had rejected ("out of ratio 0.7"),
  inflating a 50.1s shot to 137.0s; the n=1 rung, newly on normalized time, made that the answer.
  The regression rung carried the same exposure since normalization existed, merely diluted.
- `_norm_time` now gates actuals through the same plausibility bounds as `_resolve_dose` /
  `_resolve_yield` (dose within dose_min..dose_max, yield ratio within ratio_min..ratio_max);
  a rejected actual contributes nothing and the shot falls back to raw time. Independent of
  `dose_yield_mode`.
- check_guards.tcl pins both incident rows, absurd ratio, zero weigh, out-of-range dose, and the
  end-to-end case: the 50.1s/13.9g shot alone answers 9.2.
- Tablet-verified the same hour: Recalculate reports "SDB resynced, recomputed: 9.2".

**Safety status: read-only, unchanged. No write behavior exists beyond the v3.9.0 SDB resync button.**

Files: GrindAdvisor.tcl, tools/check_guards.tcl, plugin.tcl, docs.

## v3.11.0 (the 1- and 2-shot rungs use normalized time) - 2026-08-24

Base: v3.10.2.

- Owner-requested from a real shot: 9.6s on the clock but 22.2g of a 38g target; yield-corrected
  16.4s. Raw time recommended 5.5 -> 2.4; normalized error justifies 5.5 -> 3.6.
- `_ladder_small` consumes `t_norm` for the latest shot and the 2-shot slope. No behaviour change
  without scale data (`t_norm == t_raw`); all six historical bag cases answer byte-identically.
- The rec's `normalized` flag is set from the shots the rung consumed; the reason names the series
  ("First shot on normalized time 16.4s"); Why? gains a "Normalized time" row on ladder rungs.
- The Curve keys its y series on the rec's `normalized` flag, so a 3.10.x-saved rec still plots
  in the series that produced its number; axis caption follows.
- check_guards.tcl: tablet case (-> 3.6), no-scale identity (-> 2.4), both 2-shot flag paths.

**Safety status: read-only, unchanged. No write behavior was added; the one database write remains the SDB resync behind the Recalculate button (v3.9.0).**

Files: GrindAdvisor.tcl, tools/check_guards.tcl, plugin.tcl, docs.

## v3.10.2 (a rounded grind was not a clean decimal) - 2026-08-23

Base: v3.10.1.

- Tablet log after Recalculate: `recomputed: 2.4000000000000004`. `_round_grind` divides, rounds
  and multiplies back; at increment 0.1, 24 x 0.1 is the next double above 2.4.
- Not cosmetic: the value becomes `next` in the rec dict, so it was already in
  last_recommendation.tdb and in what Lumen and ShotHistoryEditor read; every display path formats
  numbers, so it surfaced only when SHE printed `refresh_from_history`'s raw summary.
- `_round_grind` snaps through a fixed-precision string (also collapses -0.0);
  `refresh_from_history`'s summary goes through `_fmt_num`. Fixed at the source, not the display.
- check_guards.tcl sweeps 0.0-50.0 at every real increment asserting on the PRINTED form, plus the
  tablet case 2.43 -> 2.4. The old code fails only at increment 0.1 (the one this tablet uses).
- No recommendation moved; all six bag cases byte-identical.

**Safety status: read-only, unchanged. No write behavior was added; the one database write remains the SDB resync behind the Recalculate button (v3.9.0).**

Files: GrindAdvisor.tcl, tools/check_guards.tcl, plugin.tcl, docs.

## v3.10.1 (the untrusted rung had no label) - 2026-08-23

Base: v3.10.0.

- Owner saw `regression_unt...` on the home screen: v3.10.0 added the `regression_untrusted` rung
  without a `_forecast_method_label` arm, and the `default` arm returned the key verbatim.
- New arm: "Regression not trusted (ladder)", same length as "Regression fallback (pairwise)" so it
  fits the Why? value column. The `default` arm now prettifies instead of leaking the key.
- check_guards.tcl proves every rung has a label by reading the `method` literals out of
  GrindAdvisor.tcl (no hand-written list); fails on the v3.10.0 proc.
- No engine change: every `eq "regression"` test is string equality, so the rung was already routed
  correctly. Lumen's own `grind_method` map has the same gap and needs its own skin pass.

**Safety status: read-only, unchanged. No write behavior was added; the one database write remains the SDB resync behind the Recalculate button (v3.9.0).**

Files: GrindAdvisor.tcl, tools/check_guards.tcl, plugin.tcl, docs.

## v3.10.0 (two guards on the regression) - 2026-08-19

Base: v3.9.0.

- Owner-reported: Sure Shot recommended 4.0 for a bag pulled 13 times at 7.5-8.2. Spreadsheet
  rebuild: m -0.621, b 30.49, R2 -0.054. `|m| >= GA_M_MIN` rejects a flat slope, not a meaningless one.
- `GA_R2_MIN` 0.30: below it the fit is discarded and the ladder answers, reason naming R2 and n.
  Measured, not chosen: working bags 0.42-0.80 (unchanged), broken bags 0.06 and -0.05 (blocked).
- `GA_EXTRAP_MARGIN` 0.5: `_limit_to_evidence` holds any answer to the grind range actually tried
  plus half a step, on both regression and ladder paths (a 2-shot slope at GA_SLOPE_MIN 0.1 could
  ask for a 25-step move). Reason says "held to the grind range actually tried".
- Not fixed: a noisy bag needs a deliberately large grind move the 0.5-damped engine never suggests.
- New tools/check_guards.tcl drives `_compute_forecast` with all six bags' real shot lists: guards
  fire on the bad two, change nothing on the good four. Fixtures generated from shots.db.

**Safety status: read-only, unchanged. Still nothing but SELECT; the one database write remains the SDB resync behind the Recalculate button (v3.9.0).**

Files: GrindAdvisor.tcl, tools/check_guards.tcl (new), plugin.tcl, docs.

## v3.9.0 (Recalculate from History, after editing a shot) - 2026-08-18

Base: v3.8.1. This entry keeps its full write-path description: it is the only version that
added a (indirect) database write capability.

**Safety status: this plugin still issues no SQL but SELECT and still opens the shot database
read-only. One thing changed and it must be stated plainly: the new button asks SDB to resync
itself, and SDB writes its own database when it does.** That is SDB's own public entry point (the
one behind its "Resync database to history" button) called with SDB's own arguments. It runs only
when you press the new button. Nothing else in Grind Advisor writes anywhere, and no history file
is touched by either plugin here.

### The problem

Owner-reported: editing a shot's grind in the Shot History Editor did not update the Grind
Advisor recommendation. SHE writes `history/<file>.shot` only; Grind Advisor reads SDB; four
things kept the old answer alive:

1. SDB had not re-read the file (it re-reads a `.shot` with a newer mtime, SDB.tcl:2060, but only
   when `populate` runs: on load if `sync_on_startup` is set, which is 0 on this tablet, or from
   SDB's own resync button).
2. `bag_rec_cache` memoizes per bag and is dropped only when a NEW shot lands.
3. `recommendation_for_current_bag` prefers `last_recommendation` while it matches the loaded bag.
4. `last_recommendation.tdb` reloads that saved answer at startup.

Any fix addressing fewer than all four would have looked like it worked and changed nothing.

### refresh_from_history (public) - the write path

1. `::plugins::SDB::populate "" "" 1` if SDB is loaded: SDB's own call, copied from its own
   settings page, guarded by `info procs` and `catch`. THIS is the step that makes SDB write its
   own database (a full history-folder rescan).
2. `invalidate_bag_rec_cache`.
3. Recompute through `recommendation_for_bag` (the compute path), not
   `recommendation_for_current_bag` (which would return the stale saved answer).
4. `save_last_recommendation` on the result, so `last_recommendation.tdb` holds the corrected
   figure and a restart cannot resurrect the old one (this is the plugin's own existing file
   write, unchanged in shape).

Returns and logs a summary ("SDB resynced, recomputed: 8.5").

### Where it lives

Advanced -> Shot Data -> Recalculate from History, a new card in the empty top-right quadrant
beside Popup Tuning; nothing else moved. A caption explains the button, shows the result after a
run, and resets on the next visit. Deliberately NOT automatic: step 1 rescans the whole history
folder and is the only thing in this plugin that causes a database write. Flagged to the owner
2026-08-18; deleting step 1 leaves a button that drops the caches and recomputes from whatever
SDB already holds.

### Verified

File parses; `refresh_from_history`, the page's `recalculate`/`_default_note`/`show` and the
Advanced `setup` byte-compile; card geometry from `_init_layout` tokens (208..600, 56px clear of
Tools at 656, right column on the content edge). Tablet-verified later (v3.11.1 session).

Files: GrindAdvisor.tcl, plugin.tcl, docs.

## v3.8.1 (fix: a keyless saved recommendation masked every per-bag answer) - 2026-08-15

Base: v3.8.0.

- Owner-reported: cycling bags still did not change the recommended grind.
  `recommendation_for_current_bag` returned the saved rec whenever `last_recommendation_is_current`
  said so, and that proc fails SAFE ("current") when identity is unknown; a pre-v3.7.0 saved rec
  has no `bag_key`, so it claimed to match every bag.
- The saved rec is now preferred only on a POSITIVE match (non-empty current key equal to the
  stored `bag_key`); otherwise the bag's own recommendation is computed. With no bean identity at
  all the saved rec remains the fallback rather than blanking.
- Regression test: a keyless saved rec must not mask the per-bag answer; cycling two bags changes
  the number.

**Safety status: read-only, unchanged.**

Files: GrindAdvisor.tcl, plugin.tcl, docs.

## v3.8.0 (per-bag recommendations) - NOT YET TABLET-VERIFIED, 2026-08-15

Base: v3.7.0.

- v3.7.0 could detect that the saved rec belonged to another bag, so the skin's tile blanked;
  a bag you switch back to has its own shots and regression, so blanking discarded a supported
  answer.
- `recommendation_for_bag {bag_key}` runs the existing engine at that bag's most recent shot
  (`_forecast_rec` already takes a position; `_bag_forecast_shots` already filters same-bag).
  Real values: Morgon 4.4, Pirates 8.9, Chelchele 7.3, JIVA Colombia 12.7 / 10.3, Saraya 8.2.
  Does not contradict "reset only": a bag with NO history still returns {}.
- `_decorate_rec {rec rows fields pos}` extracted from `analyze_latest_shot` so both paths decorate
  identically; harness asserts `analyze_latest_shot` == `_decorate_rec` at pos 0 (keep it).
- Memoized per bag key (skin tile evaluates every ~200 ms); invalidated wholesale in
  `save_last_recommendation`; only successful lookups cached.
- Verified offline; per-bag numbers cross-checked by an independent Python replication.

**Safety status: still read-only. No write behavior is added. SDB opened read-only, SELECT only; nothing in history/ or history_v2/ read, written, renamed or deleted; the only file written remains last_recommendation.tdb, unchanged in shape from v3.7.0.**

Files: GrindAdvisor.tcl, plugin.tcl, docs.

## v3.7.0 (profile-aware calibration; bag identity on the recommendation) - NOT YET TABLET-VERIFIED, 2026-08-15

Base: v3.6.3.

- Profile joins the calibration key: bean . roaster . origin . roast date . profile via a shared
  `_compose_bag_key`, gated by new setting `segment_by_profile` (default 1). A profile alone never
  forms a key. Evidence, honestly: replaying the real history gives 7 segments either way with
  identical ideals; the two JIVA "Origin Colombia" bags were already separate (roast_date differs)
  and are NOT evidence for this. With segmentation off the key is byte-identical to v3.6.3.
- Rec dict carries `bag_key`, `bag_label`, `profile` (identity/display only; no math reads them).
- Public procs for skins, neither opens the DB or touches the filesystem: `current_bag_key`
  (live `::settings` through the cached detected columns, asserted equal to the row-built key) and
  `last_recommendation_is_current` (fails SAFE = 1 when identity is unknown).
- `show_last_recommendation` refuses a stale rec and names its bag; owner decision 2026-08-15:
  reset only, never a seeded grind (reversed later in v3.13.0).
- Shot window 40 -> 200 via one `GA_FETCH_LIMIT` (measured 0.20 -> 0.34 ms on 1071 rows).
- Bag Stats labels via `_bag_label`; Diagnostics reports profile column, segmentation, keys, window.
- Harness byte-compiles 18 procs and checks all key equivalences and fail-safe paths.

**Safety status: still read-only. No write behavior is added. SDB read-only, SELECT only; never writes, moves, renames or deletes anything in history/, history_v2/ or SDB. The only file it writes remains its own last_recommendation.tdb, which gains three small identity fields (bag_key, bag_label, profile) and no new write path.**

Files: GrindAdvisor.tcl, plugin.tcl, docs.

## v3.6.3 (display-name consistency: "Grind Advisor" in all prose) - docs only, 2026-08-10

Base: v3.6.2.

- Owner request: the display name is always "Grind Advisor" (with a space) in prose, matching
  Bean Scanner / Shot History Editor. UI strings and `plugin.tcl`'s `name` already used it; this
  pass aligned README, CHANGELOG and PROJECT_STATE.
- Technical identifiers unchanged: folder, namespace, `GrindAdvisor_*` pages, filenames, log
  prefixes, GitHub repo name. No tablet verification needed.

**Safety status: no write behavior exists in this version. Docs-only pass; the only code change is the version string.**

Files: plugin.tcl, README.md, CHANGELOG.md, PROJECT_STATE.md.

## v3.6.2 (Dose/Yield page: Next button inset from the card border) - TABLET-VERIFIED 2026-08-09

Base: v3.6.1.

- Owner-reported: on Advanced -> Dose / Yield Source the "Next" button's right edge sat flush on
  the card border. Now `btn_x2 = rx - sec_pad`, the rule every other in-card button follows.
  Nothing else changed.

**Safety status: no write behavior exists in this version. One-geometry bugfix, display only.**

Files: GrindAdvisor.tcl, plugin.tcl, docs.

## v3.6.1 (theme hardening - self-painted page background, themed button style) - TABLET-VERIFIED 2026-08-09

Base: v3.6.0.

- Same fix class as ShotHistoryEditor v0.5.4: Lumen's DYE integration switches the dui theme to
  DYE_Lumen mid-load; this plugin escaped only by load order, and its fpdialog pages never painted
  their own background.
- `ga_btn` registered with `-theme default` plus explicit fills (stock periwinkle/white, rendered
  look unchanged); `_page_bg` paints an explicit full-page grey (#d5d6e3) on all 7 pages. Color
  tokens added to the layout block.

**Safety status: no write behavior exists in this version. Display-only hardening.**

Files: GrindAdvisor.tcl, plugin.tcl, docs.

## v3.6.0 (Bag Stats card list + Actions entry; long-text clipping fixed) - TABLET-VERIFIED 2026-08-09

Base: v3.5.0.

- Bag Stats is now an overlay card list (same mechanism as History: 5 cards per page, Prev/Next,
  Done), up to 25 bags; opened from a new third Actions button and the same Advanced Tools slot.
  The `GrindAdvisor_bag_stats` dui page and `_bag_stats_text` are removed; data logic moved intact
  into `_bag_cards_data`; overlay procs mirror the History dialog verbatim.
- Owner-reported clipping fixed: `_paginate_text` (newline split, wrapped-line costing, 19 body /
  23 caption lines) + shared `_add_pager` on Help, Calculation Details and Diagnostics.
- Verified offline against the real tablet shots.db (9 bags, numbers identical to v3.5.0);
  geometry re-checked (Actions card ends y=1384, 48 above the bottom bar).
- Editing hazard recorded: external in-place writes to GrindAdvisor.tcl did not persist; use Edit.

**Safety status: no write behavior exists in this version. Read-only SDB access unchanged; still the one written file, last_recommendation.tdb.**

Files: GrindAdvisor.tcl, plugin.tcl, docs.

## v3.5.0 (Bag Stats becomes a bag comparison view) - TABLET-VERIFIED 2026-08-09

Base: v3.4.0.

- Per bag: ideal grind at target, Theil-Sen slope (`_theil_sen`), drift s/day (`_drift_fit`,
  3-param LS via Cramer's rule, 6+ dated shots over 3+ days), shots-to-target (first raw shot
  within +/-2s), shot counts. Trust gate: n>=4 AND grind spread >= 1.0 AND |slope| >= 0.5, else
  "fit not reliable (reason)". Header: median bean slope over reliable bags + average R2 (gauge).
- Rationale: owner goal of per-bag comparison; drift is the backtest's validated finding.
- Verified offline against the real shots.db + Python replication: Pirates 8.9 / -3.4 / -1.6,
  Chelchele 7.2 / -3.1 / -0.8, Morgon 3.0 / -2.2 exact; Saraya and LANGBIANG correctly gated.
- Beware: `ts` holds the Theil-Sen result; the drift loop uses `ts2` for row timestamps.

**Safety status: no write behavior exists in this version. Same read-only 600-row SELECT path as v3.4.0; display-only; still the one written file, last_recommendation.tdb.**

Files: GrindAdvisor.tcl, plugin.tcl, docs.

## v3.4.0 (Bag Stats page: per-bag R2 and average) - TABLET-VERIFIED 2026-08-09

Base: v3.3.0.

- New Advanced -> Tools -> Bag Stats fpdialog page (Diagnostics pattern): latest 8 bags with
  per-bag R2, learned slope, eligible shots, excluded outliers, first-last dates; summary with
  average R2 and median bean slope of fits with R2 >= 0.5. Built by `_bag_stats_text` from a
  600-row `_fetch_recent` window; display-only, nothing feeds back into recommendations.
- Verified offline against the real shots.db and a Python replication (0.94 / 0.42 / 0.12 exact;
  the saved rec next 3.6, m -2.5115, R2 0.9383, n 4 reproduced).
- Accuracy analysis 2026-08-08: bags took ~3 shots to land within +/-2s; the n=1 rung's effective
  6.0 s/step is the bottleneck. Slope-prior proposal later REJECTED by backtest (see PROJECT_STATE).

**Safety status: no write behavior exists in this version. Read-only SELECTs only; still the one written file, last_recommendation.tdb.**

Files: GrindAdvisor.tcl, plugin.tcl, docs.

## v3.3.0 (grind axis labelled; Curve openable from a skin tile) - TABLET-VERIFIED 2026-08-02

Base: v3.2.0.

- Labelled grind axis on both Curve panels: `_nice_step` rounds to the NEAREST 1/2/5 x power of
  ten (breakpoints 1.5/3/7); rounding up halved the tick count. Gridlines run through both panels
  and are drawn before the data (Tk stacks later items on top).
- New public `show_calibration_curve` for skins (Lumen 0.17.0 grind tile); same source ladder as
  `show_last_recommendation`; seeds `_last_rec_shown` so Back lands on the normal popup.
- Verified: procs byte-compile; tick steps across six ranges; geometry at 1340x800, 1280x800,
  2560x1600.

**Safety status: no write behavior is added in this version. Read-only SDB access, no history-file writes, raw sensor/chart data untouched; still the one written file, last_recommendation.tdb.**

Files: GrindAdvisor.tcl, plugin.tcl, docs.

## v3.2.0 (Curve reads the bag from SDB; optimal grind labelled) - TABLET-VERIFIED 2026-08-02

Base: v3.1.0.

- `_curve_rec` re-runs `analyze_latest_shot` (read-only) when the stored rec carries no `shots`,
  replacing the WHOLE rec so a stale R2/n is never captioned against fresh points.
- The dashed vertical at the recommended grind carries its value; the label flips sides near the
  right edge.
- Verified: procs byte-compile; geometry at three resolutions; a legacy rec now yields a full
  5-shot plot. Tablet-verified on the Tab A9 without pulling a new shot.

**Safety status: no write behavior is added in this version. The SDB re-read uses the same read-only SELECT path the popup uses; still the one written file, last_recommendation.tdb.**

Files: GrindAdvisor.tcl, plugin.tcl, docs.

## v3.1.0 (feature: Calibration Curve view) - superseded by v3.2.0, never tablet-verified

Base: v3.0.0.

- Popup gains a fourth button (OK / Why? / Curve / History). Curve shows scatter + fitted line, a
  residual strip on the same grind axis, caption `R2 . bias . spread . n` and a plain-language
  verdict (high R2 over large residuals is called out). Back returns to the popup; no new dui page.
- Design rules: plot the series the model fitted (regression rung = normalized time; ladder rungs
  = raw time in this version); no bias/spread below n=3; everything derived from the rec dict.
- `_forecast_rec` now carries `shots` in the rec dict. New `_curve_model`, `_curve_caption`,
  `_curve_verdict`, `_curve_and_stay`, `_show_curve_dialog`, `_draw_curve_panels`. Button gap 5% -> 3%.
- Verified off-tablet only: byte-compile, every ladder rung, geometry at three resolutions.

**Safety status: no write behavior is added in this version. SDB read-only; no history-file writes; raw sensor/chart data untouched. The only file this plugin has ever written, last_recommendation.tdb, is still the only one; it now also carries the eligible shot list (grind + time pairs), growing the file by roughly 60 bytes per shot on the bag. Hooks, triggers, guards and navigation unchanged.**

Files: GrindAdvisor.tcl, plugin.tcl, docs.

## v3.0.0 (major: single Regression Forecast method; modes removed) - TABLET-VERIFIED 2026-07-10

Base: v2.3.0.

- The four recommendation modes and their caps are REMOVED; one built-in ladder by eligible
  bag-shot count n (resets per bag): n=1 change=(t-target)/3.0x0.5; n=2 measured s/step from the
  pair (|slope| >= 0.1 else default); n>=3 recency-weighted (0.85^k) least squares of normalized
  time vs grind solved at target, rounded sign-safe and clamped; guards (one grind, |m| < 0.5)
  fall back to n=2. t_norm = time x (yield_set/yield_actual) - (dose_actual-dose_set) x 1.8, with
  2.0 g outlier exclusion; raw when no scale data. Direction learned from the sign of m.
- Constants are `GA_*` variables documented in Help, never settings. Removed settings
  `recommendation_mode`, `default_seconds_per_step`, `first_cap`, `later_cap` (silently ignored).
- Reason names the rung, slope and predicted time; Why?/Calc Details show n, excluded, m, b, R2.
- UI: Recommendation card dropped the mode row; Advanced dropped Calculation Tuning.
- Validated EXACTLY against the xlsx "Forecast Method" sheet (m -4.0977, b 81.139, 12.968 -> 13.0,
  pred 27.87) and edge cases in tclsh.

**Safety status: no write behavior exists in this version. SDB read-only; no history-file writes; raw sensor/chart data untouched; hooks, triggers, guards and navigation unchanged.**

Files: GrindAdvisor.tcl, plugin.tcl, docs.

## v2.3.0 (feature: dose/yield source mode)

Base: v2.2.0.

- New Advanced -> Dose / Yield Source sub-page: mode Fixed / Actual / Auto (default Auto) with
  editable plausibility bounds dose_min 12, dose_max 22, ratio_min 1, ratio_max 4 (top half of
  the screen for the keyboard).
- Scope (user-confirmed): display only. The grind math is time-based and calibration matching
  keeps set/target values, so the mode never changes the recommended grind.
- Transparency: reason line and Diagnostics always state the source ("dose: actual 18.4g",
  "set 18.0g (actual 0.0g rejected)"). New `actual_dose` field detection, graceful when absent.
- Popup "Set Yield" row became "Yield" plus a "Ratio 1:x.x" row; Tools grid now 2x3.
- Verified in tclsh across all modes and edge cases. Tablet-verified 2026-07-10.

**Safety status: no write behavior exists in this version. SDB read-only; no history-file writes; recommendation math byte-identical to v2.2.0.**

Files: GrindAdvisor.tcl, plugin.tcl, docs.

## v2.2.0 (read-only diagnostics: per-shot calculation trace) - TABLET-VERIFIED 2026-07-10

Base: v2.1.1.

- New `_shot_trace_text`: for the latest 5 valid shots, every input and intermediate of the real
  recommendation chain, two compact lines per shot, appended to Calculation Details (caption
  font); Diagnostics points to it.
- Verified via a stubbed-data tclsh run.

**Safety status: no write behavior exists in this version. Display-only; zero changes to math, hooks, popups, gates, navigation or settings.**

Files: GrindAdvisor.tcl, plugin.tcl, docs.

## v2.1.1 (bugfix: deleted shots no longer appear) - TABLET-VERIFIED 2026-07-10

Base: v2.1.0.

- Bug: a shot soft-deleted via ShotHistoryEditor kept appearing. SDB's resync only flags orphaned
  rows `removed=1` (SDB.tcl:2205-2216), and the fetch ignored both the flag and file existence.
- Fix, two read-only layers through the shared pipeline: `_fetch_recent` adds
  `AND (removed IS NULL OR removed=0)` when the column exists; `_row_is_valid_espresso` rejects
  rows whose `filename` exists in neither history/ nor history_archive/ (skipped when the schema
  or folders are unavailable). Diagnostics shows both detections.
- Verified in tclsh with a simulated history folder, pre- and post-resync.

**Safety status: no write behavior exists in this version. Read-only SELECT filters and file-existence checks only.**

Files: GrindAdvisor.tcl, plugin.tcl, docs.

## v2.1.0 (feature: Calibration Accuracy confidence gauge) - TABLET-VERIFIED 2026-07-10

Base: v2.0.2.

- Display-only confidence score: evidence = min(relevant shots, 5)/5; consistency = 1 - avg
  |time - target| over the last <=4 relevant shots / 10 s; score = 100 x (0.4 evidence +
  0.6 consistency); fewer than 2 relevant shots -> "Not enough data". Bands 0-39 Poor, 40-64 Fair,
  65-84 Good, 85-100 Excellent. Relevant = same bag (or recipe fallback), so a new bag resets it.
- Shown as a 10-segment bar + "82% - Good" in the Recommendation card (now 3 rows), one caption
  line in the popup, and explained on Help. Attached to the rec dict after computation; never
  read back by any math.
- New `_calibration_confidence`, `_confidence_band`, `calibration_confidence`, `refresh_confidence`.
- Verified against concrete histories (1 shot -> n/a; 3 consistent -> 77%; 6 consistent -> 96%).

**Safety status: no write behavior exists in this version. Display-only gauge; recommendation outputs unchanged.**

Files: GrindAdvisor.tcl, plugin.tcl, docs.

## v2.0.2 (bugfix: history-button glyphs + Done ping-pong) - TABLET-VERIFIED 2026-07-07

Base: v2.0.1.

- History overlay showed "25C0 Prev" / "Next 25B6": the v2.0.1 sed build step ate the backslashes
  of six `\uXXXX` escapes. Restored via a Tcl rewrite; file pure ASCII again. Lesson: never use
  sed for backslash-escape edits.
- Done ping-pong (Advanced -> Done -> Done went back to Advanced): `_capture_return_page` now also
  rejects the plugin's own `GrindAdvisor_*` pages, so the entry target survives sub-page
  round-trips (latent since v1.8.8, reachable once v2.0.0 moved sub-pages behind Advanced).
- No changes to math, SDB reads, gates, popup logic or any control's command.

**Safety status: no write behavior exists in this version.**

Files: GrindAdvisor.tcl, plugin.tcl, docs.

## v2.0.1 (visual grouping into section cards; behavior identical)

Base: v2.0.0.

- Stock "App tab" pattern: controls grouped in white rounded section cards (existing
  `rounded_rect` helper) with titles on the grey page background. New `sec_*` tokens and a
  `_sec_card` helper.
- Main page: LEFT Shot Settings (entries at y centers 384/512/640, top half for the keyboard) +
  Actions; RIGHT Recommendation + Popup. Advanced: Calculation Tuning + Popup Tuning cards plus a
  full-width Tools card. Help/Diagnostics/Calc Details body inside a full-width card.
- Overlap audit clean; zero hardcoded coordinates outside the token block; zero SQL write
  keywords; file pure ASCII. Tablet-tested 2026-07-07 (cards "perfectly neat"; two bugs -> v2.0.2).

**Safety status: no write behavior exists in this version. Layout only; all commands byte-identical to v2.0.0.**

Files: GrindAdvisor.tcl, plugin.tcl, docs.

## v2.0.0 (complete UI redesign; behavior identical to v1.8.8) - TABLET-VERIFIED 2026-07-07

Base: v1.8.8.

- Design system mirrored from ShotHistoryEditor v0.3.1-v0.3.3: `_init_layout` token array `L`
  in the virtual 2560x1600 canvas space, physical-pixel `GA_*` fonts (title 40, section 24,
  primary 22, body 19, caption 16, button 20; 16px floor), shared `ga_btn` style, `rounded_rect`
  helper. Zero hardcoded coordinates below the token block.
- Pages: main settings (label/value grid, numeric entries in the top half, Done/Advanced bar);
  Advanced (5 tuning entries + 2x2 tools grid: History Display Options, Diagnostics, Calc Details,
  Help); History Display Options 2x5 grid; Help/Diagnostics/Calc Details standard pages.
- After-shot popup as a rounded card with hero "13.5 -> 12.0", detail grid, reason, [OK] [Why?]
  [History]; new display-only Why? explainer built from the rec dict; error card; light/dark.
- History overlay rebuilt as 5 cards per page with Prev/Next paging from memory.
- Temporary v1.8.8 DIAG log lines removed after tablet verification.

**Safety status: no write behavior exists in this version. Math, SDB reads, hooks, gates, popup_active guards and the v1.8.8 Done/Back mechanism unchanged.**

Files: GrindAdvisor.tcl, plugin.tcl, docs.

## v1.8.8 addendum

Tablet-verified: the v1.8.8 captured-return-page navigation fix works (settings -> flush -> stop
-> Done exits correctly, no crash, no popup).

## v1.8.8 (final navigation fix, root cause confirmed from de1app-core source)

Base: v1.8.7.

- Root cause confirmed in `de1app-core/dui.tcl`: `::dui::page::load` resets `page_stack` to a
  single entry whenever a `default`-type page (the flow screen during a flush) is shown, even
  under an open `fpdialog`, because the one-dialog guard checks type `dialog` only. After the
  flow, `close_dialog`'s `previous` is the flow page.
- Fix: every page's `show{}` calls `_capture_return_page $page_to_hide`, skipping machine-state
  names (from `machine.tcl`'s `::de1_num_state`). `_navigate_done` uses `dui page load` on the
  captured, `dui page exists`-verified target (the same call `open_dialog` itself uses), else
  `dui page close_dialog`. Sub-pages always return to `GrindAdvisor_settings`. Errors logged via
  `msg`, never swallowed.
- v1.8.7 exploratory logging removed; one DIAG line kept on Done until tablet-verified.
- Not changed: math, SDB reads, popup content, settings semantics, the v1.8.2 popup guards.

**Safety status: no write behavior exists in this version. Only Done/Back navigation changed.**

Files: GrindAdvisor.tcl, plugin.tcl, docs.

## v1.8.7 (diagnostic only - no behavior change)

Base: v1.8.6.

- Confirmed on-tablet: v1.8.6 fixed the crash; the milder stale-flush-page bug is back as expected.
- Rather than a fourth guess, read-only `msg` DIAG logging added at preload, on every
  `::de1(state)` / `page_display_change` transition, and before/after `dui page close_dialog` in
  Done, so the framework's page bookkeeping can be read from the log after a repro.

**Safety status: no write behavior exists in this version. No SDB, history-file or navigation code touched.**

Files: GrindAdvisor.tcl, plugin.tcl, docs.

## v1.8.6 (bugfix: revert Done navigation to the reference-plugin mechanism)

Base: v1.8.5.

- v1.8.5 made Done crash with the `A_Flow` error on EVERY press: GFC's `dui page load` pattern
  belongs to plain pages, while Grind Advisor's settings pages are `-type fpdialog`.
- Done reverted to a bare `dui page close_dialog` exactly as SDB and visualizer_upload use it; no
  fallback, no capture. Trade-off stated: the milder stale-page-after-flush nuisance returns.
- Do not attempt another `dui page load` fallback without confirming the fpdialog-aware call from
  the core source or on-tablet testing.

**Safety status: no write behavior exists in this version. Only the Done/Back navigation call changed.**

Files: GrindAdvisor.tcl, plugin.tcl, docs.

## v1.8.5 (diagnostic + bugfix, converges v1.8.2-v1.8.4 navigation attempts)

Base: v1.8.4.

- Comparative diagnosis against Graphical_Flow_Calibrator: plain pages, `::page_show` wrapper
  captures `gfc_start_page` on genuine entry, Exit is one bare `dui page load`, no catch.
- Removed all v1.8.3/v1.8.4 guard machinery (`_transient_page_re`, `_is_transient_page`,
  `_recover_from_transient_page`, `_close_settings_dialog`, `_close_subpage_dialog`).
- Added `_settings_return_page` (default "extensions"), captured unconditionally in
  `preload_settings_page`; `_exit_settings` / `_exit_subpage` do one `dui page load` with a narrow
  catch that logs via `msg`. All six `page_done` procs use them.
- Outcome (see v1.8.6): crashed on every press; mechanism does not transfer to fpdialog pages.

**Safety status: no write behavior exists in this version. Only the Done/Back navigation mechanism changed.**

Files: GrindAdvisor.tcl, plugin.tcl, docs.

## v1.8.4 (bugfix)

Base: v1.8.3.

- v1.8.3's captured fallback page name made the app's page resolver fall through to its
  plugin-loading machinery and error on the unrelated `A_Flow` plugin.
- Removed the dynamic capture; `_close_settings_dialog` calls `dui page close_dialog` and, only if
  the revealed page still looks transient, `dui page load GrindAdvisor_settings` (hardcoded
  literal, the same fallback sub-pages already used). No empty or computed page name can reach
  `dui page load`.
- Outcome (see v1.8.5): the call was wrapped in a bare catch and its failure was invisible.

**Safety status: no write behavior exists in this version. Only the settings Done fallback target changed.**

Files: GrindAdvisor.tcl, plugin.tcl, docs.

## v1.8.3 (bugfix)

Base: v1.8.2.

- Root cause: Done/Back trusted `dui page close_dialog` alone; after a flush/rinse while settings
  were open the framework revealed the flow screen.
- Added `_capture_settings_return_page` (from `preload_settings_page`, guarded by
  `_is_transient_page`), `_close_settings_dialog` (close, then force-navigate to the captured page
  if the current one looks transient) and `_close_subpage_dialog` (fallback `GrindAdvisor_settings`).
- v1.8.2 popup guards unaffected; a flush during settings still produces no popup.

**Safety status: no write behavior exists in this version. Only Done/Back navigation changed.**

Files: GrindAdvisor.tcl, plugin.tcl, docs.

## v1.8.2 (bugfix)

Base: v1.8.1.

- Bug 1: rinse/flush/steam/water triggered the popup because the flow-complete hooks fire on any
  flow and `analyze_latest_shot` took the newest SDB row as a shot.
- Bug 2: no popup re-entry guard and no reset on navigation/state changes.
- Fix: `_row_is_valid_espresso` gate (rejects rinse, flush, backflush, clean/cleaning, descale,
  hot water, water, steam, skip, dummy, calibration; shots under 5 s; missing grind/dose/yield);
  `popup_active` guard that self-heals when no popup widget exists; `_install_nav_watch` on
  `::de1(state)` and `page_display_change` cancels/force-closes popups on flow start and resets
  the flag on any page change; auto-popup suppressed on settings pages (still computed and saved);
  `show_latest_recommendation`/`test_latest_shot` search the filtered list and seed the dedup id;
  `load_last_recommendation` seeds `last_shown_id` at startup.
- Not changed: math, settings UI, SDB discovery, popup layout.

**Safety status: no write behavior exists in this version. SDB opened read-only / SELECT-only as in v1.8.1; read-side filtering only.**

Files: GrindAdvisor.tcl, plugin.tcl, docs.
