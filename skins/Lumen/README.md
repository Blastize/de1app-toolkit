# Lumen

**A glass dashboard home screen for the Decent DE1: grind recommendation, last shot, shot graph and next-shot beans, without opening Settings.**
Version 0.68.1 · a skin for the Decent DE1app · by Blastize

![The Lumen home screen in a custom theme: grind tile, last shot, live graph, next-shot strip, and the taskbar with three favorite profile names, the loaded one glowing](docs/home_custom_theme.png)

**Home.** The recommended grind and how sure it is, the last shot, the shot graph, and the bean, grind, dose and yield for the next shot. The three profile names on the taskbar are favorite slots: one tap loads the profile, and the loaded one glows.

![The default dark theme home screen](docs/screenshot.png)

**Dark, the default.** Light, the presets and your own colours are behind the THEME row's Change button.

![A red banner over the graph card: CLEANING PROFILE LOADED, Cleaning/Forward Flush x5; Gentle and sweet comes back at 18:31, tap to switch back now](docs/cleaning_banner.png)

**Never brew on the cleaning profile.** While a cleaning profile is loaded, a red banner says so. After Maintenance Tracker's Start it also says when your espresso profile comes back, and one tap brings it back now. If it did not come back on its own (the app restarted mid-clean, say), the banner says so, and the same tap brings it back. If Maintenance Tracker refuses the tap (unsaved changes to the profile, say), the banner says why.

![Grind Advisor's after-shot popup on Lumen's glass, in the theme's colours](docs/glass_popup.png)

**Glass popups.** Grind Advisor's Shot analysis and Calibration Curve float on frosted glass over the live page, in your theme's own colours.

![The custom theme picker: base, backdrop and accent swatches, presets and a live preview](docs/theme_picker.png)

**Your own colours.** Dark or light base, a backdrop tint and an accent, six presets, and a preview painted from the home page itself. Every page switches at once.

![The settings page: brew, steam, flush, hot water, theme, bags to cycle, clock and low water](docs/settings.png)

**Settings.** Brew temperature, steam, flush, hot water, theme, how many recent bags the home strip cycles through, clock format, low-water warning.

![The home screen on a light custom theme: warm cream page, blue accent](docs/home_light_custom.png)

**Light, in your colours.** The same home on a light base with a warm backdrop and a blue accent.

![Grind Advisor's popup on the light theme's glass](docs/glass_popup_light.png)

**Glass follows the theme.** The popup on the light theme: pale frosted glass, the page still visible around it.

## Install

Copy the folder to `de1plus/skins/Lumen/`, restart the app, pick **Lumen** under Settings > App > Skin. Built to work with Grind Advisor, DYE, Bean Scanner, Shot History Editor, Maintenance Tracker and SDB; each is optional.

## Safety

Lumen writes only the app's own settings through the app's own calls (temperatures, volumes, its theme and favorite slots), plus, on a custom theme, the backgrounds it paints, kept in its own cache in the app's data folder (`skin_settings/Lumen/cache/`). It never touches shot files or the shot database and never starts a flow on its own.

<details>
<summary><b>Full reference and version notes</b></summary>

## Reference

A glass dashboard skin for the Decent DE1, by Blastize.

Lumen replaces the home screen with a dashboard: the current grind
recommendation, the last shot, the shot graph, and the beans for the next
shot — all reachable without going into Settings. It is built to work with
GrindAdvisor, DYE, Bean Scanner, ShotHistoryEditor, MaintenanceTracker
and SDB.

**Version 0.68.1 — every page built, baked and running on the tablet.**

New in 0.68.1: **Set dose reaches the shot.** With DYE turned on, a dose
set from the scale showed on the home screen, but the shot was saved with
the old dose. Now the shot is saved with the dose you see, as it already
was with the + and - buttons.

Earlier, 0.68.0: **the grind follows the bag.** When you step through your
bags with the bag arrows, the next-shot GRIND is set to the number the
grind tile shows for the bag you land on: its recommended grind, or its
starting estimate when the bag has no shots yet. A bag with no number
("--") leaves the grind as it was. You can still change it with + and -
afterwards; it is only set again the next time you change bags with the
arrows. Needs Grind Advisor.

Earlier, 0.67.0: **tap the weight to tare.** With your scale connected and
its weight showing on the home screen, tap the weight box: the scale goes
to zero and a short "Tare" note appears. Two quick taps count as one. With
no scale connected the same tap still reconnects it, as before. It never
tares while water is flowing (the app tares on its own before a shot).

Earlier, 0.66.0: **a step for dose and yield too.** DOSE and YIELD now have
their own **Step 0.1** link at the right of the label, just like GRIND:
tap it for 0.5 or 1.0. Each of the three keeps its own step, so you can
move the grind in halves, the dose in tenths and the yield in whole
grams. As with the grind, a 0.5 step first rounds to the half (a dose of
18.2 goes to 18.5 or 18.0), then moves in halves.

Earlier, 0.65.0: **smoother grind, dose and yield buttons.** A tap is
exactly one step, and the number changes the moment your finger lands,
instead of up to a fifth of a second later. Hold a button to keep going:
after a short pause it repeats and speeds up, and it stops as soon as you
lift. Quick taps no longer jump to bigger steps on their own. The new
values are saved once you stop, not on every tap, which was what made
fast tapping stutter. And the grind's step is yours to choose: tap
**Step 0.1** beside the GRIND label for 0.5 or 1.0 (handy for grinders
with half or whole clicks). With 0.5, a grind of 15.1 goes to 15.5 or
15.0 first, then moves in halves.

Earlier, 0.64.9: **two small fixes.** A number that reads as infinite (a
broken value in a shot or a bag) now reads as no value instead of
putting an error in the log. And the cleaning banner forgets Maintenance Tracker's
last answer whenever a profile is actually loaded, wherever you load it,
so going to another profile and back to the same cleaning profile from
Settings no longer brings an old "Not switched back" line back.

Earlier, 0.64.8: **no stale errors left behind for the app's log.** The
home screen reads the machine's state five times a second, and some of
it is routinely missing — the water level's last contact before the
machine has ever connected, the steam, water and flush timers after a
shot. Lumen used to try each read and quietly swallow the failure, which
left an old error message lying around that the app could later print
as a confusing "BLE error info" line. It now checks first, so the home
screen's regular reads leave none behind (tested in six machine states,
from never connected to after a shot). The screen looks the same.

