#
# Grind Advisor  --  DE1app plugin manifest
#
# After every completed espresso shot, Grind Advisor reads the most recent
# shot (and the one before it) from SDB and shows a popup recommending your
# next grind setting. You never enter anything by hand.
#
# It never edits shot history or SDB itself: it reads shots through SDB's own
# connection (or SDB's file, opened read-only), SELECTs only, and never
# inserts, deletes, or alters the schema. It writes only its own settings
# (through the core's plugin settings) and last_recommendation.tdb, both under
# the data root; Advanced > Recalculate from history asks SDB to resync its
# own database.
#
# Disabling it under Extensions takes its traces off at the next idle (a
# moment after the tap) and re-enabling puts them back, without GA needing a
# restart (the core calls nothing on disable, so it watches
# ::settings(enabled_plugins) itself, a trace that stays for the session; see
# _sync_hooks / unhook).
#
# Install path:  de1plus/plugins/GrindAdvisor/
#

package require Tcl 8.5

set plugin_name "GrindAdvisor"

namespace eval ::plugins::GrindAdvisor {
    variable author      "Blastize"
    variable contact     "n/a"
    variable version     "3.38.0"
    variable name        "Grind Advisor"
    variable description  "Recommends your next grind from your shots in SDB, nothing to type. Never edits shot history or SDB itself; Recalculate asks SDB to resync."

    # ---- Defaults (no manual per-shot entry required) ----
    # These are tunable but ship with the values from the spec. We set each key
    # only if it is missing, because the plugin framework may have already
    # created this array (possibly empty) before this file is sourced. Using a
    # whole-array "if exists" guard here would skip the defaults entirely.
    variable settings
    foreach {__k __v} {
        target_time              28.0
        popup_delay_ms           1500
        popup_theme              dark
        popup_font_scale         1.0
        enable_popup             1
        grinder_min              0
        grinder_max              50
        grind_rounding_increment 0.5
        history_show_datetime    1
        history_show_set_grind   1
        history_show_recommended_grind 1
        history_show_set_dose    1
        history_show_set_ratio   1
        history_show_set_yield   1
        history_show_actual_yield 0
        history_show_shot_time   1
        history_show_reason      1
        history_show_bag_shot    1
        history_show_bag_name    1
        dose_yield_mode          auto
        dose_min                 12.0
        dose_max                 22.0
        ratio_min                1.0
        ratio_max                4.0
        theme                    light
    } {
        if {![info exists settings($__k)]} { set settings($__k) $__v }
    }
    unset -nocomplain __k __v

    # ---- Runtime state ----
    variable last_shown_id   ""
    variable last_error_text ""
    variable last_error_time 0
    variable _pending_after  ""
    variable hooked          0
    variable upload_traced   0
    variable _btnseq         0

    # Directory this manifest lives in (used to load the implementation).
    variable plugin_dir [file dirname [info script]]
}

# Load the implementation that sits next to this manifest.
if {[file exists [file join $::plugins::GrindAdvisor::plugin_dir GrindAdvisor.tcl]]} {
    source [file join $::plugins::GrindAdvisor::plugin_dir GrindAdvisor.tcl]
}

# Called by the plugin framework. Return the name of a settings page.
proc ::plugins::GrindAdvisor::preload {} {
    return [preload_settings_page]
}

# Called by the framework when the plugin is enabled / on startup.
proc ::plugins::GrindAdvisor::main {} {
    variable settings
    variable _mark_after
    # Pick up any persisted overrides if the framework stored them, then make
    # sure every key has a value (load_settings may not include all of them).
    catch { plugins load_settings GrindAdvisor }
    apply_defaults
    load_last_recommendation
    register_shot_complete_hook
    # v3.31.2: only shots that finish after GA starts may pop. main runs at
    # app start and when GA is first enabled mid-session (the core's enable
    # loads it), so the newest valid espresso so far (maybe pulled while GA
    # was off) is marked as shown (the saved rec's id above may be older). At
    # idle: the app has finished starting and SDB has opened its database.
    # v3.31.3: the id is kept so unhook can cancel it, and the newest rec is
    # saved quietly whenever its id differs from the saved rec's.
    set _mark_after [after idle ::plugins::GrindAdvisor::_mark_latest_shown]
    catch { msg "GrindAdvisor: started (target [_setting target_time 28.0]s)" }
    return
}

proc ::plugins::GrindAdvisor::save_settings {} {
    catch { plugins save_settings GrindAdvisor }
}
