#
# Maintenance Tracker -- DE1app plugin manifest
#
# What this plugin can do to the machine and the app (v0.32.0, with the
# v0.33.2-v0.33.3 switch-back guards; v0.33.0 only shows the run's state on more
# pages, v0.33.1 only changes where files are read from). Every
# action needs a tap on one of its own pages except the switch-back,
# which only follows a Start tapped in the same app session:
#
# 1. Start (Steps page of a tracker linked to a cleaning profile).
#    Refused unless the machine is connected, awake, not busy and the
#    loaded profile has no unsaved edits; also refused while the plugin
#    is disabled or a cleaning shot is still being saved (v0.33.4). Remembers the loaded profile,
#    loads the cleaning profile with the core's select_profile, then 1 s
#    later calls the core's ::save_settings (the app's settings.tdb) and
#    ::save_settings_to_de1 (the profile goes to the machine) -- the save
#    and send calls the core Settings page's Ok makes. v0.33.6: the send
#    is re-checked then and held until the machine is connected and
#    Idle (never mid-shot); the core also sends on every new
#    connection. The user starts the run with the group head's
#    espresso button; MT never starts a shot.
# 2. Switch-back (the same three calls, back to the remembered profile):
#    automatically 5 s after the cleaning run's flow completes, 20 s
#    after Espresso ends if it never poured, or 10 min after Start if no
#    run began -- only inside a run started in this app session, and only
#    while the machine is connected and Idle, the cleaning profile is
#    still loaded with no unsaved edits, and the plugin is enabled. Busy:
#    retried every 5 s for up to 10 min. Asleep, disconnected, unsaved
#    edits or still busy: no switch, logged, and Steps keeps a "Switch
#    back now" button. Switch back now (a tap on Steps, on the list's
#    status chip when the run's tracker is gone, or Lumen's banner):
#    retries while busy, refused over unsaved edits; an automatic timer
#    never replaces its retry (v0.33.2) and is run after it if that tap
#    does not switch (v0.33.3). No switch at all, tap or timer, between
#    the end of an Espresso on the cleaning profile and its
#    after_flow_complete (or 20 s), while the core saves the shot and MT
#    auto-records (v0.33.2 for this session's run, v0.33.3 for a stale
#    entry too). After an app restart nothing switches on its own;
#    nothing runs at app start at all; a stale entry is dropped when MT
#    sees its cleaning profile is no longer loaded (a machine state change
#    or one of MT's pages, v0.33.2).
# 3. Start Clean (tracker linked to the app's clean cycle): the first tap
#    arms for 8 s, the second calls the core's start_cleaning; refused
#    unless connected, awake and not busy.
# 4. Open Descale (tracker linked to the app's descale cycle): opens the
#    app's own "Prepare to descale" page (show_settings descale_prepare);
#    the user presses the app's "Descale now". MT never calls
#    start_decaling.
#
# Files: MT writes only its own settings.tdb, through the core's
# `plugins save_settings` (explicit taps, auto-records of finished
# clean/descale cycles and cleaning-profile runs, the water meter, the
# pending switch-back). Plus, through items 1-2, the core's own
# save_settings. SDB's shots.db (at SDB's own db_path, else the homedir
# candidates, then [data_directory]) is opened with a -readonly sqlite
# handle only (v0.33.6: no writable fallback) and
# only read: SELECT COUNT plus sqlite_master / PRAGMA table_info; profile
# files are only read, from
# [data_directory]/profiles ([homedir] on older cores); no history/ or
# history_v2/ access, no exec, no network, no popups. Listeners:
# after_flow_complete and on_major_state_change (silent: auto-record,
# water meter, the switch-back above).
#
# v0.33.6 (release prep for PR #371): the profile send re-checks the
# machine right before it goes and waits for it to be connected and
# Idle (a group-head press inside the 1 s used to get an upload
# mid-shot); SDB opens read-only only (the plain, writable fallback
# handle is gone; a failure reads as no counts). Stale comments fixed.
#
# v0.33.5 (polish, a review of 0.33.4 found no code defects): when the
# user's Switch back now gives up and a deferred automatic retry takes
# over, the note says it will try again by itself instead of asking for
# another tap. Copy and docs only.
#
# v0.33.4 (pass 44, a review of 0.33.3): a run turning stale while its
# shot is saved keeps the wait (flag + flag-only fallback); Start is
# refused while a cleaning shot is being saved and while the plugin is
# disabled; a Switch back now that replaces an automatic retry keeps
# that retry's reason as the deferred one. A deferred reason can start
# a fresh automatic retry after the user's tap gives up (still only in a
# live run and behind _auto_switch_block). No new write.
#
# v0.33.3 (pass 43, a review of 0.33.2): the flow-complete flag is cleared
# with the timers that would have cleared it (a new Start or a run
# turning stale inside the 20 s window left it set, so every later switch,
# taps included, waited: a stuck flag); an Espresso on a stale entry's
# cleaning profile is guarded too; an automatic reason left to the user's
# Switch back now runs if that tap does not switch; the chip and Steps
# honour "none while disabled"; run_status reports nothing at all while
# disabled; Steps says "when the machine is idle" only while retrying; the
# orphan chip suffix follows a full stop; the description says "tries".
#
# v0.33.2 (pass 42, two independent reviews of 0.32.0-0.33.1): no switch
# before the run's shot is saved (_flow_pending); an automatic timer never
# replaces the user's Switch back now retry; a stale entry is dropped
# when MT sees its cleaning profile is no longer loaded (state change or
# an MT page), so loading that profile later shows no run;
# run_status gains outcome / reason / at, gives back_at only while the
# timeout is pending and in the future, reports none on a disabled
# plugin, and polls without catch; Detail's stale line says why; the
# chip's tap area is 60 ref tall and switches back itself when the run's
# tracker is gone; shots.db tries homedir before [data_directory]; the
# description no longer promises the return. No new write.
#
# v0.33.1 (pass 41, the same review's data_directory point): reads follow
# the core's data root. Profile-file checks (the file select_profile will
# load, and a profile's beverage type) use [data_directory]/profiles when
# the core has data_directory (de1app main since 2026-06), else
# [homedir]/profiles (stable 1.46.1, the tablet). shots.db: SDB's own
# ::plugins::SDB::db_path when it and its setting exist, then (order
# since v0.33.2) the homedir candidates, then
# [data_directory]/plugins/SDB/shots.db; Diagnostics names the source.
# No file moves, no migration, no new write.
#
# v0.33.0 (pass 40, the same review's J3 point): the run is visible off
# the Steps page. While a cleaning-profile run is armed, running or
# stale, the tracker list's subtitle slot becomes a status chip ("<clean>
# loaded . <prev> comes back after the run, or at <time>"; amber once
# stale) that opens the run's tracker page, and that page's message slot
# shows the same line. Public `run_status` returns the run as a dict
# (state, item, clean_fn / clean_title, prev_fn / prev_title, back_at,
# skip_why) for skins. Display only: no
# new write, no new machine action.
#
# v0.32.0 (pass 39, John Buckman's review of de1app PR #371): the
# switch-back 20 s after app start is gone; automatic switch-backs only
# inside a live run of this session and only when connected + Idle + no
# unsaved edits + enabled (asleep, disconnected or unsaved = skip, the
# button stays); Start and Start Clean refused while asleep or
# disconnected; Steps says "Leave Settings with Ok to keep this profile"
# inside a core Settings session (upstream's Cancel puts the old profile
# back); the unused load-linked-profile entry point removed; this
# description and safety list corrected.
#
# v0.31.1 (design review F23 + review fixes): one voice in the words.
# Titles and buttons in sentence case ("New tracker", "Undo last record",
# "Yes, delete last record"), the Diagnostics title names the page only
# (the plugin name moved into its subtitle), no " -- " joins in visible
# text (a sentence break, brackets or the middle dot instead), and the
# cut text ends in a real ellipsis character instead of three dots.
# Steps' "Mark done" reads "Record" (the same confirm as the list's),
# the app's cycles are "clean cycle" / "descale cycle", a threshold of 1
# reads "1 day". Preload no longer saves settings.tdb (CLAUDE.md rule):
# the first real change saves it. No new write; one start-up save fewer.
#
# v0.31.0 (design review F8 + F21): text at its design size and the shared
# status colours, dates and counts. Fonts follow the canvas size dui settled
# on (800 on the tablet, was winfo's 736: every font at 92%), so titles are
# 40 px, names 22, body 19, buttons 20. ok / amber / red are the shared
# status roles (amber #E8B34C dark; light #086750 / #7a4b00 / #962219) plus
# a blue info role for the AUTO tags. Dates read like Lumen's taskbar
# ("Fri Oct 02 09:29 PM", following Lumen's 12/24 h and date order) with
# "4 days ago" after a dot; the list counts "1-5 of 11 trackers". Long names
# are cut with "..." where one line is all there is (restore chips, the
# Steps title, the Edit delete message). No write behaviour changes.
#
# v0.30.0 (design review F9): every button reacts to the finger -- a press
# tone on touch-down, painted before the command runs, restored from the
# current palette 120 ms later unless the command repainted the button;
# cards and icon picker cells tint their art. No write behaviour changes.
#
# v0.29.3 polish (contrast, WCAG 2.1 at the tablet's rendered sizes):
# light-theme button labels are dark ink (white read 1.7:1 on the light
# face), muted text is the shared #9aa0ad / #595959, ok/amber/red (and
# never-recorded / no-data grey) are per theme, and the primary/danger
# faces are fixed #0a7a5f / #b3261e with white labels. The theme toggle
# now also repaints button labels, the texts it used to miss and the
# Detail wear bar. Colour only; no write behaviour changes.
#
# v0.29.1 polish: section cards behind Detail (status, History, Linked
# profile), Steps, Edit steps and New Tracker. Layout only.
#
# Pass 35 (v0.29.0): remove one chosen history record. Tap a row of the
# Detail page's history; the two-tap confirm names it ("Yes, Remove This
# Record"); the removed record is escrowed and logged. Undo (newest)
# works as before.
#
# Pass 34 (v0.28.0): step editor. The Steps page's Edit steps opens a
# page to edit, add, remove and reorder a tracker's steps (DrinkMenu's
# Method pattern: a draft, written once by Save into the tracker's own
# `steps`; Reset to default returns it to the built-in template).
#
# Pass 33 (v0.27.0): Start on a profile-linked tracker remembers the
# loaded espresso profile, loads the cleaning profile and asks for the
# group head's espresso button; the espresso profile comes back after the
# run, on Switch back now, after 10 min unused, or at the next app start
# (that start-up switch-back was removed in v0.32.0; see the list at the
# top). New automatic write: the switch-back's select_profile + save + send.
#
# Pass 32 (v0.26.0): every tracker gets a Steps page -- numbered
# instructions (built-in templates picked by keywords in its name,
# "{start}" resolved for its link) and one green action: Load profile,
# Open Descale, Start Clean or Mark done. Detail's Start opens it. No
# new write behavior.
#
# Pass 31 (v0.25.0): tracker list sorts worst first by how close each
# tracker is to due (was: by status only, creation order inside it).
# Detail: Link / Unlink moved to the Edit page (a draft, applied on Save),
# the linked profile shows in full, a green Record button, Undo demoted
# to a normal button that turns red only when armed. Same write paths.
#
# Pass 30 (v0.24.1): Load profile and Link profile check that
# profiles/<fn>.tcl exists before touching the app's profile. The core
# resets part of the profile before its own check, and a wrapper from
# another plugin drops its "missing" answer. No write behavior changes.
#
# Pass 29 (v0.24.0): a finished cleaning-PROFILE run auto-records the
# trackers linked to that exact profile, and only those; with none linked,
# every Clean-cycle subscriber records as before. A tracker linked to a
# cleaning profile shows AUTO-RECORD and names the profile. Same single
# write path (settings.tdb); profile files are only read.
#
# Pass 28 (v0.23.1): the list and Detail pages' show hooks skip their
# refresh unless the page is still on screen. Open Descale left the
# list page's queued (after idle) show to paint Prev/Next over the app's
# "Prepare to descale" page. No write behavior changes.
#
# Pass 27 (v0.23.0): a tracker may link the app's own DESCALE or CLEAN
# action (Settings > Machine > Maintenance) instead of a profile. The
# Detail row reads "Linked to:" with [Link profile] [Link Descale]
# [Link Clean]. Open Descale shows the app's "Prepare to descale" page
# through the core's show_settings (fresh settings backup; the user still
# presses the stock "Descale now"). Start Clean asks first -- the first
# tap arms for 8 s, the second calls the core's start_cleaning, refused
# unless the machine is connected and idle or asleep. FIRST capability
# in this plugin that starts a machine cycle, and only on that second tap.
# Writes: the link taps save settings.tdb (link_kind in the item dict).
#
# Pass 26 (v0.22.0): linked profile per tracker. The Detail page gains
# a "Profile:" row -- "Link current profile" stores the profile loaded
# in the app (filename + title) in the tracker's item dict, "Unlink"
# removes it, "Load profile" hands it to the app through the core's
# own select_profile (DrinkMenu's proven call and busy guard), so a
# backflush alert becomes: wrench, card, Load profile, GHC button.
# Writes: the two link taps save settings.tdb; loading never touches a
# file of ours and never starts a flow.
#
# Pass 22 (v0.21.0): auto choice at creation + auto-count tags. The
# New Tracker page's top-right header toggle picks the auto-record
# source while creating ("Auto: off / Clean cycle / Descale cycle").
# Card tags now tell the two automations apart: AUTO-RECORD (the
# tracker resets itself when a Clean/Descale cycle completes) vs
# AUTO-COUNT (shots/ml counters climb by themselves; recording the
# maintenance stays a manual tap), and the Detail page says which in
# words. No new write behavior of any kind.
#
# Pass 21 (v0.20.0): relative time + choosable auto-record sources.
# "Last done" now reads "(just now / N minutes / N hours / N days
# ago)" instead of always days. Every tracker (built-in or custom)
# carries an `auto_src` field -- off, Clean cycle or Descale cycle --
# set from a new "Auto-record" row on its Edit page; the existing
# cycle detectors now record EVERY subscribed tracker instead of the
# hardwired backflush/descale pair (a migration reproduces the old
# wiring exactly, so nothing changes until the user edits it).
# Auto-recording trackers wear an "AUTO" tag on their card and name
# their source on the Detail page; Diagnostics shows how many trackers
# each detector feeds. No new write behavior: the same settings.tdb
# save paths (explicit taps + one auto event per real detected cycle,
# still gated by the auto_record toggle and the duration thresholds).
#
# v0.19.1 (owner follow-up): the normal-style buttons follow the theme
# too (muted indigo faces on dark, restyled live via their -btn shape
# tags). Danger red and the white labels stay identical in both.
#
# Pass 20 (v0.19.0): dark mode. A sun/moon button in the main page's
# top-right corner switches the whole plugin between a light and a
# dark palette instantly (all pages repaint on the spot; the choice
# persists in the plugin's own settings). State colors and button
# faces are identical in both themes. The one new write is
# settings(theme) saved on each explicit toggle tap.
#
# Pass 19 (v0.18.0): the Add/Edit pages name the selected icon next to
# "Icon:" (e.g. "Icon:  Steam wand") so the pick has a meaning, and
# the Detail page shows the tracker's icon top-left on a state-tinted
# plate, matching its card. Pure UI pass; no write-behavior changes.
#
# Pass 18 (v0.17.0): plugin-drawn vector icons. steam-wand (a spout
# blasting steam, side view) and gasket-flat (the ring squashed flat)
# are stroke drawings rendered by the plugin on the canvas -- the FA
# font has no honest versions of either. They live in the picker where
# wand and record-vinyl were, store as icon names like any other, and
# recolor with the state tint. Pure UI pass; no write-behavior
# changes.
#
# Pass 17 (v0.16.0): required-meaning picker icons. Steam wand (wand),
# drain pipe (pipe-section), ball joint (circle-dot) and gasket
# (record-vinyl) replace four duplicates (pump-soap, coffee-pot,
# mug-saucer, brush). Trackers still storing a retired icon name keep
# rendering it, and editing them no longer risks swapping it for the
# fallback. Pure UI pass; no write-behavior changes.
#
# Pass 16 (v0.15.0): consolidation + button standard. Every tracker
# (built-in or custom) can be edited -- name, threshold, icon; the
# counting unit stays locked -- and hidden (at most 6 hidden at once,
# matching the 6 restore chips). Built-ins still cannot be deleted;
# Hide is their reversible retirement, protecting the auto-record,
# burr-offset and water-meter wiring. Delete (customs only) moved off
# the Detail page into the Edit page behind the same two-step confirm.
# "Add Custom Tracker" is now "New Tracker" with a "Save" action. A
# written button standard (see MaintenanceTracker.tcl header) fixes
# placement, naming, style and confirmation for Back/Cancel/Done,
# Save/Confirm, Edit, Hide, Delete, Undo, Prev/Next.
#
# Pass 15 (v0.14.0): the custom-tracker icon picker doubles to 24
# glyphs in two rows of 12 (new row: water bottle, coffee pot, espresso
# cup, pressure gauge, scale, thermometer, screwdriver+wrench, brush,
# soap, calendar-check, bell, star -- all from the app's own FA6 Pro
# symbol table). Layout-only changes on the Add and Edit pages; no new
# write behavior of any kind.
#
# Pass 14 (v0.13.0): water tracking in millilitres. A new lifetime water
# meter (settings water_total_ml) accumulates ::de1(volume) -- the
# machine's own reported dispense total for each operation -- every time
# the machine leaves a water-drawing state (espresso, steam, hot water,
# flush, steam rinse, clean, descale), via the existing
# on_major_state_change listener. A new built-in "Water bottle" tracker
# (new unit `ml`, default 18900 ml = 5 US gal) counts the meter against
# a baseline stored in each record event: Record = fresh bottle
# attached, and its confirm page carries bottle-size steppers (the burr
# offset mechanism). The card shows used/size in litres and "About X L
# left". Custom trackers can also pick the ml unit (e.g. a water filter
# tracked by throughput). The meter only runs while the app runs; an
# armed/cleared flag guarantees a flow is never counted twice (a restart
# mid-flow misses that flow, never double-counts).
#
# Pass 13 (v0.12.0): the Rename button became Edit -- a custom
# tracker's Detail page now opens a full Edit page: name (prefilled
# entry), threshold (steppers scaled to the tracker's unit) and icon
# (the shared picker row). Save rewrites only label/threshold/icon;
# the event history, counting unit and id stay untouched. Built-ins
# keep their fixed names and glyphs. The only write remains the
# plugin's own settings.tdb per explicit tap.
#
# Pass 12 (v0.11.0): rename custom trackers (superseded by Pass 13's
# Edit page).
#
# Pass 11 (v0.10.0): per-item restore for hidden trackers. The Add
# page's Restore All button is replaced by one chip button per hidden
# tracker (its name on the face); tapping a chip restores exactly that
# tracker. No new write behavior: restoring only removes an id from
# hidden_ids in the plugin's own settings.tdb.
#
# Pass 10 (v0.9.0): "Service Bay" card redesign (owner's pick). Cards
# gain a state-tinted icon plate (glyphs from the app's own Font
# Awesome 6 Pro symbol table), an uppercase state word, a right-aligned
# counter, and a segmented wear bar with the amber threshold ticked;
# the card list sorts worst-first. Custom trackers pick their icon on
# the Add page (new `icon` field, default wrench). Rendering degrades
# gracefully when the icon font or a symbol is unavailable. No new
# write behavior of any kind.
#
# Pass 9 (v0.8.0): hide/restore built-in trackers + v0.7.1 stepper-label
# fix. Built-in trackers can be hidden from their Detail page (single
# tap, non-destructive: the item dict, history and offset stay in
# settings; hidden items leave the cards AND the status rollup) and all
# restored at once from the Add page. Burr install starts hidden by a
# one-shot migration (owner decision: burrs last ~30k shots, not routine
# maintenance; its fresh-install threshold is now 30000). The v0.7.1
# fix: the Add page's threshold stepper buttons are created with real
# initial labels -- a dbutton created with -label "" never gets a label
# sub-item (dui.tcl:10227), so the later per-unit relabel had nothing
# to configure and the buttons rendered blank.
#
# Pass 8 (v0.7.0): custom trackers. Users can add their own named
# trackers (e.g. a second grinder's burr clean) with a days or shots
# threshold; custom trackers use the same card list, Record/Confirm,
# event log, Detail and Undo mechanisms as the built-ins, and can be
# deleted again from their Detail page after a two-tap confirm (the
# removed dict is kept in settings as `last_deleted_custom`). Built-in
# items can never be deleted. Shot-unit custom trackers count all shots
# -- the shot database cannot tell grinders apart.
#
# Pass 7 (v0.6.0): auto-recording. A second silent listener
# (on_major_state_change) watches the machine enter and leave its Clean
# and Descale states -- which after_flow_complete can NEVER report, since
# is_flow_state excludes them (de1app-core/de1_de1.tcl:435-441) -- and
# appends a `source auto` event when a cycle ran long enough to be real:
# Clean >= 90s -> backflush (the firmware's CleanSoak alone is 60s),
# Descale >= 300s -> descale. A cleaning-profile espresso run (blind-
# basket backflush, beverage_type "cleaning") >= 15s also records a
# backflush. Aborted cycles fall under the thresholds and never count.
# Undo works on auto events exactly as on manual ones. A settings toggle
# (auto_record) turns the whole feature off.
#
# Safety status: the list at the top of this file is the current one
# (v0.32.0). It replaces the v0.13.0-era "writes confined to its own
# settings.tdb / no automatic UI" lines, which stopped being true with
# the profile actions of v0.22.0-v0.27.0. Still true from then: SDB is
# opened with its own sqlite3 handle, -readonly true (an sqlite build
# without that option gets a plain handle), and only SELECT COUNT
# queries run on it -- no INSERT, UPDATE, DELETE, ALTER, DROP, CREATE,
# VACUUM or REINDEX anywhere. The one destructive capability is deleting
# a CUSTOM tracker or one history record inside settings.tdb (two-tap
# confirm, escrowed); built-ins, SDB and history files are never deleted
# or altered.
#