Earlier, 0.64.7: **the cleaning banner forgets an old answer.** When
Maintenance Tracker turned down a tap on the banner, its "Not switched
back" line could come back on a cleaning profile you loaded much later,
or show a later run's refusal as the answer to the old tap. Lumen now
drops that answer as soon as the banner goes away, and never shows it on
a different cleaning profile.

Earlier, 0.64.6: **quieter with the plugins and the Auto theme.** If you
use Dark or Light and your saved custom colours are an Auto set, opening
the theme picker no longer looks up sunrise and sunset; that happens only
when you tap Auto, or press Done on an Auto set. DYE's next-shot values
count only once DYE has really started, so values it left behind are
never shown or changed. If Grind Advisor or Maintenance Tracker fails
while the home screen asks it for the grind tile or the maintenance dot,
the log now says so once (it used to say so five times a second, or not
at all), and an answer Lumen cannot read is simply ignored.

Earlier, 0.64.5: **the cleaning banner says when the switch-back is
refused.** With Maintenance Tracker 0.33.2 or newer, a tap on the banner
that Maintenance Tracker turns down — the profile has unsaved changes,
say, or the machine stayed busy for ten minutes — no longer looks like
nothing happened: the banner reads "Not switched back: unsaved profile
edits · Tap to try again" until the run or Maintenance Tracker's answer
changes. If your profile could not be loaded at all, it says so and asks
you to pick your profile. Older Maintenance Tracker versions show the
banner as before.

