# Grind Advisor

**Your next grind setting, after every espresso. Never edits your shots, nothing to type.**
Version 3.38.0 · a plugin for the Decent DE1app · by Blastize

![After the shot: the recommended next grind on a glass card over the Lumen home screen](docs/popup_glass.png)

**The after-shot popup.** Your next grind, how sure it is, and why. On Lumen it floats on glass over the live home screen; on any other skin it is the same card, opaque.

![The calibration curve: this bag's shots, the fitted line and the target time](docs/calibration_curve.png)

**Calibration curve.** Every shot of the current bag, the line the plugin fitted through them, and where your target time lands on it. Residuals underneath tell you when something other than grind is driving the shot.

![The settings page: target shot time, grinder range, popup options, History and Bag stats](docs/settings.png)

**Settings.** Target shot time, your grinder's range, the popup theme and whether it opens by itself. Under the target, which yield it is for ("28 s is for 38 g out, your usual"). Under Confidence, one next step while it is below High ("Pull 2 more shots on this bag for a steadier fit."). History and Bag stats are one tap away; Advanced holds the tools.

![Bag stats: every bag with its ideal grind, slope, drift and how many shots it took to land on target](docs/bag_stats.png)

**Bag stats.** Every bag you have pulled, with its ideal grind in large type on the right (or why it has none), plus how strongly grind moves shot time, how the bag drifted as it aged, and how many shots it took to hit the target.

![Recent shot history: each shot's grind change, time and bag shot number](docs/history.png)

**History.** Shot by shot: the next grind in large type on the right, and on the left what you dialled, how long the shot ran against your target, the recipe and the bag.

## Recommended: the Lumen skin

![Lumen's Recommended Grind tile: the next grind, the change from the last one, the method, confidence and shot count, with Curve and Shot analysis links](docs/lumen_grind_tile.png)

Grind Advisor is designed around the [Lumen skin](https://github.com/Blastize/de1app-skin-Lumen). Lumen's home screen keeps a **Recommended Grind** tile up at all times: the next setting for the bag you have loaded, the change from the last one, the method, how confident it is and how many shots it is based on. A bag with no shots yet shows its starting estimate. **Shot analysis** opens the after-shot card, **Curve** opens the calibration curve, and a tap on the tile opens the settings, each in one tap. The popups float on glass in your theme's colours. On other skins the after-shot popup works the same, but between shots you reach everything through the app's Settings, Extensions and the plugin's settings button.

Both are in the [de1app-toolkit](https://github.com/Blastize/de1app-toolkit) download.

## Install

Copy the folder to `de1plus/plugins/GrindAdvisor/`, restart the app, enable **Grind Advisor** under Extensions. Needs the SDB plugin (ships with the app). Works with any skin; Lumen adds the glass look.

## Safety

Reads your shots from SDB and never writes to it. History files are never touched. The one button that causes a write, Advanced > Recalculate from history, asks SDB to resync its own database (ShotHistoryEditor asks for the same resync through Grind Advisor after an edit or delete). Advanced > Grinder recalibrated saves only Grind Advisor's own settings.

Grind Advisor writes two files of its own, both in `plugins/GrindAdvisor/` under the app's data folder (`[data_directory]` on new cores, the app folder on older ones): its settings (saved by the app; since v3.32.0 they also hold a small profile book, saved whenever a recommendation is saved: after a shot, at start-up, or on a Recalculate; never while Grind Advisor is disabled) and `last_recommendation.tdb`, the recommendation for your newest espresso (usually the last popup's numbers; since v3.31.3 it can also be saved quietly when Grind Advisor starts), so a restart neither loses the tile nor pops the same shot twice.

Disable it under Extensions and it stops a moment later (at the app's next idle), without needing a restart itself: its traces come off, no popup opens (Lumen's buttons show a short "Grind Advisor is disabled" note instead) and `last_recommendation.tdb` is never written. Two things stay until a restart and do nothing meanwhile: the app's after-shot listener, which can't be removed, and Grind Advisor's own watcher on the enabled-plugins list, which is how it notices the change. Enable it again and the traces come back. (The app's Settings > Ok still asks you to restart after any Extensions change.) Shots you pulled while it was off are not popped afterwards, after a re-enable, a first enable or a restart; the newest of them quietly becomes the saved recommendation, so Lumen's tile shows it. One exception: with visualizer_upload on, SDB records a shot only when its upload ends (up to about half a minute), so a shot that finished just before you re-enable may still pop once.

<details>
<summary><b>Full reference and version notes</b></summary>

## Reference

Current plugin version: **v3.38.0**: one dial inside a bag. Recalibrate the
grinder in the middle of a bag, log it under Advanced > Grinder recalibrated,
and the bag's older shots are now read on the dial of the shot being judged.
Before, old and new numbers were fitted together: after a +5 jump a shot at 8.9
could be told "3.5, finer by 5.4". History keeps every grind as you pulled it;
see "After a grinder recalibration" below.
Previous (v3.37.2): a shot stopped early is not judged. When
the first shot on a bag barely drips and you stop it before your target time
(3 g of 38 g at 22 s), Grind Advisor used to read a fast shot and say "finer by
1.0". Now the grind stays and it says "Stopped early: 3 g of 38 g, not judged";
see "When a shot is stopped early" below.
Previous (v3.37.1): a grinder outside the set range. The
Grinder range setting starts at 0-50; if your dial reads outside it (65, 152),
the advice used to be cut to the range ("65 -> 50, finer by 15"). Now the end
of the range your own shots go past is ignored for that bag, so the grind
moves the right way, and the popup says "Your grinder range is set to 0-50.
Change it in Grind Advisor." The other end still holds, and nothing changes
while your grinds are inside the range.
Previous (v3.37.0): 30 g shots count. A shot pulled on a
copy of your usual profile (or the yield stepper) at 28-32 g, with a dose
within 1 g of your usual, now feeds the bag like any shot: its time is
converted to your usual yield (x (usual + 28) / (30 + 28), so 22 s at 30 g
counts as 25 s at 38 g) and it moves the grind. The popup says "22 s for 30 g
out (expect about 25 s): 3 s fast, finer by 0.3", History "22 s (3 s fast
for 30 g out)". 1:1s (20 g) and lungos are not counted yet, as before.
Previous (v3.36.1): a ristretto or lungo you pulled at a
different grind from the bag's now says where the bag's grind is: "back to
13.3" (on the popup, the History card and Lumen's tile), not "coarser by
0.3", which read like advice drawn from a shot that is not counted. A shot
that choked keeps its own words.
Previous (v3.36.0): a bag whose right grind lies far past
everything you have tried gets there in bigger steps. Until now each shot
could move only half a step past the finest (or coarsest) grind tried, so a
bag 2 or 3 settings away crept 0.5 at a time: Competicion went 9.7, 9.2,
8.7, 8.2, 7.7 with every shot still 5-10 s fast. Now, once two shots in a
row have each gone past the end of the range and each still missed the
same way, the next one may go a full step past it (8.2 -> 7.2 there). A
shot on target, a repeat at one grind, or a miss the other way goes back
to the half step.
Previous (v3.35.1): a ristretto or lungo never moves the
grind, on any bag. Until now a bag where you had pulled more shots at one
other yield than at your usual one (3 or more) was read as before, against
the 28 s target, and with copies on the same bag since v3.34.0 that happened
to real bags: two G&S R1.6 shots at 30 g (28.3 s and 29.3 s, where about
25 s is expected) read "on target" and one said "finer by 0.3". That rule is
gone: such shots always say "not counted, grind stays ...". Shots at your
usual yield are read as before, except on a bag the old rule had caught:
there they are fitted on your usual-yield shots only.
Previous (v3.35.0): it says it before the shot. Load a
ristretto or lungo (G&S R1, G&S R1.6, or your usual profile with Lumen's yield
stepper moved more than 1 g) and Lumen's grind tile keeps the bag's grind and
move but its line names the cup you loaded: "20 g out loaded: expect about
20 s" (25 s for 30 g, 36 s for 57 g; outside 15-60 g "65 g out loaded: 28 s
is for 38 g out"). Grind Advisor's main page always says which yield the
target time is for, right under the target: "28 s is for 38 g out, your
usual", and with a cup loaded ". Loaded: 20 g out, about 20 s". The usual
yield is the same one the shots are read against (below); with none (a new
install, or no clear habit yet) nothing is added. Nothing is saved and no
shot's recommendation changes.
Previous (v3.34.0): copies of your usual profile share its
bag. A profile you saved from another with only the yield and the stage
lengths changed (G&S R1 and G&S R1.6, saved from Gentle and sweet for a 1:1
and a lungo) is one family with it: same pressures and flow limit, the same
stock profile behind both, and pressure curves over the first 30 s within 5 %
of each other. Loading the copy keeps the bag's grind on the tile and in the
popup (no reset, no separate tiny bag); its shots are read against their own
expected time and never move the grind (the v3.33.0 rule, now across the
family); Bag stats shows one card, named after the profile you pull most, and
a new bag started on a copy gets the family's starting estimate. Two
different stock profiles never join, and a copy you edit to other pressures
leaves the family again. A copy joins once the app has seen it loaded (load
it once; the next shot or Recalculate saves it in the book).
Previous (v3.33.0): a shot pulled on your usual profile at
another yield (Lumen's yield stepper, DYE or an edit: a 1:1 at 20 g, a lungo
at 50 g) no longer moves the bag's grind. Grind Advisor learns each profile's
usual yield (the one you pull most among your newest 200 shots, with at least
4 shots and twice as many as any other: 38 g for Gentle and sweet) and reads a
shot more than 1 g away from it against its own expected time, not your 28 s
target: 28 s x (yield + 28) / (usual yield + 28), so about 20 s for 20 g,
25 s for 30 g, 36 s for 57 g. The popup says "15 s for 20 g out (expect about
20 s): not counted, grind stays 12.6", the tile "20 g out, expect about 20 s:
not counted", History "15 s (20 g out, not counted)", and Why? adds a Cup
row. Such a shot is left out of the bag's fit, its confidence count and Bag
stats (a choke still marks its grind as too fine); a new bag started on one
keeps its grind. (Until v3.35.1, a bag pulled mostly at one other yield
was judged as before.) Only profiles in the
profile book count; copies saved under another name (G&S R1, G&S R1.6) kept
their own bag until v3.34.0.
Previous (v3.32.0): Diagnostics (Advanced > Inspect) now
ends with a profile book: for each pressure profile you load, its two
pressures, flow limit, stage lengths and the stock profile it was saved from
("Gentle and sweet: 6 to 4 bar, limit 4 ml/s, stages 20/16/30 s, from Gentle
and sweet"). Temperature and yield are left out, so a ristretto or lungo copy
of your usual profile has the same pour. Nothing in the numbers changes yet:
a later version uses the book so such a copy keeps the bag's grind instead of
starting over. A profile joins the book the next time a recommendation is
saved (after a shot, at start-up, or on a Recalculate); until then
Diagnostics names it under "Not saved yet". Only
espresso profiles of the simple pressure type are recorded (not flow or
advanced profiles, not cleaning).
Previous (v3.31.6): Bag stats no longer shows the end of
your grinder's range as a bag's ideal grind when the bag's shot times do not
follow the grind. The White bag's four shots (12.0 at 24.8 s, 11.4 at 14.8 s,
11.0 at 15.1 s, 10.0 at 26.1 s) gave a nearly flat line, and its card read
"0.0 ideal grind". It now reads "No ideal yet" with "times not tracking
grind", and a new bag from that roaster no longer starts at "~0.0". Every
other card, and every recommendation, is unchanged.
Previous (v3.31.5): a line fitted through a bag's shots is
no longer followed when it says a coarser grind runs slower. On 1 December
2026 three shots (12.0 at 24.7 s, then 11.4 and 11.0 at about 15 s) made such
a line, and a shot 13 s fast was told "coarser by 1.5". Now Grind Advisor
nudges from your last shots instead and says why (that shot: 10.5, finer by
0.5). Across the owner's 291 past recommendations this changes that one only.
Previous (v3.31.4): the release of the de1app review work
(v3.30.0 to v3.31.3): source comments and wording, the settings page's
subtitle now says "Never edits your shots." instead of "Read-only.",
behaviour as v3.31.3, and fresh screenshots from the current version.
Previous (v3.31.3): when Grind Advisor starts or is
re-enabled and its saved recommendation is not for your newest espresso (for
example one you pulled while it was off), the newest one's recommendation is
saved quietly (no popup), so Lumen's tile and Shot analysis show it straight
away. Rinses, flushes, cleaning, steam, hot water and very short shots are
never used.
Previous (v3.31.2): at every start (app start, or the first enable in a
session) it marks the newest shot as already shown, so a shot pulled while it
was off no longer pops on the first flush or rinse.
Previous (v3.31.1): the same after a re-enable in the same session; a
ShotHistoryEditor edit made while it is disabled drops the per-bag numbers of
the other bags (the loaded bag keeps its saved recommendation until the next
shot or a Recalculate).
Previous (v3.31.0): disabling Grind Advisor takes its traces
off a moment after the toggle (the app calls nothing on disable, so it
watches the enabled list itself) and puts them back on re-enable; while disabled it
opens no popup and never writes last_recommendation.tdb (the after-shot
listener stays and does nothing). The upload hook needs visualizer_upload
enabled. Two never-used fallback hooks are gone.
Previous (v3.30.0): data paths, after the de1app review
(PR #370). Grind Advisor asks SDB where its database is
(`::plugins::SDB::db_path`) and reads it through SDB's own connection; it no
longer scans folders for database files. `last_recommendation.tdb` and the
deleted-shot check follow the app's data folder (`[data_directory]`, or
`[homedir]` on cores without it: the same files as before on Android).
Diagnostics now opens with an "SDB source:" line. Recommendations are
unchanged.
Previous (v3.29.0): the start estimate no longer uses
origin. A new bag's "Start ~X" never depends on the country or region its
name or notes mention: it comes from the same coffee, the same roaster, or
else your recent bags on today's dial, exactly as in v3.27.0. The 3.28.0
same-origin step is removed (owner decision).
Previous (v3.28.0, removed in v3.29.0): a new bag started from coffees of
the same origin.
Previous (v3.27.0): a choke is never "a few seconds slow",
and repeats are averaged. When a shot chokes (1.3 g of 38 g, stopped at
34.6 s), its stop time is not a measurement: it now counts as at least twice
your target time (less the share it did deliver), so the next grind moves
about 4-5 steps coarser instead of 1 (Goji: 7.9 -> 12.4, was 9.0). When you
pull the same grind twice in a row, the next grind comes from the average of
those shots, not the newest alone (13.0 at 28.6 s and 47.6 s -> 14.7, was
16.2), and if they ran 10 s or more apart the popup adds "Same grind ran
28.6 s and 47.6 s: check puck prep". History still shows each shot's own time.
Previous (v3.26.0): new bags start on today's dial. When
you re-index the grinder (the numbers move, the burrs do not), tell Grind
Advisor once: **Advanced > Shot data > Grinder recalibrated**, pick the last
shot on the old dial and how far the numbers moved. A new bag's "Start ~X"
then reads every older bag on today's dial, and aims about 2 s finer than the
middle of them, so the first shot is less likely to gush. Your history is
not changed. See "After a grinder recalibration" below.
Previous (v3.25.0): a choked shot counts. When almost
nothing comes out of a long shot (2.1 g of 38 g in 50 s), the popup says so
first, "Choked: only 2.1 g of 38 g in 50.1 s, go coarser", and so do
Lumen's tile and the History card. Grind Advisor then never sends you back to
that grind, or finer, on that bag. The choke still is not used as a shot
time; see "When a shot chokes" below.
Previous (v3.24.0): one way of writing, and a next step
under Confidence. Every title, button and label is in sentence case, as Lumen
and the other plugins write them: **Shot settings**, **Bag stats**, **History
display options** (Set grind, Recommended grind, Recommendation reason, Set
dose, Set ratio, Set yield, Actual yield, Date & time, Shot time, Bag shot
number, Bag name), **Dose / yield source** (Source mode), **Shot data**,
**Recalculate from history**, **Calculation details** (Latest calculation),
Diagnostics' **Detected fields**, the **Recent shot history** and **Calibration
curve** titles. Facts on one line are split by a middle dot (a bag reads "Bam
Bam Bam · Lykke Coffee Farms · Gentle and sweet"; Advanced's subtitle "Grind
Advisor 3.24.0 · tuning and tools"), ranges take an en dash, waiting text ends
in one ellipsis character ("Reading…", "Working…"), and Why? puts the word
first: "Medium (40%)". On the main page, while Confidence reads below High, one
line under it says what would help, from what the plugin already knows:
"Pull 2 more shots on this bag for a steadier fit." (until the bag has the 4
shots Bag stats fits from), or "28 s is out of reach by grind: change dose or
yield." Nothing shows when there is no such step. The settings file is now
written only by a real change, never while the app starts.
Previous (v3.23.0): text at its full size, one colour per
status, dates in your clock's format. The settings pages now draw their text
at the size it was designed for (it was 8% small on the tablet), the same as
History and Bag Stats. Green means good, amber a warning, red a failure and
blue a value, the same colours as Lumen and the other plugins; the Calibration
Curve is blue now, so a plain plot no longer reads as "all good", and a failed
Recalculate from History shows its note in red. Dates follow Lumen's clock
settings ("Fri Oct 02 09:29 PM" in 12 h, month first; "Fri 02 Oct 21:29"
otherwise; the year only when it is not this year). With Date & Time on,
History shows "4 days ago" beside each shot; Bag Stats shows each bag's first
and last day ("30 Sep – 01 Oct"). Counts read "1–5 of 25 shots" and pages
"Page 1 of 3".
Previous (v3.22.0): buttons react to your finger. Every
button takes a slightly different tone the moment you touch it and returns
to its colour a moment after its action, so a slow tap (Show next grind,
History, Bag Stats, a page change) no longer looks missed. The buttons on the
popup, Why?, History and Bag Stats do the same while your finger is on them.
"Show next grind" is the page's one primary button, in green; every other
button stays the neutral colour.
Previous (v3.21.0): Help in plain words, one tap from the
main page. The main page's bottom bar has a **Help** button next to Advanced,
and Help's Back returns there. Help has three short pages, one per section:
"What it does", "Daily use" and "If something looks wrong". Each is a column
of 90 characters or fewer, with no engine internals; those are in this README
and under Why? and Calculation Details. Advanced's Inspect card now holds
Diagnostics, Calculation Details and Bag Stats. On Bag Stats, every bag's dates
now end on one column.
Previous (v3.20.0): History and Bag Stats cards lead with
the number you came for. History shows the next grind in large type on the
right with the move under it ("finer by 0.5"). On the left are the grind you
used and the time against the target ("15.5 s (12.5 s fast)"; within 2 s it
says "on target", the same window Bag Stats counts, and a time the plugin
adjusted for a short or long yield says "yield-adjusted"). Then the date and
recipe, then the bag name, "shot 5 on this bag" and how confident that
recommendation was. Warnings show in amber: "28 s is out of reach by grind:
change dose or yield" and "Much faster than recent shots at this grind: check
puck prep". A warning gets its own line when one is free, and a long caption
never pushes it off the card; when both warnings share a line, the second
shortens to "check puck prep". Lines you switch off leave no gap. Bag Stats
judges "on target" on the same time History shows, and shows the ideal grind
in large type with "ideal grind" under it. If a bag has none, the large text says "Out
of reach" (amber, "trend ideal -4.0" under it) or "No ideal yet" with the
reason ("needs 4+ shots", "fewer than 3 different grinds", "times not tracking
grind"). The bag name and dates come first, then shots to target and the
shot count, then slope, drift and fit. History Display Options gains
**Bag Name** (on by default) in the Shot card. Both pages now use the page type
scale whatever the popup font scale is set to, so their fixed 96 px cards
never stack.
Previous (v3.19.1): plain words up front. The popup (glass
over Lumen and opaque from Settings) is titled "Next grind": the grind change
in neutral colour, "finer by 0.5 · ● medium confidence, 4 of 5 shots" under it, one
line such as "15.5 s against a 28 s target", any warning in amber with a ⚠
(including "28 s is out of reach by grind on this bag: change dose or yield
instead"), and a small recipe line ("19 g in · 38.2 g out (1:2.0) · shot 5 on
this bag"). The slope, method, technical reason and the confidence score are
one tap away under **Why?**. The main page says "Show next grind" and its gauge
"Confidence" reads Low / Medium / High / Very high. Skins get the same words in
the recommendation's `plain` key (Lumen 0.61.0's tile reads `plain.move`,
`plain.conf` and `plain.short`). 3.19.1 fixed what the review found: whole
numbers keep their ".0" (3.5 → 3.0), the count says "4 of 5 shots" when an
off-target shot was left out, Why? names the band the same way, and a
recommendation saved by an older version gets the plain words when loaded.
Previous (v3.18.2): says when grind cannot reach your
target. Once a bag's forecast is trusted (3+ shots at 3+ different grinds
that track the grind) and puts your target time outside the grinder's range,
missing it by more than 2 s even at the end of the range, Why? shows a
"Grind reach" row ("change dose or yield (ideal -7.7)") and Calculation
Details explains it. Bag Stats says "Out of reach by grind (trend ideal
-4.0)" instead of a clamped "Ideal 0.0" (from its own trend fit, hence the
different number), and such a bag no longer seeds a new bag's starting
estimate. The grind it recommends is unchanged. See "When grind cannot reach
the target" below.
Previous (v3.17.4): pages never show your last visit.
The main page, Advanced, Help and Dose / Yield Source are filled in before
they appear. Calculation Details, Diagnostics and the Calibration Accuracy
gauge read the shot database, so they open at once with "Reading shots..."
and fill in a moment later, instead of showing old numbers first.
Previous (v3.17.3): Advanced is grouped by what
you do there. **Settings** (left): popup delay and font scale, then Dose /
Yield Source and History Display Options. **Shot Data** (top right):
Recalculate from History. **Inspect** (below it): Diagnostics, Calculation
Details, Help / Guide and Bag Stats. Same buttons, nothing else changed.
Previous (v3.17.2): Back goes back one page: the Advanced
tools (Dose / Yield Source, History Display Options, Diagnostics,
Calculation Details, Help) return to Advanced, and Advanced returns to the
main page, whose Done leaves the plugin. Their button reads Back now (it
said Done and skipped Advanced).
Previous (v3.17.1): History Display Options is three cards
(Grind, Dose and yield, Shot) of full-width rows: tap anywhere on a row to
switch that field on or off; a blue ticked box means it shows on the history
cards. The rows are 60 px tall, like every other control.
Previous (v3.17.0): every number setting is a − / + stepper
with 60 px buttons, so no keyboard ever opens: target shot time and the
grinder range on the main page, popup delay and font scale under Advanced,
the dose and ratio bounds under Dose / Yield Source. A value can't leave its
range (the end that would do nothing greys out), a minimum stays below its
maximum, and tapping quickly speeds up the steps, as on Lumen's home screen.
Values typed in older versions are tidied once ("28,5" becomes 28.5; a blank
popup delay goes back to 1500 ms, which also stops it breaking the popup).
On the main page, History and Bag Stats now share a row.
Previous (v3.16.8): Advanced > Recalculate from History
runs once per tap: the button greys out while SDB re-reads your shots, the
note under it counts the progress ("Synchronizing DB: 120/1203"), and a tap
while SDB is already busy says so instead of starting a second sync on top
of the first. Previous (v3.16.7): easier-to-read text in both themes:
dark button labels on the light theme's blue buttons (they were white), stronger
grey captions, a darker blue for light-mode values, and the History Display
Options checkboxes in the theme colours after a restart.
Previous (v3.16.6): History, Bag Stats and the popup
opened from Settings now use the same dark (and light) colours, buttons and
page header as the other plugins instead of a black background, and every
Prev / Next sits at the bottom right (◀ Prev / Next ▶, the unavailable one
greyed out). The glass popup over the Lumen home screen is unchanged.
Previous (v3.16.5): the popup closes when the water tank
runs low: the app's fill-the-tank page now shows on its own instead of under
the after-shot card, and no card opens while the tank is empty. Before that
(v3.16.4): only espresso counts. A shot whose
beverage type is pour-over, tea or manual is no longer read as espresso, even
with a grind, dose and yield filled in; shots with no beverage type (older
ones) still count. Previous (v3.16.3): with the Visualizer upload plugin
enabled, SDB only stores a shot once the upload has finished, and a slow or
failing upload could outlast the popup timer; the espresso popup then showed
up after the next flush. The plugin now also listens to the end of that
upload, so the popup follows the shot (a little later while the upload
retries), never a rinse. Previous (v3.16.2): the popup, Calibration Curve and Why?
card share the glass material and draw before they are placed (no black
flash); History is the flat opaque page again by owner preference.
Previous (v3.15.0): the Calibration Curve now renders
on the same glass material as the popup. Previous (v3.14.5): on skins
that provide a glass material (Lumen 0.39.0+), the after-shot popup
renders as an iOS-style frosted card floating over the live home screen
(the page stays visible around it; a grab keeps the popup modal). On
every other skin — or whenever the material is unavailable — the popup
and curve are exactly the full-screen opaque cards they always were. Previous (v3.13.1): loading a cleaning / flush / rinse
profile no longer blanks the recommendation: a non-espresso profile is not
a bag identity, so the saved number stays on screen until you switch back
to a real espresso profile. (v3.13.0): a freshly scanned bag with no shots
now shows a data-derived **starting estimate** ("Start ~13.5 (est. from 4
bags)") borrowed from already-calibrated bags on the same profile, instead
of only "-" and the new-bag note. Display-only: it never feeds the
regression or Calibration Accuracy. (This reverses the 2026-08-15
"reset only, never seed" decision — reversed by the owner, recorded in the
changelog.)

A DE1app (Decent Espresso) plugin. After every completed espresso shot it
reads your latest shot from **SDB** and shows a popup recommending your next
grind setting. You enter nothing by hand.

```
┌────────────────────────────────────────────────────┐
│                     Next grind                     │
│                                                    │
│                    13.5 → 13.0                     │
│   finer by 0.5  ·  ● high confidence, 6 shots      │
│                                                    │
│            26.8 s against a 28 s target            │
│                                                    │
│  18 g in  ·  36 g out (1:2.0)  ·  shot 6 on this bag│
│                                                    │
│    [ OK ]     [ Why? ]     [ Curve ]    [ History ]│
└────────────────────────────────────────────────────┘
```

(v3.19.0.) The dot is the confidence colour; a warning (channeling, or "out of
reach by grind") adds an amber ⚠ line under the time. The recipe line appears
when SDB stores dose and yield. **Why?** has the method, slope, fit, the
confidence score and the full technical reason.

## Calibration curve

**Curve** shows what the recommendation is actually standing on. **Back**
returns to the popup.

```
┌─────────────────────────────────────────┐
│           Calibration curve             │
│  30 ┃  ·                                │
│     ┃╲   ·        ┆      target 28s     │
│  ‥‥‥┃‥‥╲‥‥‥‥‥‥‥‥‥‥┆‥‥‥‥‥‥‥‥‥‥‥‥‥‥‥‥‥‥‥ │
│     ┃    ╲ ·   ·  ┆                     │
│  22 ┗━┿━━━━┿━━━━┿━━━━┿━━━━┿━━━━┿━━━━━━  │
│     time (normalized), s                │
│ +1.2┃ ┆    ┆  │ ┆    ┆ │  ┆             │
│   0 ┠─┼────┼──┬─┼────┼─┴──┼─────────    │
│     ┃ ┆    ┆  │ ┆    ┆    ┆             │
│       8   8.5  9   9.5  10   10.5       │
│     residuals, s        grind setting → │
│                                         │
│  R² 0.996  ·  bias +0.01s  ·  spread    │
│  ±0.09s  ·  n=6                         │
│  Residuals are small and evenly spread  │
│  about the line: this calibration is    │
│  behaving.                              │
│                                         │
│      [ Back ]           [ OK ]          │
└─────────────────────────────────────────┘
```

* **Top panel** — every eligible shot on the current bag, the line the model
  solved, a dashed guide at your target time, and a labelled dashed vertical
  at the recommended grind. On the regression rung those two dashed guides
  cross exactly where the fitted line hits your target time — that crossing
  *is* the recommendation. The latest shot is the larger blue dot (the
  Curve's colour has been the shared "info" blue since v3.23.0).
* **Residual strip** — how far each shot sits from that line. Stems to zero,
  so residuals stacked on one side (a biased fit) are obvious.
* **Grind axis** — ticks at readable grind values (0.5 steps on a typical
  range, 0.1 on a tight one), each running a faint gridline through *both*
  panels, so any point or residual traces straight down to the grind that
  produced it.
* **Caption** — `R² · bias · spread · n`, then a plain-language verdict.

**Opening it:** the **Curve** button on the after-shot popup, or — in skins
that support it, such as Lumen — the **Curve** control on the grind tile,
which goes straight there without the popup. Back returns to the popup either
way.

**Why bias and spread, and not just R²?** R² is correlation, not accuracy. A
line can follow the trend closely and still sit consistently off the points,
and through two points it is 1.000 by construction while telling you nothing.
So a high R² with large residuals is called out rather than left to look like
a good result.

**Under 3 shots on a bag, bias and spread are not shown.** The line is solved
*through* the latest shot at that point, so those numbers would describe the
arithmetic rather than your calibration. The view says so instead of printing
a reassuring zero.

The y axis reads *time (normalized)* whenever the numbers were computed from
normalized time — the regression always is, and since v3.11.0 the 1- and
2-shot rungs are too whenever your shots carry scale data. It reads *shot
time* only when no normalization was in play (no scale data, or a
recommendation saved by an older version).

**You do not need to pull a shot first.** If the stored recommendation has no
shot data attached (anything saved before v3.1.0), Curve re-reads the current
bag from SDB using the same read-only query the popup itself uses, and plots
the shots you have already pulled. It only reports a problem if SDB genuinely
has no espresso shots for this bag.

## Install

Copy this folder to:

```
de1plus/plugins/GrindAdvisor/
```

so you have:

```
de1plus/plugins/GrindAdvisor/plugin.tcl
de1plus/plugins/GrindAdvisor/GrindAdvisor.tcl
de1plus/plugins/GrindAdvisor/filelist.txt
de1plus/plugins/GrindAdvisor/README.md
```

Then in the app, enable it under **Settings → App → Extensions** (the exact
menu name varies by skin) and make sure **SDB** is also enabled. Pull a shot.

To trigger the popup manually for testing (e.g. from the Tcl console without
pulling a shot):

```tcl
::plugins::GrindAdvisor::test
```

## How the recommendation is computed (v3.0.0 — Regression Forecast)

There is one built-in method, chosen automatically by how many shots of the
**current bag** you have (it resets when the bag changes). There are no
recommendation modes to pick.

* **1 shot:** nudge the grind from the time error —
  `change = (shot_time − target) / 3.0 × 0.5`, then `next = grind + change`.
* **2 shots:** the same, but the seconds-per-grind-step is measured from the
  two shots (`|Δtime / Δgrind|`), falling back to the default 3.0 when the
  grind didn't move.
* **3+ shots:** a recency-weighted least-squares line is fit through every
  shot of the bag (shot time vs grind, recent shots weighted more), then
  solved for the grind that predicts your target time. Grind Advisor
  assumes a higher number is coarser (faster), as on most grinders; since
  v3.31.5 a line that slopes the other way is not followed (see "When it
  refuses to recommend"). If there isn't enough grind spread to fit a
  line, it falls back to the 2-shot method and says so.

Before fitting, shot times are **normalized** to remove dose/yield weighing
error (using your scale data when present), and shots whose weighed dose or
yield was more than 2 g off are excluded as outliers. When your shots carry
no scale data, the fit runs on raw times. Since v3.11.0 the 1- and 2-shot
rungs use the same normalized series — a 9.6s shot that produced 22.2g of a
38g target is treated as the ~16.4s shot it would have been at full yield,
and the reason says so: *"First shot on normalized time 16.4s"*.

Verified against the reference spreadsheet's "Forecast Method" sheet: for its
10-shot bag the plugin reproduces the exact weighted slope (−4.10 s/grind),
intercept, ideal grind (12.97 → **13.0**), and predicted time (27.9 s). A
single fast shot (grind 13.5, time 19.1 s, target 28) recommends **12.0**.

The **Why?** button on the popup and the **Calculation details** page show
the method used, the learned slope, the model fit (R²), the eligible shot
count, and every intermediate. The possible-channeling warning is
display-only and does not override the recommendation.

## Bag stats — compare how each bag behaved (v3.5.0, card list v3.6.0)

**Bag stats** — on the main page's Actions card and under Advanced → Inspect —
lists your bags newest first as a card list (same look and paging as the
History list: 5 cards per page, ◀ Prev / Next ▶, up to 25 bags), so bags can
be compared at a glance. Each bag card shows:

* **ideal** — the grind its robust fit predicts for your target time,
* **slope** — the bean's seconds-per-grind (Theil–Sen: the median of all
  pairwise slopes, so one channeled shot can't drag the number),
* **drift** — how the bean's shot time moved per day of bag life (beans
  speed up as they degas; shown with 6+ dated shots over 3+ days),
* **on target in N shots** — how quickly the bag was dialed in (±2s),
* shot count and excluded outliers.

A bag only gets numbers when the fit is trustworthy (4+ eligible shots and
at least 1.0 of grind spread); otherwise its card says "No ideal yet" with the
reason — shots pulled all at one grind setting can't calibrate anything.
Since v3.20.0 the ideal (or "Out of reach" / "No ideal yet") is the large
number on the right of each card; the bag name and its dates lead the left
column.
The header shows the **median bean slope** across reliable bags (the number
that carries between bags) and the average R² as an overall fit-quality
gauge. R² itself is per bag and resets when the bag changes.

Long text pages (Help, Calculation details, Diagnostics) paginate
with ◀ Prev / Next ▶ in the bottom bar instead of clipping when the content
outgrows the card (fixed in v3.6.0).

Everything is computed read-only from your saved shots (normalized time,
outliers excluded) and is display-only — it never changes any
recommendation.

## When it refuses to recommend (v3.10.0)

A regression is only worth following if the shot times actually moved with the
grind. Three guards decide that:

**Is the fit worth using?** If it explains less than 30% of the variation
(R² < 0.30) the fit is discarded and the plugin falls back to nudging from
your last shots, saying so plainly: *"Shot times are not tracking grind on
this bag (R2 -0.05 over 13 shots), so the fit was not used."*

Before this, the only test was whether the fitted slope was flat. Noise
produces a steep slope just as easily as a real trend does — which is how a
bag pulled 13 times between 7.5 and 8.2 came to be told "grind at 4.0".

When this guard fires, **Why?** names the method as *"Regression not trusted
(ladder)"* — the recommendation came from nudging your last shots, not from a
fitted line. (Through v3.10.0 that row showed the internal key
`regression_untrusted` instead; fixed in v3.10.1.)

**Does the line point the right way? (v3.31.5)** A coarser grind runs faster,
so a line where the coarser shots ran slower is noise, however tidy it looks.
One slow shot can make three shots fit that way. Such a line is discarded the
same way, with *"Shot times got slower as the grind got coarser on this bag
(slope +9.55 s/grind over 3 shots), so the fit was not used."* Why? names the
method "Regression not trusted (ladder)" here too.

**Is the answer on ground you have stood on?** No recommendation may land more
than half a step outside the range of grind settings that bag has actually
been pulled at. A fitted line is evidence only between the points that made
it. When this bites, the reason says *"held to the grind range actually
tried"*. One exception (v3.36.0): when the last two shots each went past the
end of that range and each still missed the target the same way, you are
walking toward the answer on purpose, and the hold widens to a full step.

Neither guard makes a noisy bag calibratable. If your times swing several
seconds at a fixed grind, the way out is a **deliberately large grind move** —
a full step or two — so the change clears the scatter. The plugin damps every
correction by half and will not suggest that on its own.

## When grind cannot reach the target (v3.18.0)

Some bags never get there by grind. Lykke Bam Bam on *Gentle and sweet* ran
11.1 s at 10.0 and only 15.5 s at 5.7: the profile caps the flow on a weak
puck, so the shot ends at about the same time whatever the grind. Its own fit
(4 shots, R² 0.77, about −1 s per grind number) puts 28 s at grind −7.7,
below anything the grinder can do, yet the popup kept saying "finer by 0.5".

Now, when the forecast regression is trusted (3+ shots at 3+ different
grinds, R² ≥ 0.30, a real slope), its ideal grind lies outside your Grinder
minimum / maximum, and even at that end of the range the line still misses
the target by more than 2 s (the same window Bag stats calls "on target"),
GrindAdvisor says so: **Why?** gets a "Grind reach" row, **Calculation
details** a "Grind reach" line with the fit's time at the end of the range
("at the grinder's end ... within 2s" when it only just misses, "not
assessed" with fewer than 3 different grinds). The 1-shot and 2-shot rungs
never say this: a pair of flow-capped shots looks flat even when finer grinds
would still gain time.

**Bag stats** applies the same range test and 2 s tolerance to its own robust
trend (Theil-Sen over every shot of the bag, no recency weighting), so its
number differs: Bam Bam reads "Out of reach" with "trend ideal −4.0" under
it there, and −7.7 in Why?. When that trend does not track the grind (R²
below 0.30) the card says "No ideal yet" with "times not tracking grind"
instead, and when it rests on fewer than 3 different grinds, "No ideal yet"
with "fewer than 3 different grinds" (v3.18.2; this wording since v3.20.0).
Since v3.31.6 the same "times not tracking grind" applies when the trend's
ideal lands just past the end of the range (within the 2 s): a well-fitted
bag shows that end as its ideal, an untracked one never does.
Such a bag is skipped when a new bag's starting estimate is computed, because
its only "ideal" is the clamped end of the range.
Since v3.37.1 an end of the range that the bag's own shots go past is not
tested at all, here and in the forecast: the setting is wrong, not the bag.

The recommended grind itself does not change. Read-only backtest
(tools/backtest_reach.py on a copy of shots.db, 2026-10-02): of the 93
regression positions since 2026-06-28, exactly the two Bam Bam ones are out
of reach (7.6 and 10.3 s short at grind 0); no other bag is. The popup line
and Lumen's tile follow in the next passes.

## When a shot chokes (v3.25.0)

Hai Goji Hambela's first shot at 4.2 ran 50.1 s and gave 2.1 g of a 38 g
yield: the puck barely let water through and the shot was stopped. Its 50.1 s
is when it was stopped, not how long 38 g would have taken. Grind Advisor left
it out as an outlier (2.1 g is far from 38 g) and only used it when the bag had
nothing else, so it never learned that 4.2 chokes: a later fast shot could send
the next grind straight back to it.

A shot is a **choke** when the cup holds more than 2 g less than the set yield,
and either under half of it or less than the dose (1:1, your Ratio minimum),
after running at least your target time. A short yield you asked for (set
20 g, 20 g out, or a ristretto set below 1:1) is never one.

* The popup, Lumen's tile and the toast lead with it: "Choked: only 2.1 g of
  38 g in 50.1 s, go coarser". History's card reads "50.1 s (choked: 2.1 g of
  38 g)".
* The choke stays out of the shot count, the slope and the fit.
* On that bag, the next grind is never the choked grind or finer. When the
  1-shot, 2-shot or fitted answer lands there, it goes halfway from the choke
  to the finest grind that flowed (ran fast or on target); with no such shot,
  it steps from the choke as a first shot does: `(time − target) / 3.0 × 0.5`,
  the rule that took Coffee Collective Reshad from a 5.5 choke to 25.6 s at
  9.2. A choke at 4.2 followed by a 9 s gusher at 6.0 now gives 5.1 (it gave
  2.8, back past the choke).
* A choke finer than a shot that ran to its yield is not the grind's fault
  (puck prep, a double dose) and sets no limit.
* **Why?** gets a "Choke" row ("next stays coarser than 4.2 (2.1g of 38g in
  50.1s at 4.2)"), **Calculation details** a "Choke:" line.

For skins: two new keys, read with `dict exists` (a recommendation saved before
3.25.0 has neither). `choke_floor` is the coarsest choked grind still in force
on the bag. `choke` is `{grind time yield set_yield cur held how toward}`:
`cur 1` when the shot itself choked, `held 1` when the limit moved `next`
(`how` bisect or step, `toward` the grind it went halfway to). `plain`
carries `choke` ("Choked: only ..." or ""). `reason`, the five method names
and `confidence_band` are unchanged.

Read-only backtest (tools/backtest_reach.py on a copy of shots.db pulled
2026-10-15): all 198 recommendations and 17 Bag stats lines identical to
3.24.0. Two shots are chokes, Goji at 4.2 and Reshad at 5.5, and the limit
never had to move a recommendation in your history.

### When a shot is stopped early (v3.37.2)

A choke is only called a choke once the shot has run your target time. Stopped
before that with almost nothing in the cup, its time says nothing about the
grind, so on a bag with no other shot to go by the grind stays where it is. The
popup, Lumen's tile and the toast say "Stopped early: 3 g of 38 g, not judged",
History "22 s (stopped early: 3 g of 38 g)", and **Why?** has a "Stopped early"
row.

"Almost nothing" is under a quarter of the flow your target needs: 38 g in 28 s
is 1.36 g a second, so under 0.34 (6.8 g at 20 s). A fast shot is far above that
(14 g in 10 s) and still says finer. A cup of 0 g means no scale and is read by
its time, as before. An older choke on the bag still keeps the next grind
coarser than itself. For skins: one new key, `stopped` `{time yield set_yield}`,
only on such a shot.

### How long a choke counts (v3.27.0)

Goji's second choke, at 7.9, gave 1.3 g and was stopped at 34.6 s. The 3.26.0
step read that as a 38 g shot 6.6 s slow and answered 9.0, one step from a
grind that barely dripped; the bag ran 28.6 s at 13.0. A choke's stop time is
only a lower bound, so the step now reads a choke as at least
`target × (2 − delivered share)`: a cup with almost nothing in it counts as
twice your target time, a third of a cup about 1.7 times, and a choke that
already ran longer keeps its own time. Goji 7.9 → 12.4, Goji 4.2 → 8.6;
Reshad's 13.9 g choke keeps its 50.1 s and its 9.2. **Why?** says "counted as
55s". The choke is still never a shot in the fit.

### Repeats at one grind (v3.27.0)

Pull the same grind twice in a row and the next grind comes from the average
of those shots, the first-shot step from that mean, not from the newest shot
alone: Goji at 13.0 ran 28.6 s, then 47.6 s, and 3.26.0 answered 16.2 from the
47.6 s; now 14.7 from the 38 s average. A newest shot that ran on target is
never pulled away by older ones. The popup says "38 s on average over 2 shots
at 13.0, against a 28 s target", and when the newest shot sits 10 s or more
from the others, "Same grind ran 28.6 s and 47.6 s: check puck prep". History
still lists each shot's own time, with the verdict on the average:
"47.6 s (avg 38 s: 10 s slow)". Why? shows a "Shot average" row. New key
`same_grind` `{grind count mean times raw}`.
Backtest on the 2026-10-16 pull: 19 of 201 recommendations move; for the 16
whose bag has a settled ideal, the average miss falls from 0.94 to 0.45 steps
(all 191 scored: 0.57 to 0.53).

## After editing a shot — Recalculate from history (v3.9.0)

**Advanced → Shot data → Recalculate from history.**

Correcting a shot in the Shot History Editor writes `history/<file>.shot` and
nothing else — that plugin never touches SDB, by design. Grind Advisor reads
SDB, so on its own it will never see your correction. Four things stand in the
way, and this button walks all four:

1. **SDB has not re-read the file.** It only rescans changed `.shot` files
   when its `populate` runs — on startup if "Resync database to history on
   startup" is on (it is off by default), or from its own resync button.
2. **The per-bag recommendation is memoized**, and that cache is normally
   dropped only when a new shot lands.
3. **A saved recommendation outranks a recomputed one** while it matches the
   bag you have loaded.
4. **That saved recommendation is reloaded at startup**, so restarting the app
   does not clear it either.

So the button asks SDB to resync, drops the cache, recomputes this bag from
the corrected history, and saves the result over the stored recommendation.
The caption under it reports what happened.

**This is the one action in Grind Advisor that causes a database write** — and
it is SDB writing its own database, through SDB's own resync entry point.
Grind Advisor still runs nothing but `SELECT`. It is a button rather than an
automatic behaviour because the resync rescans your whole history folder.

Pulling a new shot on the bag also brings everything back in step, since that
recomputes and re-saves in the normal way.

## After a grinder recalibration — Grinder recalibrated (v3.26.0)

**Advanced → Shot data → Grinder recalibrated.**

Re-indexing a grinder moves every number on the dial: after the owner's Niche
re-index of 1 Oct 2026, the burr gap that read 3.9 reads 8.9. Bags pulled
before it are still right for themselves, but a new bag's starting estimate
compares bags, and a median of old and new numbers lands on neither dial (Hai
Goji Hambela got "Start ~4.2" from four old-dial bags and two new ones, and
choked). Log the recalibration instead:

- **Last shot on the old dial**: Earlier / Later walk your shots, newest first.
- **Dial moved by**: the new reading minus the old one for the same grind,
  -20 to +20 in 0.1 steps, or **Not sure**.
- **Save** only lights up when something changed; **Remove** asks for a second
  tap; **Back** saves nothing. The pager steps through the logged entries and
  a new one.

What it changes: the new-bag starting estimate and, since v3.38.0, the
recommendation of a bag pulled on both dials. For a new bag's start every shot
up to the logged one counts with the jump added (`g + D` for every
recalibration after the shot). A bag with shots on both sides is read on the
dial of the shot being judged: its older shots get the jumps between them and
that shot, on the popup, Lumen's tile and that shot's History card. **Why?**
then has a "Dial" row ("5 older shots read +5.0 (grinder recalibrated)"), and
the popup follows from the next shot after you save an entry. With **Not sure**
such a bag goes by its shots since the recalibration only. Nothing changes for
a bag wholly on one side. History, Bag stats, SDB and your `.shot` files show
the dial as recorded, so Bag stats still draws such a bag on both dials.

For a new bag's start, with **Not sure**, Grind Advisor
measures the jump from bags you pulled on both sides of it (a common-slope
fit, gushers, plateau pairs, outliers and chokes left out; the median over
those bags); when there is none, it leaves the older bags out, and if nothing
is left the popup says the start is unknown and suggests one shot of a bag you
know. **Never hand-edit grinds in history for a re-index**: log it here.

The owner's own 2026-10-01 re-index ships as the default entry (the last
old-dial shot is the 27 Sep 17:38 Las Brumas shot, +5.0; Bam Bam's and Geisha
Letty's earlier shots had already been edited by hand, so the entry sits
before them). It applies only while the setting has never been saved and only
when that exact shot is in your SDB, so on any other install it does nothing.

The study behind it (2026-10-15, read-only on a copy of shots.db): putting
every bag on one dial cut the starting estimate's error from 3.70 to 2.43
steps with no choke-risk miss; aiming 2 s finer than the median cut the
simulated shots to target from about 4.8 toward 3.5; fancier models were not
significantly better. Goji would have started at 7.9 (median 8.2), not 4.2.

## A new bag from a known origin — same origin (v3.28.0, removed in v3.29.0)

**Removed in v3.29.0** (owner decision: grind estimation is not based on
country or origin at all). Kept here as history; none of it applies now.

A new bag has no shots, so its "Start ~X" is borrowed from bags you already
dialled in. Before 3.28.0 that meant the same coffee, the same roaster, or else
the middle of your six most recent bags. Coffees from one place often grind
alike, so now there is one more step before "all your bags": **bags from the
same country**, when they agree.

- Where a bag grew is read from its **bean name and notes**: a country or a
  well-known region (Ethiopia, Guji, Hambela, Jimma, Daye Bensa, Yirgacheffe,
  Colombia, Huila, Peru, El Salvador, Brazil, India, Kenya ...). Flavour words
  never count ("goji berry", "Brazil nut"), nor do varietals (Bourbon, Geisha).
  A blend naming two countries has no origin.
- It is used only when **two or more** of your bags from that country finished
  **closer together than your bags usually do**. Your Ethiopians settled at
  12-14 on today's dial, so a new Ethiopian starts there. Your Colombians ran
  from 7 to 18, so a new Colombian still starts from all your bags.
- Same coffee and same roaster still come first.

The popup says where the number came from: "Starting estimate: same origin
(Ethiopia, 3 bags)". It is still only an estimate; your first shot on the bag
takes over as always.

Why (2026-10-16, read-only on a copy of shots.db): Hai Goji Hambela's start
said 7.9, the middle of all recent bags, and choked; 13.0 then ran 28.6 s.
Replaying every bag's start in time order, the origin step moved two of 14 bags
with a known ideal grind, both closer (Reshad 1.6 steps off -> 0.6; Goji 7.9 ->
13.1), mean error 2.37 -> 2.30 steps, and in the simulated recalibrations no
start became 2+ steps too fine. That is thin evidence: Reshad is the only scored
bag that moved, and Goji's own ideal is not settled yet. Without the agreement test it made Colombia much
worse (a new Colombian would have started at 17.7 against a real 7.0), which is
why the test is there.

## Defensive SDB handling (read-only)

SDB schemas vary, so the plugin discovers everything at runtime and only ever
runs `SELECT`s:

1. **Connection (v3.30.0).** Once SDB is loaded, it reuses SDB's own open
   connection (the `db` command SDB itself calls, found from SDB's namespace).
   Otherwise it opens its **own read-only** connection
   (`sqlite3 … -readonly true`; there is no read-write fallback) to SDB's
   database file: `::plugins::SDB::db_path` when SDB has its `db_path`
   setting, else SDB's default `[homedir]/plugins/SDB/shots.db`. That one file
   and nothing else: no folder scan. SDB keeps `shots.db` under `[homedir]`
   even on new cores, so this path is SDB's, not the data folder. Advanced >
   Diagnostics shows which source it used ("SDB source: SDB connection ::db",
   "read-only file …" or "not found (…)").
2. **Table.** It lists tables/views and picks the one whose columns best match
   a shot record (must have a grind column and a shot-time column; a timestamp
   is preferred for ordering).
3. **Columns.** It maps logical fields to real column names with ordered
   regexes:
   * grind → `grinder_setting`, `grind…`
   * time/duration → `extraction_time`, `shot_time`, `espresso_elapsed`,
     `elapsed`, `duration`, … (if the value is the full elapsed-time *series*,
     the maximum is used as the total time)
   * dose → `grinder_dose`, `dose…`
   * yield → `drink_weight`, `final_weight`, `yield`, …
   * timestamp → `clock`, `timestamp`, `date`, …
4. **Query.** It selects the latest one or two shots (ordered by timestamp, or
   rowid if there's no timestamp), ignoring rows missing grind or time.

If no usable table or no valid shot is found, it shows a clear error popup
instead of guessing. It never inserts, updates, deletes, or alters SDB.

## Integration notes (the parts most likely to need tweaking)

These are handled with fallbacks, but if something doesn't fire on your setup,
this is where to look:

* **Shot-complete detection.** The DE1app event system
  (`::de1::event::listener::after_flow_complete_add`, else
  `on_major_state_change_add`), plus a leave trace on visualizer_upload's
  `uploadShotData` while visualizer_upload is enabled (SDB inserts the shot
  there then). Duplicate triggers are de-duplicated by the latest shot's id,
  so it pops once per new shot. v3.31.0: the traces come off when you disable
  Grind Advisor and come back when you enable it; the event listener can't be
  removed, so it does nothing while disabled.
* **Popup rendering.** Primary path draws an overlay on the skin's shared root
  canvas (portable across skins); it falls back to a Tk toplevel, then to an
  Android toast / log line. The recommendation is always written to the log via
  `msg` regardless.
* **History button.** Tries common skin history-page names
  (`shot_history`, `history_viewer`, `DSx_past`, …). If yours differs, set the
  right page name in `_open_history` in `GrindAdvisor.tcl`.

## What counts as "the same bag" (v3.7.0)

Calibration is per bag: the ladder counts only shots on the bag you are pulling
now, and resets when you change bag. From v3.7.0 the **profile** is part of that
identity — switching profile starts a fresh calibration, exactly like opening a
new bag, because a different profile is a different extraction and old shots are
not evidence about it.

The key is bean · roaster · origin · roast date · profile, lowercased. A profile
on its own never forms a key: with no bean fields set there is no bag identity
to speak of, and treating the profile as one would make every shot on such a
machine look like the same bag.

From v3.34.0 the profile part is the profile's **family**: copies of your usual
profile that differ only in yield and stage lengths (equal pressures and flow
limit, the same stock parent, pressure curves over the first 30 s within 5 %)
write the family's base title there (the one named like the stock profile, else
the first by name; the bag's label shows the one you pull most), so they share
the bag. A profile with no such copy keeps
exactly its old key. Recommendations for a copy's shot carry a new `family` key
with the base title.

Set `segment_by_profile` to 0 to go back to bag-only identity (families are
then not used).

**On the evidence for this:** replaying the engine over the author's history
gives the same segments and the same ideal grinds either way — it changes
nothing about shots already recorded, so there is no regression risk, and
equally no backward validation. It matters going forward, when the *same* bag is
run on two profiles.

### For skin authors

A skin that reads `::plugins::GrindAdvisor::last_recommendation` directly should
check it still applies before showing the number:

```tcl
if { [::plugins::GrindAdvisor::last_recommendation_is_current] } {
    # show the recommended grind
} else {
    # show [::plugins::GrindAdvisor::new_bag_note] instead
}
```

`current_bag_key` returns the key for whatever is loaded right now. Neither proc
opens the database or touches the filesystem, so both are safe to call from a
refresh path that runs every 200 ms. Both fail safe: when identity cannot be
determined (a recommendation saved before v3.7.0, or a machine with no bean
fields) `last_recommendation_is_current` returns 1, so a usable number is never
blanked by accident.

Recommendations now also carry `bag_key`, `bag_label` and `profile`. These are
identity and display only — no recommendation math reads them back.

### Per-bag recommendations (v3.8.0)

Better than blanking: ask for the recommendation belonging to whatever bag is
loaded, computed from that bag's own shots.

```tcl
set rec [::plugins::GrindAdvisor::recommendation_for_current_bag]
if { $rec eq "" } {
    # this bag has no shots yet -- show new_bag_note
} else {
    # show it exactly like a normal recommendation
}
```

It prefers the saved recommendation when that already describes the loaded bag
(freshest — it came from the shot just pulled) and otherwise computes.
`recommendation_for_bag {bag_key}` does one specific bag.

Results are memoized per bag and the cache is dropped whenever a new shot
lands, so this is safe to call from a refresh path that runs every 200 ms.

Since v3.35.0, when the loaded profile's set yield is more than 1 g from its
family's usual yield, the returned rec is a copy of the bag's whose
`plain short` names the loaded cup ("20 g out loaded: expect about 20 s") and
which carries a new key `loaded_cup` (`yield`, `expect` in seconds or "" outside
15-60 g, `usual`); every other key is the bag's. Read it with `dict exists`.
A choke line, or a rec about the very cup loaded (a 1:1 just pulled), comes
back unchanged. The usual yield costs one SDB read after each new shot (and
after a profile switch while a copy is not yet in the profile book), then none.

A bag with no shots still returns nothing here — see the starting estimate
below for what a skin can show instead.

### New-bag starting estimate (v3.13.0)

For a bag with **no shots yet**, `::plugins::GrindAdvisor::starting_estimate`
returns a display-only starting grind borrowed from bags whose per-bag fit
converged (the Bag stats trust gate: 4+ shots, ≥ 1.0 grind spread,
|slope| ≥ 0.5) on the **same profile**. First rung that yields data wins:

1. `same_coffee` — same bean and roaster (a re-bought coffee) → the most
   recent such bag's ideal grind.
2. `same_roaster` — same roaster → median of those bags' ideal grinds.
3. `same_profile` — any bag on this profile → median of the 6 most recently
   used bags' ideal grinds.
4. none → empty string; show the plain new-bag note as before.

(v3.28.0 had a `same_origin` rung between 2 and 3; v3.29.0 removed it.)

The result dict carries `grind` (rounded to the grind rounding increment and
clamped to the grinder range), `rung`, `bags`, `rung_txt`, `label`
(`Start ~13.5 (est. from 4 bags)`), `reason`
(`Starting estimate: same roaster (4 bags)`) and `sources` (the source bags'
labels). Rules for skins: present it as an estimate — **never with the word
"Recommended"** — and do not call it from a per-tick refresh path (it reads
SDB and is not memoized; call it when the bag changes or a page opens).

The estimate is not evidence: it never enters the regression, never counts
as a shot, and never touches n, the slope, or the Confidence score. Shot 1
on a new bag still runs the normal First-shot rung, which replaces the
estimate with a real per-bag number.

v3.26.0: the bags are compared on today's dial (see "After a grinder
recalibration"), and `grind` is aimed 2 s finer than the median: median −
2 / a̅ on a grinder whose numbers go up as it gets coarser (a̅ = the median
|slope| of the source bags, s per step). The keys above and the `label` /
`reason` formats are unchanged; new keys, read them with `dict exists`:
`median` (the median ideal, rounded), `aim` (the signed shift to `grind`),
`slope` (a̅), `band_lo` / `band_hi` (median ± 1.28 × the source bags'
spread, about ±3 steps; a fixed 2.5 under three bags), `recal` (the
recalibrations in force, `{clock d src}` with src logged, measured or unknown)
and `recal_txt` (one plain sentence each, "" with none). When the estimate is
empty because a recalibration's size is unknown,
`::plugins::GrindAdvisor::starting_estimate_note` returns the plain note
("Start unknown: …"); otherwise "".

v3.28.0 added a `same_origin` rung and a key `origin`; v3.29.0 removed both,
so `rung` is again `same_coffee`, `same_roaster` or `same_profile`.

## Settings

Defaults live in `plugin.tcl` under `::plugins::GrindAdvisor::settings`:

| key                        | default | meaning                                  |
|----------------------------|---------|------------------------------------------|
| `target_time`              | 28.0    | target shot time, seconds                |
| `grind_rounding_increment` | 0.5     | rounding increment for recommended grind |
| `grinder_min`              | 0       | minimum allowed recommended grind        |
| `grinder_max`              | 50      | maximum allowed recommended grind        |
| `popup_delay_ms`           | 1500    | delay after a shot before reading SDB    |
| `popup_theme`              | dark    | `dark` or `light` popup colors           |
| `popup_font_scale`         | 1.0     | multiplier if text looks too big/small   |
| `enable_popup`             | 1       | automatic popup after completed shots    |
| `dose_yield_mode`          | auto    | which dose/yield to report: fixed/actual/auto |
| `segment_by_profile`       | 1       | treat a profile change like a new bag (v3.7.0) |
| `grinder_recal`            | (unset) | grinder recalibrations, `{after_clock D}` each, D a number or `?` (v3.26.0; written only by the Grinder recalibrated page) |

The Regression Forecast method has no tuning knobs — its constants (3.0 s/step
default, 0.5 damping, 0.85 recency decay, 1.8 s/g dose sensitivity, 2.0 g
outlier threshold, 3-shot minimum) are fixed and documented here (the Help page
carried them until v3.21.0; it now explains daily use in plain words).

The reason line under **Why?** names the rung that produced the number:
"First shot" (one shot of the bag, or a second one at the same grind or with
almost the same time: a damped nudge from the time error), "2-shot
calibration" (the pair's seconds-per-grind), "Regression over N shots" (with
the learned slope and the time it predicts at the new grind),
"Regression fallback: <why>" (all shots at one grind, a degenerate fit, or a
slope too flat to use), or "Shot times are not tracking grind on this bag (R2 ... over N
shots), so the fit was not used" (the line explains too little; the nudge from
the last shots is used instead). Calculation details shows every intermediate
value.
(Upgrading from v2.x: the old `recommendation_mode`, `default_seconds_per_step`,
`first_cap`, and `later_cap` settings are gone and any stored values are
ignored.)


## v1.2 safe layout patch

This build changes only the popup layout and History button safety:

* Uses a fixed tablet-safe layout for 1340x800-style screens.
* Draws title, stats, recommendation, and buttons in separate vertical areas to avoid overlap.
* Keeps the History button visible but disables navigation to prevent the blank/white screen until the exact skin history page is identified.
* Does not change the recommendation formula.


## v1.3 notes

This build fixes the Android/AndroWish popup sizing issue by using negative Tk font sizes, which makes fonts pixel-sized instead of point-sized. It also replaces the History button behavior: it no longer guesses or opens the skin's history page. Instead, it shows a safe read-only recent-shot list inside the Grind Advisor overlay.

## v1.6 notes

This build keeps the v1.3 safe-history popup and hook lineage, adds Pass 2
Dynamic Barista recommendation modes, and adds Pass 3 UI polish:

* Settings title/version showed v1.6 in this pass; v1.7 moved version text out of the main title.
* Long recommendation mode values have more room on the main settings page.
* History Display Options can hide/show Recommendation Reason and Bag Shot Number.
* Light popup theme uses a light outer overlay.
* Advanced diagnostics show display-only calculation details for the latest recommendation.

## v1.7 notes

This build keeps the v1.6 behavior and focuses on settings usability:

* Main settings title is exactly `Grind Advisor Settings`.
* Numeric settings are ordered near the top of General Options.
* Help / Guide is available from the Actions column.
* Advanced contains editable tuning settings plus buttons for Diagnostics and Calculation Details.
* Diagnostics and Calculation Details open as separate internal pages.

## v1.8 notes

This build keeps the v1.7 behavior and only polishes main settings spacing:

* General Options no longer crowds the Target shot time row.
* General Options rows use more vertical space on 1340x800-style layouts.
* Numeric fields remain near the top for Android keyboard usability.

## v1.8.1 notes

This tiny patch keeps v1.8 behavior and only adds more vertical spacing below
the General Options header on the main settings page.

## v3.0.0 notes — Regression Forecast method (major behavior change)

The four recommendation modes (Conservative / Normal / Dynamic Barista /
Aggressive New Bean) are **removed** and replaced by one built-in Regression
Forecast ladder — see "How the recommendation is computed" above. The mode
selector and the `default_seconds_per_step` / `first_cap` / `later_cap`
settings are gone; upgrading discards any stored values gracefully. The
method uses every shot of the current bag, normalizes out dose/yield weighing
error, learns the grinder direction from the data, and converges as shots
accumulate. Reproduces the reference spreadsheet's Forecast Method numbers
exactly (rec 13.0, slope −4.10). SDB stays strictly read-only; the popup,
navigation, rinse/flush guards, and the v2.x dose/yield source mode and
Calibration Accuracy gauge are unchanged.

## v2.3.0 notes — dose/yield source mode

New Advanced → "Dose / Yield Source": choose whether the plugin reports your
**set** dose/yield, the **measured** (actual) values, or **Auto** (measured
when plausible, else set — the default). Plausibility bounds (dose min/max,
ratio min/max) are editable settings. The popup, reason line, and Diagnostics
always state which source was used ("dose: actual 18.4g", or
"set 18.0g (actual 0.0g rejected)"). Because the grind recommendation is based
on shot time only, this choice changes what's reported and the ratio — never
the recommended grind. If your shots don't record a measured dry dose, dose
gracefully stays on the set value (Diagnostics shows what was detected).

## v2.2.0 notes — per-shot calculation trace (read-only diagnostics)

Calculation Details now ends with a trace of the latest 5 shots showing
every input and intermediate the recommendation used: time/target/error,
dose, yield, bag shot, seconds-per-step + calibration source, cap tier (and
whether it was hit), raw next grind, final recommendation, and reason.
Nothing about the math changed — the trace recomputes through the same
procs the popup uses.

## v2.1.0 notes — Calibration Accuracy gauge (display-only, no write behavior)

Adds a confidence score (0–100) for the current recommendation, shown as a
10-segment bar with "82% — Good" in the Recommendation card, a caption line
in the after-shot popup, and an explanation on the Help page. The score
combines evidence (how many valid same-bag/recipe shots feed the
calibration, full credit at 5) and consistency (average distance of recent
shot times from target; 0s = full, ≥10s = zero), weighted 40/60. Bands:
0–39 Poor, 40–64 Fair, 65–84 Good, 85–100 Excellent. Fewer than 2 relevant
shots shows "Not enough data"; a new bag resets the score like it resets
calibration. Recommendation math outputs are unchanged — the score is
display-only and never feeds back.

## v2.0.2 notes — glyph + Done ping-pong bugfixes (no write behavior)

Fixes two v2.0.1 tablet findings: the history page's Prev/Next buttons (and
a few other strings) showed bare hex like "25C0" because a build-step `sed`
ate the backslashes out of `\uXXXX` escapes — all six strings restored; and
pressing Done on the main page after visiting Advanced bounced back to
Advanced instead of leaving to Extensions — the return-page capture now
ignores the plugin's own pages, so the genuine entry page always wins.
Everything else identical to v2.0.1.

## v2.0.1 notes — section-card visual grouping (behavior identical, no write behavior)

Adopts the stock DE1app "App tab" look: related controls now sit inside
white rounded section cards with titles, on the grey page background, in two
balanced columns. Main page: Shot Settings (numeric entries, kept in the top
half for the Android keyboard) + Actions on the left; Recommendation + Popup
on the right. Advanced: Calculation Tuning + Popup Tuning cards plus a
full-width Tools card. Help/Diagnostics/Calculation Details text sits inside
a full-width card. Every control keeps its exact v2.0.0 command; Done /
Advanced / all navigation calls are byte-identical.

## v2.0.0 notes — complete UI redesign (behavior identical, no write behavior)

Full facelift on the design system proven in ShotHistoryEditor: one layout
token block (virtual 2560x1600 coordinates, physical-pixel fonts, shared
button font/style, rounded cards). Main settings is now a clean label/value
grid with Done/Advanced in the bottom bar and the two actions (Show Latest
Recommendation, History) in the toolbar; History Display Options,
Diagnostics, Calculation Details, and Help moved under Advanced. The
after-shot popup is a centered rounded card with the grind change as the
hero number, detail rows, reason block, and [OK] [Why?] [History] — Why? is
a new display-only explainer of the already-computed recommendation. The
history list is a standard 5-card page with Prev/Next. Light/dark popup
themes share one layout. Behavior is identical to v1.8.8: recommendation
math, SDB reads (read-only), hooks, validation gates, popup guards, and
Done/Back navigation are unchanged; the navigation fix's temporary DIAG log
lines are removed.

## v1.8.8 notes — Done navigation fixed, root cause confirmed from app source

The actual DE1app source (`de1app-core/`) finally made the bug explainable
instead of guessable. In `de1app-core/dui.tcl`, `::dui::page::load` resets
the internal `page_stack` to a single entry whenever a normal (`default`
type) page loads -- which is exactly what happens when a flush/rinse/steam
flow screen appears -- even while an `fpdialog` settings page is open (the
"only one dialog visible" guard only checks type `dialog`, not `fpdialog`).
When the app re-shows Grind Advisor's settings after the flow ends, the stack
reads `{flow_page, GrindAdvisor_settings}`, so `dui page close_dialog`
"returns" to the flow page. That is the whole bug.

The fix mirrors how Graphical_Flow_Calibrator survives the same scenario,
adapted to fpdialog pages: every Grind Advisor page's `show{}` callback
captures the real page it was opened from (ignoring machine-state flow pages
so an interruption can never overwrite it), and Done navigates to that
captured, existence-verified page via `dui page load` -- the same underlying
call the framework's own `open_dialog` uses -- falling back to plain
`dui page close_dialog` whenever nothing valid was captured. Navigation
errors are logged, never swallowed. One `DIAG Done -> ...` log line remains
for tablet verification and will be removed next pass. Recommendation math,
SDB reads, popup logic, and settings semantics are unchanged.

## v1.8.7 notes — diagnostic logging only, no behavior change

Confirmed on-tablet: v1.8.6 fixed the crash, and the original, milder bug is
back as expected -- after a flush interruption while in settings, Done lands
on the flush screen instead of leaving settings. Since three fix attempts in
a row each guessed wrong, this version adds read-only `msg` diagnostic
logging (`GrindAdvisor: DIAG ...`) at plugin entry, at every machine-state /
page-display change, and immediately before/after `dui page close_dialog` in
Done. No navigation behavior changed. **To help find the real fix:**
reproduce the bug (settings → flush → stop → Done lands on flush), then
check the DE1app log for the `GrindAdvisor: DIAG` lines around that sequence
and share them -- that will show what page the framework considers
"current" at each step, which is what's needed to fix this for real instead
of guessing again.

## v1.8.6 notes — Done reverted to plain `dui page close_dialog` (no SDB write behavior)

v1.8.5's fix crashed with the same DE1app "A_Flow" plugin-load error on
*every* Done press, not just after a flush. Root cause: `dui page load`
does not correctly exit an fpdialog-type page on this DE1app build --
Grind Advisor's settings pages are all `-type fpdialog`, while
Graphical_Flow_Calibrator's pages (whose pattern v1.8.5 copied) are plain
top-level pages, so its `dui page load` approach doesn't transfer here.

Since three different navigation "fixes" in a row (v1.8.3, v1.8.4, v1.8.5)
each broke Done in a new way, this version reverts to the one mechanism
proven to work reliably for fpdialog pages: a bare `dui page close_dialog`,
exactly as every reference plugin (SDB, visualizer_upload) uses it, with no
fallback page, no capture, and no extra logic. This restores the original
(pre-v1.8.2) Done behavior: normal use works cleanly again, though the
original narrow stale-page-after-a-flush-interruption issue may resurface in
that specific case. That is a minor navigation nuisance, not a crash, and is
far preferable to the last three attempts. Fixing the original interruption
case for real needs on-tablet investigation of the correct fpdialog-aware
navigation call before trying again. Recommendation math, SDB reads, popup
content, and the v1.8.2 popup guards are unchanged.

## v1.8.5 notes — Done/Back navigation converged with a working reference (no SDB write behavior)

v1.8.2 through v1.8.4 each patched Done/Back navigation differently (stale
flow screen, then a plugin-load crash, then a silent no-op). This pass
throws all of that away and instead copies the exact pattern already proven
to work for this scenario in `plugins/Graphical_Flow_Calibrator`: a plain
variable holding the page to return to (defaulting to the literal page
`extensions`, captured unconditionally when the user genuinely opens Grind
Advisor), and Done doing one unconditional `dui page load <page>` call --
no `dui page close_dialog`, no post-hoc "is this page transient" check, no
silently swallowed errors (navigation failures are now logged). Every
Done/Back button in the plugin (main settings, Advanced, Help, History
Display Options, Diagnostics, Calculation Details) uses this same mechanism.
Recommendation math, SDB reads, popup content, and the v1.8.2 popup guards
are unchanged.

## v1.8.4 notes — Done fallback plugin-load bugfix (no SDB write behavior)

This patch fixes a bug introduced by v1.8.3: pressing Done on the main
settings page after a flush interruption could show a DE1app error about an
unrelated plugin ("A_Flow") failing to load.

Root cause: the v1.8.3 fallback navigated, in the rare case where closing
the dialog still left a transient flow screen on view, to a page name it had
captured from the app at plugin-preload time. That captured value was not
guaranteed to be an ordinary page, and on at least one tablet it made the
app's page loader fall through to its plugin-enable machinery instead.

Fix: that captured/computed fallback is gone. The main settings Done button
now closes exactly like every reference plugin's Done button
(`dui page close_dialog`, no arguments), and only force-navigates, if still
needed, to the literal static page name `GrindAdvisor_settings` -- the exact
same known-safe fallback already used by every sub-page's Done button. No
page name is ever captured, computed, or empty; no call can reach plugin
enable/load machinery. Recommendation math, SDB reads, popup content, and
the v1.8.2 popup guards are unchanged.

## v1.8.3 notes — Done/Back stale-page bugfix (no SDB write behavior)

This patch fixes a bug where, after starting and stopping a flush (likely
also rinse/steam/hot water) while sitting on any Grind Advisor settings page,
pressing Done would land on the flush screen instead of leaving settings.

Root cause: Done/Back buttons relied entirely on the framework's generic
`dui page close_dialog` to reveal the right page. That framework bookkeeping
gets pointed at the transient flow screen by the interruption, so closing
the dialog correctly closes it but reveals the wrong page underneath.

Fix: the main settings page now captures the real page it was opened from
(only at genuine entry from Extensions, never re-captured mid-visit), and
every Done/Back button checks the page left on screen after closing; if it
still looks like a machine-state/flow screen, it force-navigates back to the
correct page instead — either the captured entry page (main settings) or the
main settings page itself (every sub-page). No page name is guessed; the
fallback is always either a real page the user was actually on or a page
this plugin owns. Recommendation math, SDB reads, popup content, and the
v1.8.2 popup guards are unchanged.

## v1.8.2 notes — rinse/flush bugfix (no SDB write behavior)

This patch fixes two bugs and does not touch recommendation math, settings
semantics, or SDB write behavior (still read-only / SELECT-only):

* **Non-espresso rows no longer trigger anything.** A validation gate rejects
  rinse, flush, backflush, clean/cleaning, descale, hot water, water, steam,
  skip, dummy, and calibration rows (detected from profile title / beverage
  type columns when the schema has them), shots under 5 seconds, and rows
  missing grind, dose, or target yield. This applies to the automatic popup,
  history, and "Show Latest Recommendation".
* **No more stuck screens.** A popup re-entry guard (`popup_active`) stops a
  second popup from opening, self-heals if the popup widget disappears, and
  is force-reset whenever the machine starts a flow (rinse/steam/water/etc.)
  or the user navigates to a different page — so a stuck flag can never
  permanently block the UI.
* **Automatic popup is suppressed on settings pages.** If a shot completes
  while you're in a settings/extension page, the recommendation is computed
  and saved silently; open "Show Latest Recommendation" to see it.
* **"Show Latest Recommendation" now really means latest.** It searches
  backward through the filtered, valid-espresso-only shot list, so it always
  skips rinse/flush/steam rows instead of grabbing the newest SDB row
  regardless of type.

</details>