package require Tcl 8.5

set plugin_name "MaintenanceTracker"

namespace eval ::plugins::MaintenanceTracker {
    variable author      "Blastize"
    variable contact     "n/a"
    # Bare number, no "v" prefix (ShotHistoryEditor v0.6.4 lesson: the
    # startup log message prepends one).
    variable version     "0.33.6"
    variable name        "Maintenance Tracker"
    # v0.32.0: says what it can do to the machine (John Buckman, de1app
    # PR #371); three lines on the core Extensions page (1100 virtual
    # wide, checked on the tablet). v0.33.3: "tries to" -- the gates can
    # skip the return and leave a Switch back now tap instead.
    variable description "Maintenance reminders by days, shots or water. Tap Start to send a cleaning profile to the machine (it tries to switch back after) or run the clean cycle."

    # ---- Settings defaults ----
    # Each key is set only if missing, because the plugin framework may have
    # already created this array before this file is sourced (GrindAdvisor
    # manifest pattern). Item values are Tcl dicts; `last_done` is Unix epoch
    # seconds, 0 = never recorded. `unit` says what the threshold counts.
    variable settings
    foreach {__k __v} {
        settings_version 1
        amber_fraction   0.8
        item_backflush     {last_done 0 note {} threshold 30   unit shots}
        item_descale       {last_done 0 note {} threshold 90   unit days}
        item_group_gasket  {last_done 0 note {} threshold 365  unit days}
        item_burr_clean    {last_done 0 note {} threshold 400  unit shots}
        item_burr_install  {last_done 0 note {} threshold 30000 unit shots pre_sdb_offset 0}
        item_water_filter  {last_done 0 note {} threshold 60   unit days}
        item_water_bottle  {last_done 0 note {} threshold 18900 unit ml}
        water_total_ml      0
        theme               light
        custom_ids          {}
        custom_next         1
        last_deleted_custom {}
        hidden_ids          {}
    } {
        if {![info exists settings($__k)]} { set settings($__k) $__v }
    }
    unset -nocomplain __k __v