Earlier, 0.64.4: **nothing reaches a plugin that is switched off.** The app
loads the code of every installed plugin, even the ones you have not
turned on, so "installed" is not "running". Lumen now asks the app whether
each plugin is actually on before it talks to it: Grind Advisor's tile and
estimate, Maintenance Tracker's dot and cleaning banner, DYE's next-shot
values, Bean Scanner, Shot History Editor and Drink Menu. A plugin that is
off when the app starts shows nothing on Lumen, and tapping its button
does nothing (the app's log says it is not loaded). One you switch off in
Extensions keeps running until the app restarts, and Lumen follows it. The
cleaning banner never names a switch-back time that has already passed, and
its tap does nothing while Maintenance Tracker is off. Opening the theme
picker with a Dark or Light set saved no longer looks up sunrise and
sunset (with an Auto set saved it still did until 0.64.6). And if you turn
SDB on while the app runs, the bag dots follow its next shot save without a
restart.

Earlier, 0.64.3: documentation only. The safety notes now say exactly who
writes what: Lumen writes only its custom-theme cache; the app's own image
code still saves rescaled copies of Lumen's shipped art into the skin's
screen-size folder, as it does for every skin.

Earlier, 0.64.2: **quiet with the plugins you don't use.** Lumen now looks
up sunrise and sunset only if you use the Auto theme, and asks the
tablet for its location only on a real Android tablet. It prepares DYE's
theme only when DYE is installed. It reads your bean bags from SDB, and
refreshes DYE's next-shot summary, only when that plugin is turned on
(a new app install has SDB but leaves it off), so nothing logs an error
when they are missing or switched off. The app build no longer ships
the 1340x800 copies of the backgrounds: app updates clear that folder on
1340x800 tablets anyway, and the app rebuilds it from the 2560x1600 art
on first use (that is how the app's image code works, and it has done so
for other skins on my tablet; not yet watched with Lumen).

Earlier, 0.64.1: **the cleaning banner never names a time that has gone.**
Since Maintenance Tracker 0.32.0, a cleaning run left loaded by an app
restart (or one Maintenance Tracker could not safely switch back from)
stays loaded until you switch back yourself, but the banner still said
"Gentle and sweet comes back at 12:29 AM" long after 12:29. With
Maintenance Tracker 0.33.0 or newer the banner now asks Maintenance
Tracker where the run stands: before the run it says when your profile
comes back, during the run "comes back after the run", and once it will
not come back by itself, "Gentle and sweet did not come back · Tap to
switch back now". The tap works as before. With an older Maintenance
Tracker nothing changes.

Earlier, 0.64.0: **your custom theme's backgrounds live in the app's data
folder.** The backgrounds Lumen paints for a custom theme, and their
stamp, now go to `skin_settings/Lumen/cache/<width>x<height>/` in the
app's data folder instead of the skin's own folder, which newer app
builds keep read-only. After updating, a custom theme is painted once
more at the first start (7 to 18 seconds; the other half of an Auto set
at its first switch), then never again until you change its colours.
The copies older versions left in the skin folder are simply not used
any more. Shot history is read through the app's data folder too. And if
an app update clears the skin's screen-size folder, Grind Advisor's glass
popup now rebuilds its glass on the first open instead of turning opaque;
on a 1280x800 tablet the popup now gets glass on Dark and Light as well
(both worked out from the app's code and checked offline, not yet seen
on a tablet).

Earlier, 0.63.2: **ready to ship with the app.** Lumen now has a
`filelist.txt`, the list the de1app build uses to pick which skin files go
into the app: the skin code, the sunrise table, the pre-drawn backgrounds
for 1340x800 and 2560x1600, the skin-picker icons, and the Inter fonts
with their licence. Docs, screenshots and dev tools stay out. The number
font, Noto Sans Mono, now comes from the copy the app already ships with
its Streamline skin (the same file, byte for byte), so the app carries it
once; Lumen's own copy is only a fallback for hand installs. Nothing looks
different.

Earlier, 0.63.1: **a new bag's starting estimate follows its notes.** Grind
Advisor 3.28.0 could start a new bag from your bags of the same origin when
the bag's notes named its country, and the grind tile now picks up a notes
change on the next screen refresh, as Grind Advisor's popup does. Grind
Advisor 3.29.0 dropped the origin step again, so today the notes do not
move the start; the tile still refreshes when they change, which costs
nothing.

Earlier, 0.63.0: **a new bag's starting estimate follows a grinder
recalibration, and shows its likely range.** Grind Advisor 3.26.0 keeps a
log of grinder recalibrations (Advanced > Shot data > Grinder recalibrated)
and puts every older bag on today's dial before it suggests where a new bag
should start. Until now the grind tile kept the start it had worked out
before you saved or removed an entry there, up to the next bag change or
app restart; it now picks up the new start on the next screen refresh. The
tile's bottom line names the range the start is likely to fall in, where
it came from: "Likely 7.1 to 9.7 · this profile (6 bags)". With an older
Grind Advisor it still reads "Starting estimate: ...". When Grind Advisor
cannot give a start because a recalibration's size is unknown, the line
reads "Start unknown: grinder recalibrated"; tap the tile for Grind
Advisor's full note and what to do about it. The tile never calls an
estimate "Recommended".

Earlier, 0.62.2: **the bag arrows switch the bag, or say they could not.**
If you put a bag's newest shot in the Shot History Editor's trash, the
arrows on the next-shot strip could no longer move onto that bag: the chart
showed the bag, but the bean name, the dots and the grind tile stayed on the
old one, and a shot pulled then was saved under the wrong bean. The arrows
now take each bag from its newest shot that is still in history (a real
espresso when there is one; a bag that only has cleaning runs or short
shots stays reachable). A switch is reported only when the next-shot bean
really changed. If it did not, nothing moves and the log says why. The
chart then shows the same shot the bean came from.

Earlier, 0.62.1: **Sleep is the power symbol, and the words read one way.**
The taskbar's sleep button (far left, same place, same tap) now shows the
standard power symbol instead of the moon, which the plugins use for their
dark theme. Everything Lumen writes follows the toolkit's one copy style: a
cut name or note ends in a real ellipsis (…) instead of three dots, two
facts on one line are joined by a middle dot ("Start ~13.5 (est. from 4
bags) · pull a shot to calibrate", the bean notes' lines, "No shot data yet
· pull a shot"), the theme progress reads "Applying Light theme…", and the
tank-empty page's button reads "Exit app".

Earlier, 0.62.0: **text at its design size, one set of status colours, dates
in your clock format.** Lumen's text used to come out at 92% on the tablet
(its size was taken from the screen height Android reports, 736 instead of
the app's 800); it is now drawn at its design size -- titles 40 px, body
19, captions 16 -- from the same screen size the layout uses. The places
that would have crowded were re-spaced: the grind number and its note, the
change ("finer by 0.5") in the body size, the next-shot bean name and the
last-shot name cut to fit their row instead of wrapping, a wider GRIND
column on the last-shot card, the cleaning banner (its right line in the
caption size, the profile names cut to fit), and the theme picker's header
and sun line. The good / amber / red colours are the ones GrindAdvisor,
MaintenanceTracker and DrinkMenu now share (light theme: a deeper green,
amber and red; dark theme: a lighter, coral red), and the cleaning banner
keeps one red face in every theme. Dates follow the settings CLOCK row
everywhere: the last-shot card reads "Mon Sep 29 09:29 PM · 4 days ago",
the cleaning banner's "comes back at 08:17 PM" and the picker's "Sunrise
06:10 AM" use 12 hours when the taskbar does. The theme miniature shows the
tile as it is now (chip word and "12 shots on this bag"), and the theme
progress pill counts "DYE page 3 of 7".

Earlier, 0.61: **the grind tile speaks plain words** (with GrindAdvisor 3.19).
The header reads NEXT GRIND, the change reads "finer by 0.5" instead of
"-0.5" (right-aligned, so a quarter-step grind like 12.25 never crowds it),
the line under the number says what happened in barista words ("15.5 s,
target 28 s: go finer", or "28 s is out of reach by grind: change dose or
yield"), the chip says how sure the number is (Low / Medium / High / Very
high, or First shot / Estimate) instead of the method, and the footer counts
the shots it stands on ("4 of 5 shots on this bag") beside the same coloured
dot as before. The method, slope and fit are one tap away under Shot
analysis -> Why?. Also fixed: stepping past the newest or oldest bag no
longer writes an empty error line to the log. With an older GrindAdvisor the
tile keeps its earlier note.

Earlier, 0.60.0: **Clear favorite profiles can be undone.** One tap still
empties the three slots at once, but for six seconds the link then reads
"Cleared. Undo"; a tap on it puts the cleared favorites back. A double
tap does not undo itself (the second tap within half a second is ignored),
and leaving the page or waiting six seconds makes the clear final. The undo
lives in memory only: if the app is closed in those six seconds, the
favorites stay cleared, exactly as the screen said.

0.59.2: **bigger targets for the − / + pills.** Every stepper pill
and the bag arrows answer a tap over 64 × 80 px now (it was the 44 × 48
pill itself), reaching into the value between the pills and above and
below, so a thumb that lands beside a pill still steps it; the pills look
the same and the tap glow stays on the pill. On the settings page, Steam
and Hot Water choose their mode on a two-part pill, [TIME | FLOW] and
[TEMP | VOL], with the selected half filled.

New in 0.59.1: **every text reads on what it sits on.** Text colours are
checked against the real surface under them (the accent-lit grind tile,
the glow behind the timers, the pills) and only deepened on light glass,
or lightened on dark, as far as needed; the confidence band shows its
verdict as a coloured dot beside the words.

New in 0.59.0: **Auto follows the sun.** With the Auto base, the glass
turns light at today's sunrise and dark at today's sunset where your
tablet is, so it moves with the seasons. The position comes from the
tablet's time zone (Settings > General management > Date and time on
Android), or from its location when the zone is not known; nothing about
it is saved. The picker shows today's times ("Sunrise 06:09 AM  Sunset
06:10 PM", in the CLOCK row's 12 or 24 hours since 0.62.0); they are no
longer tapped to set. If neither source is
available, the fixed times (07:00 and 19:00 unless set earlier) stay.

New in 0.57.0: **the taskbar, re-laid out.** Sleep (the moon then, the
power symbol since 0.62.1) sits alone
at the far left where a stray tap finds nothing else; the date sits under
the time with the water level beside it; the four remaining icons close up
at the right edge; the wordmark is gone. The three favorite slots now show
their **profile names**, centred, cut with an ellipsis when long: a dim
`+` is an empty slot, grey is a set one, and the loaded profile's slot
reads in crema over a soft **halo** that follows the profile wherever it
was chosen. Tapping a slot moves the halo there the instant you touch it.

New in 0.56.0: **Auto glass.** The colour picker's BASE row offers Dark,
Light or Auto. With Auto, your own colours sit on light glass from one
time of day and on dark glass from another (tap a time to step it by 30
minutes; 07:00 and 19:00 to start), and Done draws both looks at once so
the change of glass is instant. The flip happens on the home screen
while the machine is idle, never mid-shot.

New in 0.54.0: the THEME row's button reads **Change** and opens the
colour picker, where Lumen dark and Lumen light sit among the presets;
the old Dark → Light → Custom cycle is gone. The caption names the theme
on screen.

New in 0.52.0: **truer custom accents.** The accent colour is now kept
readable on the tinted card it actually sits on (the hero number, Done,
Steam and Water), not only on plain glass; on light bases that lifts a
few combinations that used to wash out. The white / black accent swatch
now really gives white on a dark base and near-black on a light one,
and survives being saved. Existing custom sets are redrawn once at the
next start.

New in 0.51.0: **a roomier colour picker with 52 swatches and a true
preview.** Backdrop and accent each offer two rows of thirteen: a neutral
(grey backdrop; white or black accent), brown and taupe, and the twelve
hues both tinted and rich (backdrop) or vivid and muted (accent). The
preview is the home page itself, painted by the theme's own painter from
the colours you are choosing, with chips of the derived page, glass, text,
accent and chip colours beneath it.

New in 0.50.0: **a wait pill while a theme applies.** Switching a theme
takes a few seconds (the DYE pages are rebuilt, and a new custom set is
painted first); the screen no longer just stops — a pill in the middle
names each step as it goes.

New in 0.49.0: **glass popups in your own colours.** Grind Advisor's
Shot analysis and Curve popups over a custom theme used to show the dark
theme's home art around and through the card; the custom theme now
paints its own frosted slab and dimmed scrim beside its backgrounds and
serves them to the popup.

New in 0.48.0: **DYE follows the theme.** The Describe Your Espresso
editor and its dialogs now take the new colours the moment you switch,
like every Lumen page; nothing waits for the next launch any more.

New in 0.47.0: **themes switch live.** Tap THEME and the page you are on
changes to Dark, Light or Custom on the spot; tap Done in the colour
picker and every page takes your colours at once. No more quitting and
reopening the app. The first time a set of custom colours is chosen the
tablet paints its five backgrounds, which takes a few seconds; after
that they are reused.

New in 0.46.0: a **Custom theme**. Beside Dark and Light, the THEME row
now cycles to Custom, and its caption opens a picker where you choose a
base (dark or pale glass), a **backdrop** tint and an **accent** colour
from twelve swatches each, or one of six presets. A preview card repaints
on every tap. The backgrounds are painted on the tablet itself the first
time, so nothing is baked ahead of time. Labels and the accent are
guarded for contrast whatever you pick.

New in 0.45.0: a **LOW WATER** row on the Lumen settings page sets the
tank level under which the taskbar's water reading turns amber (100 to
800 ml in 50 ml steps, default 300). It fills the slot the DECENT APP row
left empty, so both settings columns are four rows again.

New in 0.44.0: the **tank-empty page** is a Lumen page. When the machine
runs dry it used to drop into the default skin's cracked-earth photo; now
it shows a glass panel with "Please add water", the app's own "Touch
screen to retry" hint, and the live tank reading so you can watch the
level rise as you pour. The three taps are exactly the stock ones: the
screen retries, bottom-left exits the app, bottom-right is Ok.

New in 0.43.1 (polish): the confidence band is coloured by what it says
(green for Good, amber for Poor), the LAST SHOT card says **when** the
shot was pulled, the chart legend carries each curve's final value with
its unit, the water readout turns amber under 300 ml, the scale box says
"Tap to retry" instead of "Connecting" forever, the espresso page shows
the target under the live weight, and the tertiary text is a step
brighter for contrast.

New in 0.43.0: the chart and the LAST SHOT card show the last **real**
shot of the loaded bean. A cleaning run (or a backflush, calibration,
descale, or an abort under 5 s) is saved by the app exactly like a shot,
so it used to take over the home page until the next espresso; now it is
skipped at startup, when a Shot History Editor change reloads the page,
when the bag cycler switches bags, and the moment the cleaning run
finishes. The card also names the bean the shot file records, so a fresh
bag with no shots yet shows the previous bag's last shot under that bag's
own name.

New in 0.42.0: the stock app settings are one tap away again, behind a
**drawn side view of the DE1** in the taskbar slot the old sliders glyph
held (0.41.0 had briefly moved them behind a settings-page row — two
taps — after the gear-next-to-sliders ambiguity was fixed). The icon is
vector strokes in the palette ink: body, tilted screen, group head,
drip tray.

New in 0.40.0: a taskbar button, the **mug**, opens the Drink Menu
plugin's grid (Done returns straight to the home page). The water
readout moved 72 px left to make room; nothing else changed. If the
Drink Menu plugin is absent or disabled the tap only logs a line.

New in 0.39.0: Lumen offers plugins a baked **glass material**
(`::lumen::glass_material`) so overlays like GrindAdvisor's after-shot
popup can render as an iOS-style frosted card showing the home screen
through it. Provider only — nothing visible changes in Lumen yet, and on
any other skin the popup stays opaque.