    # ---- Runtime state ----
    variable hooked 0

    # Directory this manifest lives in (used to load the implementation).
    variable plugin_dir [file dirname [info script]]
}

# Load the implementation that sits next to this manifest.
if {[file exists [file join $::plugins::MaintenanceTracker::plugin_dir MaintenanceTracker.tcl]]} {
    source [file join $::plugins::MaintenanceTracker::plugin_dir MaintenanceTracker.tcl]
}

# Called by the plugin framework. Return the name of a settings page.
proc ::plugins::MaintenanceTracker::preload {} {
    return [preload_pages]
}

# Called by the framework when the plugin is enabled / on startup.
proc ::plugins::MaintenanceTracker::main {} {
    variable hooked
    catch { plugins load_settings MaintenanceTracker }
    apply_defaults
    # Two silent listeners (registered together under one guard; if the
    # listener API is missing on some build, the cache TTL still
    # refreshes counts on its own and auto-record simply stays inert):
    # - after_flow_complete (the same event the core uses to save shot
    #   history, de1app-core/vars.tcl:3440): cache invalidation plus the
    #   cleaning-profile backflush check (an espresso-state flow IS
    #   reported here).
    # - on_major_state_change: Clean/Descale cycle detection -- those are
    #   NOT flow states (de1app-core/de1_de1.tcl:435-441), so
    #   after_flow_complete never fires for them.
    # Neither callback ever draws UI.
    if {!$hooked} {
        catch {
            ::de1::event::listener::after_flow_complete_add \
                ::plugins::MaintenanceTracker::_on_flow_complete
            ::de1::event::listener::on_major_state_change_add \
                ::plugins::MaintenanceTracker::_on_state_change
            set hooked 1
        }
    }
    # v0.32.0: nothing touches the profile or the machine at start-up (a
    # switch-back left by an earlier session waits for the user's tap).
    catch { msg "MaintenanceTracker: started v$::plugins::MaintenanceTracker::version (v0.33.6: profile sent only to an idle machine, SDB read-only handle only; no switch-back at start-up)" }
    return
}

proc ::plugins::MaintenanceTracker::save_settings {} {
    catch { plugins save_settings MaintenanceTracker }
}