New in 0.38.0: a freshly scanned bag with no shots shows GrindAdvisor's
**starting estimate** on the grind tile — header STARTING ESTIMATE, a `~`
before the number, an Estimate chip, and the source ("Starting estimate:
same roaster (4 bags)") — instead of just `--`. It is display-only and
disappears the moment the bag's first real shot produces a calibration.

Since 0.30.0 the top of the screen is a **taskbar** (re-laid out in
0.57.0): the power symbol (sleep) alone at the far left, a live clock over the date
(12/24-hour and day-month/month-day formats, chosen on the settings CLOCK
row) with the water level beside it, the three favorite profile names
across the middle, and mug / wrench / gear / DE1 icons at the right — Drink
Menu, plugin maintenance, Lumen settings and the stock app settings (a drawn
side view of the machine). A
**maintenance dot** at the wrench turns amber or red when the
MaintenanceTracker plugin says something is due or overdue. The old side
panel is gone; the bean strip runs the full width, and the chart lost its
toggle pills — it is always smooth, always showing stage lines. Every tap
answers with a **press flash** fitted to the control: a neutral chip behind
buttons and text links, an outline for the grind card.

Earlier milestones: the home page follows Shot History Editor edits
(0.28.0); the LAST SHOT card reports what the shot file records, so
corrections show up (0.24.1–0.25.0); every page has a pre-rendered frosted
background and the strip carries the bag cycler (0.18.0–0.23.x). The full
story is in the CHANGELOG.

## The home screen

Everything above is one page: the grind recommendation with its method and
confidence, the last shot's numbers, the full shot graph, and the next shot's
bean and targets. A light theme ships alongside this dark one — it is not an
inversion, since on a pale ground the panels have to sit *brighter* than the
backdrop and let the shadow do the separating.

## What the home screen does

| Tile | Shows | Tap |
|---|---|---|
| Taskbar (top) | Live clock over the date, and the water left in the tank in mL — amber under 300 ml, blank when no machine is connected | The five icons: power symbol (far left, alone) = sleep; at the right, mug = Drink Menu, wrench = MaintenanceTracker's card list, gear = Lumen settings, DE1 side view = the stock app settings |
| Favorite profiles (taskbar, three slots across the middle) | Each slot shows its profile's name, centred and cut with an ellipsis when long: a dim `+` is an empty slot, grey is a set one, and the loaded profile's slot reads in crema over a soft crema halo | Tap an empty slot to store the profile loaded now; tap a set slot to load its profile (refused while the machine is running). Put your backflush profile in one and a cleaning run is one tap plus the GHC button. "Clear favorite profiles" on the Lumen settings page empties all three, with six seconds to undo |
| Maintenance dot (at the wrench) | Amber when a maintenance item is due soon, red when one is overdue — driven by the MaintenanceTracker plugin's status; blank when all is well or the plugin is absent | — |
| Cleaning banner (top of the graph card, 0.58.0) | A red strip while a cleaning profile is loaded: "CLEANING PROFILE LOADED" and its name, plus which espresso profile comes back and when (after Maintenance Tracker's Start), that it "did not come back" when Maintenance Tracker 0.33.0+ says it will not switch back by itself (0.64.1), or "Pick your espresso profile before brewing" | While Maintenance Tracker holds a switch-back: switch back to the espresso profile now |
| Grind | NEXT GRIND: GrindAdvisor's next setting for the loaded bag, the move in words ("finer by 0.5"), one plain line on why ("15.5 s, target 28 s: go finer"), how sure it is in the chip (Low / Medium / High / Very high), and the shots it stands on ("4 of 5 shots on this bag", with a green or amber dot for high or low confidence). A bag with no shots yet shows the **starting estimate** instead (GrindAdvisor 3.13.0): STARTING ESTIMATE header, `~` before the number, and which bags it was borrowed from | Opens GrindAdvisor's settings (target time, rounding, history) |
| Shot analysis (on the grind tile) | — | Opens GrindAdvisor's result popup |
| Curve (on the grind tile) | — | Opens GrindAdvisor's Calibration Curve directly |
| Last shot | The last **real espresso** of the loaded bean (cleaning, backflush, calibration and sub-5 s runs are skipped; a bag with no shots yet falls back to the newest real shot of any bag): the profile it ran on, the roaster and bean, then grind, dose, yield (with the ratio beneath) and time — as **that shot recorded them**, read back from the shot file, so corrections made in the Shot History Editor appear here. `--` when the shot had no weight | — |
| Shot history (Last shot tile) | — | Opens the Shot History Editor (edit / soft-delete past shots) |
| Graph | Pressure, flow, cumulative weight and basket temperature for that shot — always smoothed (Catmull-Rom through the recorded samples), with dashed stage separators at every frame change. Live during a shot; after a cleaning run it goes back to the bean's last real shot | — |
| Next shot | The profile, the roaster, the bean, and its tasting notes | PROFILE row opens the app's profile chooser |
| ◀ ▶ (next-shot card) | The bag being cycled, with a dot per reachable bag beside Edit — filled for the one loaded, leftmost the most recent | Steps through your recently used beans; the grind tile, chart and LAST SHOT card all switch to that bag (0.30.0). It does not wrap: at the newest or oldest bag, that direction stops |
| Edit | — | Opens DYE's next-shot editor |
| − value + steppers | GRIND, DOSE, YIELD — the live value sits between the pills, with the derived ratio under the yield | Each tap one step, the group's own Step link (0.1 / 0.5 / 1.0; grind 0.65.0, dose and yield 0.66.0); hold to repeat, faster the longer you hold (0.65.0) |
| Scale readout | Live weight, or `Connecting` (then `Tap to retry` after 30 s) / `Connect` / `no scale` | Tares a connected scale; otherwise forces a reconnect |
| Set dose | — | Stores the current scale weight as the dose of the next shot |
| Scan bag | — | Bean Scanner |

The bag cycler reads your recent beans through SDB's public API and applies
the chosen one through DYE, so the skin itself opens no database. How many
bags it offers is set on the Lumen settings page (3–10, default 5). The dots
under it catch up as soon as SDB records a shot, so a newly scanned bag's dot
lights after its first shot without touching the arrows.

There are no Espresso/Steam/Water/Flush buttons — the machine's GHC starts
those, and the flow pages take over the screen as soon as it does.

Since 0.61 the Grind tile no longer names the method GrindAdvisor used
(first shot, two-shot, regression, pairwise, weak fit): that is under Shot
analysis -> Why?, together with the slope, the fit and the confidence score.
The chip that showed it (the pill is part of the baked background) now says
how sure the number is.
The tile's words come from GrindAdvisor 3.19.0's plain summary; with an older
GrindAdvisor it shows the band word and the shortened reason as before.

## If the scale does not connect

Tap the weight readout. The app only retries a dropped scale about 20 times,
roughly 10 seconds apart, and then stops for good — so a scale switched on a
few minutes late is never picked up on its own. Tapping the readout clears the
app's retry counter and starts a fresh connection attempt; it shows
`Connecting` while one is in flight.

## During a shot

Espresso, steam, water and flush each get their own page: what the machine is
doing, a large elapsed timer, and live pressure / flow / weight / temperature.
Tap anywhere to stop — including on flush, which the stock skin does not offer.

Each page reads its own timer, and only reports the flow **this** page visit
is running. The machine's timers keep describing the previous flow until the
new one starts pouring, and the page opens before that — which is why the
espresso page used to flash the seconds since the last shot began (0.24.0).

The steam page's temperature column is labelled **STEAM HEATER**, because
that is what the machine reports there: the steam heater sensor
(`ShotSample(SteamTemp)`), which idles at the steam set point — about 158°C
with the heater set to 160°C. The set point is stated right under the value.
It is not the temperature of the steam at the wand tip, and the DE1 has no
sensor that measures that.

Everything degrades gracefully: with a plugin missing or disabled the values
read `--` and the buttons log a line to the app log rather than failing
silently. Look for `Lumen:` in the log if a button seems dead.

Dose and grinder setting persist across shots in the DE1app, so "last shot"
and "next shot" show the same figures until you change them. That is the
app's own behaviour, not a quirk of the skin.

The two cards do answer different questions, though, and 0.25.0 made that
real: **LAST SHOT is the record** — grind, dose and yield as the shot file
holds them, corrections included — while **NEXT SHOT is the plan**, the live
and DYE-staged values the next shot will use. Since 0.57.5 the card reads a
new shot's record back from the file the app just saved, so Grind Advisor
moving the grind to its next recommendation no longer changes LAST SHOT. It
only falls back to the live settings while a shot is running, or if the app
did not save one.

## Typography

Inter for UI text, NotoSansMono for every number — doses, yields, times and
grind settings line up in columns, and a proportional face makes those
columns ragged.

Where each font comes from (0.63.2): Inter from Lumen's own `fonts/`
(shipped with its OFL licence), else from `skins/Streamline/`. Noto Sans
Mono from `skins/Streamline/`, which every de1app build ships, else from
Lumen's own `fonts/` (kept in this repository for hand installs, not in
`filelist.txt`). A file is offered to the app's font loader only if it
exists, and one log line says where each face came from (`Lumen: fonts:
...`).

The skin does not use the app's `load_font`, because that hands a *positive*
(point) size to `font create`, scaled by `::settings(default_font_calibration)`
— 0.5 on this tablet — which makes text size unpredictable across DPI. Lumen
takes only the family name from the font loader and creates every font itself
at negative (pixel) sizes, with a 16px floor. If the TTFs cannot be
registered, each face falls back to Helvetica or Courier. Since 0.62.0 the
pixel sizes are scaled by the app's own screen height (`dui cget
screen_size_height`, 800 on a 1340x800 tablet) -- the value the layout is
scaled by -- not by Tk's reported screen height, which is short by the
Android bar and drew every font at 92%.

## Install

Copy the `Lumen` folder to `de1plus/skins/` on the tablet, so you end up with:

```
de1plus/skins/Lumen/skin.tcl
de1plus/skins/Lumen/fonts/
```

Inside the app (the de1app build), Lumen ships exactly the files listed in
`filelist.txt`: `skin.tcl`, `sun_zones.txt`, the skin-picker icon in
`1280x800/`, the icon and backgrounds in `2560x1600/`, and `fonts/Inter-*`
with `Inter-LICENSE.txt` (22 files). Other screen sizes, 1340x800 included,
get the backgrounds rescaled from 2560x1600 by the app on first use
(0.64.2: an app update deletes non-standard size folders, so shipping them
only cost downloads; the `1340x800/` copies stay in this repository for
hand installs). Known limit: the app never refreshes a rescaled copy, and
it never clears `1280x800/`, so on a 1280x800 tablet the backgrounds keep
the look of the Lumen version that first drew them until that folder's
`lumen_*.png` files are deleted by hand. Lumen is GPL-3.0-or-later
(`LICENSE` here; an SPDX line in `skin.tcl`).

Then pick it in **Settings → Tablet → (skin list)**.

### If Lumen does not appear in the skin list

The app hides unknown skins by default. `skin_directories` in
`de1app-core/vars.tcl` filters the list against a hardcoded
`most_popular_skins` set whenever `show_only_most_popular_skins` is 1 — and
1 is the default.

Turn off **"Only show most popular skins"** on that same Tablet settings
page and Lumen will appear.

## What it looks like

Tk has no runtime backdrop blur and canvas shapes have no alpha channel, so
the frosted panels are composited offline into background PNGs — real
translucency, blurred backdrops, soft shadows and specular edges — and the
skin draws only text, the chart widget and tap targets on top.

As of 0.20.0 **every** page is baked, not just home. Five images cover
the seven pages:

| Image | Page |
|---|---|
| `lumen_home` | home (`off`) |
| `lumen_settings` | Lumen settings |
| `lumen_flow_chart` | espresso (compact layout, live chart) |
| `lumen_flow` | steam, water, hotwaterrinse |
| `lumen_message` | tankempty, refill (the out-of-water page, 0.44.0) |

The three roomy flow pages share one image because `build_flow_page` draws
identical panels for all three — only the label text differs, and text is not
baked.

The images are pre-rendered, so their panel coordinates mirror
`::lumen::_init_layout` and `::lumen::build_settings` exactly — change a
layout token and the background has to be re-rendered to match, or the text
will sit off its panel.

## Themes

Dark, light and custom. The mode comes from `::settings(lumen_theme)`
(`dark`, `light` or `custom`, default dark) and, since 0.47.0, changes
live: `::lumen::apply_theme` loads the new palette, swaps every page's
background photo (or refills the flat ones), recolours every item by its
role tag, repaints the photo panels and restyles the graphs.

**Custom** (0.46.0) derives a whole palette from five saved values: the
base (dark or light glass), the backdrop hue and tint strength, and the
accent hue and saturation. Backdrop drives the page gradient, the glass
(translucent white over it, so it inherits the tint) and the three inks;
accent replaces crema everywhere. Good/warn/danger keep their hues and the
chart lines their colours; since 0.59.1 every text colour (the inks, the
accent's text ink, good/warn/danger, the legend inks) moves only its
lightness, and only as far as the surface it sits on needs for 4.5:1
(3:1 for large text and status dots). The page backgrounds cannot be
pre-rendered for arbitrary colours, so at the first launch after a change
the skin paints them in
pure Tcl — the gradient, every panel and pill with a soft shadow, the
bloom — and writes `lumen_<page>_custom.png` into
`skin_settings/Lumen/cache/<width>x<height>/` in the app's data folder
(since 0.64.0; next to the baked images before), with a `lumen_custom.sig`
stamp so unchanged colours draw nothing. If
painting fails, the pages fall back to flat colour with vector panels.
Since 0.49.0 it also paints the frosted glass Grind Advisor's popups float
on, so they keep the glass look under Custom too.

The Lumen settings page carries the **machine column** on the left: Brew
temperature (±0.5°C), Steam, Flush time (±1 s) and Hot Water, each with the
same − value + steppers as the home strip. Changes are saved and sent to the
machine automatically, one second after the last tap.

**Steam and Hot Water each carry two settings** (0.26.0). Tap the mode pill
under the row's label, [TIME | FLOW] or [TEMP | VOL] (0.59.2; the filled half
is the selected one), to choose which setting the − / + pills drive:

| Row | Modes | Step |
|---|---|---|
| Steam | **TIME** (`steam_timeout`) / **FLOW** (`steam_flow`) | ±5 s / ±0.1 mL/s |
| Hot Water | **TEMP** (`water_temperature`) / **VOL** (`water_volume`) | ±1 °C / ±10 ml |

The selected setting is the large value between the pills; the other sits
small beneath it, so both are always readable. The choice persists — whichever
half you last steered is the one waiting next time.

The right column runs **THEME**, **BAGS TO CYCLE**, **CLOCK** and
**LOW WATER**. The stock app settings (profiles, plugins, firmware) open
from the taskbar's DE1 icon, and Grind Advisor's settings from the grind
card itself — so neither needs a row here.

*Low water* (100–800 ml, default 300) is the tank level under which the
taskbar's water reading, and the out-of-water page's, turn amber. Stored
in `::settings(lumen_water_low_ml)`; a Lumen preference only.

*Bags to cycle* (3–10, default 5) sets how many recent bean bags the home
strip's bag cycler offers. It is stored in `::settings(lumen_bag_count)` and
is a Lumen preference only — it never reaches the machine.

*Clock* carries two live-labelled buttons: the date sample toggles
day-month ↔ month-day, the time button toggles 24H ↔ 12H. Both apply to
the taskbar immediately — no restart — and persist in
`::settings(lumen_date_format)` / `::settings(lumen_time_format)`.
Since 0.62.0 they also set every date and time Lumen shows (the last-shot
card, the cleaning banner, the picker's sun times), and plugins that show
dates read them too (`::lumen::time_format` returns 12 or 24,
`::lumen::date_format` mdy or dmy). Plugins drawing on Lumen's glass can
ask for its status inks with `::lumen::role_color ok|warn|danger|info`.

## The next-shot strip

`NEXT SHOT` names the bag, with **◀ ▶** arrows that cycle it through the most
recently used bags (as many as *Bags to cycle* allows). A bag not in that
window steps onto the most recent one. Tapping the bag name still opens DYE.

Then **GRIND**, **DOSE**, **YIELD** and **PROFILE**. Ratio is shown as a
derived caption under the yield value rather than a stepper of its own: it was
never independent — stepping it only ever wrote the target yield — and the
column was needed for the profile, which now scopes calibration (Grind Advisor
3.7.0 starts a fresh calibration when the profile changes).

Profiles are chosen in the app's own picker, which tapping the **PROFILE**
row on the NEXT SHOT card opens directly (`show_settings settings_1`, the
stock profile tab).

The **LAST SHOT** card names the profile that shot ran on, which is not
necessarily the one loaded now — when the two differ, Grind Advisor has
started a fresh calibration.

Nothing in the cycler touches the database directly: the bag list and shot
clock come from SDB's public read API, and the write goes through DYE's own
`source_next_from`, the same path Bean Scanner uses.

The **THEME** row's Change button opens the picker (0.54.0; until 0.53.1
the button cycled the three), and tapping Done there puts the change on
screen before your finger lifts (0.47.0). The picker's **Auto** base
(0.56.0) puts your custom colours on light or dark glass by time of day:
`lumen_custom_base` = auto; since 0.59.0 light from sunrise to sunset
(`::lumen::sun`: the time zone's reference point from `sun_zones.txt`,
IANA zone.tab, else Android location held in memory; NOAA solar
formulas; since 0.64.2 looked up only while Auto is in use, and the
location only on a real Android tablet), with `lumen_auto_light_from` / `lumen_auto_dark_from`
(minutes past midnight) only as the fallback; both halves are drawn
(`_custom` and `_customl` files) and a minute tick swaps them on the
home or saver page while the machine is idle. Every item a Lumen helper
draws carries a role tag naming the palette token it took its colour from
(`lumen_c_ink`, `lumen_o_glass_brd`, ...), so a theme is one
`itemconfigure` per token; the page backgrounds swap their photo through
dui's own image resolver. DYE's pages are styled by a dui theme
(`DYE_Lumen`) whose aspects are read when each page is set up, so a theme
change sets those aspects again and hands every page on that theme to
dui's own `page retheme`, which recreates it (0.48.0). Grind Advisor's
popup reads the theme when it opens, so it follows by itself.

Until 0.46.1 a theme change quit the app, because **the app cannot reopen
itself** on Android 16 — `am start` from the app's uid is rejected by the
platform, and `borg activity` would start the activity in the process
that is exiting. The CHANGELOG entry for 0.15.0 has the measurements.

Both baked themes ship backgrounds for every page
(`1340x800/lumen_*[_light].png`, `2560x1600/...`).

## Layout basis

The whole file is authored in **design pixels on a 1340x800 basis** — the
same basis as the design mockup — and converted to the app's 2560x1600
virtual canvas through `::lumen::X` and `::lumen::Y`.

Those two factors are deliberately different: 2560/1340 is 1.9104 but
1600/800 is 2.0. Using a single factor for both axes drifts the layout
horizontally, which is why x and y convert separately.

All layout numbers live in one block, `::lumen::_init_layout`. Nothing below
it hardcodes a coordinate.

## Safety

No database is opened, and no file in `history/` or `history_v2/` is
written, renamed or deleted. Shot files in `history/` (in the app's data
folder since 0.64.0) are **read**, one at
a time and only when the home page selects a shot to show (startup, a bag
cycle, a Shot History Editor change, the end of a cleaning run) — never on
the refresh tick. Which files to try comes from SDB's public read API when
the plugin is loaded, else from the directory listing; a file's curves are
copied into the chart and its `settings` block is parsed into a local
array, never into the live settings.

Every `::settings` write happens only on an explicit tap, and every stepper
clamps its value. Three groups:

* **Preferences:** `lumen_theme` (theme), `lumen_bag_count` (bag cycler
  depth), `lumen_time_format` / `lumen_date_format` (taskbar clock),
  `lumen_water_low_ml` (amber threshold, 100–800), `lumen_grind_step` /
  `lumen_dose_step` / `lumen_yield_step` (each stepper's step, 0.1 / 0.5 /
  1.0; grind 0.65.0, dose and yield 0.66.0), the custom theme's
  `lumen_custom_base` / `_bh` / `_bs` / `_ah` / `_as` (picker Done only),
  and `lumen_fav_profiles` (the three favorite slots: a tap on an empty
  slot stores the loaded profile's filename and title; the settings
  page's Clear link empties it -- stores "" since 0.60.0, so the core's
  additive settings restore cannot bring old slots back -- and a tap on
  "Cleared. Undo" within six seconds writes the pre-clear value back,
  both through save_settings).
* **Profile switch (0.53.0):** a tap on a set favorite slot calls the
  core's own `select_profile` with that slot's filename (the same call
  DrinkMenu and DYE make), then `save_settings` + `save_settings_to_de1`
  a second later. Refused while the machine is running. It never starts
  a flow: the GHC does.
* **Files:** the custom theme writes `lumen_<page>_custom.png`,
  `lumen_custom.sig` and, while painting, a `lumen_custom.baking` marker
  (`_customl` for an Auto set's light half) into
  `skin_settings/Lumen/cache/<width>x<height>/` under the app's data
  folder (`[data_directory]`; `[homedir]` on apps that predate it, the
  same folder on Android) — nothing else; Lumen itself never writes inside
  the skin folder (0.64.0). Deleting that cache only makes Lumen paint it
  again. The app's own image code does write there, as for every skin:
  shipped art missing at your screen size (page backgrounds, the Dark /
  Light glass) is rescaled from `2560x1600/` and saved in
  `skins/Lumen/<width>x<height>/` (on newer apps: the same path under the
  data folder, which is that very folder while the two are one).
  Since 0.36.0 the chart is always smooth with stage lines shown —
  `live_graph_smoothing_technique` and `lumen_chart_stages` are no
  longer read or written.
* **Next-shot steppers:** `grinder_dose_weight` (Set dose — refuses
  non-positive readings — and the dose stepper, 2..40), `grinder_setting`
  (grind stepper, 0..100), `final_desired_shot_weight` /
  `final_desired_shot_weight_advanced` (yield and ratio steppers, 0..200).
  With DYE loaded, its staged `next_grinder_setting` and
  `next_grinder_dose_weight` are kept in step, the same pairing DYE's own
  DSx2 stepper performs. Since 0.65.0 the values change in memory at
  once and are written (`save_settings`, and DYE's settings when it is
  loaded) once, 0.7 s after the last step, instead of on every tap.
  Set dose saves the app's settings at once and, since 0.68.1, keeps
  DYE's staged dose in step too.
* **Machine steppers (settings page):** `espresso_temperature` (via the
  core's `change_espresso_temperature`, 70..110), `steam_timeout` +
  `steam_disabled` (0..255, 0 = off), `flush_seconds` (3..254),
  `water_volume` (10..250) — persisted and sent to the machine with the
  core's `save_settings_to_de1`, debounced by a second.

The Shot history button only opens the Shot History Editor; edits and
deletions there are that plugin's own, behind its own preview/confirm flow.
Nothing else is touched.

The grind tile, bean strip and Scan bag button hand off to GrindAdvisor, DYE
and Bean Scanner; any writing those perform is their own, behind their own
confirmation.

## Credits

The rounded-panel primitive is the same smoothed-polygon mechanism used in
the GrindAdvisor plugin. The stop-button bindings on the espresso, steam and
water pages are copied verbatim from `skins/default/standard_stop_buttons.tcl`.
The stock settings, firmware, descale and profile-editor pages come from
`skins/default/standard_includes.tcl` and are untouched; only its
out-of-water page is re-declared by Lumen (0.44.0), keeping its tap
commands verbatim.

</details>
