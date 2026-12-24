#
# GrindAdvisor.tcl  --  implementation for the "Grind Advisor" DE1app plugin.
#
# Everything here is READ-ONLY with respect to SDB and shot history. The
# plugin never inserts, updates, deletes, or alters schema. It reuses SDB's
# own connection (or opens SDB's file read-only) purely to SELECT shots, and
# only checks that history files exist. It writes only its own settings
# (through the core's plugin settings) and last_recommendation.tdb under the
# data root; Advanced > Recalculate from history asks SDB to resync its own
# database.
#
# Integration points: (a) how a finished shot is detected (the core's
# after_flow_complete event, see register_shot_complete_hook) and (b) where
# the SDB file lives (asked of SDB, see _sdb_db_path).
#

catch {package require sqlite3}

namespace eval ::plugins::GrindAdvisor {

    # Handle name used if we have to open our own read-only connection.
    variable _own_db ::plugins::GrindAdvisor::__sdb_ro


    # ------------------------------------------------------------------
    #  Column-name recognition
    #
    #  Each logical field maps to an ordered list of case-insensitive regex
    #  patterns. The first pattern that matches a column wins, and more
    #  specific patterns are listed first so e.g. "extraction_time" is
    #  preferred over a bare "time", and "clock" is claimed as the timestamp
    #  before "time" can be mistaken for the shot duration.
    # ------------------------------------------------------------------
    variable field_patterns
    array set field_patterns {
        grind        {{^grinder_setting$} {grinder_?setting} {grind_?setting} {grind} {grinder}}
        duration     {{^extraction_time$} {extraction_?time} {shot_?time} {brew_?time} {espresso_?elapsed} {elapsed} {duration} {(^|_)secs?(_|$)} {(^|_)time(_|$)}}
        dose         {{^grinder_dose_weight$} {grinder_?dose} {dose_?weight} {(^|_)dose(_|$)} {bean_?weight} {(^|_)in_?weight}}
        set_yield    {{^target_drink_weight$} {target_?drink_?weight} {target_?yield} {set_?yield} {desired_?shot_?weight} {final_?desired_?shot_?weight}}
        actual_yield {{^drink_weight$} {actual_?yield} {actual_?drink_?weight} {measured_?yield} {scale_?weight} {drink_?weight} {beverage_?weight} {weight_?out} {(^|_)yield} {(^|_)out_?weight}}
        actual_dose  {{^bean_weight$} {actual_?dose} {measured_?dose} {dose_?in} {scale_?dose} {dry_?weight} {ground_?weight}}
        timestamp    {{(^|_)clock(_|$)} {timestamp} {datetime} {(^|_)date(_|$)} {epoch}}
        profile      {{^profile_title$} {profile_?title} {profile_?name} {(^|_)profile(_|$)}}
        bev_type     {{^beverage_type$} {^final_beverage_type$} {beverage_?type} {beverage} {drink_?type}}
        filename     {{^filename$}}
        removed      {{^removed$}}
    }

    variable bag_field_patterns
    array set bag_field_patterns {
        bean       {{^bean_?name$} {^coffee_?name$} {^beans?$} {^coffee$} {bean_?type} {bean_?desc} {bean}}
        roaster    {{^roaster$} {bean_?brand} {coffee_?roaster} {roaster}}
        origin     {{^origin$} {bean_?origin} {coffee_?origin} {bean_?country} {bean_?region} {country} {region}}
        roast_date {{^roast_?date$} {roast}}
    }

    variable last_recommendation {}

    # Field -> SDB column mapping for the bag fields, cached by
    # _resolve_bag_fields so current_bag_key never has to open the database.
    variable bag_field_cols {}

    # v1.8.2 guard state: popup re-entry flag and navigation-watch installer.
    variable popup_active 0
    variable nav_watched  0

    # ------------------------------------------------------------------
    #  Settings safety net
    #
    #  The DE1app plugin framework may create ::plugins::GrindAdvisor::settings
    #  as an empty array *before* this file's defaults run, so we (a) fill any
    #  missing key without clobbering user-set ones, and (b) always read through
    #  _setting so a missing key falls back to a literal default instead of
    #  throwing "no such element in array".
    # ------------------------------------------------------------------
    proc apply_defaults {} {
        variable settings
        foreach {k v} {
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
            segment_by_profile       1
            theme                    light
        } {
            if {![info exists settings($k)]} { set settings($k) $v }
        }
        # v3.12.0: the page theme must be one of exactly two values.
        if {$settings(theme) ni {light dark}} { set settings(theme) light }
        # v3.17.0 (F5): the nine numeric settings are kept canonical and in
        # range ("28,5" -> 28.5, "abc" -> the default, 99999 ms -> 30000),
        # so the steppers, the engine's _to_float readers, `after` and the
        # popup fonts all see the same number. The ranges are wide enough
        # that no sensible old value moves; one that does is logged.
        variable num_spec
        foreach key [array names num_spec] {
            set new [_num_text $key]
            set old $settings($key)
            if {[scan $old %f oldnum] != 1 || abs($oldnum - $new) > 1e-9} {
                catch { msg "GrindAdvisor: setting $key '$old' read as $new (v3.17.0 steppers)" }
            }
            set settings($key) $new
        }
    }

    # ------------------------------------------------------------------
    #  v3.17.0 (F5) numeric settings: every one is a stepper now, so the
    #  value can only ever be a number inside its range. Per key:
    #    step  min  max  decimals  default
    #  The lower of each pair stays below the upper (_num_bounds).
    # ------------------------------------------------------------------
    # Ranges are deliberately wide (review: a 65 s target, a 32 g dose bound
    # or a 0.5 grinder bound must survive the upgrade unchanged); the
    # grinder bounds keep one decimal for fine-scale grinders.
    variable num_spec
    array set num_spec {
        target_time      {0.5    5   120   1  28.0}
        grinder_min      {1    -99   999   1  0}
        grinder_max      {1    -99   999   1  50}
        popup_delay_ms   {250    0 30000   0  1500}
        popup_font_scale {0.05 0.8   1.5   2  1.0}
        dose_min         {0.5    1    50   1  12.0}
        dose_max         {0.5    1    50   1  22.0}
        ratio_min        {0.1  0.5    10   1  1.0}
        ratio_max        {0.1  0.5    10   1  4.0}
    }
    variable num_pairs {grinder_min grinder_max dose_min dose_max ratio_min ratio_max}

    proc _num_round {v dec} {
        set m [expr {10 ** $dec}]
        return [expr {round($v * $m) / double($m)}]
    }

    # The setting as a number, in range. On a key with decimals a comma
    # separator reads as a point ("28,5" is 28.5; the old typed entries
    # silently used 28) -- not on a whole-number key, where "1,500" means
    # thousands. Anything else that is not a plain decimal -- "", "abc",
    # "NaN", "1e5" -- falls back to the default. `scan`, not double(): Tcl
    # 8.6 reads a leading zero ("08") as an invalid octal and throws.
    proc _num_value {key} {
        variable settings
        variable num_spec
        lassign $num_spec($key) step lo hi dec def
        set raw $def
        if {[info exists settings($key)]} { set raw [string trim $settings($key)] }
        if {$dec > 0 && [regexp {^[-+]?[0-9]+,[0-9]+$} $raw]} { set raw [string map {, .} $raw] }
        if {![regexp {^[-+]?([0-9]+\.?[0-9]*|\.[0-9]+)$} $raw]} { set raw $def }
        scan $raw %f num
        return [_num_round [_clamp $num $lo $hi] $dec]
    }

    proc _num_text {key} {
        variable num_spec
        return [format %.[lindex $num_spec($key) 3]f [_num_value $key]]
    }

    proc _num_partner {key} {
        variable num_pairs
        set i [lsearch -exact $num_pairs $key]
        if {$i < 0} { return "" }
        return [lindex $num_pairs [expr {$i % 2 ? $i - 1 : $i + 1}]]
    }

    # Effective range: the key's own, narrowed so a pair keeps one step
    # between its ends while it is in order -- equal counts as in order
    # (review: an equal pair left free let one tap invert dose or ratio
    # bounds, which the engine does not swap back). An inverted pair
    # (possible from old typed values; the engine swaps grinder bounds
    # itself) gets the plain range, and _step never moves against the tap,
    # so one tap can never jump across the scale.
    proc _num_bounds {key} {
        variable num_spec
        variable num_pairs
        lassign $num_spec($key) step lo hi dec def
        set i [lsearch -exact $num_pairs $key]
        if {$i >= 0} {
            set partner [_num_partner $key]
            set v [_num_value $key]
            set pv [_num_value $partner]
            if {$i % 2 == 0 && $v <= $pv} {
                set hi [_num_round [expr {min($hi, $pv - $step)}] $dec]
            } elseif {$i % 2 == 1 && $pv <= $v} {
                set lo [_num_round [expr {max($lo, $pv + $step)}] $dec]
            }
        }
        return [list $lo $hi]
    }

    # Quick taps speed up, copied from Lumen's ::lumen::act::_accel_step
    # (skin.tcl, 350 ms window since Lumen 0.28.1) so both steppers the
    # owner uses feel the same: 1x the step, 5x once three taps land under
    # 350 ms apart in the same direction, 10x after six. A pause or a
    # direction change drops straight back to 1x. `info exists` instead of
    # Lumen's catch: a swallowed error dirties errorInfo (MT v0.21.3).
    variable accel
    array set accel {}
    proc _accel_mult {key dir} {
        variable accel
        set now [clock milliseconds]
        set last 0 ; set streak 0 ; set lastdir 0
        if {[info exists accel($key)]} { lassign $accel($key) last streak lastdir }
        if {$dir == $lastdir && ($now - $last) < 350} {
            incr streak
        } else {
            set streak 0
        }
        set accel($key) [list $now $streak $dir]
        if {$streak >= 6} { return 10 }
        if {$streak >= 3} { return 5 }
        return 1
    }

    # A -/+ tap. Saved with the rest on the page's Done, as the typed
    # entries were.
    proc _step {page key dir} {
        variable settings
        variable num_spec
        lassign $num_spec($key) step lo hi dec def
        lassign [_num_bounds $key] lo hi
        set v [_num_value $key]
        set nv [expr {$v + $dir * $step * [_accel_mult $key $dir]}]
        set nv [_num_round [_clamp $nv $lo $hi] $dec]
        if {($dir > 0 && $nv < $v) || ($dir < 0 && $nv > $v)} { set nv $v }
        set settings($key) [format %.${dec}f $nv]
        _stepper_refresh $page $key
        set partner [_num_partner $key]
        if {$partner ne ""} { _stepper_refresh $page $partner }
    }

    # Value text, and each end disabled at its limit (the pager rule:
    # always visible, greyed when it can do nothing). Through dui's own
    # enable_or_disable, which leaves hidden items alone (dui.tcl ~7943):
    # show hooks run after idle, so a GA page left in the same event-loop
    # turn must not set `-state normal` -- that would un-hide its buttons
    # over the page now on screen (review; the MT v0.23.1 trap). The
    # literal ga_<key>_dec* tag reaches shape, label and tap rect.
    # v3.17.4 (F22, review): -initial 1 also writes the st: tag, so a load
    # (items hidden) still paints the greyed end on the first frame. The
    # stepper buttons are never hidden, so the shared st: slot is safe.
    proc _stepper_refresh {page key} {
        lassign [_num_bounds $key] lo hi
        set v [_num_value $key]
        catch { dui item config $page ga_${key}_value -text [_num_text $key] }
        catch { dui item enable_or_disable [expr {$v > $lo}] $page ga_${key}_dec* -initial 1 }
        catch { dui item enable_or_disable [expr {$v < $hi}] $page ga_${key}_inc* -initial 1 }
    }

    # [-] value [+], right-aligned so the + button ends at x2, on a btn_h
    # row starting at y. Returns the stepper's left edge. Tags ga_<key>_*
    # (unique: dui refuses a repeated first tag, and dui's press flash is
    # canvas-global by tag name).
    # v3.26.0: a stepper over a page's own draft value (not a setting)
    # passes `cmd` (called with -1 / 1 appended) and its initial `text`;
    # the page refreshes it itself.
    proc _add_stepper {page key x2 y {cmd ""} {text ""}} {
        variable L
        set y2 [expr {$y + $L(btn_h)}]
        set x0 [expr {$x2 - $L(step_w)}]
        set vx0 [expr {$x0 + $L(step_btn_w) + $L(sm)}]
        set vx1 [expr {$vx0 + $L(step_val_w)}]
        if {$cmd eq ""} {
            set cmd [list ::plugins::GrindAdvisor::_step $page $key]
            set text [_num_text $key]
        }
        dui add dbutton $page $x0 $y [expr {$x0 + $L(step_btn_w)}] $y2 \
            -tags ga_${key}_dec -label [format %c 0x2212] \
            -command [list ::plugins::GrindAdvisor::_tap $page ga_${key}_dec [linsert $cmd end -1]] \
            -label_font $L(font_button) -style ga_btn
        # The plate is outlined in the card's own hairline: entry_bg alone is
        # invisible on the light theme's white card (review).
        rounded_rect $page $vx0 $y $vx1 $y2 $L(btn_radius) \
            -fill $L(entry_bg) -outline $L(sec_outline) -width 2 -tags ga_${key}_box
        dui add dtext $page [expr {($vx0 + $vx1) / 2}] [expr {($y + $y2) / 2}] \
            -tags ga_${key}_value -text $text -font $L(font_primary) \
            -fill $L(value_blue) -anchor center -justify center
        dui add dbutton $page [expr {$x2 - $L(step_btn_w)}] $y $x2 $y2 \
            -tags ga_${key}_inc -label "+" \
            -command [list ::plugins::GrindAdvisor::_tap $page ga_${key}_inc [linsert $cmd end 1]] \
            -label_font $L(font_button) -style ga_btn
        return $x0
    }

    proc _setting {key default} {
        variable settings
        if {[info exists settings($key)]} { return $settings($key) }
        return $default
    }

    # ------------------------------------------------------------------
    #  v2.0.0 design-system layout tokens, mirrored from the proven
    #  ShotHistoryEditor implementation (plugins/ShotHistoryEditor,
    #  _init_layout) -- same coordinate basis, same two scale factors:
    #
    #  * Coordinates are in the app's VIRTUAL 2560x1600 canvas space; the
    #    dui framework rescales them to the physical screen itself
    #    (confirmed against de1app-core/dui.tcl: dui::platform::rescale_x/y
    #    convert virtual -> physical, and stock pages draw at x up to 2560).
    #    Never feed physical winfo sizes into coordinates (double-scaling,
    #    half-size UI -- ShotHistoryEditor v0.3.2 lesson).
    #  * Fonts are real Tk font objects sized in PHYSICAL pixels (negative
    #    Tk size = pixels), because -font / -label_font values bypass dui's
    #    coordinate rescale entirely (ShotHistoryEditor v0.3.2/v0.3.3
    #    lesson). v3.23.0 (F8): their scale comes from the SAME source as the
    #    coordinates -- `dui cget screen_size_height`, the canvas height the
    #    core rescales to (800 on the 1340x800 tablet) -- never from
    #    `winfo screenheight`, which is 736 there (the Android bar is cut
    #    off) and drew every page font at 92%. One shared helper; every
    #    button label uses L(font_button); no per-button font sizes.
    #
    #  All page-body coordinates below live in this one block; no page
    #  hardcodes coordinates. (The after-shot popup overlay is a separate
    #  raw-Tk canvas widget stacked above the skin canvas, NOT a dui page,
    #  so it correctly uses physical-pixel geometry via _pgeom/_font.)
    # ------------------------------------------------------------------
    variable L
    array set L {}

    # ------------------------------------------------------------------
    #  Page-theme palette (v3.12.0). Every color the settings pages
    #  paint comes from these tokens, per settings(theme) (light | dark,
    #  default light). The after-shot popup and the History / Bag Stats
    #  overlays keep their own independent popup_theme (_colors).
    #
    #  v3.16.7 contrast pass (WCAG 2.1 at the tablet's rendered sizes;
    #  the same values as ShotHistoryEditor, MaintenanceTracker and
    #  BeanScanner): btn_label_fill lives here now, per theme -- dark ink
    #  on the light periwinkle (the old white was 1.7:1), white on the
    #  dark slate. text_mut is #595959 light (was #666666, 4.0:1 on the
    #  page) and #9aa0ad dark (was #8d92a0, 3.9:1 on cards); the light
    #  value_blue is #2753bb (was #4e85f4, 3.4:1 in the entries).
    # ------------------------------------------------------------------

    # v3.23.0 (design review F21): the four status roles shared by every
    # owner plugin and Lumen -- the ONE place their colours are written;
    # _apply_palette (pages, per theme) and _colors (overlays, per family)
    # both read them. Text colours, >= 4.5:1 on every surface they reach at
    # the rendered size (dark: page, card, entry, overlay panel and scrim,
    # glass panel and Lumen's baked glass, worst danger 4.67 on the entry;
    # light: worst ok 4.75 on the grey page). Never on a button label.
    #   ok      a good result (the high-confidence dot)
    #   warn    a warning in words (out of reach, channeling)
    #   danger  a failure (Recalculate from History failed)
    #   info    a value or a neutral plot (setting values, the gauge, Curve)
    proc _status_roles {dark} {
        if {$dark} {
            return [dict create ok "#2FD3A4" warn "#E8B34C" danger "#ff8a80" info "#8ab4ff"]
        }
        return [dict create ok "#086750" warn "#7a4b00" danger "#962219" info "#2753bb"]
    }

    proc _apply_palette {} {
        variable L
        variable settings
        set dark 0
        if {[info exists settings(theme)] && $settings(theme) eq "dark"} { set dark 1 }
        # v3.23.0 (F21): L(ok) L(warn) L(danger) L(info). value_blue (setting
        # values, the on-glyph) IS info; the gauge fill is info too (light
        # was #4d84f3: 2.85:1 against the empty segment, now 5.53:1; dark
        # #8fb8ff -> #8ab4ff, 4.24:1).
        dict for {role c} [_status_roles $dark] { set L($role) $c }
        set L(value_blue) $L(info)
        set L(conf_fill)  $L(info)
        if {$dark} {
            set L(page_bg)      "#23252e"
            set L(sec_fill)     "#32353f"
            set L(sec_outline)  "#464b58"
            set L(text_hi)      "#e8e9ee"
            set L(text_body)    "#c2c5cf"
            set L(text_mut)     "#9aa0ad"   ;# v3.16.7
            set L(entry_bg)     "#3a3e4a"
            set L(conf_empty)   "#454a57"
            set L(btn_fill)     "#4a5473"
            set L(btn_disabled_fill) "#3a3e4a"
            set L(btn_label_fill) "#ffffff" ;# v3.16.7
            set L(btn_press_fill) "#5f6a8c" ;# v3.22.0 (F9): white 5.35:1, 1.40:1 vs rest
        } else {
            set L(page_bg)      "#d5d6e3"   ;# stock settings-page grey
            set L(sec_fill)     "#FFFFFF"
            set L(sec_outline)  "#dcdcdc"
            set L(text_hi)      "#2b2b2b"
            set L(text_body)    "#444444"
            set L(text_mut)     "#595959"   ;# v3.16.7
            set L(entry_bg)     "#fbfaff"
            set L(conf_empty)   "#e3e6ee"
            set L(btn_fill)     "#c0c5e3"   ;# stock dbutton periwinkle
            set L(btn_disabled_fill) "#dddddd"
            set L(btn_label_fill) "#2b2b2b" ;# v3.16.7
            set L(btn_press_fill) "#a6acd1" ;# v3.22.0 (F9): #2b2b2b 6.37:1, 1.31:1 vs rest
        }
        # v3.22.0 (F10): the one primary action per page -- MaintenanceTracker's
        # green with a white label in both themes (5.30:1), pressed darker
        # (7.97:1). GA has no destructive action, so no danger button face
        # (the danger TEXT colour is L(danger), F21).
        set L(btn_primary_fill)  "#0a7a5f"
        set L(btn_primary_label) "#ffffff"
        set L(btn_primary_press) "#075c48"
        # v3.22.0 (F9): how long a pressed button keeps its press tone after
        # its command returns (DrinkMenu's 120 ms).
        set L(press_ms) 120
    }

    proc _glyph_for {name} {
        set glyph ""
        catch {
            if {[dui symbol exists $name]} { set glyph [dui symbol get $name] }
        }
        return $glyph
    }

    # v3.24.0 (design review F23): the punctuation GA draws, named once and
    # built from code points so the source stays ASCII (owner rule). An
    # unknown name gives "" (a typo shows nothing, never a wrong glyph).
    proc _char {name} {
        switch -- $name {
            ellipsis { return [format %c 0x2026] }
            middot   { return [format %c 0xB7] }
            endash   { return [format %c 0x2013] }
            arrow    { return [format %c 0x2192] }
            warning  { return [format %c 0x26A0] }
        }
        return ""
    }

    # The separator between facts on one line, GA's spacing ("a  .  b").
    proc _sep {} {
        return "  [_char middot]  "
    }

    # Moon in light mode (tap for dark), sun-bright in dark; text fallback.
    proc _theme_button_face {} {
        variable L
        variable settings
        set dark 0
        if {[info exists settings(theme)] && $settings(theme) eq "dark"} { set dark 1 }
        # v3.23.0: text picked with if, never `expr ?:`.
        set icon moon
        set word [translate "Dark"]
        if {$dark} {
            set icon sun-bright
            set word [translate "Light"]
        }
        if {[info exists L(have_icons)] && $L(have_icons)} {
            set g [_glyph_for $icon]
            if {$g ne ""} { return $g }
        }
        return $word
    }

    # v3.17.1 (F19): the History Display Options row glyph -- Font Awesome
    # square-check / square from the icon font the theme toggle uses, or
    # On / Off where either glyph is missing (then drawn in the body font).
    proc _toggle_icons {} {
        variable L
        return [expr {[info exists L(have_icons)] && $L(have_icons)
                      && [_glyph_for square] ne "" && [_glyph_for square-check] ne ""}]
    }

    proc _toggle_face {on} {
        if {[_toggle_icons]} {
            if {$on} { return [_glyph_for square-check] }
            return [_glyph_for square]
        }
        if {$on} { return [translate "On"] }
        return [translate "Off"]
    }

    proc toggle_theme {} {
        variable settings
        if {$settings(theme) eq "dark"} {
            set settings(theme) light
        } else {
            set settings(theme) dark
        }
        save_settings
        _apply_palette
        _retheme_all
        catch { ::dui::pages::GrindAdvisor_settings::refresh_values GrindAdvisor_settings }
        catch { dui item config GrindAdvisor_settings btn_theme -label [_theme_button_face] }
        catch { msg "GrindAdvisor: page theme switched to $settings(theme)" }
    }

    # Repaint every palette-colored item by bare tag across the 7 dui
    # pages (the popup/overlay dialogs re-read their own _colors on every
    # draw and need nothing here). Buttons restyle through their -btn
    # shape tags and (v3.16.7) their -lbl label tags: the label ink
    # follows the theme now (was white in both). History Display Options'
    # toggle glyphs are painted by that page's render (v3.17.1).
    proc _retheme_all {} {
        variable L
        foreach p {GrindAdvisor_settings GrindAdvisor_history_options
                   GrindAdvisor_advanced GrindAdvisor_help
                   GrindAdvisor_diagnostics GrindAdvisor_calculation_details
                   GrindAdvisor_dose_yield GrindAdvisor_recal} {
            catch { dui item config $p page_bg -fill $L(page_bg) -outline $L(page_bg) }
            catch { dui item config $p page_title -fill $L(text_hi) }
            catch { dui item config $p subtitle -fill $L(text_mut) }
            catch { dui item config $p version_text -fill $L(text_mut) }
            catch { dui item config $p pg_ind -fill $L(text_mut) }
        }
        # Section cards.
        foreach {p sec} {
            GrindAdvisor_settings sec_shot
            GrindAdvisor_settings sec_actions
            GrindAdvisor_settings sec_reco
            GrindAdvisor_settings sec_popup
            GrindAdvisor_advanced sec_ptun
            GrindAdvisor_advanced sec_data
            GrindAdvisor_advanced sec_tools
            GrindAdvisor_help sec_help
            GrindAdvisor_diagnostics sec_diag
            GrindAdvisor_calculation_details sec_calcd
            GrindAdvisor_dose_yield sec_dy
            GrindAdvisor_recal sec_rshot
            GrindAdvisor_recal sec_rmove
            GrindAdvisor_history_options sec_hgrind
            GrindAdvisor_history_options sec_hdose
            GrindAdvisor_history_options sec_hshot
        } {
            catch { dui item config $p ${sec}_bg -fill $L(sec_fill) -outline $L(sec_outline) }
            catch { dui item config $p ${sec}_title -fill $L(text_hi) }
        }
        # Text roles.
        foreach {p tag role} {
            GrindAdvisor_settings target_time_label text_body
            GrindAdvisor_settings grinder_min_label text_body
            GrindAdvisor_settings grinder_max_label text_body
            GrindAdvisor_settings rounding_label text_body
            GrindAdvisor_settings theme_label text_body
            GrindAdvisor_settings popup_label text_body
            GrindAdvisor_settings conf_label text_body
            GrindAdvisor_settings conf_text text_body
            GrindAdvisor_settings conf_step text_body
            GrindAdvisor_settings ga_target_note text_mut
            GrindAdvisor_settings rounding_value value_blue
            GrindAdvisor_settings popup_theme_value value_blue
            GrindAdvisor_settings enable_popup_value value_blue
            GrindAdvisor_advanced popup_delay_ms_label text_body
            GrindAdvisor_advanced popup_font_scale_label text_body
            GrindAdvisor_advanced recalc_note text_mut
            GrindAdvisor_help help_text text_body
            GrindAdvisor_diagnostics diagnostics_text text_body
            GrindAdvisor_calculation_details calculation_text text_body
            GrindAdvisor_dose_yield mode_label text_body
            GrindAdvisor_dose_yield mode_value value_blue
            GrindAdvisor_dose_yield dose_min_label text_body
            GrindAdvisor_dose_yield dose_max_label text_body
            GrindAdvisor_dose_yield ratio_min_label text_body
            GrindAdvisor_dose_yield ratio_max_label text_body
            GrindAdvisor_dose_yield dy_help text_mut
            GrindAdvisor_recal rshot_when value_blue
            GrindAdvisor_recal rshot_bag text_body
            GrindAdvisor_recal recal_d_label text_body
            GrindAdvisor_recal recal_unsure_label text_body
            GrindAdvisor_recal recal_help text_mut
            GrindAdvisor_recal recal_note text_body
            GrindAdvisor_history_options history_show_set_grind_label text_body
            GrindAdvisor_history_options history_show_recommended_grind_label text_body
            GrindAdvisor_history_options history_show_reason_label text_body
            GrindAdvisor_history_options history_show_set_dose_label text_body
            GrindAdvisor_history_options history_show_set_ratio_label text_body
            GrindAdvisor_history_options history_show_set_yield_label text_body
            GrindAdvisor_history_options history_show_actual_yield_label text_body
            GrindAdvisor_history_options history_show_datetime_label text_body
            GrindAdvisor_history_options history_show_shot_time_label text_body
            GrindAdvisor_history_options history_show_bag_shot_label text_body
            GrindAdvisor_history_options history_show_bag_name_label text_body
        } {
            catch { dui item config $p $tag -fill $L($role) }
        }
        # v3.17.0 (F5): steppers -- the value plate and value, and both
        # buttons (shape, disabled shape, label) the way every button below
        # is repainted. They replace the nine Tk entries.
        foreach {p keys} {
            GrindAdvisor_settings {target_time grinder_min grinder_max}
            GrindAdvisor_advanced {popup_delay_ms popup_font_scale}
            GrindAdvisor_dose_yield {dose_min dose_max ratio_min ratio_max}
            GrindAdvisor_recal {recal_d}
        } {
            foreach k $keys {
                catch { dui item config $p ga_${k}_box -fill $L(entry_bg) -outline $L(sec_outline) }
                catch { dui item config $p ga_${k}_value -fill $L(value_blue) }
                foreach t [list ga_${k}_dec ga_${k}_inc] {
                    catch { _paint_btn $p $t }
                }
            }
        }
        # v3.17.1 (F19): History Display Options toggle glyphs -- their
        # colour follows each row's state, so the page's own render paints
        # them (value blue on, muted off). The invisible row buttons have no
        # fill and are deliberately not in the button walk below.
        catch { ::dui::pages::GrindAdvisor_history_options::render GrindAdvisor_history_options }
        # v3.26.0: the Not sure glyph the same way (its page's paint).
        catch { ::dui::pages::GrindAdvisor_recal::_paint GrindAdvisor_recal }
        # Confidence gauge segments get their real fills from
        # refresh_confidence (palette-aware); park them on the empty color
        # so nothing keeps a stale tint if refresh cannot run.
        for {set i 0} {$i < 10} {incr i} {
            catch { dui item config GrindAdvisor_settings conf_seg$i \
                -fill $L(conf_empty) -outline $L(conf_empty) }
        }
        # Buttons: shape fills, and (v3.16.7) the label ink per theme via
        # the bare <tag>-lbl text item -- btn_theme's label is its
        # sun/moon icon, recolored the same way. -disabledfill stays the
        # ga_btn aspect's #999999.
        foreach {p tags} {
            GrindAdvisor_settings {show_latest_recommendation recent_shot_history
                                   bag_stats_action rounding_btn theme_btn popup_btn
                                   page_done advanced ga_help btn_theme}
            GrindAdvisor_history_options {page_done}
            GrindAdvisor_advanced {recalc_from_history grinder_recal dose_yield_source
                                   history_display_options diagnostics
                                   calculation_details bag_stats page_done}
            GrindAdvisor_help {page_done pg_prev pg_next}
            GrindAdvisor_diagnostics {page_done pg_prev pg_next}
            GrindAdvisor_calculation_details {page_done pg_prev pg_next}
            GrindAdvisor_dose_yield {mode_btn page_done}
            GrindAdvisor_recal {recal_earlier recal_later recal_save recal_remove
                                page_done pg_prev pg_next}
        } {
            # v3.22.0 (F10): by role (show_latest_recommendation is primary),
            # through the same painter the press restore uses.
            foreach t $tags {
                catch { _paint_btn $p $t }
            }
        }
    }

    # ------------------------------------------------------------------
    #  v3.22.0 (design review F9 / F10): press feedback and button roles.
    #
    #  dui runs a dbutton's -command at touch-down, synchronously, and Tk
    #  repaints only after it returns, so a slow command (an SDB read, a
    #  page load) looked like a missed tap. Every labelled GA button is
    #  created with -command [list ::plugins::GrindAdvisor::_tap $page
    #  $tag <cmd>]: _tap tints THIS page's face (<tag>-btn, page-scoped
    #  through dui item config) to the role's press tone, paints it now
    #  (update idletasks, never a full update), arms the restore BEFORE
    #  running the command (an error cannot strand the tint), then runs it.
    #  The restore repaints through _paint_btn from the palette and role
    #  AT RESTORE TIME, so a tap that switches the theme restores in the
    #  new one. The core's -pressfill is never used: it restores the
    #  creation fill and recolours same-named buttons in other plugins.
    #  The History Display Options rows are invisible tap rects (no face):
    #  never wrapped; their glyph flip is the feedback.
    #
    #  Roles (F10): neutral (ga_btn) everywhere, one primary per page at
    #  most -- "Show next grind" on the main page and (v3.26.0) Save on
    #  Grinder recalibrated (ga_btn_primary). GA deletes no data, so there
    #  is no danger button role (Remove there deletes a log entry, after a
    #  second tap).
    # ------------------------------------------------------------------
    variable btn_roles
    array set btn_roles {
        GrindAdvisor_settings,show_latest_recommendation primary
        GrindAdvisor_recal,recal_save primary
    }
    variable press_after
    array set press_after {}

    proc _btn_role {page tag} {
        variable btn_roles
        if {[info exists btn_roles($page,$tag)]} { return $btn_roles($page,$tag) }
        return neutral
    }

    # The one writer of a button's colours after creation: the theme
    # repaint and the press restore.
    proc _paint_btn {page tag} {
        variable L
        if {[_btn_role $page $tag] eq "primary"} {
            set f $L(btn_primary_fill)
            set ink $L(btn_primary_label)
        } else {
            set f $L(btn_fill)
            set ink $L(btn_label_fill)
        }
        dui item config $page ${tag}-btn -fill $f -outline $f \
            -disabledfill $L(btn_disabled_fill) -disabledoutline $L(btn_disabled_fill)
        dui item config $page ${tag}-lbl -fill $ink
    }

    proc _tap {page tag cmd} {
        variable L
        variable press_after
        set key $page,$tag
        if {[info exists press_after($key)]} { after cancel $press_after($key) }
        set p $L(btn_press_fill)
        if {[_btn_role $page $tag] eq "primary"} { set p $L(btn_primary_press) }
        dui item config $page ${tag}-btn -fill $p -outline $p
        update idletasks
        set press_after($key) [after $L(press_ms) [list ::plugins::GrindAdvisor::_tap_restore $page $tag]]
        uplevel #0 $cmd
    }

    proc _tap_restore {page tag} {
        variable press_after
        unset -nocomplain press_after($page,$tag)
        _paint_btn $page $tag
    }

    proc _init_layout {} {
        variable L
        array unset L
        array set L {}

        # Virtual base resolution: fixed constants, not detected.
        set sw 2560
        set sh 1600
        set scale [expr {double($sh) / 800.0}]

        # v3.23.0 (F8): font pixel sizes follow the canvas height the core
        # rescales coordinates to (dui cget screen_size_height: 800 on the
        # tablet, dui.tcl maps its 1340x736 screen to 800) -- one scale source
        # for fonts and coordinates. Never `winfo screenheight` (736 there:
        # every page font drew at 92%). No dui (offline) or no number: 800.
        set ch 800
        if {[llength [info commands ::dui::cget]]} {
            set v [::dui::cget screen_size_height]
            if {[string is double -strict $v] && $v > 1} { set ch $v }
        }
        set font_scale [expr {double($ch) / 800.0}]

        set L(screen_w) $sw
        set L(screen_h) $sh
        set L(scale) $scale
        set L(font_scale) $font_scale

        # Spacing tokens (reference px at 1340x800, scaled).
        foreach {tok ref} {xs 6 sm 10 md 16 lg 24 xl 32 xxl 48} {
            set L($tok) [expr {int(round($ref * $scale))}]
        }

        set L(margin) [expr {int(max($sw * 0.036, 32))}]
        set L(left_x) $L(margin)
        set L(right_x) [expr {$sw - $L(margin)}]
        set L(content_w) [expr {$L(right_x) - $L(left_x)}]
        set L(center_x) [expr {($L(left_x) + $L(right_x)) / 2}]
        set L(label_col_w) [expr {int(round(420 * $scale))}]
        set L(value_x) [expr {$L(left_x) + $L(label_col_w) + $L(lg)}]

        set L(card_w) $L(content_w)
        set L(card_h) [expr {int(round(96 * $scale))}]
        set L(card_gap) [expr {int(round(12 * $scale))}]
        set L(card_pad_x) [expr {int(round(18 * $scale))}]
        set L(card_line1_dy) [expr {int(round(30 * $scale))}]
        set L(card_line2_dy) [expr {int(round(56 * $scale))}]
        set L(card_line3_dy) [expr {int(round(80 * $scale))}]

        # v2.0.1 section cards (stock App-tab pattern: white rounded blocks
        # with a section title, grouped controls, on the grey page bg).
        set L(sec_top) [expr {int(round(104 * $scale))}]   ;# cards start here (no toolbar row on card pages)
        set L(sec_gutter) $L(lg)
        set L(sec_col_w) [expr {($L(content_w) - $L(sec_gutter)) / 2}]
        set L(sec_col2_x) [expr {$L(left_x) + $L(sec_col_w) + $L(sec_gutter)}]
        set L(sec_pad) $L(lg)
        set L(sec_gap) $L(lg)
        set L(sec_title_h) [expr {int(round(24 * $scale))}]
        set L(sec_label_w) [expr {int(round(200 * $scale))}]
        set L(sec_value_dx) [expr {$L(sec_pad) + $L(sec_label_w) + $L(lg)}]
        set L(sec_btn_w) [expr {int(round(140 * $scale))}]
        # v3.17.0 (F5): numeric settings are [-] value [+] steppers
        # (MaintenanceTracker's threshold stepper with one step size; the
        # half-width cards have no room for a second). 60 px buttons (67 px
        # wide on the tablet), a value plate that fits "10000" at primary
        # size, sm gaps. Rows use row_pitch (btn_h + md) like every other
        # button row; the 48 px entry rows are gone.
        set L(step_btn_w) [expr {int(round(64 * $scale))}]
        set L(step_val_w) [expr {int(round(120 * $scale))}]
        set L(step_w) [expr {2 * $L(step_btn_w) + $L(step_val_w) + 2 * $L(sm)}]
        # v3.17.1 (F19): History Display Options -- three equal cards in one
        # row, and the glyph column each toggle row keeps clear of its label.
        set L(hopt_card_w) [expr {($L(content_w) - 2 * $L(sec_gutter)) / 3}]
        set L(tog_w) [expr {int(round(40 * $scale))}]
        # v3.12.0: all colors live in _apply_palette (light / dark per
        # settings(theme)) so the sun/moon toggle can swap them at
        # runtime. The popup keeps its own independent popup_theme.
        _apply_palette

        # v2.1.0 calibration-accuracy gauge: 10-segment bar, one accent for
        # filled segments and one neutral for empty (no rainbow), plus the
        # band thresholds (upper bound of each band).
        set L(conf_segments) 10
        set L(conf_seg_w) [expr {int(round(15 * $scale))}]
        set L(conf_seg_gap) [expr {int(round(3 * $scale))}]
        set L(conf_seg_h) [expr {int(round(20 * $scale))}]
        set L(conf_seg_r) [expr {int(round(4 * $scale))}]
        # conf_fill / conf_empty come from _apply_palette (above).
        set L(conf_poor_max) 39
        set L(conf_fair_max) 64
        set L(conf_good_max) 84
        # v3.24.0 (F24): one caption line (16 px) for the next step under
        # the Confidence row; the Recommendation card grows by this much.
        set L(conf_step_h) [expr {int(round(20 * $scale))}]

        set L(btn_w_std) [expr {int(round(200 * $scale))}]
        set L(btn_w_wide) [expr {int(round(240 * $scale))}]
        set L(btn_h) [expr {int(max(60, round(60 * $scale)))}]
        set L(btn_radius) [expr {int(round(12 * $scale))}]
        set L(card_radius) $L(btn_radius)

        # v3.6.1: self-contained colors (BeanScanner v0.1.2 / SHE v0.5.4
        # pattern). The plugin paints its own page background and its button
        # style carries explicit fills, so nothing depends on which dui
        # theme is current at load time (Lumen's DYE integration switches
        # the current theme to DYE_Lumen mid-load; this plugin escaped the
        # resulting invisible-button bug only by loading before the switch).
        # page_bg / btn_fill / btn_disabled_fill come from _apply_palette,
        # and so does btn_label_fill since v3.16.7 (per theme; this block
        # used to force white in both themes).
        set L(sec_radius) $L(card_radius)

        set L(header_title_y) [expr {int(round(28 * $scale))}]
        set L(header_subtitle_y) [expr {int(round(72 * $scale))}]
        set L(header_y1) [expr {int(round(96 * $scale))}]
        set L(toolbar_y0) [expr {int(round(104 * $scale))}]
        set L(toolbar_y1) [expr {int(round(152 * $scale))}]
        set L(list_top) [expr {int(round(168 * $scale))}]
        set L(row_h) $L(btn_h)
        set L(row_gap) $L(md)
        set L(row_pitch) [expr {$L(row_h) + $L(row_gap)}]
        set L(bar_y0) [expr {int(round(716 * $scale))}]
        set L(bar_y1) [expr {int(round(776 * $scale))}]

        # Pixel-exact fonts (negative Tk size = pixels), floored at 16px.
        # Fallbacks to named Helv_* fonts first so every key is valid even
        # if the "font" command is unavailable.
        set L(font_title) Helv_20_bold
        set L(font_section) Helv_18_bold
        set L(font_primary) Helv_10_bold
        set L(font_body) Helv_9
        set L(font_caption) Helv_8
        set L(font_button) Helv_10_bold
        catch {
            foreach {name ref bold} {title 40 1 section 24 1 primary 22 1 body 19 0 caption 16 0 button 20 1} {
                set px [expr {int(max(16, round($ref * $font_scale)))}]
                set fname "GA_$name"
                set weight normal
                if {$bold} { set weight bold }
                if {[lsearch -exact [font names] $fname] >= 0} {
                    font configure $fname -size [expr {-$px}] -weight $weight
                } else {
                    font create $fname -family Helvetica -size [expr {-$px}] -weight $weight
                }
                set L(font_$name) $fname
            }
        }

        # v3.12.0: icon font for the theme toggle's sun/moon face (the
        # app's own FA6 Pro file; text fallback when unavailable).
        set L(have_icons) 0
        set L(font_icon) $L(font_button)
        catch {
            set fam [dui::font::add_or_get_familyname "Font Awesome 6 Pro-Regular-400.otf"]
            if {$fam ne ""} {
                set px [expr {int(max(16, round(26 * $font_scale)))}]
                if {[lsearch -exact [font names] GA_icon] >= 0} {
                    font configure GA_icon -family $fam -size [expr {-$px}]
                } else {
                    font create GA_icon -family $fam -size [expr {-$px}]
                }
                set L(font_icon) GA_icon
                set L(have_icons) 1
            }
        }

        # Shared button aspect style: same corner radius everywhere. Label
        # fonts are passed per-instance via -label_font (the aspect
        # font_size key is not honored on the tablet -- SHE v0.3.3 lesson).
        #
        # -theme default is REQUIRED (BeanScanner v0.1.2 lesson): without
        # it, "dui aspect set" writes into whatever theme is current, and
        # any load-order change (e.g. Lumen's `dui theme set DYE_Lumen` at
        # skin.tcl:1831 running first) would leave these -theme default
        # pages unable to find the style -- buttons then render with no
        # shape at all, as happened to ShotHistoryEditor v0.5.3.
        #
        # v3.16.7: the label fill is the palette's btn_label_fill, so a
        # restart in either theme creates readable labels; the live toggle
        # recolors them in _retheme_all.
        catch {
            dui aspect set -theme default -type dbutton -style ga_btn [list \
                shape round radius $L(btn_radius) \
                fill $L(btn_fill) disabledfill $L(btn_disabled_fill)]
            dui aspect set -theme default -type dbutton_label -style ga_btn [list \
                fill $L(btn_label_fill) disabledfill "#999999"]
            # v3.22.0 (F10): the primary role. No pressfill on any GA style:
            # the core flash restores the creation fill and recolours
            # same-named buttons in other plugins; _tap does it instead.
            dui aspect set -theme default -type dbutton -style ga_btn_primary [list \
                shape round radius $L(btn_radius) \
                fill $L(btn_primary_fill) disabledfill $L(btn_disabled_fill)]
            dui aspect set -theme default -type dbutton_label -style ga_btn_primary [list \
                fill $L(btn_primary_label) disabledfill "#999999"]
        }
    }

    # Full-page background, drawn as the first item of every page so the
    # plugin's contrast never depends on the active skin theme (fpdialog
    # pages otherwise show whatever page or canvas lies beneath them --
    # near-black under Lumen's dark mode). Copied verbatim from
    # BeanScanner's proven _page_bg (also SHE v0.5.4).
    proc _page_bg {page} {
        variable L
        dui add canvas_item rect $page 0 0 $L(screen_w) $L(screen_h) \
            -fill $L(page_bg) -outline $L(page_bg) -tags page_bg
    }

    # Rounded-rectangle backdrop via the dui canvas_item wrapper (smoothed
    # polygon -- copied verbatim from ShotHistoryEditor's proven helper; no
    # rounded-rect primitive exists in the core).
    proc rounded_rect {page x1 y1 x2 y2 radius args} {
        set r $radius
        if {$r * 2 > ($x2 - $x1)} { set r [expr {($x2 - $x1) / 2}] }
        if {$r * 2 > ($y2 - $y1)} { set r [expr {($y2 - $y1) / 2}] }
        set pts [list \
            [expr {$x1 + $r}] $y1 \
            [expr {$x2 - $r}] $y1 \
            $x2 $y1 \
            $x2 [expr {$y1 + $r}] \
            $x2 [expr {$y2 - $r}] \
            $x2 $y2 \
            [expr {$x2 - $r}] $y2 \
            [expr {$x1 + $r}] $y2 \
            $x1 $y2 \
            $x1 [expr {$y2 - $r}] \
            $x1 [expr {$y1 + $r}] \
            $x1 $y1]
        return [uplevel #0 [list dui add canvas_item polygon $page {*}$pts -smooth 1 {*}$args]]
    }

    # v2.0.1 section card: white rounded block with a section title, stock
    # App-tab style. Returns the y where the first content row starts.
    # Height must be precomputed by the caller (content-driven):
    #   h = sec_pad + sec_title_h + md + <content height> + sec_pad
    proc _sec_card {page tag x y w h title} {
        variable L
        rounded_rect $page $x $y [expr {$x + $w}] [expr {$y + $h}] $L(sec_radius) \
            -fill $L(sec_fill) -outline $L(sec_outline) -width 2 -tags ${tag}_bg
        dui add dtext $page [expr {$x + $L(sec_pad)}] [expr {$y + $L(sec_pad) + $L(sec_title_h) / 2}] \
            -tags ${tag}_title -text [translate $title] -font $L(font_section) \
            -width [expr {$w - 2 * $L(sec_pad)}] -fill $L(text_hi) -anchor w -justify left
        return [expr {$y + $L(sec_pad) + $L(sec_title_h) + $L(md)}]
    }

    proc preload_settings_page {} {
        package require de1_dui 1.0
        catch { plugins load_settings GrindAdvisor }
        # v3.24.0 (design review F26, CLAUDE.md "No save_settings in
        # preload"): the defaults live in memory only; the first real change
        # (a toggle, a page's Done / Back) saves the whole array, every
        # default with it. load_settings' result is never read (always 0).
        apply_defaults
        _init_layout
        dui page add GrindAdvisor_settings -namespace true -theme default -type fpdialog
        dui page add GrindAdvisor_history_options -namespace true -theme default -type fpdialog
        dui page add GrindAdvisor_advanced -namespace true -theme default -type fpdialog
        dui page add GrindAdvisor_help -namespace true -theme default -type fpdialog
        dui page add GrindAdvisor_diagnostics -namespace true -theme default -type fpdialog
        dui page add GrindAdvisor_calculation_details -namespace true -theme default -type fpdialog
        dui page add GrindAdvisor_dose_yield -namespace true -theme default -type fpdialog
        dui page add GrindAdvisor_recal -namespace true -theme default -type fpdialog
        # v3.12.0: a retheme pass for a dark restart. v3.16.7: it reaches
        # nothing -- plugins load before `dui setup_ui` creates the page
        # items (gui.tcl) -- so every item takes its palette colour at
        # creation (v3.17.1: the History Display Options glyphs too); this
        # call stays, harmless.
        variable settings
        if {[info exists settings(theme)] && $settings(theme) eq "dark"} {
            catch { _retheme_all }
        }
        return GrindAdvisor_settings
    }

    proc save_settings {} {
        catch { plugins save_settings GrindAdvisor }
    }

    proc show_last_recommendation {} {
        variable last_recommendation
        if {$last_recommendation eq ""} { load_last_recommendation }
        # v3.26.0: the estimate's likely range on one more line (the error
        # card holds 8); with no estimate because a recalibration's size is
        # unknown, the note that says so.
        if {$last_recommendation eq ""} {
            set est {}
            catch { set est [starting_estimate] }
            if {$est ne ""} {
                present_result [dict create ok 0 error \
                    "[dict get $est label]\n\n[new_bag_note].\n\n[dict get $est reason].[_est_band_line $est]"]
            } elseif {[starting_estimate_note] ne ""} {
                present_result [dict create ok 0 error \
                    "No saved Grind Advisor recommendation yet.\n\n[starting_estimate_note]"]
            } else {
                present_result [dict create ok 0 error "No saved Grind Advisor recommendation yet."]
            }
            return
        }
        # v3.7.0: the saved recommendation is about a specific bag and
        # profile. If the user has switched since, presenting that number
        # would be actively misleading -- it is a calibration for a different
        # coffee. Say so instead of showing it.
        #
        # v3.13.0: when the loaded bag also has NO shots of its own, a
        # display-only starting estimate is shown above the new-bag note
        # (see starting_estimate). This reverses the owner decision of
        # 2026-08-15 ("reset only, never seed a guessed grind for a new
        # bag") -- reversed by the owner in the v3.13.0 pass spec. The
        # v3.7.0 reset itself stays, the estimate is never labeled
        # "Recommended", and it feeds no math. present_result never saves
        # ok-0 dicts (save_last_recommendation guards on ok), so the
        # estimate cannot overwrite the saved recommendation either.
        if {![last_recommendation_is_current]} {
            set was ""
            if {[dict exists $last_recommendation bag_label]} {
                set was [string trim [dict get $last_recommendation bag_label]]
            }
            set detail "The saved recommendation is for a different bag or profile."
            if {$was ne ""} { set detail "The saved recommendation is for $was." }
            set est {}
            catch { set est [starting_estimate] }
            if {$est ne ""} {
                present_result [dict create ok 0 error \
                    "[dict get $est label]\n\n[new_bag_note].\n\n[dict get $est reason].[_est_band_line $est]\n$detail"]
            } elseif {[starting_estimate_note] ne ""} {
                present_result [dict create ok 0 error \
                    "[new_bag_note].\n\n[starting_estimate_note]\n$detail"]
            } else {
                present_result [dict create ok 0 error \
                    "[new_bag_note].\n\n$detail"]
            }
            return
        }
        present_result $last_recommendation
    }

    # Public entry point: open the Calibration Curve directly, without going
    # through the after-shot popup first. Skins that put a Curve control on
    # their own grind tile call this (Lumen v0.17.0) rather than reaching into
    # the overlay internals.
    #
    # Same source ladder as show_last_recommendation -- in-memory rec, then the
    # saved one, then a fresh read-only analysis -- and _curve_rec fills in the
    # bag's shots from SDB either way. _last_rec_shown is seeded so the curve's
    # Back button lands on the normal popup.
    proc show_calibration_curve {} {
        variable last_recommendation
        variable _last_rec_shown
        variable popup_active

        if {![_popup_allowed]} { return }
        if {$last_recommendation eq ""} { load_last_recommendation }
        set rec $last_recommendation
        if {$rec eq "" || ![dict exists $rec ok] || ![dict get $rec ok]} {
            set rec [analyze_latest_shot]
        }
        if {![dict exists $rec ok] || ![dict get $rec ok]} {
            # Nothing to plot: show the normal error card rather than an empty
            # pair of axes.
            present_result $rec
            return
        }

        set _last_rec_shown $rec
        set popup_active 1
        if {[_show_curve_dialog $rec]} { return }
        set popup_active 0
        catch { msg "GrindAdvisor: could not open the calibration curve" }
        catch { borg toast "Grind Advisor: could not open the calibration curve" }
    }

    proc show_latest_recommendation {} {
        variable last_shown_id
        variable last_recommendation
        set rec [analyze_latest_shot]
        if {[dict exists $rec ok] && [dict get $rec ok]} {
            # Record the shown id so the next automatic trigger (e.g. a rinse
            # state change) cannot re-pop this same shot.
            if {[dict exists $rec id]} { set last_shown_id [dict get $rec id] }
            present_result $rec
            return
        }
        if {$last_recommendation eq ""} { load_last_recommendation }
        if {$last_recommendation ne ""} {
            if {[dict exists $last_recommendation id]} {
                set last_shown_id [dict get $last_recommendation id]
            }
            present_result $last_recommendation
            return
        }
        present_result $rec
    }

    proc test_latest_shot {} {
        variable last_shown_id
        set rec [analyze_latest_shot]
        if {[dict exists $rec ok] && [dict get $rec ok] && [dict exists $rec id]} {
            set last_shown_id [dict get $rec id]
        }
        present_result $rec
    }

    proc open_settings_dialog {page} {
        foreach cmd [list \
            [list dui page open_dialog $page] \
            [list dui page load $page] \
            [list dui page show $page]] {
            if {![catch { uplevel #0 $cmd }]} { return 1 }
        }
        catch { msg "GrindAdvisor: could not open settings page $page" }
        return 0
    }

    # Writable user-data root. de1app main (since e14b7d0, 2026-06-23) has
    # data_directory; older cores (stable v1.46.1, the tablet) have only homedir.
    # Both return the same folder on Android/macOS today. No catch, never throws.
    proc _data_root {} {
        if {[llength [info commands ::data_directory]]} { return [::data_directory] }
        if {[llength [info commands ::homedir]]}        { return [::homedir] }
        variable plugin_dir    ;# headless tests only: <root>/plugins/<Name>
        return [file dirname [file dirname $plugin_dir]]
    }

    # v3.30.0 (de1app PR #370 review): the saved recommendation is user data,
    # so it lives under the data root, in the folder the core keeps this
    # plugin's settings.tdb in (upstream plugins.tcl:12-13). On Android and
    # the old core that is the file v3.29.0 wrote next to plugin.tcl
    # (<homedir>/plugins/GrindAdvisor), so nothing moves.
    proc _last_recommendation_file {} {
        return [file join [_data_root] [plugin_directory] GrindAdvisor last_recommendation.tdb]
    }

    proc save_last_recommendation {rec} {
        variable last_recommendation
        if {![dict exists $rec ok] || ![dict get $rec ok]} { return }
        # v3.31.0: never written while GA is disabled (every caller is gated
        # too; this is the last line of defence).
        if {![_active]} {
            msg "GrindAdvisor: disabled, last recommendation not saved"
            return
        }
        set last_recommendation $rec
        # A new shot exists, so every cached per-bag recommendation is now
        # potentially out of date -- including the one for THIS bag, which
        # this shot has just changed. Dropping the whole cache here is the
        # single invalidation point (v3.8.0); the next lookup recomputes.
        invalidate_bag_rec_cache
        # v3.30.0: the path is resolved inside the catch, the folder is made
        # first (a split build's data root starts empty), failures are logged.
        set fn ""
        set f ""
        if {[catch {
            set fn [_last_recommendation_file]
            file mkdir [file dirname $fn]
            set f [open $fn w]
            puts $f $rec
            close $f
            set f ""
        } err]} {
            if {$f ne "" && [catch { close $f } cerr]} {
                msg -WARNING "GrindAdvisor: could not close $fn: $cerr"
            }
            msg -ERROR "GrindAdvisor: could not save last recommendation to '$fn': $err"
        }
        # v3.32.0: a save point for the profile book too (enabled only:
        # the _active guard above has already returned while disabled).
        _book_persist
    }

    proc load_last_recommendation {} {
        variable last_recommendation
        variable last_shown_id
        set fn ""
        set f ""
        if {[catch {
            set fn [_last_recommendation_file]
            set raw ""
            if {[file exists $fn]} {
                set f [open $fn r]
                set raw [string trim [read $f]]
                close $f
                set f ""
            }
            if {$raw ne "" && ![catch { dict size $raw }]} {
                set last_recommendation $raw
                # Seed dedup at startup so a restart followed by any state
                # change (e.g. a rinse) cannot re-pop an old recommendation.
                if {$last_shown_id eq "" && [dict exists $raw id]} {
                    set last_shown_id [dict get $raw id]
                }
                # v3.19.1: a rec saved before 3.19.0 has no `plain`; word it
                # once here, so a skin tile (Lumen reads plain.short) shows
                # the plain words before the next shot rewrites the file.
                if {[dict exists $raw ok] && [dict get $raw ok] eq "1" \
                        && ![dict exists $raw plain] && [dict exists $raw grind] \
                        && [dict exists $raw next] && [dict exists $raw actual] \
                        && [dict exists $raw target]} {
                    dict set last_recommendation plain [_plain_words $raw]
                }
            }
        } err]} {
            if {$f ne "" && [catch { close $f } cerr]} {
                msg -WARNING "GrindAdvisor: could not close $fn: $cerr"
            }
            msg -ERROR "GrindAdvisor: could not load last recommendation from '$fn': $err"
        }
    }

    # ==================================================================
    #  Event wiring
    # ==================================================================

    # v3.16.3: when visualizer_upload is enabled, SDB does not insert the shot
    # in its own after_flow_complete listener; it inserts on the LEAVE of the
    # upload proc (SDB.tcl: trace add execution
    # ::plugins::visualizer_upload::uploadShotData leave ...). The upload is a
    # synchronous http::geturl that services the event loop, so a slow or
    # failing upload (retries, up to ~27 s) outlasts after_flow_complete (+5 s)
    # plus popup_delay_ms: run then saw the PREVIOUS id, returned without
    # marking, and the espresso popup surfaced after the next flush / steam /
    # rinse event. Hooking the same leave re-schedules run once the row exists.
    # The handler only schedules an `after`, so it never depends on the order
    # of the two leave traces: SDB's synchronous insert is done before the
    # timer can fire.
    # v3.31.0: only while visualizer_upload is enabled (SDB inserts on this
    # leave only then, SDB.tcl main; DYE gates the same way). The proc is
    # checked first: peek sources every plugin, enabled or not.
    proc _install_upload_trace {} {
        variable upload_traced
        if {$upload_traced} { return 1 }
        set p ::plugins::visualizer_upload::uploadShotData
        if {![llength [info procs $p]]} { return 0 }
        if {[llength [info commands ::plugins::enabled]] \
                && ![string is true -strict [::plugins::enabled visualizer_upload]]} { return 0 }
        if {![_has_trace execution $p leave ::plugins::GrindAdvisor::_upload_trace] \
                && [catch { trace add execution $p leave ::plugins::GrindAdvisor::_upload_trace } err]} {
            msg -ERROR "GrindAdvisor: could not trace $p: $err"
            return 0
        }
        set upload_traced 1
        msg "GrindAdvisor: also hooked via leave trace on $p"
        return 1
    }

    proc _upload_trace {args} {
        if {![_active]} { _schedule_sync ; return }
        # "any": the popup still needs a NEW valid espresso id, exactly like the
        # event path; no new error-popup behaviour is introduced.
        _schedule_run any
    }

    # v3.31.0: the shot-complete hook is the core's event listener only. The
    # two fallbacks (a trace on ::save_this_espresso_shot, a proc neither
    # core has, and state-variable traces for cores without the event API,
    # which neither core is) are gone (owner 2026-10-21).
    proc register_shot_complete_hook {} {
        variable hooked
        _install_enabled_watch
        _install_nav_watch
        _install_upload_trace
        if {$hooked} { return }
        foreach adder {
            ::de1::event::listener::after_flow_complete_add
            ::de1::event::listener::on_major_state_change_add
        } {
            if {![llength [info commands $adder]]} { continue }
            if {[catch { $adder ::plugins::GrindAdvisor::_event_dispatch } err]} {
                msg -ERROR "GrindAdvisor: $adder failed: $err"
                continue
            }
            set hooked 1
            msg "GrindAdvisor: hooked via $adder"
            return
        }
        msg -WARNING "GrindAdvisor: no shot-complete event in this app version; use ::plugins::GrindAdvisor::test to trigger manually"
        return
    }

    proc _event_dispatch {args} {
        variable nav_watched
        # v3.31.0: the listener cannot be removed (event.tcl has no remove),
        # so while GA is disabled it does nothing; if the traces are missing
        # while GA is enabled (a re-enable the watcher missed), it re-arms.
        if {![_active]} { _schedule_sync ; return }
        if {!$nav_watched} { _schedule_sync }
        # The successful path only pops when the latest espresso shot id is
        # new, so passing "any" here is safe even for steam/water/flush
        # events (those produce no new espresso row -> no popup).
        _schedule_run any
    }

    # ------------------------------------------------------------------
    #  v3.31.0 (de1app PR #370 review): GA takes its traces off when it is
    #  disabled. The core calls nothing on disable: `plugins disable` only
    #  edits ::settings(enabled_plugins) and saves, and the plugin stays
    #  loaded until a restart (re-enable runs neither preload nor main). So
    #  GA watches that list: every write to it schedules _sync_hooks, which
    #  unhooks or re-arms. Every hook also checks _active, as a safety net.
    #  Removable: the uploadShotData and page_display_change leave traces
    #  and the ::de1(state) write trace. For the session: the event
    #  listener (does nothing while disabled) and this watcher.
    # ------------------------------------------------------------------
    variable enabled_watched 0
    variable _sync_after ""

    proc _active {} {
        if {![llength [info commands ::plugins::enabled]]} { return 1 }
        return [string is true -strict [::plugins::enabled GrindAdvisor]]
    }

    proc _has_trace {kind name op handler} {
        if {$kind eq "execution" && ![llength [info commands $name]]} { return 0 }
        return [expr {[lsearch -exact [trace info $kind $name] [list $op $handler]] >= 0}]
    }

    proc _install_enabled_watch {} {
        variable enabled_watched
        if {$enabled_watched} { return }
        set enabled_watched 1
        if {![_has_trace variable ::settings(enabled_plugins) write ::plugins::GrindAdvisor::_enabled_watch]} {
            trace add variable ::settings(enabled_plugins) write ::plugins::GrindAdvisor::_enabled_watch
        }
    }

    # Runs inside the core's plugins enable / disable: only schedules, so no
    # trace is added or removed from inside someone else's call. v3.31.1: a
    # toggle also asks the re-arm to mark the newest shot as shown.
    variable _seed_on_rearm 0
    proc _enabled_watch {args} {
        variable _seed_on_rearm
        set _seed_on_rearm 1
        _schedule_sync
    }

    proc _schedule_sync {} {
        variable _sync_after
        if {$_sync_after ne ""} { return }
        set _sync_after [after idle ::plugins::GrindAdvisor::_sync_hooks]
    }

    proc _sync_hooks {} {
        variable _sync_after
        variable nav_watched
        variable _seed_on_rearm
        set _sync_after ""
        set seed $_seed_on_rearm
        set _seed_on_rearm 0
        if {![_active]} { unhook ; return }
        if {$nav_watched} { return }
        # v3.31.1: re-enabled from Extensions. `run` returned before its
        # dedup while GA was disabled, so the newest shot (pulled while
        # disabled) is marked as shown here: the next flush / rinse / steam
        # cannot pop it. Not on the listener's safety-net re-arm: there the
        # newest shot may be the one just pulled, which must still pop.
        if {$seed} { _mark_latest_shown }
        register_shot_complete_hook
        msg "GrindAdvisor: enabled again, traces re-armed"
    }

    # The id `run` would dedup on (analyze_latest_shot, the same read-only
    # path), recorded as shown: nothing pops. Called at a toggle's re-arm
    # (3.31.1) and, at idle, after every main (3.31.2). v3.31.3 (owner
    # 2026-10-21): whenever that newest valid espresso's id differs from the
    # saved rec's (a shot pulled while GA was off, or a saved rec that a
    # Recalculate / ShotHistoryEditor refresh left on an older shot), it is
    # saved quietly, as `run` does on a settings page, so Lumen's tile shows
    # it straight away. A pending call's after id is kept in _mark_after, so
    # unhook can cancel it.
    variable _mark_after ""
    proc _mark_latest_shown {} {
        variable last_shown_id
        variable last_recommendation
        variable _mark_after
        if {$_mark_after ne ""} {
            after cancel $_mark_after
            set _mark_after ""
        }
        if {![_active]} { return }
        # Wait while an SDB sync runs: GA's Recalculate populates with
        # update_screen 1, whose `update` calls can run this timer mid-sync,
        # before the newest row is in. (SDB 1.26's own startup populate uses
        # update_screen 0 and never yields.)
        if {[_sdb_busy]} {
            set _mark_after [after 2000 ::plugins::GrindAdvisor::_mark_latest_shown]
            return
        }
        if {[catch { analyze_latest_shot } rec]} {
            msg -WARNING "GrindAdvisor: could not read the latest shot to mark it as shown: $rec"
            return
        }
        if {![dict exists $rec ok] || ![dict get $rec ok] || ![dict exists $rec id]} { return }
        set last_shown_id [dict get $rec id]
        msg "GrindAdvisor: newest shot marked as shown ($last_shown_id)"
        set saved ""
        if {[dict exists $last_recommendation id]} { set saved [dict get $last_recommendation id] }
        if {$saved ne $last_shown_id} {
            save_last_recommendation $rec
            msg "GrindAdvisor: saved the newest shot's recommendation quietly ($last_shown_id)"
        }
    }

    # Public: takes every removable GA trace off, cancels a pending popup and
    # closes GA's own read-only SDB handle. Idempotent; logs only when it
    # had something to remove. A core that ever calls an on-disable proc
    # can call this.
    proc unhook {} {
        variable upload_traced
        variable nav_watched
        variable _pending_after
        variable _mark_after
        variable _own_db
        variable _own_db_path
        set had [expr {$nav_watched || $upload_traced || $_pending_after ne ""}]
        set p ::plugins::visualizer_upload::uploadShotData
        if {[_has_trace execution $p leave ::plugins::GrindAdvisor::_upload_trace]} {
            trace remove execution $p leave ::plugins::GrindAdvisor::_upload_trace
        }
        if {[_has_trace execution ::page_display_change leave ::plugins::GrindAdvisor::_nav_page_change]} {
            trace remove execution ::page_display_change leave ::plugins::GrindAdvisor::_nav_page_change
        }
        trace remove variable ::de1(state) write ::plugins::GrindAdvisor::_nav_state_change
        set upload_traced 0
        set nav_watched 0
        if {$_pending_after ne ""} {
            after cancel $_pending_after
            set _pending_after ""
        }
        # v3.31.3: and a pending start / retry mark.
        if {$_mark_after ne ""} {
            after cancel $_mark_after
            set _mark_after ""
        }
        if {[llength [info commands $_own_db]]} {
            if {[catch { $_own_db close } err]} {
                msg -WARNING "GrindAdvisor: could not close the read-only SDB handle: $err"
            }
        }
        set _own_db_path ""
        if {$had} { msg "GrindAdvisor: disabled, traces removed" }
    }

    # Every popup GA opens by hand (Lumen's Shot analysis and Curve, the
    # settings page's buttons) asks here first: while GA is disabled it
    # opens nothing and a toast says why (owner 2026-10-21).
    proc _popup_allowed {} {
        if {[_active]} { return 1 }
        _schedule_sync
        msg "GrindAdvisor: disabled, popup not opened"
        if {[llength [info commands ::borg]]} {
            borg toast [translate "Grind Advisor is disabled (Settings > Extensions)"]
        }
        return 0
    }

    proc _schedule_run {context} {
        variable _pending_after
        if {$_pending_after ne ""} { catch { after cancel $_pending_after } }
        # v3.17.0 (F5): through _num_value -- a blank or typed "1.5s" delay
        # used to make `after` throw here, and the popup silently stopped.
        set delay [expr {int([_num_value popup_delay_ms])}]
        set _pending_after [after $delay [list ::plugins::GrindAdvisor::run $context]]
    }

    # ------------------------------------------------------------------
    #  Popup guards + navigation watch (v1.8.2)
    #
    #  The automatic popup may only open when (a) no Grind Advisor popup is
    #  already showing, (b) the machine is not running any flow, and (c) the
    #  user is not sitting on a settings page. Machine-state and page-change
    #  watchers reset the guard flag so it can never stay stuck.
    # ------------------------------------------------------------------

    proc _overlay_exists {} {
        if {[winfo exists .grindadvisor_overlay]} { return 1 }
        if {[winfo exists .grindadvisor]} { return 1 }
        set sc [_get_canvas]
        if {$sc ne ""} {
            set parent [winfo parent $sc]
            if {$parent ne "." && [winfo exists "$parent.grindadvisor_overlay"]} { return 1 }
        }
        return 0
    }

    # Re-entry guard: true only while a popup is really on screen. A set flag
    # without a live overlay self-heals to 0 so it can never block the UI.
    proc _popup_blocked {} {
        variable popup_active
        if {!$popup_active} { return 0 }
        if {[_overlay_exists]} { return 1 }
        set popup_active 0
        return 0
    }

    # True while the machine runs any flow (espresso, steam, water, rinse,
    # clean, descale) or waits for a refill (v3.16.5: the core loads its
    # tank-empty page on Refill, gui.tcl:63; the popup must not stay over
    # it). Read defensively: state may be a number that maps to a name via
    # ::de1_num_state, or already a name.
    proc _flow_active {} {
        set name ""
        catch {
            if {[info exists ::de1(state)]} {
                set s $::de1(state)
                if {[info exists ::de1_num_state($s)]} {
                    set name $::de1_num_state($s)
                } else {
                    set name $s
                }
            }
        }
        if {$name eq ""} { return 0 }
        return [regexp -nocase {espresso|steam|water|rinse|clean|descale|purge|refill} $name]
    }

    # v3.16.5: the app's tank-empty pages (core "tankempty"; Lumen also
    # declares "refill").
    proc _on_refill_page {} {
        set ctx ""
        catch { set ctx $::de1(current_context) }
        if {$ctx eq ""} { catch { set ctx [dui page current] } }
        return [expr {$ctx in {tankempty refill}}]
    }

    proc _on_settings_page {} {
        set ctx ""
        catch { set ctx $::de1(current_context) }
        if {$ctx eq ""} { catch { set ctx [dui page current] } }
        if {$ctx eq ""} { return 0 }
        return [regexp -nocase {settings|config|preference|extension|plugin|grindadvisor} $ctx]
    }

    # v3.31.0: preconditions and logged failures instead of bare catches; a
    # trace already in place is never added twice (unhook / re-arm).
    proc _install_nav_watch {} {
        variable nav_watched
        if {$nav_watched} { return }
        set nav_watched 1
        set h ::plugins::GrindAdvisor::_nav_state_change
        if {![_has_trace variable ::de1(state) write $h] \
                && [catch { trace add variable ::de1(state) write $h } err]} {
            msg -ERROR "GrindAdvisor: could not trace ::de1(state): $err"
        }
        set p ::page_display_change
        set h ::plugins::GrindAdvisor::_nav_page_change
        if {[llength [info procs $p]] && ![_has_trace execution $p leave $h] \
                && [catch { trace add execution $p leave $h } err]} {
            msg -ERROR "GrindAdvisor: could not trace $p: $err"
        }
    }

    proc _nav_state_change {args} {
        variable popup_active
        variable _pending_after
        if {![_active]} { _schedule_sync ; return }
        if {[_flow_active]} {
            # A flow just started (e.g. rinse from the GHC): drop any pending
            # auto-popup and never leave an open popup raised over the flow
            # screen.
            if {$_pending_after ne ""} {
                after cancel $_pending_after
                set _pending_after ""
            }
            if {[_overlay_exists]} { _close_dialog }
        }
        if {$popup_active && ![_overlay_exists]} { set popup_active 0 }
    }

    proc _nav_page_change {args} {
        variable popup_active
        if {![_active]} { _schedule_sync ; return }
        # v3.16.5: a popup still up when the tank-empty page loads (it
        # opened before the state trace could see Refill, or by hand) is
        # closed -- it would sit over the page and hold the grab.
        if {[_overlay_exists] && [_on_refill_page]} { _close_dialog }
        # Any page navigation resets a stuck guard flag so it can never
        # permanently block the popup or buttons.
        if {$popup_active && ![_overlay_exists]} { set popup_active 0 }
    }

    # ------------------------------------------------------------------
    #  Done/Back navigation (v1.8.8 -- root cause confirmed from de1app-core)
    #
    #  Root cause (de1app-core/dui.tcl, proc ::dui::page::load, the "Handle
    #  page stack" block around line 6462): when a "default"-type page loads
    #  (e.g. the flow-monitor screen shown while a flush/rinse/steam runs),
    #  the framework unconditionally resets page_stack to a single entry:
    #  "set page_stack [dict create $page_to_show {}]". This happens even
    #  while a fpdialog (GrindAdvisor_settings) is the current page, because
    #  the "only one dialog visible" guard a few lines above only checks
    #  page type "dialog", not "fpdialog" (dui.tcl ~line 6415). When the app
    #  re-shows GrindAdvisor_settings after the flow ends, it gets pushed
    #  onto that freshly-wiped stack, so page_stack becomes
    #  {<flow_page>: {}, GrindAdvisor_settings: <cb>}. dui::page::close_dialog
    #  (dui.tcl ~line 6780) navigates to "previous", which is defined as the
    #  second-to-last key of page_stack (dui.tcl proc ::dui::page::previous,
    #  ~line 5964) -- i.e. the flow page. That is exactly why Done lands on
    #  the flush screen: it is not a GrindAdvisor bug, it is how this DE1app
    #  build's page_stack always behaves for any fpdialog left open across a
    #  state-driven page change, and it does not self-heal.
    #
    #  Graphical_Flow_Calibrator survives the same interruption because its
    #  "GFC" page is plain (type "default", never fpdialog) and its Exit
    #  never consults page_stack/close_dialog at all: it renames the global
    #  ::page_show and captures [dui page current] into ::gfc_start_page only
    #  when the wrapped call is genuinely "page_show GFC", then Exit calls
    #  "dui page load $::gfc_start_page" directly (plugins/Graphical_Flow_
    #  Calibrator/plugin.tcl, proc exit and the "rename ::page_show" block).
    #
    #  Fix: do the same thing GFC does, adapted to fpdialog pages. Every
    #  GrindAdvisor page's show{} callback (called by dui::page::load itself,
    #  dui.tcl ~line 6704, on every single page-show, genuine or not) records
    #  its real page_to_hide as the return target -- but skips the update
    #  whenever page_to_hide looks like a machine-state flow page, so a
    #  flush/rinse/steam interruption can never overwrite the last real
    #  target. Done then uses that captured, dui-page-exists-verified target
    #  via "dui page load" (confirmed in dui.tcl: open_dialog is literally
    #  "dui page load $page {*}$args", so this is not a different mechanism
    #  from opening the dialog, just re-using it) instead of trusting
    #  page_stack's "previous". "dui page close_dialog" remains the fallback
    #  whenever nothing valid was captured, matching the reference plugins'
    #  normal-case behavior exactly.
    # ------------------------------------------------------------------
    variable _settings_return_page ""

    # Matches machine-state flow/monitor pages by name (real state names
    # confirmed in de1app-core/machine.tcl: Espresso, Steam, HotWater,
    # HotWaterRinse, SteamRinse, Descale, Clean, AirPurge, ...). Used only to
    # reject capturing a bad return target -- never to construct/guess one.
    proc _is_transient_name {name} {
        if {$name eq ""} { return 1 }
        return [regexp -nocase {espresso|steam|water|rinse|flush|clean|cleaning|descale|purge} $name]
    }

    # Called from the settings page's show{page_to_hide page_to_show}.
    # page_to_hide is the real previous page per dui::page::load -- captured
    # unconditionally except when it looks like a flow/monitor page (so a
    # flush/rinse/steam interruption's re-show can never clobber the last
    # legitimate target) or when it is one of this plugin's OWN pages
    # (v2.0.2 fix: returning from a sub-page, e.g. Advanced -> Done,
    # re-shows settings with page_to_hide = that sub-page; capturing it made
    # the next Done ping-pong back to the sub-page instead of leaving to the
    # genuine entry page captured when the user first opened the plugin).
    proc _capture_return_page {page_to_hide} {
        variable _settings_return_page
        if {$page_to_hide eq ""} { return }
        if {[string match "GrindAdvisor_*" $page_to_hide]} { return }
        if {![_is_transient_name $page_to_hide]} {
            set _settings_return_page $page_to_hide
        }
    }

    # Navigates to $target via "dui page load" (equivalent to open_dialog,
    # per dui.tcl) only if it is a real, currently-registered page; otherwise
    # falls back to "dui page close_dialog" (the reference-plugin mechanism,
    # correct whenever page_stack has not been corrupted by an interruption).
    # Errors are logged, never swallowed by a bare catch.
    proc _navigate_done {target} {
        set ok 0
        if {$target ne "" && ![_is_transient_name $target]} {
            catch { set ok [dui page exists $target] }
        }
        if {$ok} {
            if {[catch { uplevel #0 [list dui page load $target] } err]} {
                catch { msg "GrindAdvisor: ERROR navigating to $target: $err" }
                catch { dui page close_dialog }
            }
        } else {
            catch { dui page close_dialog }
        }
    }

    proc _exit_settings {} {
        variable _settings_return_page
        _navigate_done $_settings_return_page
    }

    # Advanced goes Back to the main settings page -- a real page this
    # plugin itself registers, one level up, not a guess.
    proc _exit_subpage {} {
        _navigate_done GrindAdvisor_settings
    }

    # v3.17.2 (F13): every Tools page (Dose / Yield Source, History Display
    # Options, Diagnostics, Calculation Details, Help) goes Back ONE level,
    # to Advanced, the page that opened it. Its Done used to jump to the main
    # page, two levels up in a single `dui page load`; the core removes only
    # one stacked level per load (page_stack truncation, dui.tcl ~6470), so
    # the stack kept Advanced and the tool page, and a later close_dialog
    # fell back into Advanced instead of leaving. A plain, logged load of the
    # known parent, as the core's own pages return.
    proc _back_to_advanced {} {
        if {[catch { dui page load GrindAdvisor_advanced } err]} {
            catch { msg -ERROR "GrindAdvisor: Back to Advanced failed: $err" }
            if {[catch { dui page close_dialog } err2]} {
                catch { msg -ERROR "GrindAdvisor: close_dialog fallback failed: $err2" }
            }
        }
    }

    # v3.17.4 (F22): show hooks run after idle, so one queued for a page the
    # user has already left must not repaint it. Copied verbatim from
    # MaintenanceTracker (_page_is_current, MaintenanceTracker.tcl ~2105).
    proc _page_is_current {page} {
        set cur ""
        catch { set cur [dui page current] }
        return [expr {$cur eq $page}]
    }

    # v3.17.4 (F22): a page's load hook. dui page load runs it synchronously
    # BEFORE the page appears (dui.tcl ~6448); show runs after idle, when the
    # last visit's content is already on screen. So the refresh goes here.
    # Rules (dui.tcl ~6449-6458, 6618): skip until the page is set up (a
    # late-enabled plugin loads before its setup); never let an error escape
    # (open_settings_dialog's cascade would fall back to `dui page show`,
    # which skips load, and hide the error); ALWAYS return 1 -- a refresh
    # body ending in a caught catch returns 0, and 0 cancels the open. The
    # page's items are hidden during load: no -state here (enable_or_disable
    # skips hidden items; show re-applies state).
    proc _page_load {what page script} {
        if {![dui page is_setup $page]} { return 1 }
        if {[catch { uplevel 1 $script } err]} {
            catch { msg -ERROR "GrindAdvisor: $what load refresh failed: $err" }
        }
        return 1
    }

    # v3.17.4 (F22): an SDB-backed page's text, parked before the page
    # appears (owner 2026-10-01: placeholder, then fill); its show reads SDB
    # and replaces it a moment later.
    proc _reading_placeholder {page tag} {
        catch { dui item config $page $tag -text "[translate {Reading the shot database}][_char ellipsis]" }
        catch { dui item config $page pg_ind -text "" }
        # Nothing to page through yet: both ends greyed on the first frame.
        _pager_initial $page 0 1
    }

    # ==================================================================
    #  Top-level run
    # ==================================================================

    proc run {{context any}} {
        variable last_shown_id
        variable last_error_text
        variable last_error_time
        variable _pending_after
        set _pending_after ""

        # v3.31.0: nothing while GA is disabled (no popup, no file write).
        if {![_active]} { _schedule_sync ; return }

        # Automatic-popup gates (v1.8.2). Manual buttons call present_result
        # directly and are not affected.
        if {[_popup_blocked]} { return }
        if {[_flow_active]} { return }

        # v3.32.0: the profile the shot was pulled with, for the book.
        # v3.34.0: noted before the analysis, so a copy never seen on the
        # home screen (any skin but Lumen) is already in its family when
        # its first shot is judged.
        _book_note_loaded
        set rec [analyze_latest_shot]

        if {![dict get $rec ok]} {
            set etext [dict get $rec error]
            set now [clock seconds]
            # Don't spam the same error; and only surface errors when we were
            # actually expecting a shot (an espresso just saved).
            if {$etext eq $last_error_text && ($now - $last_error_time) < 30} { return }
            set last_error_text $etext
            set last_error_time $now
            if {$context eq "espresso"} { present_result $rec }
            return
        }

        set id [dict get $rec id]
        if {$id eq $last_shown_id} { return }
        set last_shown_id $id
        if {![_setting enable_popup 1]} {
            save_last_recommendation $rec
            return
        }
        # While the user is on a settings page, record the recommendation
        # silently instead of popping over the page; the manual
        # "Show Latest Recommendation" button can display it.
        if {[_on_settings_page]} {
            save_last_recommendation $rec
            return
        }
        present_result $rec
        return
    }

    # Manual trigger for testing from the Tcl console:
    #   ::plugins::GrindAdvisor::test
    proc test {} {
        test_latest_shot
    }

    # ==================================================================
    #  Analysis  (READ-ONLY)
    # ==================================================================

    # ------------------------------------------------------------------
    #  Real-espresso-shot validation gate (v1.8.2)
    #
    #  SDB stores rinse/flush/hot-water/steam flows in the same shot table,
    #  so every consumer filters rows through this gate. Checks are
    #  defensive: each field is only tested when the schema exposes it.
    # ------------------------------------------------------------------
    variable _reject_re {\m(rinse|flush|backflush|clean|cleaning|descale|hot\s*water|water|steam|skip|dummy|calibrat\w*)\M}

    proc _text_is_nonespresso {text} {
        variable _reject_re
        set t [string tolower [string trim $text]]
        if {$t eq ""} { return 0 }
        return [regexp -nocase -- $_reject_re $t]
    }

    # Beverage-type whitelist (v3.16.4). The keyword reject above only knows
    # the names of non-espresso runs; the core's other beverage types
    # (pourover, tea, tea_portafilter, manual, ...) carry none of them, so a
    # "Pour Over 15g" or tea row with grind/dose/yield passed as espresso.
    # A SET beverage type must be espresso. A blank one is still accepted:
    # older untagged shots are real espresso (DYE keeps them the same way,
    # COALESCE(beverage_type,'')).
    proc _bev_type_is_espresso {text} {
        set t [string tolower [string trim $text]]
        if {$t eq ""} { return 1 }
        return [expr {$t eq "espresso"}]
    }

    # ------------------------------------------------------------------
    #  Deleted-shot tolerance (v2.1.1)
    #
    #  Deleting a shot (e.g. ShotHistoryEditor's soft delete) removes the
    #  history file but never touches SDB; SDB's own resync then flags the
    #  row removed=1 rather than deleting it. Two defensive layers keep
    #  such shots out of everything (popup, history, calibration,
    #  confidence): the removed flag is filtered in the SQL WHERE (see
    #  _fetch_recent), and -- for the window before any resync has run --
    #  rows whose file no longer exists in history/ or history_archive/
    #  are rejected below. If the schema has no filename column or the
    #  history folders can't be located (e.g. desktop testing), nothing
    #  is filtered.
    # ------------------------------------------------------------------
    variable _hist_probed 0
    variable _hist_dirs {}

    proc _history_dirs {} {
        variable _hist_probed
        variable _hist_dirs
        if {!$_hist_probed} {
            set _hist_probed 1
            set dirs {}
            # v3.30.0: the core's history folders live under the data root
            # (upstream SDB reads [data_directory]/history too); on Android
            # and the old core that is [homedir], as before.
            foreach sub {history history_archive} {
                set d [file join [_data_root] $sub]
                if {[file isdirectory $d]} { lappend dirs $d }
            }
            set _hist_dirs $dirs
        }
        return $_hist_dirs
    }

    proc _shot_file_exists {fn} {
        set dirs [_history_dirs]
        if {[llength $dirs] == 0} { return 1 }
        if {![string match -nocase "*.shot" $fn]} { append fn ".shot" }
        foreach d $dirs {
            if {[file exists [file join $d $fn]]} { return 1 }
        }
        return 0
    }

    proc _row_is_valid_espresso {row fields} {
        # Reject by profile title / beverage type keywords when available.
        foreach key {profile bev_type} {
            if {[dict exists $fields $key] && [_text_is_nonespresso [_dget $row $key]]} {
                return 0
            }
        }
        # ... and anything whose beverage type is set but not espresso.
        if {[dict exists $fields bev_type] && ![_bev_type_is_espresso [_dget $row bev_type]]} {
            return 0
        }
        # Reject deleted shots (see deleted-shot tolerance note above).
        if {[dict exists $fields removed]} {
            set rm [string trim [_dget $row removed]]
            if {[string is true -strict $rm]} { return 0 }
        }
        if {[dict exists $fields filename]} {
            set fn [string trim [_dget $row filename]]
            if {$fn ne "" && ![_shot_file_exists $fn]} { return 0 }
        }
        # Reject shots under 5 seconds (rinses, aborts, dummies).
        set dur [_duration_seconds [_dget $row duration]]
        if {$dur eq "" || $dur < 5.0} { return 0 }
        # Grind must be numeric; dose and target yield must be positive, but
        # only when the schema actually has those columns.
        if {[_to_float [_dget $row grind]] eq ""} { return 0 }
        if {[dict exists $fields dose]} {
            set dose [_to_float [_dget $row dose]]
            if {$dose eq "" || $dose <= 0} { return 0 }
        }
        if {[dict exists $fields set_yield]} {
            set y [_to_float [_dget $row set_yield]]
            if {$y eq "" || $y <= 0} { return 0 }
        }
        return 1
    }

    proc _filter_valid_rows {rows fields} {
        set out {}
        foreach r $rows {
            if {[_row_is_valid_espresso $r $fields]} { lappend out $r }
        }
        return $out
    }

    # ------------------------------------------------------------------
    #  Calibration Accuracy (v2.1.0) -- DISPLAY ONLY. Never feeds back
    #  into any recommendation; computed purely from rows already read.
    #
    #  Relevant shots = valid shots sharing the current shot's bag (or
    #  matching its recipe when no bag fields exist -- the same fallback
    #  order the calibration search uses), so a new bag resets the score
    #  exactly like it resets calibration.
    #    evidence    = min(relevant_count, 5) / 5
    #    consistency = 1 - avg(|shot_time - target|)/10s  (floored at 0,
    #                  over the most recent up-to-4 relevant shots)
    #    score       = round(100 * (0.4*evidence + 0.6*consistency))
    #  Fewer than 2 relevant shots -> not scored ("Not enough data").
    # ------------------------------------------------------------------
    proc _confidence_band {score} {
        variable L
        set poor 39; set fair 64; set good 84
        catch { set poor $L(conf_poor_max); set fair $L(conf_fair_max); set good $L(conf_good_max) }
        if {$score <= $poor} { return "Poor" }
        if {$score <= $fair} { return "Fair" }
        if {$score <= $good} { return "Good" }
        return "Excellent"
    }

    proc _calibration_confidence {rows} {
        set nrows [llength $rows]
        if {$nrows == 0} { return [dict create ok 0] }
        set current [_shot_from_row [lindex $rows 0]]
        if {[dict size $current] == 0} { return [dict create ok 0] }
        set target [_to_float [_setting target_time 28.0]]
        if {$target eq "" || $target <= 0} { set target 28.0 }

        set count 0
        set recent_errs {}
        # v3.33.0: a variant (another yield on the usual title) is not counted.
        set tk ""
        for {set pos 0} {$pos < $nrows} {incr pos} {
            set shot [_shot_from_row [lindex $rows $pos]]
            if {[dict size $shot] == 0} { continue }
            if {[dict exists $current bag_key]} {
                if {![_same_bag $current $shot]} { continue }
            } elseif {![_recipe_matches $current $shot]} {
                continue
            }
            if {[_variant_skip [lindex $rows $pos] $rows {} [lindex $rows 0] tk]} { continue }
            incr count
            if {[llength $recent_errs] < 4} {
                # v3.37.0: a counted 30 g shot is judged at its converted time.
                set t [dict get $shot duration]
                if {[_counts_converted [lindex $rows $pos]]} {
                    set tc [lindex [_norm_time [lindex $rows $pos]] 0]
                    if {$tc ne ""} { set t $tc }
                }
                lappend recent_errs [expr {abs($t - $target)}]
            }
        }
        if {$count < 2} { return [dict create ok 0] }

        set evidence [expr {double(min($count, 5)) / 5.0}]
        set sum 0.0
        foreach e $recent_errs { set sum [expr {$sum + $e}] }
        set avg_err [expr {$sum / double([llength $recent_errs])}]
        set consistency [expr {1.0 - $avg_err / 10.0}]
        if {$consistency < 0.0} { set consistency 0.0 }
        set score [expr {int(round(100.0 * (0.4 * $evidence + 0.6 * $consistency)))}]
        if {$score > 100} { set score 100 }
        if {$score < 0} { set score 0 }
        return [dict create ok 1 score $score band [_confidence_band $score]]
    }

    # Fresh score for the settings page (read-only SELECT, same pipeline
    # every other consumer uses).
    proc calibration_confidence {} {
        variable GA_FETCH_LIMIT
        lassign [locate_shot_source] db table fields
        if {$db eq "" || $table eq ""} { return [dict create ok 0] }
        set rows [_fetch_recent $db $table $fields $GA_FETCH_LIMIT]
        set rows [_filter_valid_rows $rows $fields]
        set conf [_calibration_confidence [dict get [_bag_on_dial $rows 0] rows]]
        # v3.24.0 (F24): the row's next step, from the same rows (display
        # only, like the score). A failure loses only the step.
        set step ""
        if {[catch { set step [_conf_step $conf $rows $fields] } err]} {
            catch { msg -ERROR "GrindAdvisor: confidence next step failed: $err" }
            set step ""
        }
        dict set conf step $step
        return $conf
    }

    # v3.24.0 (design review F24): ONE short next step under the main
    # page's Confidence row while the word is below High, built only from
    # facts GA already computes for the latest shot's bag; "" when there is
    # no grounded step. In order:
    #   out of reach  the bag's regression puts the target beyond the
    #                 grinder (_reach, the popup's dead end): more shots will
    #                 not help, so say what will -- the History card's words.
    #   few shots     fewer than GA_FIT_MIN_SHOTS eligible shots (the
    #                 forecast's n, outliers left out), the minimum Bag Stats
    #                 fits an ideal grind from ("needs 4+ shots"): say how
    #                 many more.
    # Nothing when the latest shot has no bag (no "this bag" to name), or
    # when a different bag is loaded now (the step would name the wrong one).
    proc _conf_step {conf rows fields} {
        variable GA_FIT_MIN_SHOTS
        if {[llength $rows] == 0} { return "" }
        if {[_dget $conf band] in {Good Excellent}} { return "" }
        set current [_shot_from_row [lindex $rows 0]]
        if {![dict exists $current bag_key]} { return "" }
        set ck [current_bag_key]
        if {$ck ne "" && $ck ne [dict get $current bag_key]} { return "" }
        set rec [_forecast_rec $rows $fields 0]
        if {[dict size $rec] == 0} { return "" }
        if {[_reach_out $rec]} {
            return "[_num1 [dict get $rec target]] s is out of reach by grind: change dose or yield."
        }
        set n [_dget $rec n]
        if {[string is integer -strict $n] && $n >= 1 && $n < $GA_FIT_MIN_SHOTS} {
            set more [_plural [expr {$GA_FIT_MIN_SHOTS - $n}] {more shot} {more shots}]
            return "Pull $more on this bag for a steadier fit."
        }
        return ""
    }

    # ==================================================================
    #  Dose / yield source mode (v2.3.0) -- DISPLAY ONLY.
    #
    #  Chooses which dose and yield values the plugin REPORTS (popup rows,
    #  reason line, ratio, Diagnostics) per the dose_yield_mode setting:
    #    fixed  -> always the set/target values (grinder_dose_weight,
    #              target_drink_weight).
    #    actual -> the measured values (a detected actual-dose column and
    #              drink_weight), unless a measured value is 0/empty/missing,
    #              which always fails and falls back to set (with a label).
    #    auto   -> measured values only if they pass plausibility (dose
    #              within [dose_min,dose_max]; yield ratio within
    #              [ratio_min,ratio_max]); otherwise set (with a label).
    #
    #  This never touches the grind recommendation math or calibration
    #  shot-matching -- both keep using set/target values (user decision,
    #  v2.3.0). The resolver only affects what is DISPLAYED, and always
    #  states which source was used (no silent fallback).
    # ==================================================================
    proc _setting_num {key default} {
        set v [_to_float [_setting $key $default]]
        if {$v eq ""} { return $default }
        return $v
    }

    proc _fmt_g {v} {
        if {$v eq ""} { return "n/a" }
        return "[format %.1f $v]g"
    }

    # Label for a rejected measured value: distinguishes missing from 0.
    proc _reject_lbl {act reason} {
        if {$act eq ""} { return "no actual" }
        return "actual [_fmt_g $act] $reason"
    }

    proc _resolve_dose {mode set_d act_d} {
        switch -- $mode {
            fixed {
                return [list $set_d "set [_fmt_g $set_d]"]
            }
            actual {
                if {$act_d ne "" && $act_d > 0} {
                    return [list $act_d "actual [_fmt_g $act_d]"]
                }
                return [list $set_d "set [_fmt_g $set_d] ([_reject_lbl $act_d rejected])"]
            }
            default {
                if {$act_d eq "" || $act_d <= 0} {
                    return [list $set_d "set [_fmt_g $set_d] ([_reject_lbl $act_d rejected])"]
                }
                set lo [_setting_num dose_min 12.0]
                set hi [_setting_num dose_max 22.0]
                if {$act_d < $lo || $act_d > $hi} {
                    return [list $set_d "set [_fmt_g $set_d] (actual [_fmt_g $act_d] out of range)"]
                }
                return [list $act_d "actual [_fmt_g $act_d]"]
            }
        }
    }

    # Yield resolves against the already-resolved dose (for the ratio check).
    proc _resolve_yield {mode set_y act_y dose} {
        switch -- $mode {
            fixed {
                return [list $set_y "set [_fmt_g $set_y]"]
            }
            actual {
                if {$act_y ne "" && $act_y > 0} {
                    return [list $act_y "actual [_fmt_g $act_y]"]
                }
                return [list $set_y "set [_fmt_g $set_y] ([_reject_lbl $act_y rejected])"]
            }
            default {
                if {$act_y eq "" || $act_y <= 0} {
                    return [list $set_y "set [_fmt_g $set_y] ([_reject_lbl $act_y rejected])"]
                }
                if {$dose ne "" && $dose > 0} {
                    set ratio [expr {$act_y / double($dose)}]
                    set lo [_setting_num ratio_min 1.0]
                    set hi [_setting_num ratio_max 4.0]
                    if {$ratio < $lo || $ratio > $hi} {
                        return [list $set_y "set [_fmt_g $set_y] (actual [_fmt_g $act_y] out of ratio [format %.1f $ratio])"]
                    }
                }
                return [list $act_y "actual [_fmt_g $act_y]"]
            }
        }
    }

    # Resolve effective dose/yield for a raw SDB row. Returns a dict:
    #   dose yield  -> the effective numeric values ("" if none)
    #   dose_src yield_src -> human labels ("actual 18.4g", "set 18.0g (...)")
    #   ratio -> effective yield/dose ("" if not computable)
    proc _effective_dose_yield {row} {
        set mode [_setting dose_yield_mode auto]
        set set_d [_to_float [_dget $row dose]]
        set act_d [expr {[dict exists $row actual_dose] ? [_to_float [_dget $row actual_dose]] : ""}]
        set set_y [_to_float [_dget $row set_yield]]
        set act_y [_to_float [_dget $row actual_yield]]

        lassign [_resolve_dose $mode $set_d $act_d] dose dose_src
        lassign [_resolve_yield $mode $set_y $act_y $dose] yield yield_src

        set ratio ""
        if {$dose ne "" && $dose > 0 && $yield ne ""} {
            set ratio [format %.1f [expr {$yield / double($dose)}]]
        }
        return [dict create dose $dose yield $yield \
            dose_src $dose_src yield_src $yield_src ratio $ratio]
    }

    # Suffix appended to a reason line so the source is never silent.
    proc _source_reason_suffix {dy} {
        return " (dose: [dict get $dy dose_src]; yield: [dict get $dy yield_src])"
    }

    proc analyze_latest_shot {} {
        variable GA_FETCH_LIMIT
        lassign [locate_shot_source] db table fields
        if {$db eq "" || $table eq ""} {
            return [dict create ok 0 error \
                "Couldn't find a usable shot table in SDB.\nNeed columns for grind and shot time."]
        }

        set rows [_fetch_recent $db $table $fields $GA_FETCH_LIMIT]
        if {[llength $rows] == 0} {
            return [dict create ok 0 error \
                "No saved shots found in SDB yet.\nPull a shot, then try again."]
        }

        # Only real espresso shots may drive recommendations: rinse, flush,
        # steam, hot-water and other non-espresso rows are skipped, so the
        # newest VALID espresso shot is always used.
        set rows [_filter_valid_rows $rows $fields]
        if {[llength $rows] == 0} {
            return [dict create ok 0 error \
                "No valid espresso shots found in SDB.\nRinse/flush/steam rows and shots under 5s are ignored."]
        }

        set cur   [lindex $rows 0]
        set current [_shot_from_row $cur]

        if {[dict size $current] == 0} {
            return [dict create ok 0 error \
                "Latest shot is missing a numeric grind or time value."]
        }

        # Regression Forecast recommendation (v3.0.0) for the latest shot.
        set rec [_forecast_rec $rows $fields 0]
        if {[dict size $rec] == 0} {
            return [dict create ok 0 error \
                "Latest shot is missing a numeric grind or time value."]
        }

        return [_decorate_rec $rec $rows $fields 0]
    }

    # Everything the popup and the skin show beyond the bare forecast:
    # bag shot number, channel warning, confidence, identity, dose/yield
    # source and the stable id.
    #
    # v3.8.0 lifted this out of analyze_latest_shot unchanged so
    # recommendation_for_bag can produce a rec that is decorated identically.
    # Splitting it was the alternative to duplicating it, and a second copy
    # would have drifted the moment either changed.
    #
    # `pos` is the row the recommendation is about -- 0 for the latest shot,
    # or the newest row of a chosen bag.
    proc _decorate_rec {rec rows fields pos} {
        set cur     [lindex $rows $pos]
        set current [_shot_from_row $cur]

        # Bag shot number and channel warning are display extras.
        set bag_shot [_bag_shot_count $current $rows $pos]
        if {$bag_shot ne ""} { dict set rec bag_shot $bag_shot }
        # v3.38.0: on one dial, as the forecast (the count above is the bag's).
        set rows [dict get [_bag_on_dial $rows $pos] rows]
        set channel_warning [_channel_warning $current $rows [expr {$pos + 1}]]
        if {$channel_warning ne ""} { dict set rec channel_warning $channel_warning }

        # Display-only calibration confidence (v2.1.0); attached after the
        # recommendation is fully computed so it can never influence it.
        set conf [_calibration_confidence [lrange $rows $pos end]]
        if {[dict get $conf ok]} {
            dict set rec confidence [dict get $conf score]
            dict set rec confidence_band [dict get $conf band]
        }

        dict set rec timestamp [_dget $cur timestamp]

        # v3.7.0: stamp the recommendation with WHICH bag and profile it is
        # about, so a skin can tell a live number from a stale one after the
        # user switches bags. Display/identity only -- never read back by any
        # math. bag_key comes from _shot_from_row via _forecast_rec.
        dict set rec bag_label [_bag_label $cur]
        dict set rec profile [string trim [_dget $cur profile]]
        # v3.34.0: a copy's rec names its family's base (new key).
        set fam [_family_base [dict get $rec profile]]
        if {[_book_key $fam] ne [_book_key [dict get $rec profile]]} { dict set rec family $fam }
        dict set rec segment_by_profile [_segment_by_profile]

        # Display extras (shown only when present in SDB). Dose and yield come
        # from the source-mode resolver (v2.3.0), so the popup reports the
        # chosen source; the source is also stamped onto the reason line so
        # it is never silent. This is display only -- the recommendation and
        # calibration matching above already used set/target values.
        set dy [_effective_dose_yield $cur]
        if {[dict get $dy dose] ne ""} { dict set rec dose [dict get $dy dose] }
        if {[dict get $dy yield] ne ""} { dict set rec set_yield [dict get $dy yield] }
        dict set rec dose_src [dict get $dy dose_src]
        dict set rec yield_src [dict get $dy yield_src]
        if {[dict get $dy ratio] ne ""} { dict set rec ratio [dict get $dy ratio] }
        if {[dict exists $rec reason]} {
            dict set rec reason "[dict get $rec reason][_source_reason_suffix $dy]"
        }
        set actual_yld [_to_float [_dget $cur actual_yield]]
        if {$actual_yld ne ""} { dict set rec actual_yield $actual_yld }

        # Stable id for dedup: prefer timestamp, else rowid.
        if {[dict exists $cur timestamp] && [_dget $cur timestamp] ne ""} {
            dict set rec id "ts:[_dget $cur timestamp]"
        } else {
            dict set rec id "rid:[_dget $cur __rid]"
        }
        # v3.19.0: the plain words, last, from the finished rec -- here so
        # the saved rec and every per-bag rec Lumen's tile reads carry them.
        dict set rec plain [_plain_words $rec]
        return $rec
    }

    # ------------------------------------------------------------------
    #  Recommendation math
    # ------------------------------------------------------------------
    #  Higher grind number = coarser = faster.   Lower = finer = slower.
    #  next_grind = current_grind - ((target - actual) / seconds_per_step)
    # ------------------------------------------------------------------
    proc _shot_from_row {row} {
        set grind [_to_float [_dget $row grind]]
        set dur   [_duration_seconds [_dget $row duration]]
        if {$grind eq "" || $dur eq ""} { return {} }

        set shot [dict create grind $grind duration $dur]
        set dose [_to_float [_dget $row dose]]
        if {$dose ne ""} { dict set shot dose $dose }
        set set_yld [_to_float [_dget $row set_yield]]
        if {$set_yld ne ""} { dict set shot set_yield $set_yld }

        set bag_key [_bag_key $row]
        if {$bag_key ne ""} { dict set shot bag_key $bag_key }
        return $shot
    }

    # v3.7.0: the calibration key gained the profile.
    #
    # Changing profile changes the extraction, so shots taken on a different
    # profile are not evidence about the current one -- the ladder must start
    # fresh, exactly as it does for a new bag. Owner decision, 2026-08-15.
    #
    # HONEST NOTE ON EVIDENCE, so nobody over-claims this later: replaying the
    # real engine over the tablet's history produces **7 segments either way
    # and identical ideal grinds**. This changes nothing about any shot on
    # record. The two JIVA "Origin Colombia" bags that look like a
    # profile-driven 10.2 / 12.7 split were ALREADY separate bags -- their
    # roast_date differs (one empty, one 19.09.2025). So this is a
    # forward-looking feature with zero backward validation, and equally with
    # zero regression risk. Do not cite the JIVA bags as proof it works.
    #
    # Gated by the `segment_by_profile` setting (default on) so it can be
    # turned off without a code change if fragmenting turns out to hurt.
    proc _segment_by_profile {} {
        set v [_setting segment_by_profile 1]
        if {![string is boolean -strict $v]} { return 1 }
        return [expr {$v ? 1 : 0}]
    }

    # Lowercase, trim, drop empties, join. Shared by the row-built key and the
    # live-settings key so the two can never normalize differently -- if they
    # did, the skin would see every recommendation as stale.
    proc _normalize_key_parts {vals} {
        set parts {}
        foreach v $vals {
            set v [string trim $v]
            if {$v eq ""} { continue }
            lappend parts [string tolower $v]
        }
        if {[llength $parts] == 0} { return "" }
        return [join $parts "|"]
    }

    # Builds the key from bag values + a profile title. Profile is appended
    # only when there is already bean identity: a profile on its own is not a
    # bag, and treating it as one would make every shot on a machine with no
    # bean fields look like the same "bag".
    proc _compose_bag_key {bag_values profile} {
        set vals {}
        foreach field {bean roaster origin roast_date} {
            if {[dict exists $bag_values $field]} {
                lappend vals [dict get $bag_values $field]
            }
        }
        set base [_normalize_key_parts $vals]
        if {$base eq ""} { return "" }
        if {[_segment_by_profile]} {
            # v3.34.0: the family's base title (the title itself when it
            # has no partner), so copies of a profile share its bag.
            set p [_normalize_key_parts [list [_family_base $profile]]]
            if {$p ne ""} { append base "|" $p }
        }
        return $base
    }

    # ------------------------------------------------------------------
    #  v3.32.0: the profile book (yield-variants design of 2026-12-05,
    #  step 1, item 1). Per profile title: its type, pour signature, stage
    #  lengths and stock parent, taken from the LIVE ::settings of the
    #  loaded profile only (no profile, history or shot file is read).
    #  Nothing reads it for a recommendation yet; a later pass links the
    #  titles that pour alike (ristretto and lungo copies of the usual
    #  profile) into one bag. Stored as settings(profile_book), a dict of
    #  _book_key -> entry, written only by _book_persist at GA's two save
    #  points (save_last_recommendation, refresh_from_history).
    # ------------------------------------------------------------------

    # 1 when v is a list of even length (a usable dict). Tested, never
    # caught: compiled inside a proc, Tcl 8.6's `string is list` on a
    # non-list leaves errorInfo set, so the two globals are put back
    # (Lumen's _is_dict).
    proc _book_is_dict {v} {
        set keep {}
        foreach g {errorInfo errorCode} {
            if {[info exists ::$g]} { lappend keep $g [set ::$g] }
        }
        set ok [expr {[string is list $v] && [llength $v] % 2 == 0}]
        foreach {g val} $keep { set ::$g $val }
        return $ok
    }

    # The book entry for one profile's settings (a dict of ::settings keys),
    # "" unless it is a settings_2a espresso profile (a missing
    # beverage_type counts as espresso, as the core defaults it) with a
    # title and every key the signature needs as a plain number. The
    # signature is what the pour does: preinfusion flow and stop pressure,
    # the two pressures, the flow limiter (its range only while it is on),
    # the pause, and which stages exist; every number as %.2f, so "4" and
    # "4.0" agree. Temperature is left out (Lumen's stepper changes the
    # loaded profile in place), and so are the yield, the title and the
    # notes. parent is the stock profile it was saved from
    # (read_only_backup's profile_title), "" when that is unknown.
    variable GA_BOOK_NUM {^[-+]?([0-9]+\.?[0-9]*|\.[0-9]+)$}
    proc _profile_entry {s} {
        variable GA_BOOK_NUM
        set re $GA_BOOK_NUM
        if {![_book_is_dict $s]} { return "" }
        if {![dict exists $s settings_profile_type] || [dict get $s settings_profile_type] ne "settings_2a"} {
            return ""
        }
        if {[dict exists $s beverage_type] && ![_bev_type_is_espresso [dict get $s beverage_type]]} { return "" }
        if {![dict exists $s profile_title]} { return "" }
        set title [string trim [dict get $s profile_title]]
        if {$title eq ""} { return "" }
        # Each value a plain decimal, read with `scan`: Tcl 8.6 takes a
        # leading zero ("08") for an invalid octal and format would throw.
        set num [dict create]
        foreach k {preinfusion_flow_rate preinfusion_stop_pressure espresso_pressure pressure_end
                   maximum_flow insert_preinfusion_pause preinfusion_time espresso_hold_time
                   espresso_decline_time} {
            if {![dict exists $s $k]} { return "" }
            set v [string trim [dict get $s $k]]
            if {![regexp $re $v]} { return "" }
            scan $v %f v
            dict set num $k $v
        }
        set sig {}
        foreach k {preinfusion_flow_rate preinfusion_stop_pressure espresso_pressure pressure_end maximum_flow} {
            lappend sig $k [format %.2f [dict get $num $k]]
        }
        if {[dict get $num maximum_flow] > 0} {
            if {![dict exists $s maximum_flow_range_default]} { return "" }
            set v [string trim [dict get $s maximum_flow_range_default]]
            if {![regexp $re $v]} { return "" }
            scan $v %f v
            lappend sig maximum_flow_range_default [format %.2f $v]
        }
        lappend sig insert_preinfusion_pause [expr {[dict get $num insert_preinfusion_pause] != 0}]
        set on {}
        set stages {}
        foreach k {preinfusion_time espresso_hold_time espresso_decline_time} {
            lappend on [expr {[dict get $num $k] > 0}]
            lappend stages [format %.2f [dict get $num $k]]
        }
        lappend sig stages_on $on
        set parent ""
        if {[dict exists $s read_only_backup]} {
            set b [dict get $s read_only_backup]
            if {[_book_is_dict $b] && [dict exists $b profile_title]} {
                set parent [string trim [dict get $b profile_title]]
            }
        }
        return [dict create title $title type settings_2a sig $sig stages $stages parent $parent]
    }

    # The book's key for a title: the text a bag key holds for it.
    proc _book_key {title} {
        return [_normalize_key_parts [list $title]]
    }

    # Entries noted from the loaded profile and not yet written (book key
    # -> entry); _book_persist writes and clears them.
    variable _book_pending [dict create]
    variable _book_bad_logged 0
    # The ::settings keys _profile_entry reads (copied one by one: the
    # home-screen path never copies the whole array).
    variable GA_BOOK_KEYS {profile_title settings_profile_type beverage_type preinfusion_flow_rate
        preinfusion_stop_pressure espresso_pressure pressure_end maximum_flow maximum_flow_range_default
        insert_preinfusion_pause preinfusion_time espresso_hold_time espresso_decline_time read_only_backup}

    # The stored book as a dict (book key -> entry), entries as stored (a
    # later version's extra keys included). Unset or "" reads as empty;
    # anything that is not a dict reads as empty too, logged once a session.
    proc _book {} {
        variable settings
        variable _book_bad_logged
        if {![info exists settings(profile_book)]} { return [dict create] }
        set raw $settings(profile_book)
        if {[_book_is_dict $raw]} { return $raw }
        if {!$_book_bad_logged} {
            set _book_bad_logged 1
            msg "GrindAdvisor: profile_book unreadable, ignored"
        }
        return [dict create]
    }

    # Notes the loaded profile's entry in memory when it differs from the
    # stored one, compared on this version's keys only (a later version's
    # extra keys never cause a rewrite); drops a held entry that matches
    # the book again. Never saves. Called on the home-screen path
    # (current_bag_key) and after a shot is analysed (run): it reads
    # ::settings only and opens nothing.
    proc _book_note_loaded {} {
        variable _book_pending
        variable GA_BOOK_KEYS
        set s [dict create]
        foreach k $GA_BOOK_KEYS {
            if {[info exists ::settings($k)]} { dict set s $k $::settings($k) }
        }
        set e [_profile_entry $s]
        if {$e eq ""} { return }
        set k [_book_key [dict get $e title]]
        set book [_book]
        set same 0
        if {[dict exists $book $k]} {
            set old [dict get $book $k]
            if {[_book_is_dict $old]} {
                set same 1
                dict for {f v} $e {
                    if {![dict exists $old $f] || [dict get $old $f] ne $v} {
                        set same 0
                        break
                    }
                }
            }
        }
        if {$same} {
            if {[dict exists $_book_pending $k]} { dict unset _book_pending $k }
        } else {
            dict set _book_pending $k $e
        }
        return
    }

    # Writes the held entries into settings(profile_book): only while GA is
    # enabled, with one save_settings call, and only when an entry changed
    # (the newest signature for a title replaces the stored one). Returns
    # the number of entries written. Called only at GA's two save points
    # (save_last_recommendation, refresh_from_history); never in preload.
    # While GA is disabled the held entries stay in memory.
    proc _book_persist {} {
        variable settings
        variable _book_pending
        if {![_active]} { return 0 }
        if {[dict size $_book_pending] == 0} { return 0 }
        set book [_book]
        set n 0
        dict for {k e} $_book_pending {
            if {[dict exists $book $k] && [dict get $book $k] eq $e} { continue }
            dict set book $k $e
            incr n
        }
        set _book_pending [dict create]
        if {$n > 0} {
            set settings(profile_book) $book
            save_settings
        }
        return $n
    }

    # One Diagnostics line for a book entry: "Title: 6 to 4 bar, limit 4
    # ml/s, stages 20/16/30 s, from Parent" ("no flow limit" with the
    # limiter off; no "from" without a parent). An entry this version
    # cannot read (another type, a later version's shape) says so. The line
    # stays inside GA_BOOK_LINE_MAX characters, the Diagnostics page's wrap
    # width: a long title is cut ("~"), then the parent, which is dropped
    # when too little room is left for it.
    variable GA_BOOK_LINE_MAX 115
    proc _book_line {key e} {
        variable GA_BOOK_NUM
        variable GA_BOOK_LINE_MAX
        set title $key
        set parent ""
        set what "recorded by a newer version"
        if {[_book_is_dict $e]} {
            if {[dict exists $e title]} { set title [dict get $e title] }
            set f [dict create]
            if {[dict exists $e type] && [dict get $e type] eq "settings_2a"
                && [dict exists $e sig] && [dict exists $e stages] && [dict exists $e parent]
                && [_book_is_dict [dict get $e sig]]
                && [regexp {^(\S+) (\S+) (\S+)$} [dict get $e stages] -> s1 s2 s3]} {
                set sig [dict get $e sig]
                foreach k {espresso_pressure pressure_end maximum_flow} {
                    if {[dict exists $sig $k]} { dict set f $k [dict get $sig $k] }
                }
                dict set f s1 $s1
                dict set f s2 $s2
                dict set f s3 $s3
            }
            # A hand-edited value may carry a leading zero: read with scan.
            set ok [expr {[dict size $f] == 6}]
            set g [dict create]
            dict for {k v} $f {
                if {![regexp $GA_BOOK_NUM $v]} {
                    set ok 0
                    break
                }
                scan $v %f n
                dict set g $k $n
            }
            if {$ok} {
                set what "[_fmt_num [dict get $g espresso_pressure]] to [_fmt_num [dict get $g pressure_end]] bar"
                if {[dict get $g maximum_flow] > 0} {
                    append what ", limit [_fmt_num [dict get $g maximum_flow]] ml/s"
                } else {
                    append what ", no flow limit"
                }
                append what ", stages [_fmt_num [dict get $g s1]]/[_fmt_num [dict get $g s2]]/[_fmt_num [dict get $g s3]] s"
                set parent [dict get $e parent]
            }
        }
        set room [expr {$GA_BOOK_LINE_MAX - [string length ": $what"]}]
        if {[string length $title] > $room} {
            set title "[string range $title 0 [expr {$room - 2}]]~"
        }
        set line "$title: $what"
        if {$parent ne ""} {
            set room [expr {$GA_BOOK_LINE_MAX - [string length "$line, from "]}]
            if {$room >= 8} {
                if {[string length $parent] > $room} {
                    set parent "[string range $parent 0 [expr {$room - 2}]]~"
                }
                append line ", from $parent"
            }
        }
        return $line
    }

    # ------------------------------------------------------------------
    #  v3.34.0: profile families (yield-variants design 5.1 and 9 Q1,
    #  step 1, item 3). Copies of a profile that pour alike (the owner's
    #  G&S R1.6 and G&S R1, saved from Gentle and sweet with another yield
    #  and shorter stages) are one family: their bag key holds the
    #  family's base title, so they share the bag, its grind and its
    #  usual yield. Two book entries link when both are settings_2a with
    #  equal signatures, and either their stage lengths are equal, or they
    #  share a stock parent and their goal-pressure curves over the first
    #  GA_FAMILY_HORIZON_S seconds differ by at most GA_FAMILY_PT_TOL of
    #  the reference's area. The base is the member named like the parent,
    #  else the first by title (never read from SDB: the base is on the
    #  home-screen key path). A title with no partner keeps its own
    #  key, exactly as before; with segment_by_profile off families are
    #  not used. Entries come from the stored book plus the held note of
    #  the loaded title (_book_view); no profile file is read.
    # ------------------------------------------------------------------
    variable GA_FAMILY_PT_TOL 0.05
    variable GA_FAMILY_HORIZON_S 30
    variable GA_PI_MODEL_S 4.5

    # Book key -> {base_title member_keys} ({} = no partner), valid while
    # the merged view is the one _family_sync last saw; dropped by
    # invalidate_bag_rec_cache too.
    variable _fam_memo [dict create]
    # Title as given -> its base title, dropped with _fam_memo.
    variable _fam_tmemo [dict create]
    variable _fam_raw ""
    variable _fam_pe ""

    # The goal pressure (bar) at 0.5 s steps over 0..GA_FAMILY_HORIZON_S
    # for a book entry: a linear ramp from 0 to the preinfusion stop
    # pressure over GA_PI_MODEL_S (the measured preinfusion; the stage's
    # own length only caps it), the espresso pressure for the hold, a
    # linear decline to the end pressure, then the end pressure. {} when
    # the entry's numbers cannot be read.
    proc _goal_pressure_curve {e} {
        variable GA_FAMILY_HORIZON_S
        variable GA_PI_MODEL_S
        variable GA_BOOK_NUM
        if {![_book_is_dict $e] || ![dict exists $e sig] || ![dict exists $e stages]} { return {} }
        set sig [dict get $e sig]
        if {![_book_is_dict $sig]} { return {} }
        set v {}
        foreach k {preinfusion_stop_pressure espresso_pressure pressure_end} {
            if {![dict exists $sig $k] || ![regexp $GA_BOOK_NUM [dict get $sig $k]]} { return {} }
            scan [dict get $sig $k] %f n
            lappend v $n
        }
        set st [dict get $e stages]
        if {![regexp {^(\S+) (\S+) (\S+)$} $st]} { return {} }
        foreach n $st {
            if {![regexp $GA_BOOK_NUM $n]} { return {} }
            scan $n %f n
            lappend v $n
        }
        lassign $v p_pi p_es p_end s_pi s_hold s_dec
        set ramp [expr {min($GA_PI_MODEL_S, max($s_pi, 0.0))}]
        set hold [expr {max($s_hold, 0.0)}]
        set dec [expr {max($s_dec, 0.0)}]
        set out {}
        set n [expr {int(round($GA_FAMILY_HORIZON_S * 2))}]
        for {set k 0} {$k <= $n} {incr k} {
            set t [expr {$k * 0.5}]
            if {$ramp > 0 && $t <= $ramp} {
                lappend out [expr {$p_pi * $t / $ramp}]
            } elseif {$t <= $ramp + $hold} {
                lappend out $p_es
            } elseif {$t <= $ramp + $hold + $dec} {
                lappend out [expr {$p_es + ($p_end - $p_es) * ($t - $ramp - $hold) / $dec}]
            } else {
                lappend out $p_end
            }
        }
        return $out
    }

    # 1 when book entries a and b pour alike (see the block comment). For
    # stages that differ, the reference is the entry named like the shared
    # parent, else the one whose title sorts first.
    proc _same_family {a b} {
        variable GA_FAMILY_PT_TOL
        foreach e [list $a $b] {
            if {![_book_is_dict $e]} { return 0 }
            foreach f {title type sig stages parent} {
                if {![dict exists $e $f]} { return 0 }
            }
            if {[dict get $e type] ne "settings_2a"} { return 0 }
        }
        if {[dict get $a sig] ne [dict get $b sig]} { return 0 }
        set ca [_goal_pressure_curve $a]
        set cb [_goal_pressure_curve $b]
        if {[llength $ca] == 0 || [llength $cb] == 0} { return 0 }
        if {[dict get $a stages] eq [dict get $b stages]} { return 1 }
        set p [_book_key [dict get $a parent]]
        if {$p eq "" || $p ne [_book_key [dict get $b parent]]} { return 0 }
        set ref $ca
        if {[_book_key [dict get $a title]] ne $p
            && ([_book_key [dict get $b title]] eq $p
                || [string compare [dict get $b title] [dict get $a title]] < 0)} {
            set ref $cb
        }
        set d 0.0
        set s 0.0
        foreach x $ca y $cb r $ref {
            set d [expr {$d + abs($x - $y)}]
            set s [expr {$s + $r}]
        }
        if {$s <= 0} { return 0 }
        return [expr {$d / $s <= $GA_FAMILY_PT_TOL + 1e-9}]
    }

    # The book as the family code sees it (book key -> entry): the stored
    # settings_2a entries plus the held note of the loaded title only.
    proc _book_view {} {
        variable _book_pending
        set view [dict create]
        dict for {k e} [_book] {
            if {[_book_is_dict $e] && [dict exists $e type] && [dict get $e type] eq "settings_2a"} {
                dict set view $k $e
            }
        }
        set lk [_book_key [_current_profile]]
        if {$lk ne "" && [dict exists $_book_pending $lk]} {
            dict set view $lk [dict get $_book_pending $lk]
        }
        return $view
    }

    # Drops the family memo and the usual-yield table when the merged view
    # changed (the stored book, or the loaded title's held note) since the
    # last call. Two compares; opens nothing.
    proc _family_sync {} {
        variable settings
        variable _book_pending
        variable _fam_memo
        variable _fam_raw
        variable _fam_pe
        variable _usual_ready
        variable _usual_fetched
        variable _fam_tmemo
        set raw ""
        if {[info exists settings(profile_book)]} { set raw $settings(profile_book) }
        set pe ""
        if {[dict size $_book_pending] > 0} {
            set lk [_book_key [_current_profile]]
            if {$lk ne "" && [dict exists $_book_pending $lk]} { set pe [dict get $_book_pending $lk] }
        }
        if {$raw eq $_fam_raw && $pe eq $_fam_pe} { return }
        set _fam_raw $raw
        set _fam_pe $pe
        set _fam_memo [dict create]
        set _fam_tmemo [dict create]
        set _usual_ready 0
        set _usual_fetched 0
    }

    # {base_title member_keys} for book key k, or {} when k has no partner
    # (or no settings_2a entry). Members: the entries of k's signature
    # linked to k by _same_family, directly or through another member.
    # The base: the member named like a member's parent, else the first by
    # title. Memoized for every member; reads no SDB and opens nothing.
    proc _family_of {k} {
        variable _fam_memo
        if {[dict exists $_fam_memo $k]} { return [dict get $_fam_memo $k] }
        set view [_book_view]
        if {![dict exists $view $k] || ![dict exists [dict get $view $k] sig]} {
            dict set _fam_memo $k {}
            return {}
        }
        set sig [dict get $view $k sig]
        set rest {}
        dict for {k2 e2} $view {
            if {$k2 ne $k && [dict exists $e2 sig] && [dict get $e2 sig] eq $sig} { lappend rest $k2 }
        }
        set members [list $k]
        set queue [list $k]
        while {[llength $queue] > 0 && [llength $rest] > 0} {
            set q [lindex $queue 0]
            set queue [lrange $queue 1 end]
            set left {}
            foreach c $rest {
                if {[_same_family [dict get $view $q] [dict get $view $c]]} {
                    lappend members $c
                    lappend queue $c
                } else {
                    lappend left $c
                }
            }
            set rest $left
        }
        if {[llength $members] < 2} {
            dict set _fam_memo $k {}
            return {}
        }
        set parents {}
        foreach m $members {
            set p [_book_key [dict get $view $m parent]]
            if {$p ne ""} { lappend parents $p }
        }
        set pool {}
        foreach m $members {
            if {$m in $parents} { lappend pool $m }
        }
        if {[llength $pool] == 0} { set pool $members }
        # Final review: the first by title, not the most-pulled, so the key
        # path never reads SDB and a family's key never moves with shots
        # (the bag's name, _family_title, still follows the most-pulled).
        set byt {}
        foreach m $pool { lappend byt [list [dict get $view $m title] $m] }
        set best [lindex [lsort -index 0 $byt] 0 1]
        set f [list [dict get $view $best title] $members]
        foreach m $members { dict set _fam_memo $m $f }
        return $f
    }

    # The base title of a profile title's family, or the title itself when
    # it has no partner, no settings_2a book entry, or segment_by_profile
    # is off (families unused).
    proc _family_base {title} {
        variable _fam_tmemo
        variable _fam_memo
        _family_sync
        if {![_segment_by_profile]} { return $title }
        if {[dict exists $_fam_tmemo $title]} { return [dict get $_fam_tmemo $title] }
        set k [_book_key $title]
        if {$k eq ""} { return $title }
        set f [_family_of $k]
        set b $title
        if {[llength $f] > 0} { set b [lindex $f 0] }
        dict set _fam_tmemo $title $b
        return $b
    }

    # The book key of a title's family base: the text its bag key holds.
    proc _family_key {title} {
        return [_book_key [_family_base $title]]
    }

    # The title a family's bag is named by (Bag stats, History, the rec's
    # bag_label): its most-pulled member in the usual-yield window, the
    # base on a tie or without rows; the title itself without a family.
    proc _family_title {title} {
        variable _usual_rows
        set base [_family_base $title]
        if {![_segment_by_profile]} { return $title }
        set f [_family_of [_book_key $title]]
        if {[llength $f] == 0} { return $title }
        if {![_usual_fetch]} { return $base }
        set view [_book_view]
        set bn 0
        set bk [_book_key $base]
        if {[dict exists $_usual_rows $bk]} { set bn [dict get $_usual_rows $bk] }
        set best $base
        set byt {}
        foreach m [lindex $f 1] {
            if {[dict exists $view $m]} { lappend byt [list [dict get $view $m title] $m] }
        }
        foreach tm [lsort -index 0 $byt] {
            set c 0
            if {[dict exists $_usual_rows [lindex $tm 1]]} { set c [dict get $_usual_rows [lindex $tm 1]] }
            if {$c > $bn} {
                set bn $c
                set best [lindex $tm 0]
            }
        }
        return $best
    }

    # ------------------------------------------------------------------
    #  v3.33.0: same title, other yield (yield-variants design 5.2-5.3,
    #  step 1, item 2). The machine never sees the yield: the app stops
    #  the shot at the set weight, so a ristretto is the same pour stopped
    #  earlier. On 253 of the owner's 38 g pours a pour that reaches 38 g
    #  at T stops at about T x (Y + 28) / 66 for set yield Y, so a cup
    #  with set yield Y is expected at target x (Y + GA_YIELD_OFFSET_G) /
    #  (usual + GA_YIELD_OFFSET_G). The usual yield of a profile title is
    #  its most-pulled whole-gram set yield in the newest GA_FETCH_LIMIT
    #  valid rows, with at least GA_USUAL_MIN_SHOTS shots and
    #  GA_USUAL_MIN_RATIO times the runner-up; a shot more than
    #  GA_YIELD_SAME_G from it is a variant. Variants never move a bag's
    #  grind (skipped beside the outlier test). Only for titles the
    #  profile book records as settings_2a; anything else behaves as
    #  before. v3.35.1: on every bag (the takeover rule is gone, see
    #  _variant_skip).
    # ------------------------------------------------------------------
    variable GA_YIELD_OFFSET_G 28
    variable GA_YIELD_MIN_G 15
    variable GA_YIELD_MAX_G 60
    variable GA_YIELD_SAME_G 1.0
    variable GA_USUAL_MIN_SHOTS 4
    variable GA_USUAL_MIN_RATIO 2

    # Book key -> usual yield (a whole number of grams as a double), for
    # every settings_2a title of the window that has one; built by one
    # read and dropped with the bag cache (invalidate_bag_rec_cache).
    variable _usual_cache [dict create]
    variable _usual_ready 0
    # v3.34.0: the window's counts per book key, read once for the usual
    # yields and the family bases: valid rows, and rows per whole gram.
    variable _usual_rows [dict create]
    variable _usual_grams [dict create]
    variable _usual_fetched 0
    # v3.37.0: the window's set doses per book key and whole gram of yield
    # ("key\ngram" -> doses), and the family's usual dose (_usual_dose).
    variable _usual_doses [dict create]
    variable _usual_dcache [dict create]

    # ------------------------------------------------------------------
    #  v3.37.0: 30 g shots count (yield-variants design 5.4 step 2, for
    #  30 g only; owner 2026-12-20 "Yes, count 30 g now"). A variant whose
    #  set yield is within GA_COUNT_BAND_G of GA_COUNT_YIELD_G and whose
    #  dose is within GA_COUNT_DOSE_G of its family's usual dose (Q3) is a
    #  counted shot: _norm_time converts its time to the usual yield,
    #  t x (usual + GA_YIELD_OFFSET_G) / (set + GA_YIELD_OFFSET_G), after
    #  the weighing correction, and it is no longer a variant (_is_variant),
    #  so it feeds the fit, the ladder, n, confidence and Bag stats like any
    #  shot. 17 real 30 g shots back it; replaying 253 of the owner's 38 g
    #  pours as 30 g stops puts the conversion within about 0.7 s. 1:1s
    #  (20 g) and lungos stay behind the real-shot gate of design 5.4.
    # ------------------------------------------------------------------
    variable GA_COUNT_YIELD_G 30.0
    variable GA_COUNT_BAND_G 2.0
    variable GA_COUNT_DOSE_G 1.0

    # Reads the newest GA_FETCH_LIMIT valid rows once and counts them per
    # settings_2a title of the merged view (_book_view). With no such
    # title SDB is not read. 0 when there is no source (nothing is kept,
    # the next call tries again), else 1.
    proc _usual_fetch {} {
        variable _usual_rows
        variable _usual_grams
        variable _usual_doses
        variable _usual_fetched
        variable GA_FETCH_LIMIT
        if {$_usual_fetched} { return 1 }
        set view [_book_view]
        if {[dict size $view] == 0} {
            set _usual_rows [dict create]
            set _usual_grams [dict create]
            set _usual_doses [dict create]
            set _usual_fetched 1
            return 1
        }
        lassign [locate_shot_source] db table fields
        if {$db eq "" || $table eq ""} { return 0 }
        set rows [_filter_valid_rows [_fetch_recent $db $table $fields $GA_FETCH_LIMIT] $fields]
        set nr [dict create]
        set counts [dict create]
        set doses [dict create]
        foreach r $rows {
            set k [_book_key [_dget $r profile]]
            if {![dict exists $view $k]} { continue }
            dict incr nr $k
            set y [_to_float [_dget $r set_yield]]
            if {$y eq "" || $y <= 0} { continue }
            set g [expr {int(round($y))}]
            set c 0
            if {[dict exists $counts $k $g]} { set c [dict get $counts $k $g] }
            dict set counts $k $g [incr c]
            # v3.37.0: the set doses per whole gram of yield (_usual_dose).
            set d [_to_float [_dget $r dose]]
            if {$d ne "" && $d > 0} { dict lappend doses "$k\n$g" $d }
        }
        set _usual_rows $nr
        set _usual_grams $counts
        set _usual_doses $doses
        set _usual_fetched 1
        return 1
    }

    # v3.34.0: per family. The window's per-title counts (_usual_fetch:
    # settings_2a titles of the merged view only; with none SDB is not
    # read) add up under each title's family key.
    proc _usual_build {} {
        variable _usual_cache
        variable _usual_ready
        variable _usual_grams
        variable _usual_doses
        variable _usual_dcache
        variable GA_USUAL_MIN_SHOTS
        variable GA_USUAL_MIN_RATIO
        _family_sync
        # No source: nothing is cached, the next lookup tries again.
        if {![_usual_fetch]} { return }
        set counts [dict create]
        dict for {tk byg} $_usual_grams {
            set k [_family_key $tk]
            dict for {g c} $byg {
                if {[dict exists $counts $k $g]} { incr c [dict get $counts $k $g] }
                dict set counts $k $g $c
            }
        }
        set out [dict create]
        dict for {k byg} $counts {
            set best ""
            set bn 0
            set second 0
            dict for {g c} $byg {
                if {$c > $bn} {
                    set second $bn
                    set bn $c
                    set best $g
                } elseif {$c > $second} {
                    set second $c
                }
            }
            if {$bn >= $GA_USUAL_MIN_SHOTS && $bn >= $GA_USUAL_MIN_RATIO * $second} {
                dict set out $k [expr {double($best)}]
            }
        }
        # v3.37.0: a family's usual dose is the median set dose of its
        # rows at the usual yield, in the same window.
        set dout [dict create]
        set dall [dict create]
        dict for {kg ds} $_usual_doses {
            lassign [split $kg "\n"] tk g
            set k [_family_key $tk]
            if {![dict exists $out $k] || $g != int([dict get $out $k])} { continue }
            dict lappend dall $k {*}$ds
        }
        dict for {k ds} $dall { dict set dout $k [_median $ds] }
        set _usual_cache $out
        set _usual_dcache $dout
        set _usual_ready 1
    }

    # v3.37.0: the usual set dose of a profile title's family (grams), or
    # "" (no usual yield, or no dose recorded at it).
    proc _usual_dose {title} {
        variable _usual_dcache
        variable _usual_ready
        set k [_family_key $title]
        if {$k eq ""} { return "" }
        if {!$_usual_ready} { _usual_build }
        if {[dict exists $_usual_dcache $k]} { return [dict get $_usual_dcache $k] }
        return ""
    }

    # The usual set yield of a profile title's family (grams, e.g. 38.0),
    # or "" (v3.34.0: one value for every member of a family).
    proc _usual_yield {title} {
        variable _usual_cache
        variable _usual_ready
        set k [_family_key $title]
        if {$k eq ""} { return "" }
        if {!$_usual_ready} { _usual_build }
        if {[dict exists $_usual_cache $k]} { return [dict get $_usual_cache $k] }
        return ""
    }

    # Seconds a cup with set yield y is expected at, given the usual yield
    # u (the target is u's time); "" outside GA_YIELD_MIN_G..GA_YIELD_MAX_G.
    proc _cup_expect {y u} {
        variable GA_YIELD_OFFSET_G
        variable GA_YIELD_MIN_G
        variable GA_YIELD_MAX_G
        set y [_to_float $y]
        set u [_to_float $u]
        if {$y eq "" || $u eq "" || $u <= 0} { return "" }
        if {$y < $GA_YIELD_MIN_G || $y > $GA_YIELD_MAX_G} { return "" }
        return [expr {[_forecast_target] * ($y + $GA_YIELD_OFFSET_G) / double($u + $GA_YIELD_OFFSET_G)}]
    }

    # ------------------------------------------------------------------
    #  v3.35.0: say it before the shot (yield-variants design 5.5 and 9
    #  Q2, step 1 item 4). The loaded profile's live set yield (Lumen's
    #  stepper and the saved copies both write final_desired_shot_weight,
    #  design 6 I1) against its family's usual yield. Computed per call on
    #  a copy of the rec: never saved, never in the bag cache.
    # ------------------------------------------------------------------

    # The loaded cup: {yield Y expect E usual U} when a settings_2a
    # espresso profile is loaded whose family has a usual yield U and its
    # set yield Y is more than GA_YIELD_SAME_G from it (E = _cup_expect,
    # "" outside GA_YIELD_MIN_G..GA_YIELD_MAX_G); else "". Reads ::settings;
    # the usual yield costs one SDB window read per cache drop (none with
    # an empty book; again on a profile switch while a copy's note is not
    # in the book yet). With no shot source the table cannot be built and
    # nothing is kept, so a failed build is retried only every
    # GA_LOADED_RETRY_S (final review: not on every 200 ms tick).
    variable GA_LOADED_RETRY_S 30
    variable _lc_retry_at 0
    proc _loaded_cup {} {
        variable GA_YIELD_SAME_G
        variable GA_LOADED_RETRY_S
        variable _lc_retry_at
        variable _usual_ready
        if {![info exists ::settings(settings_profile_type)] \
                || $::settings(settings_profile_type) ne "settings_2a"} { return "" }
        if {[info exists ::settings(beverage_type)] && ![_bev_type_is_espresso $::settings(beverage_type)]} {
            return ""
        }
        if {![info exists ::settings(final_desired_shot_weight)]} { return "" }
        set y [_to_float $::settings(final_desired_shot_weight)]
        if {$y eq "" || $y <= 0} { return "" }
        set title [string trim [_current_profile]]
        if {$title eq ""} { return "" }
        _family_sync
        if {!$_usual_ready && [clock seconds] < $_lc_retry_at} { return "" }
        set u [_usual_yield $title]
        if {!$_usual_ready} {
            set _lc_retry_at [expr {[clock seconds] + $GA_LOADED_RETRY_S}]
            return ""
        }
        if {$u eq ""} { return "" }
        if {abs($y - $u) <= $GA_YIELD_SAME_G + 1e-9} { return "" }
        return [dict create yield $y expect [_cup_expect $y $u] usual $u]
    }

    # A copy of a bag's rec for the tile when a cup is loaded: plain.short
    # names the loaded cup's expected time ("20 g out loaded: expect about
    # 20 s"; outside 15-60 g "65 g out loaded: 28 s is for 38 g out") and
    # the new key loaded_cup holds _loaded_cup's dict. Every other key,
    # the move included, is the bag's. Any other rec comes back as it is,
    # and so does one whose line already says more (final review, as in
    # _plain_words): a choke leads, and a rec about this very cup (the 1:1
    # just pulled, still loaded) keeps "20 g out, expect about 20 s: not
    # counted".
    proc _loaded_cup_rec {rec} {
        variable GA_YIELD_SAME_G
        if {![dict exists $rec ok] || ![string is true -strict [dict get $rec ok]]} { return $rec }
        if {[_choke_line $rec] ne ""} { return $rec }
        set lc [_loaded_cup]
        if {$lc eq ""} { return $rec }
        # v3.37.0: a counted 30 g rec (_counted_how) is about its cup too.
        if {([_is_cup_rec $rec] || [_counted_how $rec] ne "") \
                && abs([dict get $rec cup_yield] - [dict get $lc yield]) <= $GA_YIELD_SAME_G + 1e-9} {
            return $rec
        }
        set y [_num1 [dict get $lc yield]]
        set e [dict get $lc expect]
        if {$e eq ""} {
            set line "$y g out loaded: [_num1 [_forecast_target]] s is for [_num1 [dict get $lc usual]] g out"
        } else {
            set line "$y g out loaded: expect about [expr {int(round($e))}] s"
        }
        dict set rec loaded_cup $lc
        dict set rec plain short $line
        return $rec
    }

    # The main page's caption under the target stepper: which yield the
    # target time is for ("28 s is for 38 g out, your usual"), and the
    # loaded cup when there is one (". Loaded: 20 g out, about 20 s"; no
    # time outside 15-60 g). "" without a loaded settings_2a espresso
    # profile or a usual yield. may_read 0 (the page's load): only from the
    # cached usual-yield table, "" when it is not built yet (show fills it).
    # It notes the loaded profile first (memory only, as current_bag_key
    # does on Lumen's tick), so on any skin a copy not yet in the book is
    # named with its family's usual yield (final review).
    proc _target_note {{may_read 1}} {
        variable _usual_ready
        _book_note_loaded
        if {![info exists ::settings(settings_profile_type)] \
                || $::settings(settings_profile_type) ne "settings_2a"} { return "" }
        if {[info exists ::settings(beverage_type)] && ![_bev_type_is_espresso $::settings(beverage_type)]} {
            return ""
        }
        set title [string trim [_current_profile]]
        if {$title eq ""} { return "" }
        if {!$may_read} {
            _family_sync
            if {!$_usual_ready} { return "" }
        }
        set u [_usual_yield $title]
        if {$u eq ""} { return "" }
        set t "[_num1 [_forecast_target]] s is for [_num1 $u] g out, your usual"
        set lc [_loaded_cup]
        if {$lc eq ""} { return $t }
        append t ". Loaded: [_num1 [dict get $lc yield]] g out"
        set e [dict get $lc expect]
        if {$e ne ""} { append t ", about [expr {int(round($e))}] s" }
        return $t
    }

    # 1 when the row's title has a usual yield and the row's set yield is
    # more than GA_YIELD_SAME_G from it; 0 without a set yield. (v3.37.0:
    # this was _is_variant; a counted 30 g shot is off-yield, not a variant.)
    proc _is_off_yield {row} {
        variable GA_YIELD_SAME_G
        set y [_to_float [_dget $row set_yield]]
        if {$y eq "" || $y <= 0} { return 0 }
        set u [_usual_yield [_dget $row profile]]
        if {$u eq ""} { return 0 }
        return [expr {abs($y - $u) > $GA_YIELD_SAME_G + 1e-9}]
    }

    # v3.37.0: 1 when an off-yield row counts, converted (_norm_time): its
    # set yield within GA_COUNT_BAND_G of GA_COUNT_YIELD_G and its set
    # dose within GA_COUNT_DOSE_G of the family's usual dose (design Q3).
    proc _counts_converted {row} {
        variable GA_COUNT_YIELD_G
        variable GA_COUNT_BAND_G
        variable GA_COUNT_DOSE_G
        if {![_is_off_yield $row]} { return 0 }
        set y [_to_float [_dget $row set_yield]]
        if {abs($y - $GA_COUNT_YIELD_G) > $GA_COUNT_BAND_G + 1e-9} { return 0 }
        set d [_to_float [_dget $row dose]]
        set ud [_usual_dose [_dget $row profile]]
        if {$d eq "" || $ud eq ""} { return 0 }
        return [expr {abs($d - $ud) <= $GA_COUNT_DOSE_G + 1e-9}]
    }

    # 1 when the row is pulled at another yield than its family's usual and
    # does not count (a 1:1, a lungo; v3.37.0: 30 g shots count).
    proc _is_variant {row} {
        if {![_is_off_yield $row]} { return 0 }
        return [expr {![_counts_converted $row]}]
    }

    # The one test every fit and count site makes beside _is_outlier: 1
    # when row r is a variant. v3.35.1 (owner 2026-12-20): the takeover
    # rule (a bag pulled mostly at one other yield was judged as before)
    # is gone. Once 3.34.0 put the owner's G&S R1.6 / G&S R1 copies on
    # Gentle and sweet's bag it fired on the Supernatural bag (2 x 38 g,
    # then 3 x 30 g) and read its 30 g shots against 28 s: "on target,
    # finer by 0.3" for a shot expected at about 25 s. In step 1 a variant
    # never moves the grind on any bag; judging a bag on another yield
    # needs step 2's conversion. The arguments are kept so the six callers
    # stay as they are (their `tk` memo is now unused).
    proc _variant_skip {r rows fields cur tkv} {
        return [_is_variant $r]
    }

    proc _bag_key {row} {
        if {![dict exists $row bag_values]} { return "" }
        return [_compose_bag_key [dict get $row bag_values] [_dget $row profile]]
    }

    proc _same_bag {current shot} {
        if {![dict exists $current bag_key] || ![dict exists $shot bag_key]} {
            return 0
        }
        return [expr {[dict get $current bag_key] eq [dict get $shot bag_key]}]
    }

    # Human-readable bag name for a row: bean, then roaster. The profile is
    # appended when it is part of the key, otherwise two segments of the same
    # bean render as identical-looking duplicates in Bag Stats.
    proc _bag_label {row} {
        set bv {}
        if {[dict exists $row bag_values]} { set bv [dict get $row bag_values] }
        set parts {}
        foreach f {bean roaster} {
            set v [string trim [_dget $bv $f]]
            if {$v ne ""} { lappend parts $v }
        }
        # v3.23.0: the middle dot from a code point (ASCII source).
        # v3.24.0 (F23): one separator between all three facts -- bean,
        # roaster, profile; the profile was set off with an em dash.
        set label [join $parts " [_char middot] "]
        if {[_segment_by_profile]} {
            # v3.34.0: a family's bag is named by its most-pulled title.
            set p [string trim [_family_title [string trim [_dget $row profile]]]]
            if {$p ne ""} {
                if {$label eq ""} { return $p }
                append label " [_char middot] $p"
            }
        }
        return $label
    }

    # ==================================================================
    #  Public API for skins (v3.7.0)
    #
    #  Lumen's grind tile reads ::plugins::GrindAdvisor::last_recommendation
    #  directly. Before 3.7.0 the rec carried no bag identity, so after the
    #  user switched bags the tile kept showing the PREVIOUS bag's number
    #  until the next shot was pulled. These two procs let a skin ask
    #  "is what I am holding still about the bag that is loaded now?".
    #
    #  Neither opens the database or touches the filesystem: they are safe to
    #  call from a UI refresh path that runs every 200 ms.
    # ==================================================================

    # The bag columns to read out of ::settings. Uses the mapping cached by
    # _resolve_bag_fields when an analysis has already run this session;
    # otherwise falls back to the core's own metadata names, which is what
    # shot.tcl writes into every shot file and therefore what SDB's columns
    # are called (de1app-core/app_metadata.tcl).
    proc _current_bag_cols {} {
        variable bag_field_cols
        if {[dict size $bag_field_cols] > 0} { return $bag_field_cols }
        return [dict create bean bean_type roaster bean_brand roast_date roast_date]
    }

    # The live bag metadata values from ::settings, read through the same
    # field->column mapping the row-built keys use. Split out of
    # current_bag_key in v3.13.0 so starting_estimate can match the loaded
    # bag's bean/roaster field-by-field (the composed key drops empty
    # segments, so it cannot be parsed back into fields).
    proc _current_bag_values {} {
        set bv {}
        dict for {field col} [_current_bag_cols] {
            set v ""
            catch {
                if {[info exists ::settings($col)]} { set v $::settings($col) }
            }
            dict set bv $field $v
        }
        return $bv
    }

    proc _current_profile {} {
        set profile ""
        catch {
            if {[info exists ::settings(profile_title)]} {
                set profile $::settings(profile_title)
            }
        }
        return $profile
    }

    # The calibration key for what is loaded RIGHT NOW, built from the live
    # ::settings the way a shot pulled this instant would be recorded.
    #
    # v3.13.1: a NON-ESPRESSO profile (cleaning, backflush, rinse, descale
    # ... -- the same _text_is_nonespresso gate that keeps such rows out of
    # the evidence) is not a bag identity. Owner report, 2026-08-31: running
    # "Cleaning/Forward Flush x5" blanked the skin's grind tile, because the
    # bean + cleaning-profile key named a "bag" with no shots. Returning ""
    # is the documented identity-indeterminate value, so every consumer
    # falls back to its fail-safe: last_recommendation_is_current answers 1,
    # recommendation_for_current_bag hands back the saved recommendation
    # (the number survives the cleaning session on screen), and
    # starting_estimate stays silent. Only when segmentation is on -- with
    # it off the bean-only key still matches the bag's shots and there is
    # no bug to fix. Rows are untouched: a recorded cleaning run is already
    # rejected by _row_is_valid_espresso before any key is built.
    proc current_bag_key {} {
        set profile [_current_profile]
        if {[_segment_by_profile] && [_text_is_nonespresso $profile]} {
            return ""
        }
        # v3.32.0: the loaded profile's book entry, held in memory only.
        _book_note_loaded
        return [_compose_bag_key [_current_bag_values] $profile]
    }

    # 1 when the saved recommendation describes the currently loaded bag and
    # profile, 0 when the user has switched and no shot has been pulled yet.
    #
    # Deliberately fails SAFE: a recommendation saved before 3.7.0 has no
    # bag_key, and a machine with no bean fields produces an empty key. In
    # both cases we cannot tell, and returning 1 keeps a usable number on
    # screen rather than blanking the tile for everyone on older data.
    proc last_recommendation_is_current {} {
        variable last_recommendation
        if {![dict exists $last_recommendation bag_key]} { return 1 }
        set rk [dict get $last_recommendation bag_key]
        set ck [current_bag_key]
        if {$rk eq "" || $ck eq ""} { return 1 }
        return [expr {$rk eq $ck}]
    }

    # What the skin shows when a bag has no shots to calibrate from.
    proc new_bag_note {} {
        # v3.24.0 (F23): ": " between the label and what to do (was " - ").
        return "New bag: pull a shot to calibrate"
    }

    # ==================================================================
    #  New-bag starting estimate (v3.13.0)
    #
    #  What to show for a bag that has NO shots yet: a display-only
    #  starting point borrowed from bags this plugin has already
    #  calibrated, so the first shot is not a blind guess.
    #
    #  This REVERSES the owner decision of 2026-08-15 ("reset only, never
    #  seed a guessed grind for a new bag") -- reversed by the owner in
    #  the v3.13.0 pass spec, 2026-08-29. The v3.7.0 bag-key reset itself
    #  stays: the estimate is layered on top of it, not a replacement.
    #
    #  STRICTLY DISPLAY-ONLY. The estimate is not evidence: it never
    #  enters the regression, never counts as a shot, and never touches
    #  n, the slope, or Calibration Accuracy. Nothing in the engine
    #  (analyze_latest_shot -> _forecast_rec -> _compute_forecast /
    #  _ladder_small) calls this proc; shot 1 on a new bag still runs the
    #  first_shot rung exactly as before. It is called only from display
    #  paths (show_last_recommendation, show_bag_stats) and exposed for
    #  skins, which must present it as an estimate -- the word
    #  "Recommended" must not appear next to it.
    #
    #  Candidates are bags with a CONVERGED ideal grind -- the Bag Stats
    #  Theil-Sen fit behind the v3.5.0 trust gate (4+ shots, >= 1.0 grind
    #  spread, |slope| >= 0.5) -- on the SAME profile as the current bag.
    #  First rung that yields data wins:
    #    same_coffee   same bean AND roaster (a re-bought coffee; the
    #                  loaded bag has no shots, so its roast_date is
    #                  necessarily different) -> the most recent such
    #                  bag's ideal grind.
    #    same_roaster  same roaster -> median of those bags' ideals.
    #    same_profile  any bag on this profile -> median of the
    #                  GA_EST_BAG_WINDOW most recently used bags' ideals.
    #    none          -> {} ; callers keep today's "-" + new-bag note.
    #
    #  Returns {} or a dict:
    #    grind    estimate, rounded to grind_rounding_increment and
    #             clamped to the grinder range
    #    rung     same_coffee | same_roaster | same_profile
    #    bags     how many bags fed the number
    #    rung_txt "same roaster (4 bags)" -- short, for card lines
    #    label    "Start ~13.5 (est. from 4 bags)"
    #    reason   "Starting estimate: same roaster (4 bags)"
    #    sources  labels of the source bags, most recent first
    #
    #  v3.26.0 -- one dial. The bags are compared on TODAY's dial: every
    #  shot before a logged grinder recalibration is read with that jump
    #  added (_recal_onedial, below). Same rungs, same median; then:
    #    grind    the shown first grind, aimed GA_EST_AIM_S finer than the
    #             median: median - 2/a_bar on the owner's Niche (a_bar = the
    #             median |slope| of the source bags, s/grind; the sign of
    #             their median slope says which way is finer)
    #  and NEW keys, read with dict exists (the keys above and the label /
    #  reason formats are a Lumen contract, skin.tcl ~1445-1465):
    #    median   the median ideal on today's dial, rounded and clamped
    #    aim      the signed shift from the median to grind (unrounded)
    #    slope    a_bar
    #    band_lo / band_hi  median -+ GA_Z80 x the source bags' spread
    #             (1.4826 x MAD, floor GA_EST_BAND_SD_MIN; GA_EST_BAND_SD_FEW
    #             under three bags), rounded and clamped: about +-3 steps
    #    recal    the recalibrations in force: {clock d src} per entry,
    #             src logged | measured | unknown
    #    recal_txt  "" with no log, else one plain sentence per entry
    #  2026-10-15 model study (7 agents + an adversarial check): the
    #  translated median-of-6 cut the synthetic error from 3.70 to 2.43
    #  steps with no choke-risk miss (GA 3.25.0: 52); aiming 2 s finer cut
    #  the simulated shots to target from ~4.8 toward ~3.5; nothing fancier
    #  was significantly better. No coarse lean, no drift term.
    #
    #  READ-ONLY (SELECTs via _bag_data). Not memoized: do not call it
    #  from a per-tick refresh path -- it is for open-a-dialog moments.
    # ==================================================================
    variable GA_EST_BAG_WINDOW 6
    variable GA_EST_AIM_S 2.0
    variable GA_EST_BAND_SD_MIN 1.0
    variable GA_EST_BAND_SD_FEW 2.5
    variable GA_Z80 1.2815515655446004

    # v3.26.0: why the last starting_estimate returned {} when the reason
    # is a recalibration of unknown size; "" otherwise. For GA's own
    # new-bag text and for skins (starting_estimate_note).
    variable est_note ""

    proc starting_estimate_note {} {
        variable est_note
        return $est_note
    }

    proc _est_unknown_note {recal} {
        variable est_note
        if {[_dget $recal cut] eq ""} { return }
        set est_note "Start unknown: the grinder was recalibrated by an amount Grind Advisor cannot tell. Pull one shot of a bag you know, and new bags get a start again."
    }

    proc starting_estimate {} {
        variable GA_EST_BAG_WINDOW
        variable GA_EST_AIM_S
        variable GA_EST_BAND_SD_MIN
        variable GA_EST_BAND_SD_FEW
        variable GA_Z80
        variable est_note
        set est_note ""

        set ck [current_bag_key]
        if {$ck eq ""} { return {} }

        set data {}
        if {[catch { set data [_bag_data 1] } err]} {
            catch { msg -ERROR "GrindAdvisor: starting_estimate failed: $err" }
            return {}
        }
        set recal {}
        if {[dict exists $data recal]} { set recal [dict get $data recal] }
        if {![dict exists $data ok] || ![dict get $data ok]} {
            _est_unknown_note $recal
            return {}
        }
        # A bag whose shots all fell to the epoch cut still HAS shots: the
        # normal recommendation owns its display, as before.
        if {$ck in [_dget $recal cut_keys]} { return {} }

        set bv [_current_bag_values]
        set cur_bean    [_normalize_key_parts [list [_dget $bv bean]]]
        set cur_roaster [_normalize_key_parts [list [_dget $bv roaster]]]
        # v3.34.0: the profile's family, as the bag key holds it.
        set cur_profile [_family_key [_current_profile]]

        # Candidates: converged fit, same profile, and not this bag. If the
        # loaded bag has ANY shots the estimate does not apply -- the normal
        # recommendation path owns the display then.
        set cands {}
        foreach bag [dict get $data bags] {
            if {[dict get $bag key] eq $ck} { return {} }
            if {![dict get $bag trusted]} { continue }
            # v3.18.0: a bag whose fit puts the target outside the grinder
            # range has no real ideal (only the clamped end); never seed a
            # new bag from it -- assessed or not (v3.18.2). v3.31.6: nor from a
            # clamped end whose fit does not track the grind (reach_untracked).
            if {[_dget $bag reach_out] eq "1" || [_dget $bag reach_unassessed] eq "1"
                || [_dget $bag reach_untracked] eq "1"} { continue }
            if {[_family_key [dict get $bag profile]] ne $cur_profile} { continue }
            lappend cands $bag
        }
        if {[llength $cands] == 0} {
            _est_unknown_note $recal
            return {}
        }

        # First rung that yields data wins. Bags are newest-first, so the
        # first same-coffee match is the most recent one.
        set rung ""
        set picked {}
        if {$cur_bean ne "" && $cur_roaster ne ""} {
            foreach bag $cands {
                set bbv [dict get $bag bag_values]
                if {[_normalize_key_parts [list [_dget $bbv bean]]] eq $cur_bean \
                 && [_normalize_key_parts [list [_dget $bbv roaster]]] eq $cur_roaster} {
                    set rung same_coffee
                    set picked [list $bag]
                    break
                }
            }
        }
        if {$rung eq "" && $cur_roaster ne ""} {
            foreach bag $cands {
                set bbv [dict get $bag bag_values]
                if {[_normalize_key_parts [list [_dget $bbv roaster]]] eq $cur_roaster} {
                    lappend picked $bag
                }
            }
            if {[llength $picked] > 0} { set rung same_roaster }
        }
        if {$rung eq ""} {
            set picked [lrange $cands 0 [expr {$GA_EST_BAG_WINDOW - 1}]]
            set rung same_profile
        }
        if {[llength $picked] == 0} { return {} }

        set ideals {}
        set sources {}
        set slopes {}
        set abs_slopes {}
        # v3.37.1: a bound a source bag was pulled beyond holds nothing here.
        set broken {}
        foreach bag $picked {
            lappend broken {*}[_dget $bag range_out]
            lappend ideals [dict get $bag ideal]
            lappend sources [dict get $bag label]
            lappend slopes [dict get $bag m]
            lappend abs_slopes [expr {abs([dict get $bag m])}]
        }
        set med [_median $ideals]
        # v3.26.0: aim GA_EST_AIM_S finer than the median (trusted bags have
        # |m| >= 0.5, so a_bar is never 0). Finer = toward a longer time.
        set a_bar [_median $abs_slopes]
        set aim 0.0
        if {$a_bar > 0} {
            set aim [expr {$GA_EST_AIM_S / double($a_bar)}]
            if {[_median $slopes] < 0} { set aim [expr {-$aim}] }
        }
        set range [_open_range $broken]
        set grind [_clamp_grind [_round_grind [expr {$med + $aim}]] $range]
        set nb [llength $picked]
        # The band: the source bags' spread around the median.
        set sd $GA_EST_BAND_SD_FEW
        if {$nb >= 3} {
            set devs {}
            foreach v $ideals { lappend devs [expr {abs($v - $med)}] }
            set sd [expr {max(1.4826 * [_median $devs], $GA_EST_BAND_SD_MIN)}]
        }
        set half [expr {$GA_Z80 * $sd}]

        # v3.23.0 (F21): the one pluraliser (was an `expr ?:` text pick).
        set nbags [_plural $nb bag]
        switch -- $rung {
            same_coffee  { set rung_txt "same coffee" }
            same_roaster { set rung_txt "same roaster ($nbags)" }
            default      { set rung_txt "this profile ($nbags)" }
        }

        return [dict create grind $grind rung $rung bags $nb \
            rung_txt $rung_txt \
            label "Start ~[_grind_fmt $grind] (est. from $nbags)" \
            reason "Starting estimate: $rung_txt" \
            sources $sources \
            median [_clamp_grind [_round_grind $med] $range] \
            aim $aim slope $a_bar \
            band_lo [_clamp_grind [_round_grind [expr {$med - $half}]] $range] \
            band_hi [_clamp_grind [_round_grind [expr {$med + $half}]] $range] \
            recal [_dget $recal events] \
            recal_txt [_recal_txt $recal]]
    }

    # GA's own range text under a starting estimate: "" without a band,
    # else a newline and "Likely between 6.4 and 9.9." Never in the label
    # or reason (Lumen contract).
    proc _est_range_txt {est} {
        if {![dict exists $est band_lo] || ![dict exists $est band_hi]} { return "" }
        return "Likely between [_grind_fmt [dict get $est band_lo]] and [_grind_fmt [dict get $est band_hi]]."
    }

    proc _est_band_line {est} {
        set t [_est_range_txt $est]
        if {$t eq ""} { return "" }
        return "\n$t"
    }

    # ==================================================================
    #  Grinder recalibrations (v3.26.0)
    #
    #  2026-10-15: Hai Goji Hambela's "Start ~4.2" was the median of six
    #  bags, four of them pulled before the owner's 2026-10-01 Niche re-index
    #  (+5 on the dial), and its first shot choked. A re-index moves every
    #  number on the dial, so a grind from before it means a different burr
    #  gap today. Before bags are compared, every shot is put on ONE dial,
    #  today's:
    #
    #    g_today = g + the sum of D over every logged recalibration after
    #              the shot
    #
    #  settings(grinder_recal) is the log: a list of {after_clock D}.
    #  after_clock is the last shot on the old dial (that shot and every
    #  older one get D); D is how far the numbers moved -- the new reading
    #  minus the old one for the same burr gap, +5.0 when a grind that read
    #  3.9 now reads 8.9 -- or "?" when the owner does not know. Only the
    #  Grinder recalibrated page (Advanced > Shot data) writes it, on Save
    #  and Remove.
    #
    #  starting_estimate reads the translated copy (_bag_data 1). Since
    #  v3.38.0 a bag with shots on both sides of an entry is read on one
    #  dial too, the judged shot's (_bag_on_dial). History, SDB and Bag
    #  stats show the dial as recorded; nothing is written back.
    #
    #  D = "?": _recal_estimate measures the jump from the bags pulled on
    #  both sides of it. When none can, the shots before it are left out
    #  (the epoch cut); when nothing is left, starting_estimate returns {}
    #  and starting_estimate_note says the level is unknown.
    #
    #  Never hand-edit grinds in history for a re-index again: log it here.
    #  (The owner had edited Bam Bam's and Geisha Letty's pre-break shots +5
    #  by hand; that is why the owner's entry sits before them.)
    # ==================================================================
    # |D| bound: the page's stepper range. A measured jump past it is no
    # measurement.
    variable GA_RECAL_D_MAX 20.0
    # The changepoint fit (2026-10-15 study, referee/straddle.py CP-OLS):
    # shot noise, and how many usable shots a side needs before a bag is
    # preferred over the ones with fewer.
    variable GA_RECAL_SIG_T 3.0
    variable GA_RECAL_PREFER 3
    # Censoring rules of the study's fit.py: a gusher (judged time under
    # GA_GUSHER_T s) and a plateau pair (two shots under GA_PLATEAU_T s,
    # GA_PLATEAU_DG or more apart, within GA_PLATEAU_DT s of each other)
    # are the flow cap, not the grind.
    variable GA_GUSHER_T 15.0
    variable GA_PLATEAU_T 20.0
    variable GA_PLATEAU_DG 1.0
    variable GA_PLATEAU_DT 3.0
    # The owner's re-index of 2026-10-01: the last shot on the old dial was
    # the 27 Sep 17:38 Las Brumas shot (clock 1790516284), +5.0. In force
    # while the setting has never been written, and only when that exact
    # shot is among the rows: on any other install it never applies.
    variable GA_RECAL_SEED {1790516284 5.0}

    # One entry as {clock D} (D with one decimal, or ?), "" when it does
    # not parse.
    proc _recal_parse {e} {
        variable GA_RECAL_D_MAX
        if {![string is list $e] || [llength $e] != 2} { return "" }
        lassign $e c d
        if {![string is integer -strict $c] || $c <= 0} { return "" }
        set d [string trim $d]
        if {$d eq "?"} { return [list $c ?] }
        if {![regexp {^[-+]?([0-9]+\.?[0-9]*|\.[0-9]+)$} $d]} { return "" }
        scan $d %f dv
        if {abs($dv) > $GA_RECAL_D_MAX} { return "" }
        set dv [_num_round $dv 1]
        if {$dv == 0} { set dv 0.0 }
        return [list $c [format %.1f $dv]]
    }

    # The stored log, oldest first, one entry per clock (a repeated clock
    # keeps the later entry). Entries that do not parse are left out.
    proc _recal_entries {} {
        variable settings
        if {![info exists settings(grinder_recal)]} { return {} }
        set raw $settings(grinder_recal)
        if {![string is list $raw]} {
            catch { msg "GrindAdvisor: grinder_recal is not a list, ignored" }
            return {}
        }
        set byclock [dict create]
        foreach e $raw {
            set p [_recal_parse $e]
            if {$p eq ""} {
                catch { msg "GrindAdvisor: grinder_recal entry '$e' ignored" }
                continue
            }
            dict set byclock [lindex $p 0] [lindex $p 1]
        }
        set out {}
        foreach c [lsort -integer [dict keys $byclock]] {
            lappend out [list $c [dict get $byclock $c]]
        }
        return $out
    }

    # The log in force for these rows, oldest first (the owner's seed
    # while the setting has never been written; see GA_RECAL_SEED).
    proc _recal_log {rows} {
        variable settings
        variable GA_RECAL_SEED
        if {[info exists settings(grinder_recal)]} { return [_recal_entries] }
        set c [lindex $GA_RECAL_SEED 0]
        foreach r $rows {
            if {[_dget $r timestamp] eq $c} { return [list $GA_RECAL_SEED] }
        }
        return {}
    }

    # How many logged recalibrations a shot at `ts` comes after (0 = on
    # the oldest dial). clocks ascending.
    proc _recal_epoch {clocks ts} {
        set ep 0
        foreach c $clocks {
            if {$ts > $c} { incr ep }
        }
        return $ep
    }

    # One side of a bag (its rows on one dial): the {grind t_norm} points a
    # jump can be measured from. Left out, as in the study (fit.py
    # censor_flags): outliers and chokes; a fast shot whose dial's other
    # shots ran GA_PLATEAU_T s or longer (puck noise, neither subject nor
    # partner below); gushers; plateau pairs.
    proc _recal_side_pts {rows} {
        variable GA_GUSHER_T
        variable GA_PLATEAU_T
        variable GA_PLATEAU_DG
        variable GA_PLATEAU_DT
        set ok {}
        set tk ""
        foreach r $rows {
            if {[_variant_skip $r $rows {} [lindex $rows 0] tk]} { continue }
            if {[_is_outlier $r] || [dict size [_choke_info $r]] > 0} { continue }
            set sh [_shot_from_row $r]
            if {[dict size $sh] == 0} { continue }
            lassign [_norm_time $r] tn active
            if {$tn eq ""} { continue }
            set traw [dict get $sh duration]
            set tj $traw
            if {abs($tn - $traw) >= 0.5} { set tj $tn }
            lappend ok [list [dict get $sh grind] $tn $tj]
        }
        set n [llength $ok]
        set noise {}
        for {set i 0} {$i < $n} {incr i} {
            lassign [lindex $ok $i] g tn tj
            set same {}
            if {$tj < $GA_PLATEAU_T} {
                for {set j 0} {$j < $n} {incr j} {
                    if {$j == $i} { continue }
                    lassign [lindex $ok $j] g2 tn2 tj2
                    if {abs($g2 - $g) <= 0.1 + 1e-9} { lappend same $tj2 }
                }
            }
            lappend noise [expr {[llength $same] > 0 && [_median $same] >= $GA_PLATEAU_T}]
        }
        set pts {}
        for {set i 0} {$i < $n} {incr i} {
            if {[lindex $noise $i]} { continue }
            lassign [lindex $ok $i] g tn tj
            if {$tj < $GA_GUSHER_T} { continue }
            set plat 0
            if {$tj < $GA_PLATEAU_T} {
                for {set j 0} {$j < $n} {incr j} {
                    if {$j == $i || [lindex $noise $j]} { continue }
                    lassign [lindex $ok $j] g2 tn2 tj2
                    if {$tj2 >= $GA_PLATEAU_T} { continue }
                    if {abs($g2 - $g) >= $GA_PLATEAU_DG - 1e-9 && abs($tj2 - $tj) <= $GA_PLATEAU_DT} {
                        set plat 1
                        break
                    }
                }
            }
            if {$plat} { continue }
            lappend pts [list $g $tn]
        }
        return $pts
    }

    # The slope prior: median and spread of the trusted slopes (Bag stats'
    # gate) of bags pulled on one dial only. {m0 sm} or "".
    proc _recal_slope_prior {bags} {
        variable GA_FIT_MIN_SHOTS
        variable GA_M_MIN
        set ms {}
        foreach brows $bags {
            set pts {}
            set tk ""
            foreach r $brows {
                if {[_variant_skip $r $brows {} [lindex $brows 0] tk]} { continue }
                if {[_is_outlier $r]} { continue }
                lassign [_norm_time $r] tn active
                if {$tn eq ""} { continue }
                set sh [_shot_from_row $r]
                if {[dict size $sh] == 0} { continue }
                lappend pts [list [dict get $sh grind] $tn]
            }
            if {[llength $pts] < $GA_FIT_MIN_SHOTS} { continue }
            set gs {}
            foreach p $pts { lappend gs [lindex $p 0] }
            set gs [lsort -real $gs]
            if {[lindex $gs end] - [lindex $gs 0] < 1.0} { continue }
            set fit [_theil_sen $pts]
            if {$fit eq "" || abs([lindex $fit 0]) < $GA_M_MIN} { continue }
            lappend ms [lindex $fit 0]
        }
        if {[llength $ms] == 0} { return "" }
        set m0 [_median $ms]
        set devs {}
        foreach m $ms { lappend devs [expr {abs($m - $m0)}] }
        return [list $m0 [expr {max(1.4826 * [_median $devs], 2.0)}]]
    }

    # The jump between two sides of one bag: t = a_side + m*g with one
    # common slope m under the prior N(m0, sm^2) and shot noise
    # GA_RECAL_SIG_T, so m = (Sxy + w*m0) / (Sxx + w), w = (sig/sm)^2 (the
    # within-side sums), and D = (a_pre - a_post) / m. "" when the fitted
    # slope is flatter than GA_M_MIN or has the wrong sign.
    proc _recal_jump {pre post m0 sm} {
        variable GA_RECAL_SIG_T
        variable GA_M_MIN
        set sxy 0.0
        set sxx 0.0
        set means {}
        foreach side [list $pre $post] {
            set n [llength $side]
            set sg 0.0
            set st 0.0
            foreach p $side {
                lassign $p g t
                set sg [expr {$sg + $g}]
                set st [expr {$st + $t}]
            }
            set gm [expr {$sg / double($n)}]
            set tm [expr {$st / double($n)}]
            foreach p $side {
                lassign $p g t
                set sxy [expr {$sxy + ($g - $gm) * ($t - $tm)}]
                set sxx [expr {$sxx + ($g - $gm) * ($g - $gm)}]
            }
            lappend means $gm $tm
        }
        set w [expr {($GA_RECAL_SIG_T / double($sm)) ** 2}]
        set m [expr {($sxy + $w * $m0) / ($sxx + $w)}]
        if {abs($m) < $GA_M_MIN || $m * $m0 <= 0} { return "" }
        lassign $means gpre tpre gpost tpost
        return [expr {($tpre - $tpost) / $m - $gpre + $gpost}]
    }

    # D for the k-th entry of the log (oldest first) when it is "?": the
    # median jump over the bags pulled on both sides of it and on no other
    # dial, each side with at least one usable shot; bags with
    # GA_RECAL_PREFER or more on both sides are preferred when there are
    # any. {D bags} with D rounded to 0.1, or "".
    proc _recal_estimate {rows log k} {
        variable GA_RECAL_D_MAX
        variable GA_RECAL_PREFER
        set clocks {}
        foreach e $log { lappend clocks [lindex $e 0] }
        set groups [dict create]
        foreach r $rows {
            set ts [_dget $r timestamp]
            if {![string is integer -strict $ts]} { continue }
            set key [_bag_key $r]
            if {$key eq ""} { continue }
            dict lappend groups $key $r
        }
        set single {}
        set straddlers {}
        dict for {key brows} $groups {
            set eps {}
            foreach r $brows {
                set ep [_recal_epoch $clocks [_dget $r timestamp]]
                if {$ep ni $eps} { lappend eps $ep }
            }
            if {[llength $eps] == 1} {
                lappend single $brows
            } elseif {[llength $eps] == 2 && $k in $eps && ($k + 1) in $eps} {
                lappend straddlers $brows
            }
        }
        if {[llength $straddlers] == 0} { return "" }
        set prior [_recal_slope_prior $single]
        if {$prior eq ""} { return "" }
        lassign $prior m0 sm
        set found {}
        foreach brows $straddlers {
            set pre {}
            set post {}
            foreach r $brows {
                if {[_recal_epoch $clocks [_dget $r timestamp]] == $k} {
                    lappend pre $r
                } else {
                    lappend post $r
                }
            }
            set pp [_recal_side_pts $pre]
            set qp [_recal_side_pts $post]
            if {[llength $pp] == 0 || [llength $qp] == 0} { continue }
            set d [_recal_jump $pp $qp $m0 $sm]
            if {$d eq "" || abs($d) > $GA_RECAL_D_MAX} { continue }
            lappend found [list $d [expr {min([llength $pp], [llength $qp])}]]
        }
        if {[llength $found] == 0} { return "" }
        set best {}
        foreach f $found {
            if {[lindex $f 1] >= $GA_RECAL_PREFER} { lappend best [lindex $f 0] }
        }
        if {[llength $best] == 0} {
            foreach f $found { lappend best [lindex $f 0] }
        }
        set d [_num_round [_median $best] 1]
        if {$d == 0} { set d 0.0 }
        return [dict create D $d bags [llength $best]]
    }

    # The rows on today's dial: a copy of `rows` with every grind moved by
    # the logged jumps after it ("?" measured first), and the rows before a
    # jump nobody can measure left out (the epoch cut). Returns a dict:
    #   rows      the translated rows (newest first, as given)
    #   events    {clock d src} per entry, oldest first; src logged |
    #             measured | unknown (d "" when unknown)
    #   cut       the clock up to which rows were left out, or ""
    #   cut_keys  bag keys that lost rows to the cut
    # With no log the rows come back untouched.
    proc _recal_onedial {rows} {
        set log [_recal_log $rows]
        set out [dict create rows $rows events {} cut "" cut_keys {}]
        if {[llength $log] == 0} { return $out }
        set events {}
        set cut ""
        set k 0
        foreach e $log {
            lassign $e c d
            set src logged
            if {$d eq "?"} {
                set est [_recal_estimate $rows $log $k]
                if {$est ne ""} {
                    set d [dict get $est D]
                    set src measured
                } else {
                    set d ""
                    set src unknown
                    set cut $c
                }
            }
            lappend events [list $c $d $src]
            incr k
        }
        set kept {}
        set cut_keys {}
        foreach r $rows {
            set ts [_dget $r timestamp]
            if {![string is integer -strict $ts]} { continue }
            if {$cut ne "" && $ts <= $cut} {
                set key [_bag_key $r]
                if {$key ne "" && $key ni $cut_keys} { lappend cut_keys $key }
                continue
            }
            set add 0.0
            foreach ev $events {
                lassign $ev c d src
                if {$src ne "unknown" && $ts <= $c} { set add [expr {$add + $d}] }
            }
            if {$add != 0} {
                set g [_to_float [_dget $r grind]]
                if {$g ne ""} { dict set r grind [expr {round(($g + $add) * 1e6) / 1e6}] }
            }
            lappend kept $r
        }
        dict set out rows $kept
        dict set out events $events
        dict set out cut $cut
        dict set out cut_keys $cut_keys
        return $out
    }

    # v3.38.0 (owner 2026-12-24, "Yes, one dial"): the rows as the engine
    # reads them to judge the shot at `pos`: that shot's bag on THAT shot's
    # dial (not today's: an old History card pairs its grind with its own
    # answer). Each older shot of the bag gets every logged jump between it
    # and the judged one. An entry of unknown size ("?") is not measured
    # here (the bag itself would be the evidence): the bag's shots before it
    # are left out. Rows up to `pos`, other bags and undated rows are
    # returned as given, so `pos` still points at the judged shot. Always
    # call it with the rows as recorded, never with its own result.
    #
    # {rows moved left by}: how many shots moved and were left out, and the
    # different moves, newest first. moved 0 left 0 = the rows untouched.
    proc _bag_on_dial {rows pos} {
        set none [dict create rows $rows moved 0 left 0 by {}]
        set log [_recal_log $rows]
        if {[llength $log] == 0} { return $none }
        set judged [lindex $rows $pos]
        set ts0 [_dget $judged timestamp]
        if {![string is integer -strict $ts0]} { return $none }
        set cut ""
        set jumps {}
        foreach e $log {
            lassign $e c d
            if {$ts0 <= $c} { break }
            if {$d eq "?"} {
                set cut $c
                set jumps {}
            } else {
                lappend jumps $e
            }
            set last $c
        }
        if {$cut eq "" && [llength $jumps] == 0} { return $none }
        set cur [_shot_from_row $judged]
        if {[dict size $cur] == 0} { return $none }
        # Without a bean the engine takes every row as the bag; so does this.
        set has_bag [dict exists $cur bag_key]
        set out [lrange $rows 0 $pos]
        set moved 0
        set left 0
        set by {}
        foreach r [lrange $rows $pos+1 end] {
            set ts [_dget $r timestamp]
            if {![string is integer -strict $ts] || $ts > $last \
                    || ($has_bag && [_bag_key $r] ne [dict get $cur bag_key])} {
                lappend out $r
                continue
            }
            if {$cut ne "" && $ts <= $cut} {
                incr left
                continue
            }
            set add 0.0
            foreach e $jumps {
                if {$ts <= [lindex $e 0]} { set add [expr {$add + [lindex $e 1]}] }
            }
            set g [_to_float [_dget $r grind]]
            if {$g ne "" && abs($add) > 1e-9} {
                dict set r grind [expr {round(($g + $add) * 1e6) / 1e6}]
                incr moved
                set a [format %+.1f $add]
                if {$a ni $by} { lappend by $a }
            }
            lappend out $r
        }
        if {$moved == 0 && $left == 0} { return $none }
        return [dict create rows $out moved $moved left $left by $by]
    }

    # Why?'s Dial row and Calculation details, "" for a bag on one dial.
    proc _dial_txt {rec} {
        if {![dict exists $rec dial moved]} { return "" }
        set d [dict get $rec dial]
        set out {}
        set why "grinder recalibrated"
        if {[dict get $d moved] > 0} {
            lappend out "[_plural [dict get $d moved] {older shot}] read [join [dict get $d by] { / }]"
        }
        if {[dict get $d left] > 0} {
            set w "[_plural [dict get $d left] {older shot}] left out"
            if {[llength $out] > 0} { set w "[dict get $d left] left out" }
            lappend out $w
            set why "recalibrated, jump unknown"
        }
        return "[join $out {, }] ($why)"
    }

    # One plain sentence per recalibration in force, "" with none.
    proc _recal_txt {recal} {
        set out {}
        foreach ev [_dget $recal events] {
            lassign $ev c d src
            set when [_fmt_when $c]
            switch -- $src {
                logged   { lappend out "Shots up to $when read [format %+.1f $d] (grinder recalibrated)." }
                measured { lappend out "Shots up to $when read [format %+.1f $d] (grinder recalibrated, jump measured)." }
                default  { lappend out "Shots up to $when are left out (grinder recalibrated, jump unknown)." }
            }
        }
        return [join $out "\n"]
    }

    # ==================================================================
    #  Per-bag recommendations (v3.8.0)
    #
    #  v3.7.0 let a skin detect that the saved recommendation belonged to a
    #  different bag. That was half a solution: the tile went blank. But a bag
    #  you switch BACK to already has its own shots and its own regression, so
    #  blanking throws away a recommendation the data fully supports.
    #
    #  This computes the recommendation for any bag, from that bag's own
    #  shots, by running the EXACT same engine at that bag's most recent shot
    #  instead of the newest shot overall. No math is duplicated:
    #  _forecast_rec already takes a position and _bag_forecast_shots already
    #  filters same-bag from it.
    #
    #  Distinct from the new-bag case: a bag with NO history still returns
    #  {} here -- this only ever shows numbers a bag's own shots justify.
    #  (The 2026-08-15 "reset only, no seeded number" decision that used to
    #  govern the {} case was reversed by the owner in the v3.13.0 pass:
    #  the shotless-bag display is now starting_estimate's job, which stays
    #  a separate, display-only path and never flows through this proc.)
    # ==================================================================

    # bag_key -> rec. The skin's grind tile is re-evaluated on the app's
    # update tick (every ~200 ms), so an uncached lookup would mean opening
    # SDB and re-running the whole engine several times a second.
    variable bag_rec_cache {}

    # Dropped whenever a new shot lands, so a fresh shot can never be masked
    # by a cached recommendation computed before it.
    proc invalidate_bag_rec_cache {} {
        variable bag_rec_cache
        variable _usual_cache
        variable _usual_ready
        set bag_rec_cache {}
        # v3.33.0: the usual-yield table is rebuilt from the same window.
        set _usual_cache [dict create]
        set _usual_ready 0
        # v3.34.0: and so are the window's counts and the family memo.
        variable _usual_fetched
        variable _fam_memo
        variable _fam_tmemo
        set _usual_fetched 0
        set _fam_memo [dict create]
        set _fam_tmemo [dict create]
    }

    # The recommendation for one bag, or {} when that bag has no eligible
    # shots in the window. Memoized.
    proc recommendation_for_bag {bag_key} {
        variable bag_rec_cache
        variable GA_FETCH_LIMIT

        if {$bag_key eq ""} { return {} }
        if {[dict exists $bag_rec_cache $bag_key]} {
            return [dict get $bag_rec_cache $bag_key]
        }

        set rec {}
        if {![catch {
            lassign [locate_shot_source] db table fields
            if {$db ne "" && $table ne ""} {
                set rows [_filter_valid_rows \
                    [_fetch_recent $db $table $fields $GA_FETCH_LIMIT] $fields]
                # The bag's most recent shot; rows are newest-first.
                set nrows [llength $rows]
                for {set pos 0} {$pos < $nrows} {incr pos} {
                    if {[_bag_key [lindex $rows $pos]] ne $bag_key} { continue }
                    set r [_forecast_rec $rows $fields $pos]
                    if {[dict size $r] > 0} { set rec [_decorate_rec $r $rows $fields $pos] }
                    break
                }
            }
        } err]} {
            # Only cache a successful lookup: caching a failure would keep
            # returning {} after a transient database problem cleared.
            dict set bag_rec_cache $bag_key $rec
        } else {
            catch { msg -ERROR "GrindAdvisor: recommendation_for_bag failed: $err" }
        }
        return $rec
    }

    # Rebuild everything this plugin believes about the current bag, from the
    # shot history back up. v3.9.0, owner request.
    #
    # THE PROBLEM. Correcting a shot in the Shot History Editor changes
    # history/<file>.shot and nothing else -- that plugin never writes SDB, by
    # its own documented design. Grind Advisor reads SDB, so a corrected grind
    # or yield is invisible to it, and four separate things keep it that way:
    #
    #   1. SDB only re-reads a .shot whose mtime is newer than its stored one
    #      when populate runs -- on load if sync_on_startup is set (it is 0 by
    #      default), or from the "Resync database to history" button.
    #   2. bag_rec_cache memoizes per bag and is only dropped when a NEW shot
    #      lands.
    #   3. recommendation_for_current_bag prefers last_recommendation while it
    #      matches the loaded bag, so even an empty cache changes nothing.
    #   4. last_recommendation.tdb reloads that same saved answer at startup,
    #      so restarting does not clear it either.
    #
    # This walks all four, in order. It is deliberately NOT automatic: step 1
    # asks SDB to rescan the whole history folder, which is expensive, and it
    # is the only thing in this plugin that causes a database write -- SDB's
    # own, through SDB's own public entry point, the one its settings page
    # calls. Grind Advisor still issues no SQL but SELECT.
    #
    # Returns a human-readable summary of what it did.
    # v3.16.8 (F4): is an SDB sync running right now? populate yields with
    # `update` every ten files, so a tap handled during a run (a second
    # Recalculate, or ShotHistoryEditor's refresh after an edit) would
    # otherwise start a SECOND populate on top of the first, which then
    # resumed from its stale list of what the database held.
    # SDB's own flag, updating_db, is set by populate / create / upgrade for
    # their whole run -- but no error path clears it, so after a failed sync
    # it stays 1 for the session (SDB's Resync then refuses for good; before
    # this pass our Recalculate was what cleared it). So the flag counts only
    # while one of those three is really on the call stack: they run
    # synchronously, and anything that runs during them runs inside their
    # `update`, where `info frame` still shows the outer proc (checked on Tcl
    # 8.6.18 for a timer event; Tk bindings are dispatched the same way). A
    # stale flag is logged and ignored, and the next populate resets it.
    proc _sdb_busy {} {
        if {![info exists ::plugins::SDB::updating_db] \
         || $::plugins::SDB::updating_db != 1} { return 0 }
        for {set i [info frame]} {$i >= 1} {incr i -1} {
            set f [info frame $i]
            if {[dict exists $f proc] && [dict get $f proc] in {
                    ::plugins::SDB::populate ::plugins::SDB::create
                    ::plugins::SDB::upgrade}} { return 1 }
        }
        catch { msg "GrindAdvisor: SDB updating_db is 1 but no SDB sync is running (an earlier run failed); not treated as busy" }
        return 0
    }

    # v3.23.0 (F21): 1 when the last refresh_from_history hit a failure (the
    # SDB resync threw), so Advanced paints its note in the danger role. The
    # returned text is unchanged (ShotHistoryEditor prints it).
    variable refresh_failed 0

    proc refresh_from_history {} {
        variable refresh_failed
        set refresh_failed 0
        set steps {}

        # v3.16.8 (F4): never start a sync while one is running (see
        # _sdb_busy). Nothing is recomputed either: SDB is mid-sync. Only
        # ShotHistoryEditor can arrive here busy (recalculate checks first),
        # and it prints this after "Grind Advisor: " on its result page, so
        # the text names the button that picks the change up afterwards.
        if {[_sdb_busy]} {
            set out [translate "SDB was busy syncing, not refreshed: run Advanced > Recalculate from history once it finishes"]
            catch { msg "GrindAdvisor: refresh_from_history: $out" }
            return $out
        }

        # 1. Let SDB pick up the edited shot files.
        if {[info procs ::plugins::SDB::populate] ne ""} {
            if {[catch { ::plugins::SDB::populate "" "" 1 } err]} {
                catch { msg "GrindAdvisor: SDB resync failed: $err" }
                lappend steps [translate "SDB resync failed"]
                set refresh_failed 1
            } else {
                lappend steps [translate "SDB resynced"]
            }
        } else {
            lappend steps [translate "SDB not loaded"]
        }

        # v3.31.0 (owner 2026-10-21): while GA is disabled SDB still resyncs
        # (ShotHistoryEditor calls this after every edit and delete), but GA
        # recomputes and saves nothing of its own. v3.31.1: the in-memory
        # per-bag cache is still dropped, so other bags are recomputed on
        # their next read. The loaded bag keeps the saved recommendation
        # (recommendation_for_current_bag prefers it) until the next shot or
        # a Recalculate while GA is enabled.
        if {![_active]} {
            invalidate_bag_rec_cache
            lappend steps [translate "Grind Advisor is disabled, its numbers were not recomputed"]
            set out [join $steps ", "]
            msg "GrindAdvisor: refresh_from_history: $out"
            return $out
        }

        # 2. Drop every memoized per-bag recommendation.
        invalidate_bag_rec_cache
        # v3.32.0: write the profile book's held entries (enabled branch only).
        _book_persist

        # 3. Recompute for the loaded bag. recommendation_for_bag is the
        #    COMPUTE path on purpose: recommendation_for_current_bag would
        #    hand back the saved recommendation, which is the stale answer
        #    this whole proc exists to replace.
        set ck [current_bag_key]
        set rec {}
        if {$ck ne ""} {
            catch { set rec [recommendation_for_bag $ck] }
        }

        # 4. Persist it, or the next restart reloads the stale one from
        #    last_recommendation.tdb and prefers it all over again.
        if {$rec ne "" && ![catch { dict size $rec }] \
         && [dict exists $rec ok] && [dict get $rec ok]} {
            save_last_recommendation $rec
            set g ""
            # v3.10.2: through _fmt_num, like every other user-facing number in
            # this plugin. The source fix in _round_grind means there is no
            # artifact left to hide here -- but this string is read by people
            # (ShotHistoryEditor prints it on its Edit and Delete Result
            # pages), so it formats for the same reason the rest do.
            catch { set g [_fmt_num [dict get $rec next]] }
            if {$g ne ""} {
                lappend steps "[translate {recomputed}]: $g"
            } else {
                lappend steps [translate "recomputed"]
            }
        } elseif {$ck eq ""} {
            lappend steps [translate "no bean set, nothing to recompute"]
        } else {
            lappend steps [translate "no eligible shots for this bag"]
        }

        set out [join $steps ", "]
        catch { msg "GrindAdvisor: refresh_from_history: $out" }
        return $out
    }

    # The recommendation to DISPLAY for whatever bag is loaded right now.
    #
    # Prefers the saved one when it already describes this bag -- that is the
    # freshest possible answer, since it was computed from the shot just
    # pulled -- and otherwise computes from the bag's own history.
    proc recommendation_for_current_bag {} {
        variable last_recommendation
        set ck [current_bag_key]

        # The saved recommendation wins only when we can POSITIVELY confirm it
        # is about this bag -- it is the freshest answer, computed from the
        # shot just pulled.
        #
        # It must NOT go through last_recommendation_is_current here. That
        # proc fails SAFE by answering "current" whenever identity is unknown,
        # which is right for "should the tile blank?" but exactly wrong for
        # "should I bother computing?": a recommendation saved before v3.7.0
        # has no bag_key, so it would claim to match every bag and this would
        # hand back the same number forever. That bug shipped in v3.8.0's
        # first build and was reported from the tablet.
        # v3.35.0: a bag's rec goes through _loaded_cup_rec (a copy with the
        # loaded cup's line when a ristretto or lungo is loaded); the saved
        # rec and the bag cache keep the unmodified rec. The empty-key
        # fallback below is unchanged: no identity, no loaded line.
        if {$ck ne "" && [dict exists $last_recommendation bag_key]} {
            if {[dict get $last_recommendation bag_key] eq $ck} {
                return [_loaded_cup_rec $last_recommendation]
            }
        }

        set rec [recommendation_for_bag $ck]
        if {$rec ne "" && [dict size $rec] > 0} { return [_loaded_cup_rec $rec] }

        # Nothing computable. With no bean identity at all there is no per-bag
        # answer to be had, so fall back to whatever was saved rather than
        # blanking a machine that simply has no bean fields filled in. With a
        # real key and no shots, the bag genuinely has no calibration yet.
        if {$ck eq ""} { return $last_recommendation }
        return {}
    }

    proc _recipe_matches {current shot} {
        set checked 0
        foreach {key tol} {dose 0.2 set_yield 1.0} {
            set has_cur [dict exists $current $key]
            set has_shot [dict exists $shot $key]
            if {$has_cur && !$has_shot} { return 0 }
            if {!$has_cur && $has_shot} { return 0 }
            if {$has_cur && $has_shot} {
                set checked 1
                if {abs([dict get $current $key] - [dict get $shot $key]) > $tol} {
                    return 0
                }
            }
        }
        return $checked
    }

    proc _bag_shot_count {current rows {start 0}} {
        if {![dict exists $current bag_key]} { return "" }
        set count 0
        set nrows [llength $rows]
        for {set pos $start} {$pos < $nrows} {incr pos} {
            set shot [_shot_from_row [lindex $rows $pos]]
            if {[dict size $shot] == 0} { continue }
            if {[_same_bag $current $shot]} { incr count }
        }
        return $count
    }

    proc _channel_warning {current rows {start 1}} {
        if {![dict exists $current bag_key]} { return "" }
        set count 0
        set sum_time 0.0
        set sum_grind 0.0
        set nrows [llength $rows]
        for {set pos $start} {$pos < $nrows} {incr pos} {
            set shot [_shot_from_row [lindex $rows $pos]]
            if {[dict size $shot] == 0} { continue }
            if {![_same_bag $current $shot]} { continue }
            if {![_recipe_matches $current $shot]} { continue }
            set sum_time [expr {$sum_time + [dict get $shot duration]}]
            set sum_grind [expr {$sum_grind + [dict get $shot grind]}]
            incr count
        }
        if {$count < 2} { return "" }
        set avg_time [expr {$sum_time / double($count)}]
        set avg_grind [expr {$sum_grind / double($count)}]
        if {[dict get $current duration] < ($avg_time - 6.0) &&
            abs([dict get $current grind] - $avg_grind) < 0.5} {
            return "Possible channeling / puck issue"
        }
        return ""
    }

    # ==================================================================
    #  Recommendation engine (v3.0.0): Regression Forecast ladder.
    #
    #  One non-selectable method. By eligible-shot count n on the CURRENT
    #  bag (n resets when the bag changes):
    #    n=1  change = (shot_time - target) / S_PER_STEP_DEFAULT * DAMP
    #    n=2  same, but s/step = |(t2-t1)/(g2-g1)| when the grind moved and
    #         |slope| >= SLOPE_MIN, else the default.
    #    n>=3 recency-weighted least-squares of normalized time vs grind;
    #         solve the fitted line for the grind that predicts the target.
    #         Guards (all shots at one grind, or |m| < M_MIN) fall back to
    #         the n=2 method, stated in the reason.
    #
    #  Verified against GrindAdvisor_Shot_Calculation2.xlsx "Forecast
    #  Method": the five weighted sums, m=-4.0977, b=81.139, ideal grind
    #  12.968 -> 13.0, predicted 27.87s all reproduce exactly.
    #
    #  Internal constants (documented in Help, never settings):
    #    S_PER_STEP_DEFAULT 3.0  DAMP 0.5  SLOPE_MIN 0.1  M_MIN 0.5
    #    DECAY 0.85  DOSE_SENS 1.8 s/g  OUTLIER 2.0 g  MIN_SHOTS 3
    # ==================================================================
    variable GA_S_PER_STEP_DEFAULT 3.0
    variable GA_DAMP 0.5
    variable GA_SLOPE_MIN 0.1
    variable GA_M_MIN 0.5
    variable GA_DECAY 0.85

    # v3.10.0 -- two guards on the regression, both owner-requested after the
    # Sure Shot bag produced a recommendation of 4.0 from shots that had only
    # ever been pulled between 7.5 and 8.2.
    #
    # GA_R2_MIN: a fit explaining less than this much of the variation is not
    # a calibration, it is a line through a cloud. Measured against the real
    # history on 2026-08-19, the threshold separates the two cases cleanly and
    # changes nothing on the bags that were working:
    #
    #     Jorge Diaz Campos  R2 0.80   unchanged
    #     Origin Colombia    R2 0.65   unchanged
    #     Chelchele          R2 0.57   unchanged
    #     Hamasho Anaerobic  R2 0.42   unchanged
    #     ---------------------------- 0.30 sits in the gap
    #     Guji Hambela       R2 0.06   blocked (slope said -15.3 s/grind)
    #     Sure Shot          R2 -0.05  blocked (worse than a flat line)
    #
    # GA_EXTRAP_MARGIN: how far past the grind settings a bag has ACTUALLY
    # been pulled at we are willing to recommend. The engine used to solve the
    # fitted line anywhere at all, which is how 3.5 steps beyond the finest
    # grind ever tried became an instruction.
    variable GA_R2_MIN 0.30
    variable GA_EXTRAP_MARGIN 0.5
    variable GA_DOSE_SENS 1.8
    variable GA_OUTLIER 2.0
    variable GA_MIN_SHOTS 3
    # v3.24.0 (F24): the fewest eligible shots Bag Stats fits an ideal grind
    # from (its trust gate, "needs 4+ shots"); the main page's next step
    # counts toward the same number. Was a literal 4 in _bag_data.
    variable GA_FIT_MIN_SHOTS 4

    # How many rows the recommendation path pulls from SDB (v3.7.0: was a
    # hardcoded 40 at both call sites).
    #
    # The window must reach back far enough to hold every shot of the CURRENT
    # bag, and with several bags in rotation those shots are interleaved with
    # other bags'. Measured on the real history: the deepest single-bag span
    # is 13 shots, so a 3-bag rotation spans ~39 rows and a 5-bag one ~65 --
    # and on a machine where rinses and flushes are not purged they consume
    # the same limit (the SQL filters removed=1, not rinses). 40 was tight for
    # two bags and short for three.
    #
    # Cost, measured against the real 1071-row database: LIMIT 40 = 0.20 ms,
    # LIMIT 200 = 0.34 ms. Bag Stats already runs 600 on every open.
    variable GA_FETCH_LIMIT 200

    proc _forecast_target {} {
        set t [_to_float [_setting target_time 28.0]]
        if {$t eq "" || $t <= 0} { return 28.0 }
        return $t
    }

    # Outlier: weighed dose or yield more than OUTLIER g from the set value
    # (only checkable when the schema exposes the actual columns).
    proc _is_outlier {row} {
        variable GA_OUTLIER
        set ds [_to_float [_dget $row dose]]
        set ys [_to_float [_dget $row set_yield]]
        set da [expr {[dict exists $row actual_dose] ? [_to_float [_dget $row actual_dose]] : ""}]
        set ya [expr {[dict exists $row actual_yield] ? [_to_float [_dget $row actual_yield]] : ""}]
        if {$da ne "" && $ds ne "" && abs($da - $ds) > $GA_OUTLIER} { return 1 }
        if {$ya ne "" && $ys ne "" && abs($ya - $ys) > $GA_OUTLIER} { return 1 }
        return 0
    }

    # Normalized time: scales out yield weighing error and dose error.
    # Returns {t_norm active}. active=0 with no scale data -> raw time.
    #
    # v3.11.1: the actuals are gated through the SAME plausibility rules as
    # _resolve_dose / _resolve_yield before they are used. They were not,
    # and the engine contradicted itself on the tablet: the yield-source
    # logic rejected a 13.9g actual against a 19.1g dose as noise ("out of
    # ratio 0.7") while this proc normalized by it anyway, inflating a real
    # 50.1s shot into a fictitious 137.0s one -- 50.1 * (38/13.9). On the
    # n=1 rung, which v3.11.0 moved onto normalized time, that single point
    # WAS the recommendation: +18 steps, 5.5 -> 23.7. The regression rung
    # carried the same exposure ever since normalization existed; it was
    # only diluted by the other shots and the outlier exclusion.
    #
    # A yield ratio outside ratio_min..ratio_max or a dose outside
    # dose_min..dose_max is a scale mishap or an aborted shot, not a
    # measurement -- exactly what the source logic already concluded. An
    # implausible actual now contributes nothing: the corresponding
    # correction is skipped and, with no other actual, the shot normalizes
    # to its raw time. Deliberately independent of dose_yield_mode: these
    # are sanity bounds, not source preferences.
    proc _norm_time {row} {
        variable GA_DOSE_SENS
        set st [_duration_seconds [_dget $row duration]]
        if {$st eq ""} { return [list "" 0] }
        set ys [_to_float [_dget $row set_yield]]
        set ya [expr {[dict exists $row actual_yield] ? [_to_float [_dget $row actual_yield]] : ""}]
        set ds [_to_float [_dget $row dose]]
        set da [expr {[dict exists $row actual_dose] ? [_to_float [_dget $row actual_dose]] : ""}]
        # Gate the actual dose first: the yield gate needs the best dose
        # figure available, which _resolve_yield mirrors by taking the
        # resolved dose.
        if {$da ne ""} {
            set dlo [_setting_num dose_min 12.0]
            set dhi [_setting_num dose_max 22.0]
            if {$da <= 0 || $da < $dlo || $da > $dhi} { set da "" }
        }
        if {$ya ne ""} {
            if {$ya <= 0} {
                set ya ""
            } else {
                set dref [expr {$da ne "" ? $da : $ds}]
                if {$dref ne "" && $dref > 0} {
                    set ratio [expr {$ya / double($dref)}]
                    set rlo [_setting_num ratio_min 1.0]
                    set rhi [_setting_num ratio_max 4.0]
                    if {$ratio < $rlo || $ratio > $rhi} { set ya "" }
                }
            }
        }
        set tnorm $st
        set active 0
        if {$ya ne "" && $ya > 0 && $ys ne ""} {
            set tnorm [expr {$tnorm * ($ys / double($ya))}]
            set active 1
        }
        if {$da ne "" && $ds ne ""} {
            set tnorm [expr {$tnorm - ($da - $ds) * $GA_DOSE_SENS}]
            set active 1
        }
        # v3.37.0: a counted 30 g shot's time, at its set yield, converted
        # to the usual yield (_counts_converted).
        if {[_counts_converted $row]} {
            variable GA_YIELD_OFFSET_G
            set u [_usual_yield [_dget $row profile]]
            set tnorm [expr {$tnorm * ($u + $GA_YIELD_OFFSET_G) / double($ys + $GA_YIELD_OFFSET_G)}]
            set active 1
        }
        return [list $tnorm $active]
    }

    # v3.25.0 -- a choked shot counts (owner 2026-10-15). Hai Goji Hambela
    # at 4.2 ran 50.1 s for 2.1 g of a 38 g yield: the puck barely let water
    # through and the shot was stopped. _is_outlier leaves such a shot out
    # (2.1 g is 35.9 g from the set yield), so GA never learned "4.2
    # choked"; only the empty-set fallback in _forecast_rec brought it back,
    # and a later shot coarser than it could send the next grind straight
    # back to it (the gusher -> choke loop). A choke is now classified and
    # kept as a "too fine" bound on its bag, never as regression evidence:
    # its 50.1 s is the moment the shot was stopped, not a time for 38 g.
    #
    # A choke: the cup holds more than GA_OUTLIER g less than the set yield
    # AND either under GA_CHOKE_YIELD_FRAC of it or below ratio_min x dose
    # (that second test only when the set yield itself is not below it),
    # after the shot ran at least the target time. An intentional short
    # yield -- set 20 g, 20 g in the cup, or a ristretto set below ratio_min
    # -- is never one: the actual matches the set.
    variable GA_CHOKE_YIELD_FRAC 0.5

    # {} when the row is not a choke, else {grind time yield set_yield}.
    # Reads the raw actual yield only to classify; the time is never used
    # as a measurement of the grind.
    proc _choke_info {row} {
        variable GA_OUTLIER
        variable GA_CHOKE_YIELD_FRAC
        if {![dict exists $row actual_yield]} { return {} }
        set ya [_to_float [_dget $row actual_yield]]
        set ys [_to_float [_dget $row set_yield]]
        set g  [_to_float [_dget $row grind]]
        set t  [_duration_seconds [_dget $row duration]]
        if {$ya eq "" || $ys eq "" || $g eq "" || $t eq ""} { return {} }
        if {$ya < 0 || $ys <= 0} { return {} }
        if {$ys - $ya <= $GA_OUTLIER} { return {} }
        # v3.37.0 (final review): a counted 30 g cup ran its course at its
        # own expected time (about 25 s), not at the usual yield's target.
        set tmin [_forecast_target]
        if {[_counts_converted $row]} {
            set ce [_cup_expect $ys [_usual_yield [_dget $row profile]]]
            if {$ce ne ""} { set tmin $ce }
        }
        if {$t < $tmin} { return {} }
        set short 0
        if {$ya < $GA_CHOKE_YIELD_FRAC * $ys} { set short 1 }
        set ds [_to_float [_dget $row dose]]
        if {$ds ne "" && $ds > 0} {
            set rmin [_setting_num ratio_min 1.0]
            if {$ys >= $rmin * $ds && $ya < $rmin * $ds} { set short 1 }
        }
        if {!$short} { return {} }
        return [dict create grind $g time $t yield $ya set_yield $ys]
    }

    # v3.37.2: a shot stopped before the target with almost nothing in the
    # cup (3 g of 38 g at 22 s, a puck barely letting water through). It is
    # no choke (_choke_info needs the target time) and _norm_time drops so
    # small a cup, so its 22 s read as a fast shot: "finer by 1.0".
    #
    # Under this share of the average flow the target needs (set yield over
    # target time) its time says nothing about the grind. A quarter: 3 g at
    # 22 s is 0.10 and 14 g at 10 s 1.03, and none of the owner's 70 shots
    # that ran under 22 s would have been under 0.25 if stopped from 10 s
    # on (2026-12-24 history, weight curves).
    variable GA_STOPPED_FLOW_FRAC 0.25

    # {} unless the row is such a shot, else {time yield set_yield}. Asked
    # only by _forecast_rec's single-shot fallback, never of a choke. A cup
    # of 0 g is a missing scale, not a stopped shot.
    proc _stopped_info {row} {
        variable GA_OUTLIER
        variable GA_STOPPED_FLOW_FRAC
        set ya [_to_float [_dget $row actual_yield]]
        set ys [_to_float [_dget $row set_yield]]
        set t  [_duration_seconds [_dget $row duration]]
        if {$ya eq "" || $ys eq "" || $t eq ""} { return {} }
        if {$ya <= 0 || $ys <= 0 || $t <= 0} { return {} }
        if {$ys - $ya <= $GA_OUTLIER} { return {} }
        # Only a cup _norm_time refused; a plausible one adjusts the time.
        set bare $row
        dict unset bare actual_yield
        if {[lindex [_norm_time $row] 0] != [lindex [_norm_time $bare] 0]} { return {} }
        if {$ya / double($t) >= $GA_STOPPED_FLOW_FRAC * $ys / double([_forecast_target])} { return {} }
        return [dict create time $t yield $ya set_yield $ys]
    }

    # v3.27.0 -- a choke is never "a few seconds slow" (owner 2026-10-16).
    # Goji at 7.9 gave 1.3 g of 38 g when it was stopped at 34.6 s; the
    # first-shot step read that as a 38 g shot 6.6 s slow and answered 9.0,
    # one step from a grind that barely dripped (the owner went to 13.0:
    # 28.6 s). A choke's stop time is a LOWER bound on the time the full
    # yield would take, so the step now reads a choke as at least
    # (GA_CHOKE_TIME_MULT - delivered share) x target: a cup with almost
    # nothing in it counts as twice the target time, a third of a cup about
    # 1.7 times. A choke that already ran longer keeps its own time. Goji
    # 7.9 -> 12.4, Goji 4.2 -> 8.6; Coffee Collective Reshad (13.9 g of 38 g
    # in 50.1 s, 45.6 s by the rule) keeps its 50.1 s and its 9.2, which
    # ran 25.6 s on 2026-08-23. Still never regression evidence.
    variable GA_CHOKE_TIME_MULT 2.0

    # The time a choke (_choke_info dict) stands for in a step.
    proc _choke_judged {c} {
        variable GA_CHOKE_TIME_MULT
        set t [dict get $c time]
        set f [expr {[dict get $c yield] / double([dict get $c set_yield])}]
        set lb [expr {[_forecast_target] * ($GA_CHOKE_TIME_MULT - $f)}]
        if {$lb > $t} { return $lb }
        return $t
    }

    # The chokes of the bag the shot at 'start' belongs to, from 'start'
    # onward (that shot and older; the same rows _bag_forecast_shots
    # reads). Returns {floor choke}: floor is the coarsest choked grind
    # that no eligible shot of the bag refutes, "" when none; choke is that
    # shot's _choke_info. A choke is refuted when an eligible shot (not an
    # outlier, so it ran to its yield) was pulled at that grind or finer:
    # then the grind was not what choked it (puck prep, a double dose).
    proc _bag_choke_floor {rows start eligible} {
        set floor ""
        set fc {}
        set nrows [llength $rows]
        if {$start >= $nrows} { return [list $floor $fc] }
        set cur [_shot_from_row [lindex $rows $start]]
        set has_bag [dict exists $cur bag_key]
        for {set pos $start} {$pos < $nrows} {incr pos} {
            set r [lindex $rows $pos]
            set sh [_shot_from_row $r]
            if {[dict size $sh] == 0} { continue }
            if {$has_bag && ![_same_bag $cur $sh]} { continue }
            set c [_choke_info $r]
            if {[dict size $c] == 0} { continue }
            set g [dict get $c grind]
            set refuted 0
            foreach s $eligible {
                if {[dict get $s grind] <= $g} { set refuted 1; break }
            }
            if {$refuted} { continue }
            # Newest first: a later (older) choke at the same grind keeps
            # the newer one's numbers.
            if {$floor eq "" || $g > $floor} {
                set floor $g
                set fc $c
            }
        }
        return [list $floor $fc]
    }

    # Current-bag eligible dataset from row index 'start' (newest-first).
    # Returns {shots excluded}. Same-bag when the schema has bag fields;
    # otherwise the recent valid run is treated as the current bag.
    proc _bag_forecast_shots {rows fields start} {
        set out {}
        set excluded 0
        set grinds {}
        set nrows [llength $rows]
        if {$start >= $nrows} { return [dict create shots {} excluded 0] }
        set cur [_shot_from_row [lindex $rows $start]]
        set has_bag [dict exists $cur bag_key]
        # v3.33.0: variants are skipped (`tk` unused since v3.35.1).
        set tk ""
        set from [lrange $rows $start end]
        for {set pos $start} {$pos < $nrows} {incr pos} {
            set r [lindex $rows $pos]
            set sh [_shot_from_row $r]
            if {[dict size $sh] == 0} { continue }
            if {$has_bag && ![_same_bag $cur $sh]} { continue }
            # v3.37.1: every grind pulled on the bag, counted or not.
            lappend grinds [dict get $sh grind]
            if {[_variant_skip $r $from $fields [lindex $from 0] tk]} { continue }
            if {[_is_outlier $r]} { incr excluded; continue }
            lassign [_norm_time $r] tnorm active
            if {$tnorm eq ""} { continue }
            lappend out [dict create grind [dict get $sh grind] \
                t_raw [dict get $sh duration] t_norm $tnorm norm_active $active]
        }
        set res [dict create shots $out excluded $excluded]
        # v3.37.1: only when it happened, so every other dict stays as before.
        set broken [_range_out $grinds]
        if {[llength $broken] > 0} { dict set res range_out $broken }
        return $res
    }

    # Recency-weighted least-squares of y vs grind (ynorm=1 -> t_norm,
    # else t_raw), newest-first with DECAY^index weights. R2 is the ordinary
    # (unweighted) goodness-of-fit of the fitted line (the sheet's "model
    # fit"). Returns {ok 1 m b r2 normalized} or {ok 0 why ...}.
    proc _weighted_regression {shots ynorm} {
        variable GA_DECAY
        set n [llength $shots]
        set Sw 0.0; set Swx 0.0; set Swy 0.0; set Swxx 0.0; set Swxy 0.0
        set distinct {}
        set normalized 0
        set xs {}; set ysv {}
        for {set k 0} {$k < $n} {incr k} {
            set s [lindex $shots $k]
            set x [dict get $s grind]
            if {$ynorm} { set y [dict get $s t_norm] } else { set y [dict get $s t_raw] }
            if {[dict get $s norm_active]} { set normalized 1 }
            set w [expr {pow($GA_DECAY, $k)}]
            set Sw   [expr {$Sw   + $w}]
            set Swx  [expr {$Swx  + $w*$x}]
            set Swy  [expr {$Swy  + $w*$y}]
            set Swxx [expr {$Swxx + $w*$x*$x}]
            set Swxy [expr {$Swxy + $w*$x*$y}]
            lappend xs $x; lappend ysv $y
            if {[lsearch -exact $distinct $x] < 0} { lappend distinct $x }
        }
        if {[llength $distinct] < 2} { return [dict create ok 0 why "all shots at one grind"] }
        set denom [expr {$Sw*$Swxx - $Swx*$Swx}]
        if {abs($denom) < 1e-9} { return [dict create ok 0 why "degenerate fit"] }
        set m [expr {($Sw*$Swxy - $Swx*$Swy) / double($denom)}]
        set b [expr {($Swy - $m*$Swx) / double($Sw)}]
        set my 0.0
        foreach y $ysv { set my [expr {$my + $y}] }
        set my [expr {$my / double($n)}]
        set sst 0.0; set ssr 0.0
        foreach x $xs y $ysv {
            set p [expr {$m*$x + $b}]
            set sst [expr {$sst + ($y-$my)*($y-$my)}]
            set ssr [expr {$ssr + ($y-$p)*($y-$p)}]
        }
        set r2 ""
        if {$sst > 1e-9} { set r2 [expr {1.0 - $ssr/$sst}] }
        return [dict create ok 1 m $m b $b r2 $r2 normalized $normalized]
    }

    proc _forecast_round {x {range {}}} {
        return [_clamp_grind [_round_grind $x] $range]
    }

    # Hold a recommendation to the ground the bag has actually been pulled on,
    # plus GA_EXTRAP_MARGIN (v3.10.0).
    #
    # A fitted line is only evidence between the points that made it. Solving
    # it far outside them is arithmetic, not calibration: the Sure Shot bag
    # was pulled 13 times between 7.5 and 8.2 and the engine answered 4.0.
    #
    # Returns {value limited widened}: limited is 1 when the clamp actually
    # bit, so the caller can say so rather than quietly handing back a
    # different number than it computed; widened is 1 when the clamp used
    # GA_EXTRAP_WIDE (v3.36.0, below). With fewer than two distinct grinds
    # there is no range to speak of, and the value passes through untouched.
    #
    # v3.36.0 -- the creep (owner 2026-12-20: "build the creep fix"). The
    # Competicion bag's ideal sat several steps past its range, so every shot
    # since 11-30 was held to finest - 0.5 (10.2 9.7 9.2 8.7 8.2 7.7), each
    # still 5-10 s fast. When the newest GA_EXTRAP_STREAK shots each set a new
    # end of the range toward the ideal AND each missed the target that same
    # way by more than GA_ON_TARGET_TOL, the bag has walked off its own
    # evidence on purpose and the hold widens to GA_EXTRAP_WIDE. Backtest
    # (2026-12-20 pull, closed loop on the 20 trusted bags): 4.93 -> 4.58
    # mean shots to target; 13 of 316 replay positions move, none at Las
    # Brumas' 3.x (the 3.6 -> 2.3 jump came from the ladder's run mean,
    # closed in 3.27.0). This widens the evidence margin, it is not damping.
    variable GA_EXTRAP_WIDE 1.0
    variable GA_EXTRAP_STREAK 2

    # How many of the newest shots in a row each set a new end of the range
    # in direction dir (-1 finer, 1 coarser) and each missed the target that
    # way (too fast going finer, too slow going coarser).
    proc _extrap_streak {shots dir} {
        variable GA_ON_TARGET_TOL
        set target [_forecast_target]
        set n [llength $shots]
        set k 0
        for {set i 0} {$i < $n - 1} {incr i} {
            set s [lindex $shots $i]
            set g [dict get $s grind]
            set t [dict get $s t_norm]
            foreach o [lrange $shots [expr {$i + 1}] end] {
                set og [dict get $o grind]
                if {$dir < 0 && $og <= $g + 1e-9} { return $k }
                if {$dir > 0 && $og >= $g - 1e-9} { return $k }
            }
            if {$dir < 0 && $t >= $target - $GA_ON_TARGET_TOL} { return $k }
            if {$dir > 0 && $t <= $target + $GA_ON_TARGET_TOL} { return $k }
            incr k
        }
        return $k
    }

    proc _limit_to_evidence {shots value} {
        variable GA_EXTRAP_MARGIN
        variable GA_EXTRAP_WIDE
        variable GA_EXTRAP_STREAK
        set lo ""; set hi ""; set distinct {}
        foreach s $shots {
            if {![dict exists $s grind]} { continue }
            set g [dict get $s grind]
            if {$lo eq "" || $g < $lo} { set lo $g }
            if {$hi eq "" || $g > $hi} { set hi $g }
            if {[lsearch -exact $distinct $g] < 0} { lappend distinct $g }
        }
        if {[llength $distinct] < 2} { return [list $value 0 0] }
        set dir 0
        if {$value < $lo - $GA_EXTRAP_MARGIN} { set dir -1 }
        if {$value > $hi + $GA_EXTRAP_MARGIN} { set dir 1 }
        if {$dir == 0} { return [list $value 0 0] }
        set margin $GA_EXTRAP_MARGIN
        set widened 0
        if {[_extrap_streak $shots $dir] >= $GA_EXTRAP_STREAK} {
            set margin $GA_EXTRAP_WIDE
            set widened 1
        }
        if {$dir < 0} {
            set edge [expr {$lo - $margin}]
            if {$value < $edge} { return [list $edge 1 $widened] }
        } else {
            set edge [expr {$hi + $margin}]
            if {$value > $edge} { return [list $edge 1 $widened] }
        }
        # Inside the widened hold: the value stands, nothing was clamped.
        return [list $value 0 $widened]
    }

    # n=1 / n=2 rungs (also the tripped-regression fallback).
    #
    # v3.11.0 (owner-requested): these rungs use NORMALIZED time, the same
    # series the regression fits. They used raw time before, which made the
    # two halves of the engine answer different questions: the owner's real
    # first shot ran 9.6s but weighed only 22.2g of a 38g target -- had it
    # been allowed to run to yield it would have taken ~16.4s, and THAT is
    # the number that says how far off the grind is. Raw time answered
    # "when was the cup pulled away" instead, and recommended a 3-step move
    # (2.4) where the yield-corrected error justifies half that (3.6).
    #
    # _norm_time returns t_norm == t_raw whenever a shot carries no scale
    # data, so shots without actuals behave exactly as before -- the same
    # convention _weighted_regression has always relied on with ynorm=1.
    # The `normalized` flag reports whether normalization was actually
    # active on the shots THIS rung consumed, so the reason, the Why? row
    # and the Curve view can all say which series produced the number.
    #
    # v3.27.0 -- repeats at one grind are averaged (owner 2026-10-16). Goji
    # ran 28.6 s at 13.0, then 47.6 s at the same 13.0; the ladder read only
    # the newest shot and answered 16.2, three steps past a grind that had
    # just run on target. Two shots at one grind measure that grind twice:
    # when the newest grind was pulled more than once in a row, the step
    # comes from the mean judged time of that run, unless the newest shot
    # itself ran on target. Goji -> 14.7. With one shot at the newest grind
    # the ladder is unchanged. Backtest on the 2026-10-16 pull: 19 of 201
    # positions move (16 with a known ideal: mean miss 0.94 -> 0.45 steps;
    # all 191 scored: 0.57 -> 0.53).

    # Two shots at one grind this many seconds apart (judged time) get the
    # plain "check puck prep" line: shot noise is about 3 s, so 10 s is the
    # puck, not the grind.
    variable GA_SAME_GRIND_SPREAD 10.0

    # The run of shots from index 'start' at that shot's grind: {} past the
    # end, else {grind t count active times next} (t the mean t_norm, next
    # the index after the run).
    proc _grind_run {shots start} {
        set n [llength $shots]
        if {$start >= $n} { return {} }
        set g [dict get [lindex $shots $start] grind]
        set sum 0.0
        set k 0
        set active 0
        set ts {}
        set raw {}
        for {set i $start} {$i < $n} {incr i} {
            set s [lindex $shots $i]
            if {abs([dict get $s grind] - $g) >= 1e-9} { break }
            set sum [expr {$sum + [dict get $s t_norm]}]
            lappend ts [dict get $s t_norm]
            lappend raw [dict get $s t_raw]
            if {[dict get $s norm_active]} { set active 1 }
            incr k
        }
        return [dict create grind $g t [expr {$sum / double($k)}] count $k \
            active $active times $ts raw $raw next $i]
    }

    proc _ladder_small {shots {range {}}} {
        variable GA_S_PER_STEP_DEFAULT
        variable GA_DAMP
        variable GA_SLOPE_MIN
        variable GA_ON_TARGET_TOL
        set target [_forecast_target]
        set n [llength $shots]
        set head [_grind_run $shots 0]
        set grind [dict get $head grind]
        set st [dict get $head t]
        set normalized [dict get $head active]
        set same [dict get $head count]
        set sps $GA_S_PER_STEP_DEFAULT
        set method first_shot
        set rc "First shot"
        # A newest shot that ran on target is the best evidence there is:
        # older shots at its grind never pull it away (review: Baba Budan's
        # 28.6 s at 5.5 went 5.6 -> 4.6 on a run holding a 16.1 s outlier).
        set newest [lindex $shots 0]
        if {$same >= 2 && abs([dict get $newest t_norm] - $target) <= $GA_ON_TARGET_TOL} {
            set same 1
            set st [dict get $newest t_norm]
            set normalized [expr {[dict get $newest norm_active] ? 1 : 0}]
        }
        if {$same >= 2} {
            # A repeat measures this grind directly; the first-shot step
            # from its average. No 2-shot slope against the grind before it:
            # backtested, a run mean against a grind 0.2 away gave Las Brumas
            # a 0.5 s/step "slope" and a jump to the range edge (3.6 -> 2.3).
            set rc "Average of $same shots at [_grind_fmt $grind]"
        } elseif {$n >= 2} {
            # One shot judged at the newest grind: the ladder as before.
            set prev [lindex $shots 1]
            set dg [expr {$grind - [dict get $prev grind]}]
            if {abs($dg) >= 1e-9} {
                set slope [expr {abs(($st - [dict get $prev t_norm]) / double($dg))}]
                if {$slope >= $GA_SLOPE_MIN} {
                    set sps $slope; set method two_shot; set rc "2-shot calibration"
                    if {[dict get $prev norm_active]} { set normalized 1 }
                }
            }
        }
        # Say which time drove the answer whenever it is not the raw one on
        # the clock -- otherwise "9.6s, target 28s, went COARSER" reads as a
        # contradiction.
        if {$normalized} {
            append rc " on normalized time [format %.1f $st]s"
        }
        set change [expr {($st - $target) / double($sps) * $GA_DAMP}]
        # v3.10.0: the ladder is held to the same evidence as the regression.
        # It can bolt too: a 2-shot slope is allowed down to GA_SLOPE_MIN
        # (0.1 s/grind), and dividing a 5-second error by that asks for a
        # 25-step move.
        lassign [_limit_to_evidence $shots [expr {$grind + $change}]] want limited widened
        set next [_forecast_round $want $range]
        set fc [dict create method $method next $next m "" b "" r2 "" r2raw "" \
            n $n normalized $normalized predicted_time "" s_per_step $sps reason_core $rc \
            limited $limited]
        # v3.36.0: only when it happened, so every other dict stays as before.
        if {$widened} { dict set fc widened 1 }
        # v3.27.0: the averaged run, for the plain words (_forecast_rec copies
        # it into the rec as `same_grind`).
        if {$same >= 2} {
            dict set fc same_grind [dict create grind $grind count $same mean $st \
                times [dict get $head times] raw [dict get $head raw]]
        }
        return $fc
    }

    # v3.18.0 -- say when grind cannot reach the target (owner 2026-10-01:
    # "yes, add that as a GrindAdvisor pass"). Lykke Bam Bam on Gentle and
    # sweet, 38 g, target 28 s: four shots from 10.0 down to 5.7 ran 11.1 to
    # 15.5 s, the bag's own regression (n 4, R2 0.77, -0.99 s/grind) puts
    # 28 s at grind -7.7, yet the popup only ever said "finer by 0.5". The
    # profile caps flow on a weak puck, so the shot ends near the same time
    # whatever the grind; the honest answer is "not by grind".
    #
    # Rule: on the regression rung only (n >= GA_MIN_SHOTS, R2 >= GA_R2_MIN,
    # |m| >= GA_M_MIN, so a fit worth believing), the unclamped ideal grind
    # (target - b) / m lies outside the grinder range. Never on first_shot,
    # two_shot or either fallback: a flow-capped pair looks flat (Bam Bam's
    # first pair fitted 0.2 s/step although finer grinds still gained time).
    # The pass also proposed "more than GA_REACH_STEPS finer than the finest
    # grind tried"; the read-only backtest over all 93 regression positions
    # since 2026-06-28 (tools/backtest_reach.py on the 2026-10-02 copy of
    # shots.db) flags Bam Bam's two positions with the range rule ALONE and
    # nothing else, while any steps threshold below 6.5 also flags early
    # n=3 fits of bags that later converged (Chelchele 6.43, Origin
    # Colombia 4.41). So there is no steps constant.
    #
    # v3.18.1 (review): two more gates, neither changes the Bam Bam result.
    #   GA_REACH_TOL       out only when the fit at the range end still
    #                      misses the target by more than this many seconds,
    #                      the same 2 s window Bag Stats calls "on target".
    #                      Without it an ideal of -0.2 (0.6 s short at grind
    #                      0) said "change dose or yield" while `next` was 0.0.
    #   GA_REACH_MIN_GRINDS  at least this many DIFFERENT grinds in the fit:
    #                      3 shots at 2 grinds are pair evidence, the case the
    #                      rule already refuses on two_shot.
    # Bam Bam misses by 7.6 s (n 4, 4 grinds) and 10.3 s (n 3, 3 grinds).
    #
    # The recommendation itself is unchanged: `next` still comes from the
    # ladder. `reach` only names the dead end:
    #   out         1 when the target needs a grind outside the range
    #   assessed    1 when the gates above allowed a verdict at all
    #   g_target    the unclamped ideal grind (normalized time, like m and b)
    #   limit       the range end it falls beyond ("" when inside)
    #   t_at_limit  the fit's time at that end (an extrapolation)
    variable GA_REACH_TOL 2.0
    variable GA_REACH_MIN_GRINDS 3
    # v3.20.0: what "on target" means wherever a shot is called that -- Bag
    # Stats' shots-to-target and the History card's verdict (review: History
    # said "on target" within 1 s, Bag Stats within 2 s, for the same shot).
    variable GA_ON_TARGET_TOL 2.0

    # Shared by the rec and Bag Stats: {} when the ideal grind lies inside
    # lo..hi, else {limit miss} -- the range end it falls beyond and how many
    # seconds the line still misses the target by there. miss is
    # |m * (limit - ideal)|, which equals |target - t_at_limit|.
    proc _reach_miss {m ideal lo hi} {
        # v3.37.1: an open bound ("", _open_range) is never a limit.
        if {$lo ne "" && $ideal < $lo} {
            set lim $lo
        } elseif {$hi ne "" && $ideal > $hi} {
            set lim $hi
        } else {
            return {}
        }
        return [list $lim [expr {abs($m * ($lim - $ideal))}]]
    }

    proc _reach {fc shots gmin gmax} {
        variable GA_REACH_TOL
        variable GA_REACH_MIN_GRINDS
        set out [dict create out 0 assessed 0 g_target "" limit "" t_at_limit ""]
        if {[dict get $fc method] ne "regression" || ![dict exists $fc ideal_raw]} {
            return $out
        }
        set m [dict get $fc m]
        set b [dict get $fc b]
        set gt [dict get $fc ideal_raw]
        if {$m eq "" || $b eq "" || $gt eq ""} { return $out }
        dict set out g_target $gt
        set distinct {}
        foreach s $shots {
            set g [dict get $s grind]
            if {[lsearch -exact $distinct $g] < 0} { lappend distinct $g }
        }
        if {[llength $distinct] < $GA_REACH_MIN_GRINDS} { return $out }
        dict set out assessed 1
        set miss [_reach_miss $m $gt $gmin $gmax]
        if {[llength $miss] == 2} {
            lassign $miss limit secs
            dict set out limit $limit
            dict set out t_at_limit [expr {$m * $limit + $b}]
            if {$secs > $GA_REACH_TOL} { dict set out out 1 }
        }
        return $out
    }

    # 1 when a rec (or a saved one from before v3.18.0, which has no
    # `reach`) says the target is out of reach by grind.
    proc _reach_out {rec} {
        if {![dict exists $rec reach out]} { return 0 }
        if {[dict get $rec reach out] eq "1"} { return 1 }
        return 0
    }

    # The one plain sentence for every surface that names the dead end.
    proc _reach_line {rec} {
        if {![_reach_out $rec]} { return "" }
        return "[_fmt_num [dict get $rec target]] s is out of reach by grind on this bag: change dose or yield instead."
    }

    # v3.37.1: the amber line when a grind of the bag lies outside the range
    # setting (rec key `range_out`), else "" (and for a rec saved before).
    proc _range_line {rec} {
        if {[_dget $rec range_out] eq ""} { return "" }
        set lo [dict get $rec grinder_min]
        set hi [dict get $rec grinder_max]
        set sep "-"
        if {$lo < 0} { set sep " to " }
        return "Your grinder range is set to [_fmt_num $lo]$sep[_fmt_num $hi]. Change it in Grind Advisor."
    }

    # v3.25.0: "Choked: only 2.1 g of 38 g in 50.1 s" when the shot a rec
    # is about choked (_choke_info), else "" (and for a rec saved before
    # 3.25.0, which has no `choke`).
    proc _choke_line {rec} {
        if {![dict exists $rec choke cur] || [dict get $rec choke cur] ne "1"} { return "" }
        set c [dict get $rec choke]
        return "Choked: only [_num1 [dict get $c yield]] g of [_num1 [dict get $c set_yield]] g in [_num1 [dict get $c time]] s"
    }

    # v3.33.0: 1 when a rec is about a variant (another set yield on the
    # usual title, _forecast_rec's new keys) and carries what its words
    # need; a rec from before 3.33.0 never is.
    proc _is_cup_rec {rec} {
        if {[_dget $rec variant] ne "1"} { return 0 }
        foreach k {cup_yield usual_yield actual target next} {
            if {[_to_float [_dget $rec $k]] eq ""} { return 0 }
        }
        return 1
    }

    # v3.37.0: at a counted 30 g shot (rec key `counted`), how its cup ran
    # against its own expected time, in whole seconds: "3 s fast", "2 s
    # slow", "on target" (within GA_ON_TARGET_TOL); "" for any other rec.
    # The cup's time is the converted one taken back to its set yield, so
    # a weighing correction is in it.
    proc _counted_how {rec} {
        variable GA_ON_TARGET_TOL
        variable GA_YIELD_OFFSET_G
        if {[_dget $rec counted] ne "1"} { return "" }
        foreach k {cup_yield cup_expect usual_yield counted_as actual next} {
            if {[_to_float [_dget $rec $k]] eq ""} { return "" }
        }
        set y [dict get $rec cup_yield]
        set t [expr {[dict get $rec counted_as] * ($y + $GA_YIELD_OFFSET_G) \
            / double([dict get $rec usual_yield] + $GA_YIELD_OFFSET_G)}]
        set err [expr {[dict get $rec cup_expect] - $t}]
        if {abs($err) <= $GA_ON_TARGET_TOL} { return "on target" }
        set s [expr {int(round(abs($err)))}]
        if {$err > 0} { return "$s s fast" }
        return "$s s slow"
    }

    # The cup's words (expected time in whole seconds; tenths only in Why?).
    #   line   the popup's time line: "15 s for 20 g out (expect about 20
    #          s): not counted, grind stays 12.6"; outside 15-60 g "45 s
    #          for 65 g out. Not counted: 28 s is for 38 g out"
    #   short  the tile: "20 g out, expect about 20 s: not counted" / "Not
    #          counted: 28 s is for 38 g out"
    proc _cup_words {rec} {
        set y [_num1 [dict get $rec cup_yield]]
        set is "[_num1 [dict get $rec target]] s is for [_num1 [dict get $rec usual_yield]] g out"
        set head "[_num1 [dict get $rec actual]] s for $y g out"
        set ce [_to_float [_dget $rec cup_expect]]
        if {$ce eq ""} {
            return [dict create line "$head. Not counted: $is" short "Not counted: $is"]
        }
        set about [expr {int(round($ce))}]
        return [dict create \
            line "$head (expect about $about s): not counted, grind stays [_grind_fmt [dict get $rec next]]" \
            short "$y g out, expect about $about s: not counted"]
    }

    # The Why? Cup row's value, "" unless the rec is about a variant.
    proc _cup_why {rec} {
        # v3.37.0: a counted 30 g shot: its cup and the time it counted as.
        if {[_counted_how $rec] ne ""} {
            return "[_num1 [dict get $rec cup_yield]] g out, expect [format %.1f [dict get $rec cup_expect]] s; counted as [format %.1f [dict get $rec counted_as]] s at [_num1 [dict get $rec usual_yield]] g"
        }
        if {![_is_cup_rec $rec]} { return "" }
        set y [_num1 [dict get $rec cup_yield]]
        set is "([_num1 [dict get $rec target]] s is for [_num1 [dict get $rec usual_yield]] g out)"
        set ce [_to_float [_dget $rec cup_expect]]
        if {$ce eq ""} { return "Not counted: $y g out, no expected time $is" }
        return "Not counted: $y g out, expect [_num1 $ce] s $is"
    }

    # v3.37.2: the popup's and the tile's words for a shot stopped early
    # (_stopped_info), "" for any other rec; then the technical side.
    proc _stopped_line {rec} {
        if {![dict exists $rec stopped yield]} { return "" }
        set c [dict get $rec stopped]
        return "Stopped early: [_num1 [dict get $c yield]] g of [_num1 [dict get $c set_yield]] g, not judged"
    }
    proc _stopped_txt {rec} {
        if {![dict exists $rec stopped yield]} { return "" }
        set c [dict get $rec stopped]
        return "not judged ([_fmt_num [dict get $c yield]]g of [_fmt_num [dict get $c set_yield]]g in [_fmt_num [dict get $c time]]s)"
    }

    # The technical side, for Why? and Calculation details: advice first
    # (_fit_text clips the end of a Why? value), "" without a choke.
    proc _choke_txt {rec} {
        if {![dict exists $rec choke]} { return "" }
        set c [dict get $rec choke]
        set g [_grind_fmt [dict get $c grind]]
        set what "[_fmt_num [dict get $c yield]]g of [_fmt_num [dict get $c set_yield]]g in [_fmt_num [dict get $c time]]s at $g"
        if {![dict exists $rec choke_floor]} {
            return "not the grind: a shot at $g or finer ran to yield ($what)"
        }
        set fl [_grind_fmt [dict get $rec choke_floor]]
        # v3.27.0: when the choke set the step from a longer time than the
        # one on the clock (_choke_judged), say what it counted as.
        set as ""
        if {[_dget $c stepped] eq "1" && [dict exists $c judged] \
                && [dict get $c judged] > [dict get $c time] + 0.05} {
            set as ", counted as [_num1 [dict get $c judged]]s"
        }
        if {[dict get $c held] eq "1"} {
            if {[dict get $c how] eq "bisect"} {
                return "held coarser than $fl: halfway to [_grind_fmt [dict get $c toward]], the finest grind that flowed ($what)"
            }
            # v3.27.0: the step and "counted as" belong to the floor's choke.
            if {[dict exists $c from grind]} {
                set f [dict get $c from]
                set what "[_fmt_num [dict get $f yield]]g of [_fmt_num [dict get $f set_yield]]g in [_fmt_num [dict get $f time]]s at [_grind_fmt [dict get $f grind]]"
                set as ""
                if {[_dget $c stepped] eq "1" && [dict get $c judged] > [dict get $f time] + 0.05} {
                    set as ", counted as [_num1 [dict get $c judged]]s"
                }
            }
            return "held coarser than $fl: first-shot step from the choke$as ($what)"
        }
        return "next stays coarser than $fl$as ($what)"
    }

    # ==================================================================
    #  Plain words (v3.19.0, design review F15; owner 2026-10-02: "Plain,
    #  tile too", "Both popups"). Barista words up front on the popup, the
    #  main page and Lumen's tile; slope, R2, method and rungs stay behind
    #  Why? and Calculation Details. Built from rec keys only, so a saved rec
    #  from an older version gets the same words at draw time. The technical
    #  `reason`, the method literals and confidence_band stay byte-stable:
    #  Lumen parses them.
    # ==================================================================

    # v3.19.1: a grind setting as the owner's mock writes it: "3.0", "3.25",
    # "5.2" -- _fmt_num keeps a quarter step's two decimals but turned a
    # whole number into "3" ("3.5 -> 3" on the card).
    proc _grind_fmt {v} {
        set s [_fmt_num $v]
        if {$s ne "" && [string first . $s] < 0} { append s ".0" }
        return $s
    }

    # A number as a barista reads it (seconds, grams): one decimal, no ".0".
    proc _num1 {v} {
        set s [format %.1f $v]
        if {[string match "*.0" $s]} { set s [string range $s 0 end-2] }
        return $s
    }

    # Poor / Fair / Good / Excellent (_confidence_band) in plain words.
    proc _band_plain {band} {
        switch -- $band {
            Poor      { return "low" }
            Fair      { return "medium" }
            Good      { return "high" }
            Excellent { return "very high" }
        }
        return ""
    }

    # v3.24.0 (design review F23, word before number): the Why? Confidence
    # row reads "Medium (40%)" (was "40% (medium)"); the bare score when
    # there is no band.
    proc _conf_words {score band} {
        set w [_band_plain $band]
        if {$w eq ""} { return "$score%" }
        return "[string totitle $w] ($score%)"
    }

    # The words every surface shares. Keys:
    #   move       "finer by 0.5" / "coarser by 0.5" / "keep this grind"
    #   conf       "medium confidence, 4 shots" / "first shot on this bag"
    #   band       the confidence_band it came from ("" without one)
    #   time_line  "15.5 s against a 28 s target" -- the time the engine
    #              used: when yield normalization moved it by 0.5 s or
    #              more, "16.4 s yield-adjusted ..." (v3.11.0: the raw
    #              clock time can point the other way)
    #   reach      the out-of-reach sentence, or ""
    #   warning    the channeling warning in plain words, or ""
    #   range      _range_line's sentence (v3.37.1); the key only exists
    #              when a grind of the bag lies outside the range setting
    #   short      one line for a skin tile, about 55 characters at most
    #              (Lumen's tile note is one line of ~560 px)
    proc _plain_words {rec} {
        # v3.20.0: `used` / `adj` -- the shot time the engine judged and
        # whether that is the yield-adjusted time -- so the History card's
        # fast / slow word agrees with the move (review: "1 s fast" next to
        # "coarser by 0.1" when the adjusted time was 28.3 s).
        set out [dict create move "" conf "" band "" time_line "" reach "" warning "" short "" used "" adj 0 choke ""]
        if {![dict exists $rec ok] || ![dict get $rec ok]} { return $out }
        set grind [dict get $rec grind]
        set next  [dict get $rec next]
        set delta [expr {$next - $grind}]
        if {abs($delta) < 0.001} {
            set move "keep this grind"
            set go "keep this grind"
        } elseif {$delta < 0} {
            set move "finer by [_grind_fmt [expr {abs($delta)}]]"
            set go "go finer"
        } else {
            set move "coarser by [_grind_fmt [expr {abs($delta)}]]"
            set go "go coarser"
        }
        dict set out move $move

        set n [_dget $rec n]
        set band [_dget $rec confidence_band]
        dict set out band $band
        set bw [_band_plain $band]
        # v3.19.1: n is the shots the forecast USED (outliers left out); the
        # card's recipe line counts every shot of the bag ("shot 5 on this
        # bag"), so say "4 of 5 shots" rather than two different counts.
        set cnt ""
        if {$n ne ""} {
            set cnt [_plural $n shot]
            set bs [_dget $rec bag_shot]
            if {[string is integer -strict $bs] && [string is integer -strict $n] && $bs > $n} {
                set cnt "$n of $bs shots"
            }
        }
        if {$bw ne "" && $n ne ""} {
            dict set out conf "$bw confidence, $cnt"
        } elseif {$n eq "1"} {
            dict set out conf "first shot on this bag"
        } elseif {$n ne ""} {
            dict set out conf "[_plural $n shot] on this bag"
        }

        set actual [dict get $rec actual]
        set used $actual
        set adj 0
        # v3.33.0: a variant is judged on nothing (shots[0] is the bag's
        # previous shot, never this one).
        set var [_is_cup_rec $rec]
        # v3.37.0: a counted 30 g shot is told at its own clock time against
        # its cup's expected time (_counted_how); the move is the fit's.
        set chow [_counted_how $rec]
        if {[_dget $rec normalized] eq "1" && !$var && [_dget $rec counted] ne "1"} {
            set s0 {}
            catch { set s0 [lindex [dict get $rec shots] 0] }
            if {[dict exists $s0 t_norm] && [dict exists $s0 t_raw] \
                    && abs([dict get $s0 t_raw] - $actual) < 0.05 \
                    && abs([dict get $s0 t_norm] - $actual) >= 0.5} {
                set used [dict get $s0 t_norm]
                set adj 1
            }
        }
        dict set out used $used
        dict set out adj $adj
        # v3.27.0: the ladder averaged a run of shots at one grind
        # (_grind_run). The popup and the tile name that average; `used`
        # stays this shot's own time, because History lists shots.
        set sg {}
        if {[dict exists $rec same_grind count] && [dict get $rec same_grind count] >= 2} {
            set sg [dict get $rec same_grind]
        }
        set tgt [_num1 [dict get $rec target]]
        set cw {}
        set chead ""
        if {$var} {
            set cw [_cup_words $rec]
            dict set out time_line [dict get $cw line]
        } elseif {[dict size $sg] > 0} {
            # v3.37.0 (final review): a counted 30 g shot in a run at one
            # grind is told by the run's average too (v3.27.0's rule).
            dict set out time_line "[_num1 [dict get $sg mean]] s on average over [dict get $sg count] shots at [_grind_fmt [dict get $sg grind]], against a $tgt s target"
        } elseif {$chow ne ""} {
            set chead "[_num1 $actual] s for [_num1 [dict get $rec cup_yield]] g out"
            set cabout [expr {int(round([dict get $rec cup_expect]))}]
            dict set out time_line "$chead (expect about $cabout s): $chow, $move"
        } elseif {$adj} {
            dict set out time_line "[_num1 $used] s yield-adjusted against a $tgt s target"
        } else {
            dict set out time_line "[_num1 $used] s against a $tgt s target"
        }
        # v3.25.0: a choked shot says so first: its time is when it was
        # stopped, so "50.1 s against a 28 s target" undersold it.
        set choke [_choke_line $rec]
        dict set out choke $choke
        if {$choke ne ""} {
            dict set out time_line "$choke, $go"
        }
        # v3.37.2: a shot stopped early is judged on nothing.
        set stop [_stopped_line $rec]
        if {$stop ne ""} { dict set out time_line $stop }
        # v3.36.1 (owner 2026-12-20: 'Say "back to 13.3"'): a not-counted
        # shot pulled at another grind than the bag's names the bag's grind
        # ("back to 13.3"), not a move it never measured ("coarser by 0.3").
        # A choke keeps its words: it sets a real bound on the bag.
        if {$var && $choke eq "" && abs($delta) >= 0.001} {
            dict set out move "back to [_grind_fmt $next]"
        }

        dict set out reach [_reach_line $rec]
        set rline [_range_line $rec]
        if {$rline ne ""} { dict set out range $rline }
        # The rule (_channel_warning) is "much faster than the recent shots
        # at about this grind": say that, then the likely cause.
        # v3.37.2: not of a shot stopped early, whose time says nothing.
        if {$stop ne ""} {
            dict set out warning ""
        } elseif {[dict exists $rec channel_warning]} {
            dict set out warning "Much faster than recent shots at this grind: check puck prep"
        } elseif {[dict size $sg] > 0} {
            # v3.27.0: shots at one grind far apart are the puck, not the
            # grind (Goji at 13.0: 28.6 s, then 47.6 s). Only when the newest
            # shot is the far one (review: an older outlier must not repeat
            # the line on every later shot), in clock times as History shows.
            variable GA_SAME_GRIND_SPREAD
            set tn [dict get $sg times]
            set ts [lsort -real $tn]
            set lo [lindex $ts 0]
            set hi [lindex $ts end]
            set t0 [lindex $tn 0]
            if {$hi - $lo >= $GA_SAME_GRIND_SPREAD && ($t0 == $lo || $t0 == $hi)} {
                set rs $tn
                if {[dict exists $sg raw] && [llength [dict get $sg raw]] == [llength $tn]} {
                    set rs [dict get $sg raw]
                }
                set rs [lsort -real $rs]
                if {[llength $rs] == 2} {
                    dict set out warning "Same grind ran [_num1 [lindex $rs 0]] s and [_num1 [lindex $rs end]] s: check puck prep"
                } else {
                    dict set out warning "Same grind ran [_num1 [lindex $rs 0]] s to [_num1 [lindex $rs end]] s: check puck prep"
                }
            }
        }
        # v3.33.0: a variant's tile names the cup (the out-of-reach alert
        # stays on the popup); a choke still leads.
        if {[_reach_out $rec] && !$var} {
            dict set out short "$tgt s is out of reach by grind: change dose or yield"
        } elseif {$choke ne ""} {
            dict set out short "$choke, $go"
        } elseif {$stop ne ""} {
            dict set out short $stop
        } elseif {$var} {
            dict set out short [dict get $cw short]
        } elseif {[dict size $sg] > 0} {
            dict set out short "[_num1 [dict get $sg mean]] s average of [dict get $sg count] shots, target $tgt s: $go"
        } elseif {$chow ne ""} {
            dict set out short "$chead, expect about $cabout s: $go"
        } elseif {$adj} {
            # v3.19.1: label the adjusted time here too -- next to the LAST
            # SHOT card's clock time a bare 26.2 s reads as a contradiction.
            dict set out short "[_num1 $used] s yield-adjusted, target $tgt s: $go"
        } else {
            dict set out short "[_num1 $used] s, target $tgt s: $go"
        }
        return $out
    }

    # Calculation Details wording: the technical side of the same fact.
    proc _reach_txt {rec} {
        variable GA_REACH_MIN_GRINDS
        variable GA_REACH_TOL
        if {![dict exists $rec reach out]} { return "n/a (saved before v3.18.0)" }
        if {[dict exists $rec reach assessed] && ![dict get $rec reach assessed]} {
            return "not assessed (fewer than $GA_REACH_MIN_GRINDS different grinds tried)"
        }
        set tgt [_fmt_num [dict get $rec target]]
        set lim [_dget [dict get $rec reach] limit]
        if {[_reach_out $rec]} {
            return "out of the grinder range: at [_fmt_num $lim] the fit predicts [format %.1f [dict get $rec reach t_at_limit]]s against a ${tgt}s target. Change dose or yield instead."
        }
        if {$lim ne ""} {
            return "at the grinder's end: at [_fmt_num $lim] the fit predicts [format %.1f [dict get $rec reach t_at_limit]]s, within [_fmt_num $GA_REACH_TOL]s of the ${tgt}s target"
        }
        if {[_dget $rec range_out] ne ""} {
            return "not limited: a grind of this bag is outside the range setting"
        }
        return "inside the grinder range"
    }

    # The ladder: choose the rung by eligible count n.
    proc _compute_forecast {shots {range {}}} {
        variable GA_MIN_SHOTS
        variable GA_M_MIN
        variable GA_R2_MIN
        set target [_forecast_target]
        set n [llength $shots]
        if {$n >= $GA_MIN_SHOTS} {
            set reg [_weighted_regression $shots 1]
            if {[dict get $reg ok]} {
                set m [dict get $reg m]; set b [dict get $reg b]
                if {abs($m) >= $GA_M_MIN} {
                    # GUARD 1 (v3.10.0): does the fit explain anything at all?
                    #
                    # |m| >= GA_M_MIN only rejects a FLAT line. Noise produces
                    # a steep one just as easily -- Sure Shot fitted -0.62
                    # s/grind through shots whose R2 was -0.05, worse than no
                    # line at all. A slope that confident out of data that
                    # scattered is not measuring the bean, it is measuring the
                    # puck prep. Hand back to the ladder, which at least only
                    # claims to be nudging from the last shot.
                    set r2 [dict get $reg r2]
                    if {$r2 ne "" && $r2 < $GA_R2_MIN} {
                        set fb [_ladder_small $shots $range]
                        dict set fb method regression_untrusted
                        dict set fb n $n
                        dict set fb r2 $r2
                        dict set fb reason_core \
                            "Shot times are not tracking grind on this bag (R2 [format %.2f $r2] over $n shots), so the fit was not used"
                        return $fb
                    }

                    # GUARD 1b (v3.31.5): a coarser grind never runs slower.
                    #
                    # The two checks above test how steep and how tidy the
                    # line is, never which way it points. White bag on
                    # 2026-12-01: 12.0 ran 24.7 s, then 11.4 ran 15.0 s and
                    # 11.0 ran 15.2 s, so three shots fitted +9.55 s/grind at
                    # R2 0.83 and a shot 13 s fast was told "coarser by 1.5".
                    # The ladder steps from the last shot toward the target
                    # only. r2 stays empty: the refused fit's R2 must not
                    # reach the Curve view's wording.
                    if {$m > 0} {
                        set fb [_ladder_small $shots $range]
                        dict set fb method regression_untrusted
                        dict set fb n $n
                        dict set fb reason_core \
                            "Shot times got slower as the grind got coarser on this bag (slope [format %+.2f $m] s/grind over $n shots), so the fit was not used"
                        return $fb
                    }

                    # GUARD 2 (v3.10.0): stay on ground this bag has been
                    # pulled on. See _limit_to_evidence.
                    set ideal [expr {($target - $b) / double($m)}]
                    lassign [_limit_to_evidence $shots $ideal] want limited widened
                    set next [_forecast_round $want $range]
                    set pred [expr {$m*$next + $b}]
                    set regraw [_weighted_regression $shots 0]
                    set r2raw [expr {[dict get $regraw ok] ? [dict get $regraw r2] : ""}]
                    set core "Regression over $n shots"
                    if {$limited} {
                        append core ", held to the grind range actually tried"
                    }
                    # v3.36.0: `widened` only when it happened.
                    set wkey {}
                    if {$widened} { set wkey [list widened 1] }
                    return [dict create method regression next $next m $m b $b \
                        r2 $r2 r2raw $r2raw n $n \
                        normalized [dict get $reg normalized] \
                        predicted_time $pred s_per_step "" \
                        limited $limited ideal_raw $ideal \
                        reason_core $core {*}$wkey]
                }
                set why "slope [format %.2f $m] too flat"
            } else {
                set why [dict get $reg why]
            }
            set fb [_ladder_small $shots $range]
            dict set fb method regression_fallback
            dict set fb reason_core "Regression fallback: $why"
            dict set fb n $n
            return $fb
        }
        return [_ladder_small $shots $range]
    }

    proc _forecast_reason {fc next} {
        set core [dict get $fc reason_core]
        if {[dict get $fc method] eq "regression"} {
            return "$core (slope [format %.2f [dict get $fc m]] s/grind, predicts [format %.1f [dict get $fc predicted_time]]s at [format %.1f $next])."
        }
        set out "$core (s/step [format %.1f [dict get $fc s_per_step]])"
        # v3.10.0: say when the answer was pulled back to the tried range,
        # rather than quietly returning a different number than was computed.
        if {[dict exists $fc limited] && [dict get $fc limited]} {
            append out ", held to the grind range actually tried"
        }
        return "$out."
    }

    # Every rung _compute_forecast can set must have an arm here. v3.10.0 added
    # regression_untrusted and did not add one, so the raw dict key reached the
    # UI: the Why? dialog's Method row read "regression_untrusted", and the
    # Lumen skin's method chip -- which has its own map with the same gap --
    # showed a truncated "regression_unt...".
    #
    # The default arm no longer hands back the key verbatim. A rung added later
    # degrades to readable words instead of leaking an internal identifier
    # again. It is a net, not a substitute for the arm: add the arm.
    proc _forecast_method_label {method} {
        switch -- $method {
            first_shot           { return "First shot" }
            two_shot             { return "2-shot calibration" }
            regression           { return "Regression forecast" }
            regression_fallback  { return "Regression fallback (pairwise)" }
            regression_untrusted { return "Regression not trusted (ladder)" }
        }
        if {$method eq ""} { return "" }
        return [string totitle [string map {_ " "} $method]]
    }

    proc _forecast_excluded_txt {rec} {
        set ex [expr {[dict exists $rec excluded] ? [dict get $rec excluded] : 0}]
        # v3.23.0 (F21): "1 outlier" / "2 outliers" (was "outlier(s)").
        if {$ex > 0} { return ", [_plural $ex outlier] excluded" }
        return ""
    }

    proc _forecast_r2_txt {rec} {
        set r2 [_dget $rec r2]
        if {$r2 eq ""} { return "n/a" }
        set out [format %.2f $r2]
        set r2r [_dget $rec r2raw]
        if {[dict get $rec normalized] && $r2r ne "" && $r2r ne $r2} {
            append out " (normalized; raw [format %.2f $r2r])"
        }
        return $out
    }

    # Full recommendation dict for the shot at row index 'pos', using the
    # current-bag eligible dataset from pos onward.
    proc _forecast_rec {rows fields pos} {
        variable GA_S_PER_STEP_DEFAULT
        variable GA_DAMP
        variable GA_ON_TARGET_TOL
        set cur [_shot_from_row [lindex $rows $pos]]
        if {[dict size $cur] == 0} { return {} }
        # v3.38.0: a bag pulled on both sides of a logged recalibration is
        # read on this shot's dial. The range bounds (v3.37.1) are still
        # judged on what the dial read, so they come from the rows as given.
        set dial [_bag_on_dial $rows $pos]
        set twodials [expr {[dict get $dial moved] > 0 || [dict get $dial left] > 0}]
        if {$twodials} {
            set broken [_dget [_bag_forecast_shots $rows $fields $pos] range_out]
            set rows [dict get $dial rows]
        }
        set elig [_bag_forecast_shots $rows $fields $pos]
        if {!$twodials} { set broken [_dget $elig range_out] }
        set shots [dict get $elig shots]
        set cchoke [_choke_info [lindex $rows $pos]]
        # v3.33.0: 1 when this shot is a variant (_variant_skip, the test
        # _bag_forecast_shots just made): it moved nothing, so `next` is the
        # bag's forecast without it, or its own grind on a bag with no
        # counted shot yet.
        set tk ""
        set cvar [_variant_skip [lindex $rows $pos] [lrange $rows $pos end] $fields [lindex $rows $pos] tk]
        # v3.27.0: 1 when a choke's judged time set the step (Why? says so).
        set cstep 0
        # v3.37.2: set when the only shot to go by was stopped early.
        set cstop {}
        if {[llength $shots] == 0} {
            lassign [_norm_time [lindex $rows $pos]] tn ac
            if {$tn eq ""} { set tn [dict get $cur duration]; set ac 0 }
            # v3.27.0: a choke steps from the time it stands for, not from
            # the moment it was stopped (_choke_judged).
            if {[dict size $cchoke] > 0} {
                set tn [_choke_judged $cchoke]
                set ac 0
                set cstep 1
            } elseif {!$cvar} {
                set cstop [_stopped_info [lindex $rows $pos]]
            }
            set shots [list [dict create grind [dict get $cur grind] \
                t_raw [dict get $cur duration] t_norm $tn norm_active $ac]]
        }
        # v3.37.1: the range without the bounds this bag's own grinds break.
        set range [_open_range $broken]
        set fc [_compute_forecast $shots $range]
        set grind [dict get $cur grind]
        set actual [dict get $cur duration]
        set target [_forecast_target]
        if {$cvar && [llength [dict get $elig shots]] == 0} { dict set fc next $grind }
        # v3.37.2: a shot stopped early moves nothing (an older choke's floor,
        # below, still can).
        if {[dict size $cstop] > 0} { dict set fc next $grind }
        set next [dict get $fc next]
        # v3.25.0: never hand back a grind that choked on this bag, or
        # anything finer (_choke_info). When the ladder or the fit lands
        # there, go halfway from the choke to the finest grind that flowed
        # (a shot the forecast used, coarser than the choke, that ran fast
        # or on target); with none, take the first-shot step from the choke
        # itself (the rule that took Coffee Collective Reshad from a 5.5
        # choke to 25.6 s at 9.2 on 2026-08-23). The choke is never
        # evidence: n, the slope and the reason's wording stay the ladder's.
        lassign [_bag_choke_floor $rows $pos [dict get $elig shots]] floor fchoke
        set held 0
        set how ""
        set toward ""
        if {$floor ne "" && $next <= $floor} {
            foreach s $shots {
                set g [dict get $s grind]
                if {$g > $floor && [dict get $s t_norm] <= $target + $GA_ON_TARGET_TOL} {
                    if {$toward eq "" || $g < $toward} { set toward $g }
                }
            }
            if {$toward ne ""} {
                set want [expr {($floor + $toward) / 2.0}]
                set how bisect
            } else {
                set want [expr {$floor + ([_choke_judged $fchoke] - $target) \
                    / double($GA_S_PER_STEP_DEFAULT) * $GA_DAMP}]
                set how step
            }
            set want [_forecast_round $want $range]
            if {$want <= $floor} {
                set want [_forecast_round [expr {$floor + [_safe_rounding_increment]}] $range]
            }
            if {$want > $next} {
                set next $want
                set held 1
                if {$how eq "step"} { set cstep 1 }
                dict set fc next $next
                if {[dict get $fc method] eq "regression"} {
                    dict set fc predicted_time [expr {[dict get $fc m] * $next + [dict get $fc b]}]
                }
            }
        }
        lassign [_grinder_range] gmin gmax
        set r2raw [expr {[dict exists $fc r2raw] ? [dict get $fc r2raw] : ""}]
        # v3.23.0: the key is text, picked with if (never `expr ?:`).
        set bag_key ""
        if {[dict exists $cur bag_key]} { set bag_key [dict get $cur bag_key] }
        set rec [dict create ok 1 \
            grind $grind actual $actual target $target next $next \
            error [expr {$target - $actual}] \
            reason [_forecast_reason $fc $next] \
            shots $shots \
            bag_key $bag_key \
            method [dict get $fc method] \
            m [dict get $fc m] b [dict get $fc b] r2 [dict get $fc r2] r2raw $r2raw \
            n [dict get $fc n] normalized [dict get $fc normalized] \
            excluded [dict get $elig excluded] \
            predicted_time [dict get $fc predicted_time] \
            s_per_step [dict get $fc s_per_step] \
            rounding_increment [_safe_rounding_increment] \
            grinder_min $gmin grinder_max $gmax]
        # v3.18.0: here, not in _decorate_rec, so History cards, the per-bag
        # recommendation cache and the saved rec all carry it.
        dict set rec reach [_reach $fc $shots {*}$range]
        # v3.37.1: NEW key, the bounds dropped (min / max), only when one was
        # (Lumen reads it nowhere; read with dict exists).
        if {[llength $broken] > 0} { dict set rec range_out $broken }
        # v3.38.0: NEW key {moved left by}, only when the bag was read on one
        # dial (Lumen reads it nowhere; read with dict exists).
        if {$twodials} {
            dict unset dial rows
            dict set rec dial $dial
        }
        # v3.37.2: NEW key {time yield set_yield}, only at a shot stopped
        # early (Lumen reads it nowhere; read with dict exists).
        if {[dict size $cstop] > 0} { dict set rec stopped $cstop }
        # v3.36.0: NEW key, 1 when the evidence hold was widened (Lumen reads
        # it nowhere; read with dict exists).
        if {[dict exists $fc widened] && [dict get $fc widened]} { dict set rec widened 1 }
        # v3.25.0: NEW keys (Lumen reads neither; read with dict exists).
        #   choke_floor  the coarsest unrefuted choked grind on this bag
        #   choke        cur 1 when THIS shot choked (then its numbers),
        #                else the floor's choke; held 1 when the floor moved
        #                `next`, how bisect / step, toward the grind halved to
        if {$floor ne ""} { dict set rec choke_floor $floor }
        if {[dict size $cchoke] > 0 || $floor ne ""} {
            set c $fchoke
            set iscur 0
            if {[dict size $cchoke] > 0} { set c $cchoke; set iscur 1 }
            dict set c cur $iscur
            dict set c held $held
            dict set c how $how
            dict set c toward $toward
            # v3.27.0: the time the choke stands for in a step, and whether
            # it set this step (held from the floor, or the choke alone).
            dict set c judged [_choke_judged $c]
            # A held step comes from the floor's choke: carry its numbers so
            # Why? describes the one shot it counted (review).
            if {$held && $how eq "step"} {
                dict set c judged [_choke_judged $fchoke]
                dict set c from [dict create grind [dict get $fchoke grind] \
                    time [dict get $fchoke time] yield [dict get $fchoke yield] \
                    set_yield [dict get $fchoke set_yield]]
            }
            dict set c stepped $cstep
            dict set rec choke $c
        }
        # v3.27.0: NEW key. same_grind {grind count mean times} when the
        # ladder averaged a run of shots at one grind (_grind_run).
        if {[dict exists $fc same_grind]} {
            dict set rec same_grind [dict get $fc same_grind]
        }
        # v3.33.0: NEW keys at a variant (Lumen reads none; dict exists):
        #   variant 1, cup_yield (its set yield), cup_expect (seconds that
        #   cup is expected at, "" outside GA_YIELD_MIN_G..GA_YIELD_MAX_G),
        #   usual_yield (what the target time is for).
        if {$cvar} {
            set crow [lindex $rows $pos]
            set y [_to_float [_dget $crow set_yield]]
            set u [_usual_yield [_dget $crow profile]]
            dict set rec variant 1
            dict set rec cup_yield $y
            dict set rec cup_expect [_cup_expect $y $u]
            dict set rec usual_yield $u
        } elseif {[_counts_converted [lindex $rows $pos]] && ![_is_outlier [lindex $rows $pos]]} {
            # v3.37.0: NEW keys at a counted 30 g shot (Lumen reads none;
            # dict exists): counted 1, counted_as (its converted time), and
            # the cup keys above, without `variant`.
            set crow [lindex $rows $pos]
            set y [_to_float [_dget $crow set_yield]]
            set u [_usual_yield [_dget $crow profile]]
            dict set rec counted 1
            dict set rec counted_as [lindex [_norm_time $crow] 0]
            dict set rec cup_yield $y
            dict set rec cup_expect [_cup_expect $y $u]
            dict set rec usual_yield $u
        }
        return $rec
    }

    # Round to the configured increment.
    #
    # v3.10.2: the multiply is where 2.4 stopped being 2.4. round(2.43/0.1) is
    # 24, and 24 * 0.1 is the next representable double ABOVE 2.4 -- it prints
    # as 2.4000000000000004. Seen on the tablet in
    #
    #   GrindAdvisor: refresh_from_history: SDB resynced, recomputed:
    #   2.4000000000000004
    #
    # That was never only cosmetic. This value becomes `next` in the rec dict,
    # which is written to last_recommendation.tdb and handed to the skin and to
    # ShotHistoryEditor. Every DISPLAY path happened to format it, so the
    # artifact stayed hidden until refresh_from_history's summary -- which
    # interpolated it raw -- started being printed on ShotHistoryEditor's
    # result pages.
    #
    # Fixed at the source so the artifact never enters the dict at all, rather
    # than in the one string that happened to reveal it. Snapping through a
    # fixed-precision string returns the closest double to the decimal the
    # user actually set: no grinder increment is anywhere near as fine as
    # 1e-6, so nothing real is lost.
    proc _round_grind {value} {
        set inc [_safe_rounding_increment]
        set out [expr {round($value / double($inc)) * double($inc)}]
        # Also collapses the -0.0 that a tiny negative would otherwise carry
        # into every downstream format as "-0.0".
        if {$out == 0} { return 0.0 }
        return [expr {double([format %.6f $out])}]
    }

    proc _safe_rounding_increment {} {
        set inc [_to_float [_setting grind_rounding_increment 0.5]]
        if {$inc eq "" || $inc <= 0} { return 0.5 }
        return $inc
    }

    proc _grinder_range {} {
        set lo [_to_float [_setting grinder_min 0]]
        set hi [_to_float [_setting grinder_max 50]]
        if {$lo eq ""} { set lo 0.0 }
        if {$hi eq ""} { set hi 50.0 }
        if {$lo > $hi} {
            set tmp $lo
            set lo $hi
            set hi $tmp
        }
        return [list $lo $hi]
    }

    # v3.37.1 -- a grinder outside the set range. The range is a setting most
    # people never open (0-50), and every answer was clamped to it: a first
    # shot at 65 got "65 -> 50, finer by 15". A grind that was really pulled
    # proves the bound it lies beyond wrong, so for that bag the bound is
    # dropped (no clamp to it, no reach test against it) and the popup says
    # so (_range_line). The other bound holds. Judged on what the dial read,
    # never on a grind translated to today's dial (_recal_onedial).

    # Which bounds these grinds break: {}, min, max or both.
    proc _range_out {grinds} {
        lassign [_grinder_range] lo hi
        set out {}
        foreach g $grinds {
            if {$g < $lo && "min" ni $out} { lappend out min }
            if {$g > $hi && "max" ni $out} { lappend out max }
        }
        return [lsort -decreasing $out]
    }

    # The range as {lo hi} with each bound in `broken` open ("").
    proc _open_range {broken} {
        lassign [_grinder_range] lo hi
        if {"min" in $broken} { set lo "" }
        if {"max" in $broken} { set hi "" }
        return [list $lo $hi]
    }

    # range: an _open_range, or nothing for the setting as it stands.
    proc _clamp_grind {value {range {}}} {
        if {[llength $range] != 2} { set range [_grinder_range] }
        lassign $range lo hi
        if {$lo ne "" && $value < $lo} { return $lo }
        if {$hi ne "" && $value > $hi} { return $hi }
        return $value
    }

    # ==================================================================
    #  SDB discovery  (defensive, read-only)
    # ==================================================================

    # v3.30.0 (de1app PR #370 review): GA asks SDB for its database instead
    # of scanning folders. Where the shots came from, for Diagnostics.
    variable _sdb_source "not looked up yet"
    variable _own_db_path ""

    proc locate_shot_source {} {
        variable _own_db
        variable _own_db_path
        variable _sdb_source

        # 1) SDB's own open connection (GA only ever SELECTs on it).
        set h [_sdb_handle]
        if {$h ne ""} {
            lassign [_find_shot_table $h] t f
            if {$t ne ""} {
                set _sdb_source "SDB connection $h"
                return [list $h $t $f]
            }
        }

        # 2) If we already opened our own read-only connection, reuse it.
        if {[_is_db $_own_db]} {
            lassign [_find_shot_table $_own_db] t f
            if {$t ne ""} {
                set _sdb_source "read-only file $_own_db_path"
                return [list $_own_db $t $f]
            }
        }

        # 3) Open our own read-only connection to SDB's database file.
        set path [_sdb_db_path]
        set opened [_open_readonly $path]
        if {$opened} {
            lassign [_find_shot_table $_own_db] t f
            if {$t ne ""} {
                set _sdb_source "read-only file $path"
                return [list $_own_db $t $f]
            }
        }

        if {![file isfile $path]} {
            set _sdb_source "not found ($path)"
        } elseif {!$opened} {
            set _sdb_source "could not open $path read-only (see the log)"
        } else {
            set _sdb_source "no shot table in $path"
        }
        return [list "" "" ""]
    }

    # SDB's database file. db_path is a proc in SDB (1.26 on the tablet and
    # upstream) and needs SDB's db_path setting, which SDB's peek loads;
    # without either, SDB's own default file. SDB still roots shots.db at
    # [homedir], even upstream, so this is deliberately NOT the data root.
    proc _sdb_db_path {} {
        if {[llength [info procs ::plugins::SDB::db_path]] \
                && [info exists ::plugins::SDB::settings(db_path)]} {
            if {![catch { ::plugins::SDB::db_path } p]} { return $p }
            msg -WARNING "GrindAdvisor: SDB's db_path failed ($p); using SDB's default file"
        }
        return [file join [homedir] plugins SDB shots.db]
    }

    # SDB's own open connection, or "". SDB opens it as `sqlite3 db ...` in
    # its namespace, which Tcl creates as the global ::db; resolving `db`
    # from SDB's namespace is exactly what SDB's own `db eval` calls run.
    # Only once SDB is loaded: `namespace eval` would create the namespace.
    proc _sdb_handle {} {
        if {![llength [info commands ::plugins::loaded]] || ![::plugins::loaded SDB]} { return "" }
        set h [namespace eval ::plugins::SDB { namespace which -command db }]
        if {[_is_db $h]} { return $h }
        return ""
    }

    proc _is_db {handle} {
        if {$handle eq ""} { return 0 }
        if {![llength [info commands $handle]]} { return 0 }
        return [expr {![catch { $handle eval {SELECT 1} }]}]
    }

    # v3.30.0 (owner 2026-10-20): a true read-only handle or nothing. The
    # old read-write retry for sqlite builds without -readonly is gone, so
    # GA can never hold a writable handle on SDB's file.
    proc _open_readonly {path} {
        variable _own_db
        variable _own_db_path
        if {$path eq "" || ![file isfile $path]} { return 0 }
        if {[llength [info commands $_own_db]] && [catch { $_own_db close } err]} {
            msg -WARNING "GrindAdvisor: could not close the read-only SDB handle: $err"
        }
        set _own_db_path ""
        if {[catch { sqlite3 $_own_db $path -readonly true } err]} {
            msg -WARNING "GrindAdvisor: could not open '$path' read-only: $err"
            return 0
        }
        set _own_db_path $path
        return 1
    }

    # ------------------------------------------------------------------
    #  Schema inspection
    # ------------------------------------------------------------------

    proc _tables {db} {
        set t {}
        catch {
            $db eval {SELECT name FROM sqlite_master
                      WHERE type IN ('table','view') AND name NOT LIKE 'sqlite_%'} r {
                lappend t $r(name)
            }
        }
        return $t
    }

    proc _columns {db table} {
        set cols {}
        catch {
            $db eval "PRAGMA table_info([_q $table])" r {
                lappend cols $r(name)
            }
        }
        return $cols
    }

    # Choose the table whose columns best match a real shot record. We require
    # at least a grind column and a shot-duration column, and reward having a
    # timestamp so we can order by recency.
    proc _find_shot_table {db} {
        set best_table ""
        set best_fields {}
        set best_score -1
        foreach t [_tables $db] {
            set cols [_columns $db $t]
            if {[llength $cols] == 0} { continue }
            set f [_resolve_fields $cols]
            if {![dict exists $f grind] || ![dict exists $f duration]} { continue }
            set score [dict size $f]
            if {[dict exists $f timestamp]} { incr score 2 }
            if {$score > $best_score} {
                set best_score $score
                set best_table $t
                set best_fields $f
            }
        }
        return [list $best_table $best_fields]
    }

    # Map logical fields -> actual column names. Resolves in an order that
    # lets the timestamp claim a "clock"/"time" column before duration's
    # generic fallback can grab it; already-assigned columns are skipped.
    proc _resolve_fields {cols} {
        variable field_patterns
        set assigned {}
        set result {}
        foreach field {grind dose set_yield actual_yield actual_dose timestamp duration profile bev_type filename removed} {
            foreach pat $field_patterns($field) {
                foreach c $cols {
                    if {[dict exists $assigned $c]} { continue }
                    if {[regexp -nocase -- $pat $c]} {
                        dict set result $field $c
                        dict set assigned $c 1
                        break
                    }
                }
                if {[dict exists $result $field]} { break }
            }
        }
        set bag_fields [_resolve_bag_fields $cols]
        if {[dict size $bag_fields] > 0} {
            dict set result bag_fields $bag_fields
        }
        return $result
    }

    proc _resolve_bag_fields {cols} {
        variable bag_field_patterns
        variable bag_field_cols
        set result {}
        foreach field {bean roaster origin roast_date} {
            foreach pat $bag_field_patterns($field) {
                foreach c $cols {
                    if {[regexp -nocase -- $pat $c]} {
                        dict set result $field $c
                        break
                    }
                }
                if {[dict exists $result $field]} { break }
            }
        }
        # Cache the field->column mapping so current_bag_key can build the
        # live key WITHOUT reopening the database. The skin may ask whether a
        # recommendation is still current on every UI refresh, and that path
        # must never touch the filesystem.
        set bag_field_cols $result
        return $result
    }

    proc _fetch_recent {db table fields limit} {
        set sel {}
        set order {}
        set selected {}
        foreach field {grind duration dose set_yield actual_yield actual_dose timestamp profile bev_type filename removed} {
            if {[dict exists $fields $field]} {
                set col [dict get $fields $field]
                if {![dict exists $selected $col]} {
                    lappend sel [_q $col]
                    dict set selected $col 1
                }
                lappend order $field
            }
        }
        set bag_order {}
        if {[dict exists $fields bag_fields]} {
            foreach {field col} [dict get $fields bag_fields] {
                if {![dict exists $selected $col]} {
                    lappend sel [_q $col]
                    dict set selected $col 1
                }
                lappend bag_order [list $field $col]
            }
        }
        set gcol [_q [dict get $fields grind]]
        set dcol [_q [dict get $fields duration]]

        # Views can expose shot data without a rowid. If there is a timestamp,
        # use it for ordering and stable ids so table/view discovery stays safe.
        set include_rowid [expr {![dict exists $fields timestamp]}]
        if {$include_rowid} {
            set q "SELECT rowid AS __rid, [join $sel {, }] FROM [_q $table]"
        } else {
            set q "SELECT [join $sel {, }] FROM [_q $table]"
        }
        append q " WHERE $gcol IS NOT NULL AND $dcol IS NOT NULL"
        # v2.1.1: honor SDB's own deleted-shot flag. SDB's resync marks rows
        # whose history file vanished with removed=1 (it never deletes rows),
        # so filtering here keeps deleted shots out without touching SDB.
        # Read-only SELECT filter; only applies when the column exists.
        if {[dict exists $fields removed]} {
            set rmcol [_q [dict get $fields removed]]
            append q " AND ($rmcol IS NULL OR $rmcol = 0)"
        }
        if {[dict exists $fields timestamp]} {
            append q " ORDER BY [_q [dict get $fields timestamp]] DESC"
        } else {
            append q " ORDER BY __rid DESC"
        }
        append q " LIMIT $limit"

        set rows {}
        catch {
            $db eval $q row {
                if {$include_rowid} {
                    set d [dict create __rid $row(__rid)]
                } else {
                    set d [dict create]
                }
                foreach field $order {
                    set col [dict get $fields $field]
                    dict set d $field $row($col)
                }
                if {[llength $bag_order] > 0} {
                    set bag_values {}
                    foreach pair $bag_order {
                        lassign $pair field col
                        dict set bag_values $field $row($col)
                    }
                    dict set d bag_values $bag_values
                }
                lappend rows $d
            }
        }
        return $rows
    }

    # ==================================================================
    #  Value parsing helpers
    # ==================================================================

    proc _dget {d k} {
        if {[dict exists $d $k]} { return [dict get $d $k] }
        return ""
    }

    proc _to_float {raw} {
        set raw [string trim $raw]
        if {$raw eq ""} { return "" }
        if {[string is double -strict $raw]} { return [expr {double($raw)}] }
        if {[regexp {[-+]?[0-9]*\.?[0-9]+} $raw m]} { return [expr {double($m)}] }
        return ""
    }

    # Shot duration may be stored either as a scalar (e.g. "22.4") or as the
    # full elapsed-time series ("0.0 0.5 ... 22.4"). For a series we take the
    # maximum value, which is the total shot time.
    proc _duration_seconds {raw} {
        set raw [string trim $raw]
        if {$raw eq ""} { return "" }
        if {[string is double -strict $raw]} { return [expr {double($raw)}] }
        set toks [regexp -all -inline {[-+]?[0-9]*\.?[0-9]+} $raw]
        if {[llength $toks] == 0} { return "" }
        set mx ""
        foreach v $toks {
            if {$mx eq "" || $v > $mx} { set mx $v }
        }
        if {$mx eq ""} { return "" }
        return [expr {double($mx)}]
    }

    proc _q {ident} {
        return "\"[string map [list \" \"\"] $ident]\""
    }

    # ==================================================================
    #  Presentation
    # ==================================================================

    proc present_result {rec} {
        variable popup_active
        # v3.31.0: while GA is disabled, no popup and no save.
        if {![_popup_allowed]} { return }
        # Always log the outcome so it's recoverable even if no UI shows.
        catch { msg "GrindAdvisor: [_oneline $rec]" }
        save_last_recommendation $rec

        set popup_active 1
        if {[_show_overlay_dialog $rec]} { return }
        if {[_show_tk_dialog $rec]}      { return }
        set popup_active 0
        catch { borg toast [_toast_line $rec] }
        return
    }

    # v3.19.1: the last-resort toast (no overlay, no Tk dialog) in the
    # popup's plain words; the log keeps the technical _oneline.
    proc _toast_line {rec} {
        if {![dict exists $rec ok] || ![dict get $rec ok]} { return [_oneline $rec] }
        set P [_plain_words $rec]
        return "Next grind [_grind_fmt [dict get $rec grind]] [_char arrow] [_grind_fmt [dict get $rec next]]: [dict get $P move] ([dict get $P time_line])"
    }

    proc _oneline {rec} {
        if {[dict get $rec ok]} {
            set line [format "Shot %.1fs (target %.1fs), grind %.1f -> next %.1f" \
                [dict get $rec actual] [dict get $rec target] \
                [dict get $rec grind] [dict get $rec next]]
            if {[dict exists $rec reason]} {
                append line " - [dict get $rec reason]"
            }
            return $line
        }
        return [string map {\n { }} [dict get $rec error]]
    }

    # Returns {body bignum tail} for the plain-Tk fallback dialog. bignum and
    # tail are "" for errors. v3.19.0: the same plain words as the overlay
    # popup (title, neutral hero, move and confidence, time, warnings).
    proc _dialog_lines {rec} {
        if {![dict get $rec ok]} {
            return [list "[format %c 0x26A0] Grind Advisor\n\n[dict get $rec error]" "" ""]
        }
        set P [_plain_words $rec]
        set sub [dict get $P move]
        if {[dict get $P conf] ne ""} {
            append sub "  [format %c 0xB7]  [dict get $P conf]"
        }
        set tail [list $sub [dict get $P time_line]]
        foreach k {reach warning range} {
            if {[_dget $P $k] ne ""} { lappend tail "[format %c 0x26A0] [dict get $P $k]" }
        }
        # v3.19.1: the recipe line too (this fallback has no Why? button).
        set recipe {}
        if {[dict exists $rec dose]} { lappend recipe "[_num1 [dict get $rec dose]] g in" }
        if {[dict exists $rec set_yield]} { lappend recipe "[_num1 [dict get $rec set_yield]] g out" }
        if {[dict exists $rec bag_shot]} { lappend recipe "shot [dict get $rec bag_shot] on this bag" }
        if {[llength $recipe]} { lappend tail "" [join $recipe "  [format %c 0xB7]  "] }
        set hero "[_grind_fmt [dict get $rec grind]] [format %c 0x2192] [_grind_fmt [dict get $rec next]]"
        return [list "Next grind" $hero [join $tail "\n"]]
    }

    # ------------------------------------------------------------------
    #  Primary UI: a dedicated, opaque canvas widget placed on top of the
    #  skin's canvas. Because it's a separate widget (not items on the skin's
    #  own canvas), the skin's graph cannot redraw over it or bleed through.
    #  Fonts are clamped and text is wrapped so nothing overflows the panel.
    # ------------------------------------------------------------------
    # ------------------------------------------------------------------
    #  v2.0.0 popup overlays.
    #
    #  The after-shot popup, Why? explainer, and history list are raw Tk
    #  canvas widgets placed ABOVE the skin canvas (not dui pages), so they
    #  are laid out in PHYSICAL pixels detected from the real canvas -- the
    #  proven v1.3 mechanism (pixel fonts via _font, own opaque widget the
    #  skin cannot redraw over). Only the drawing inside changed in v2.0.0:
    #  content now sits on a centered rounded card over the theme scrim,
    #  using the design-system type scale (_pfonts) and label/value grid.
    #  popup_active guarding is untouched: present_result sets the flag
    #  before drawing and _close_dialog clears it; replacing the overlay
    #  content (Why?/History) keeps the flag set because the overlay widget
    #  continues to exist.
    # ------------------------------------------------------------------

    # Rec shown by the current popup; lets Why?/Back redraw without
    # recomputing or re-triggering anything.
    variable _last_rec_shown {}

    # Overlay geometry: skin-canvas parent, physical W/H, overlay path.
    proc _pgeom {} {
        set sc [_get_canvas]
        if {$sc ne ""} {
            set parent [winfo parent $sc]
            set W [winfo width $sc]
            set H [winfo height $sc]
        } else {
            set parent "."
            set W 0
            set H 0
        }
        if {$W <= 1} { catch { set W [winfo width  $parent] } }
        if {$H <= 1} { catch { set H [winfo height $parent] } }
        # v3.23.0 (F8): last resort = the core's own canvas size (the
        # coordinate source), else 1340x800 -- never winfo screenwidth /
        # screenheight (736 tall on the tablet: every overlay at 92%).
        if {$W <= 1 || $H <= 1} {
            set cw 1340
            set ch 800
            if {[llength [info commands ::dui::cget]]} {
                set v [::dui::cget screen_size_width]
                if {[string is double -strict $v] && $v > 1} { set cw $v }
                set v [::dui::cget screen_size_height]
                if {[string is double -strict $v] && $v > 1} { set ch $v }
            }
            if {$W <= 1} { set W $cw }
            if {$H <= 1} { set H $ch }
        }
        set o "$parent.grindadvisor_overlay"
        if {$parent eq "."} { set o ".grindadvisor_overlay" }
        return [list $parent $W $H $o]
    }

    # Design-system type scale for overlays, in physical pixels (title 40,
    # section 24, primary 22, body 19, caption 16, button 20 at the 800px
    # reference height), scaled by real height and the popup_font_scale
    # setting, clamped to tablet-sane ranges.
    # v3.20.0: `scale` overrides the setting -- the full-page lists (History,
    # Bag Stats) pass 1.0: their 96 px cards and page zones are fixed, so a
    # 1.5 popup scale stacked their three lines into each other. Like the dui
    # pages, they follow the page type scale, not the popup's.
    proc _pfonts {H {scale ""}} {
        set s [expr {$scale ne "" ? $scale : [_num_value popup_font_scale]}]   ;# v3.17.0: always a number
        set fs [expr {double($H) / 800.0 * $s}]
        return [dict create \
            title   [_clamp [expr {int(40 * $fs)}] 30 56] \
            section [_clamp [expr {int(24 * $fs)}] 20 34] \
            primary [_clamp [expr {int(22 * $fs)}] 18 30] \
            body    [_clamp [expr {int(19 * $fs)}] 16 26] \
            caption [_clamp [expr {int(16 * $fs)}] 14 22] \
            button  [_clamp [expr {int(20 * $fs)}] 18 28]]
    }

    # Rounded rectangle on a raw overlay canvas (smoothed polygon, same
    # technique as the dui-page rounded_rect helper above).
    proc _opoly {o x0 y0 x1 y1 r fill outline tags} {
        if {$r * 2 > ($x1 - $x0)} { set r [expr {($x1 - $x0) / 2}] }
        if {$r * 2 > ($y1 - $y0)} { set r [expr {($y1 - $y0) / 2}] }
        set pts [list \
            [expr {$x0 + $r}] $y0 [expr {$x1 - $r}] $y0 $x1 $y0 \
            $x1 [expr {$y0 + $r}] $x1 [expr {$y1 - $r}] $x1 $y1 \
            [expr {$x1 - $r}] $y1 [expr {$x0 + $r}] $y1 $x0 $y1 \
            $x0 [expr {$y1 - $r}] $x0 [expr {$y0 + $r}] $x0 $y0]
        $o create polygon {*}$pts -smooth 1 -fill $fill -outline $outline -width 2 -tags $tags
    }

    # Estimated wrapped-line count for a text at a font size and wrap width.
    proc _text_lines {text size wrap} {
        set n 1
        catch {
            set wpx [font measure [_font $size] $text]
            set n [expr {int(ceil(double($wpx) / double($wrap > 0 ? $wrap : 1)))}]
        }
        if {$n < 1} { set n 1 }
        return $n
    }

    # v3.19.0: the real rendered height of a wrapped text item, measured on
    # the overlay canvas itself (created, measured, deleted). 0 when it
    # cannot be measured; callers then fall back to one line.
    proc _measure_h {o text size wrap} {
        set h 0
        if {[catch {
            # Created visible (a hidden item has no bbox) and deleted before
            # any redraw can show it.
            set id [$o create text 0 0 -text $text -anchor nw -width $wrap \
                -font [_font $size]]
            set bb [$o bbox $id]
            $o delete $id
            if {[llength $bb] == 4} { set h [expr {[lindex $bb 3] - [lindex $bb 1]}] }
        } err]} {
            catch { msg -NOTICE "GrindAdvisor: could not measure overlay text: $err" }
        }
        if {$h <= 0} { set h [expr {int($size * 135 / 100)}] }
        return $h
    }

    # Single-line ellipsis truncation for card text (Tk -width wraps instead
    # of truncating, which would collide with the next baseline).
    # v3.20.0: weight -- a bold line measured at normal weight came out
    # wider than its budget (the card titles are bold).
    proc _fit_text {text size maxw {weight normal}} {
        if {[catch {
            set f [_font $size $weight]
            if {[font measure $f $text] > $maxw} {
                # v3.24.0: the one ellipsis glyph (_char), measured as drawn.
                set e [_char ellipsis]
                while {[string length $text] > 1 && [font measure $f "$text$e"] > $maxw} {
                    set text [string range $text 0 end-1]
                }
                set text "$text$e"
            }
        }]} {
            # font measure unavailable: leave text as-is.
        }
        return $text
    }

    # ==================================================================
    #  Frosted-glass popup (v3.14.0, reworked v3.14.1) -- skin-provided
    #  material, opaque fallback everywhere else.
    #
    #  When the active skin offers a glass material (Lumen 0.39.0's
    #  ::lumen::glass_material), the after-shot popup renders as an
    #  iOS-style frosted card: a crop of the skin's pre-blurred slab (Tk
    #  has no runtime blur/alpha, so it is a baked PNG on the skin side),
    #  with corners rounded by setting the outside-the-arc pixels
    #  transparent.
    #
    #  v3.14.1: the overlay covers ONLY THE CARD. v3.14.0 covered the
    #  whole screen and painted the skin's baked art as the scrim -- but
    #  the bake has no live text or chart (those are drawn by the app on
    #  top of the background), so the owner saw "empty placeholder
    #  blocks". Neither the app nor AndroWish can photograph the live
    #  screen, so the fix is architectural: shrink the overlay to the
    #  card's rect and the REAL page -- live numbers, chart, all of it --
    #  stays visible around the glass. Modality is kept with a Tk grab on
    #  the overlay (see _glass_grab); the skin's dim asset is no longer
    #  consumed (still validated -- it is part of the provider contract).
    #
    #  OPAQUE FALLBACK IS THE RULE (owner requirement): no glass_material
    #  proc (any other skin), material {} (not on the home page, missing
    #  or wrong-resolution assets), unreadable files, or ANY error while
    #  loading or presenting -- every path lands on the exact v3.13.x
    #  full-screen opaque popup. Layout, buttons, popup_active guarding
    #  and navigation are shared: glass only changes what the card sits
    #  on and how much screen the overlay claims.
    #
    #  Text colors follow the MATERIAL's theme via the _colors override
    #  (light text on the dark slab); the Popup theme setting keeps
    #  governing every opaque fallback. v3.15.0 put the Curve overlay on
    #  this same glass-or-opaque path, v3.16.0 added Why?; History is
    #  deliberately opaque (owner decision, v3.16.2).
    # ==================================================================
    variable _glass_mat {}
    variable _glass_slab_src ""
    variable _glass_bg_src ""
    variable _glass_photos {}

    proc _glass_cleanup {} {
        variable _glass_mat
        variable _glass_slab_src
        variable _glass_bg_src
        variable _glass_photos
        foreach im $_glass_photos { catch { image delete $im } }
        set _glass_photos {}
        set _glass_slab_src ""
        set _glass_bg_src ""
        set _glass_mat {}
    }

    # Tk grab keeps the card-only overlay modal: pointer events outside
    # the card are swallowed instead of landing on the live controls
    # beneath (a stray tap must not nudge a grind stepper or open the
    # camera). Release is layered: destroying the overlay auto-releases
    # its grab (Tk semantics), _close_dialog ungrabs explicitly first,
    # and _nav_state_change closes the dialog the moment any flow starts
    # -- the same path that already tore the popup down pre-glass. `grab
    # set` fails while a freshly placed window is not yet viewable, so it
    # is retried on the same delayed ticks that re-raise the overlay; if
    # it never lands the popup is simply not modal for that one showing
    # -- degrade, never block.
    proc _glass_grab {o} {
        catch { grab set $o }
        after 200 [list catch [list grab set $o]]
        after 600 [list catch [list grab set $o]]
    }

    proc _glass_ungrab {} {
        catch {
            set g [grab current]
            if {$g ne "" && [string match "*grindadvisor_overlay*" $g]} {
                grab release $g
            }
        }
    }

    # The material dict from the active skin, or {}. Trust but verify:
    # every field this plugin consumes is checked before use.
    proc _glass_material {} {
        if {[info procs ::lumen::glass_material] eq ""} { return {} }
        set m {}
        if {[catch { set m [::lumen::glass_material] } err]} {
            catch { msg "GrindAdvisor: glass_material failed: $err" }
            return {}
        }
        if {$m eq "" || [catch { dict size $m }]} { return {} }
        if {![dict exists $m ok] || ![dict get $m ok]} { return {} }
        # bg (the plain page art, v3.14.4) is required: the card's seam-free
        # ring is built from it. A provider without it (Lumen 0.39.0) gets
        # the opaque popup rather than the seamed glass it would produce.
        foreach k {glass bg theme} {
            if {![dict exists $m $k]} { return {} }
        }
        foreach k {glass bg} {
            if {![file exists [dict get $m $k]]} { return {} }
        }
        return $m
    }

    # Load and validate the slab for this draw. Returns 1 with
    # _glass_mat/_glass_slab_src set, or 0 with everything cleaned -- the
    # caller then renders the opaque popup unchanged. The size check is
    # strict: the consumer crops in physical pixels and a mismatched
    # image would put the wrong art under the card.
    proc _glass_setup {W H} {
        variable _glass_mat
        variable _glass_slab_src
        variable _glass_bg_src
        variable _glass_photos
        _glass_cleanup
        set m [_glass_material]
        if {$m eq ""} { return 0 }
        if {[catch {
            set slab [image create photo -file [dict get $m glass]]
            lappend _glass_photos $slab
            set bg [image create photo -file [dict get $m bg]]
            lappend _glass_photos $bg
            if {[image width $slab] != $W || [image height $slab] != $H \
             || [image width $bg] != $W || [image height $bg] != $H} {
                error "material is [image width $slab]x[image height $slab] / [image width $bg]x[image height $bg], overlay is ${W}x${H}"
            }
            set _glass_slab_src $slab
            set _glass_bg_src $bg
            set _glass_mat $m
        } err]} {
            catch { msg "GrindAdvisor: glass disabled for this draw: $err" }
            _glass_cleanup
            return 0
        }
        return 1
    }

    # (v3.16.0 briefly loaded the material's DIM art and cut slab panels
    # for a glass History; v3.16.2 removed both -- the owner keeps that
    # full-page list opaque. See the archive snapshot if it returns.)

    # Present the glass card inside a seam-free ART RING (v3.14.4).
    #
    #  Every earlier attempt to color the overlay's boundary -- one
    #  sampled -bg (v3.14.1), per-corner sampled rects (v3.14.3) -- still
    #  read as a hard cliff on-tablet, because ANY guessed color
    #  mismatches the live page somewhere along the edge. So stop
    #  guessing: the overlay now extends a margin ring beyond the card
    #  and paints that ring (in fact its whole base layer) with the
    #  skin's PLAIN page background, cropped at the identical screen
    #  coordinates. The page beneath IS that art plus live text, so the
    #  canvas boundary lands on pixel-identical art and disappears; the
    #  card's transparent corners reveal genuine local art; every edge
    #  transition happens inside the canvas, against matching pixels.
    #
    #  The slab crop, transparency-rounded corners, double-radius border
    #  (the -smooth 1 half-curvature lesson) and grab are unchanged.
    #  Returns the card-local origin {mx my} for the caller.
    proc _glass_present {o parent sx0 sy0 cw ch radius col} {
        variable _glass_slab_src
        variable _glass_bg_src
        variable _glass_photos

        # Margin ring: 24px, clamped so the overlay never leaves the
        # screen (the bg image's size IS the screen's).
        set W [image width $_glass_bg_src]
        set H [image height $_glass_bg_src]
        set M 24
        foreach lim [list $sx0 $sy0 [expr {$W - ($sx0 + $cw)}] [expr {$H - ($sy0 + $ch)}]] {
            if {$lim < $M} { set M $lim }
        }
        if {$M < 0} { set M 0 }
        set ox [expr {$sx0 - $M}]
        set oy [expr {$sy0 - $M}]
        set ow [expr {$cw + 2 * $M}]
        set oh [expr {$ch + 2 * $M}]

        # v3.16.1 flash fix (owner report: Curve -> Back flashed a glitchy
        # black square slightly larger than the card for a frame): that
        # square was THIS canvas, placed at card+ring size while its
        # background was still the bare scrim, before the art below got
        # drawn. So now everything is drawn FIRST and the canvas is
        # placed LAST -- a leaked frame can only ever show finished art.
        # The glass dialogs leave the canvas unplaced until here.

        # Base layer: the page's own art at these exact coordinates.
        set ring [image create photo]
        lappend _glass_photos $ring
        $ring copy $_glass_bg_src -from $ox $oy [expr {$ox + $ow}] [expr {$oy + $oh}]
        $o create image 0 0 -anchor nw -image $ring -tags gad

        set card [image create photo]
        lappend _glass_photos $card
        $card copy $_glass_slab_src -from $sx0 $sy0 [expr {$sx0 + $cw}] [expr {$sy0 + $ch}]
        set r $radius
        for {set i 0} {$i < $r} {incr i} {
            for {set j 0} {$j < $r} {incr j} {
                set dx [expr {$r - 0.5 - $i}]
                set dy [expr {$r - 0.5 - $j}]
                if {$dx * $dx + $dy * $dy <= $r * $r} { continue }
                $card transparency set $i $j 1
                $card transparency set [expr {$cw - 1 - $i}] $j 1
                $card transparency set $i [expr {$ch - 1 - $j}] 1
                $card transparency set [expr {$cw - 1 - $i}] [expr {$ch - 1 - $j}] 1
            }
        }
        $o create image $M $M -anchor nw -image $card -tags gad
        _opoly $o $M $M [expr {$M + $cw}] [expr {$M + $ch}] [expr {$radius * 2}] "" [dict get $col border] gad

        # place MERGES options across calls (v3.14.2, seen on-tablet): the
        # overlay was first placed -relwidth 1 -relheight 1, and Tk SUMS
        # -width with -relwidth*parent, so re-placing without a forget left
        # a card-positioned canvas the size of the whole screen PLUS the
        # card -- it blacked out everything right and below the card.
        # Forget first: the new placement then carries only these options.
        # (A glass dialog's canvas is normally still unplaced here and the
        # forget is a no-op; the merge trap bites on the opaque-fallback
        # re-place, which keeps its own forget.)
        place forget $o
        place $o -in $parent -x $ox -y $oy -width $ow -height $oh
        _glass_grab $o
        return [list $M $M]
    }

    # What the card sits on -- ONE call site per card so glass and opaque
    # can never diverge. Glass shrinks the overlay to the card plus its
    # art ring and hands back CARD-LOCAL coordinates for all the text
    # that follows; any glass failure logs, restores the full-screen
    # overlay, drops the grab, and paints the v3.13.x opaque panel with
    # the original coordinates. Returns {x0 y0 x1 y1 cx}; may clear the
    # caller's glass flag (passed by name).
    proc _present_card {o parent glassvar x0 y0 x1 y1 radius col} {
        upvar 1 $glassvar glass
        if {$glass} {
            set cw [expr {$x1 - $x0}]
            set ch [expr {$y1 - $y0}]
            if {![catch { _glass_present $o $parent $x0 $y0 $cw $ch $radius $col } m]} {
                lassign $m mx my
                return [list $mx $my [expr {$mx + $cw}] [expr {$my + $ch}] \
                    [expr {$mx + int($cw / 2)}]]
            }
            set err $m
            catch { msg "GrindAdvisor: glass card failed, using opaque: $err" }
            set glass 0
            _glass_ungrab
            catch { $o delete gad }
            catch { $o configure -bg [dict get $col scrim] }
            # forget first -- place merges options (see _glass_present), and
            # -relwidth 1 on top of a leftover -width would oversize it here
            # exactly as it did there.
            place forget $o
            place $o -in $parent -x 0 -y 0 -relwidth 1 -relheight 1
        }
        _opoly $o $x0 $y0 $x1 $y1 $radius [dict get $col panel] [dict get $col border] gad
        return [list $x0 $y0 $x1 $y1 [expr {int(($x0 + $x1) / 2)}]]
    }

    proc _show_overlay_dialog {rec} {
        variable _last_rec_shown
        variable _glass_mat
        variable _colors_override
        lassign [_pgeom] parent W H o

        set ok 1
        if {[catch {
            catch { destroy $o }
            # v3.14.0: glass when the skin offers the material; the whole
            # draw then follows the MATERIAL's theme, not popup_theme --
            # via the draw-scoped override, so helpers that fetch their
            # own colors (_obutton) agree too (v3.14.5).
            set glass [_glass_setup $W $H]
            set _colors_override ""
            if {$glass} { set _colors_override [dict get $_glass_mat theme] }
            set col [_colors]
            set F [_pfonts $H]
            set fsec  [dict get $F section]
            set fhero [dict get $F title]
            set fbody [dict get $F body]
            set fcap  [dict get $F caption]
            set fbtn  [dict get $F button]

            # Neutral theme scrim; the card floats centered on it. With
            # glass, _present_card re-places this canvas over just the
            # card's rect, so the live page stays visible around it.
            # v3.16.1: in glass mode the canvas stays UNPLACED until
            # _glass_present has drawn its art -- placing it here leaked
            # one frame of bare black scrim (the glitchy square the owner
            # saw on Curve -> Back). Opaque keeps the immediate place.
            canvas $o -bg [dict get $col scrim] -highlightthickness 0 -bd 0 \
                -takefocus 0
            if {!$glass} {
                place $o -in $parent -x 0 -y 0 -relwidth 1 -relheight 1
            }
            raise $o

            # Card: ~65% width, content-driven height, never edge-to-edge.
            set cw [expr {int($W * 0.65)}]
            if {$cw > ($W - 120)} { set cw [expr {$W - 120}] }
            if {$cw < 320} { set cw [expr {$W - 24}] }
            set pad    [_clamp [expr {int($H * 0.055)}] 28 56]
            set inner  [expr {$cw - 2 * $pad}]
            set gap_sm [_clamp [expr {int($H * 0.012)}] 8 14]
            set gap_lg [_clamp [expr {int($H * 0.025)}] 14 26]
            set gap_xl [_clamp [expr {int($H * 0.040)}] 24 40]
            set btnh   [_clamp [expr {int($H * 0.085)}] 54 70]
            set radius [_clamp [expr {int($H * 0.02)}] 10 20]
            set row_pitch [expr {int($fbody * 175 / 100)}]
            set reason_lineh [expr {int($fbody * 135 / 100)}]

            if {[dict get $rec ok]} {
                set _last_rec_shown $rec

                # v3.19.0 (design review F15; owner 2026-10-02: "Plain, tile
                # too", "Both popups"): the barista version, glass and opaque
                # alike. "Next grind" (the old check-mark "Shot Saved" claimed
                # something GrindAdvisor never did), a NEUTRAL hero (green read
                # as "all good" even at low confidence), the move and the
                # confidence directly under it, one plain time line, warnings
                # in amber behind a warning sign, a one-line recipe caption.
                # Slope, method, the technical reason and the % score are
                # behind Why?. Numbers via _fmt_num (format %.1f showed a
                # 0.25-step grind of 3.25 as "3.2").
                set P [_plain_words $rec]
                set arrow [format %c 0x2192]
                set sep "  [format %c 0xB7]  "
                set sign [format %c 0x26A0]
                set bullet [format %c 0x25CF]
                set hero "[_grind_fmt [dict get $rec grind]] $arrow [_grind_fmt [dict get $rec next]]"
                set move [dict get $P move]
                set conf [dict get $P conf]
                # v3.23.0 (F21): the shared ok role (was `good`).
                switch -- [dict get $P band] {
                    Poor             { set dotcol [dict get $col warn] }
                    Good - Excellent { set dotcol [dict get $col ok] }
                    default          { set dotcol [dict get $col muted] }
                }
                set alerts {}
                if {[dict get $P reach] ne ""}   { lappend alerts "$sign [dict get $P reach]" }
                if {[dict get $P warning] ne ""} { lappend alerts "$sign [dict get $P warning]" }
                if {[_dget $P range] ne ""}      { lappend alerts "$sign [dict get $P range]" }
                set recipe {}
                if {[dict exists $rec dose]} { lappend recipe "[_num1 [dict get $rec dose]] g in" }
                if {[dict exists $rec set_yield]} {
                    set out_g "[_num1 [dict get $rec set_yield]] g out"
                    if {[dict exists $rec ratio]} { append out_g " (1:[dict get $rec ratio])" }
                    lappend recipe $out_g
                }
                if {[dict exists $rec bag_shot]} { lappend recipe "shot [dict get $rec bag_shot] on this bag" }
                set recipe [join $recipe $sep]
                # Captions never below the 16 px floor (_pfonts allows 14).
                set fnote [expr {max($fcap, 16)}]

                # Real heights for the wrapped amber lines, measured on this
                # canvas before the card is sized (an estimate from one
                # font measure can be a line short).
                set alert_h {}
                foreach a $alerts { lappend alert_h [_measure_h $o $a $fbody $inner] }

                # Content-driven card height.
                set ch [expr {$pad + $fsec + $gap_lg + $fhero + $gap_sm + $fbody \
                    + $gap_xl + $fbody}]
                foreach h $alert_h { set ch [expr {$ch + $gap_sm + $h}] }
                if {$recipe ne ""} { set ch [expr {$ch + $gap_lg + $fnote}] }
                set ch [expr {$ch + $gap_xl + $btnh + $pad}]
                if {$ch > ($H - 40)} { set ch [expr {$H - 40}] }

                set x0 [expr {int(($W - $cw) / 2)}]
                set y0 [expr {int(($H - $ch) / 2)}]
                set x1 [expr {$x0 + $cw}]
                set y1 [expr {$y0 + $ch}]
                set cx [expr {int(($x0 + $x1) / 2)}]

                lassign [_present_card $o $parent glass $x0 $y0 $x1 $y1 $radius $col] \
                    x0 y0 x1 y1 cx

                set y [expr {$y0 + $pad}]
                _otext $o $cx [expr {$y + $fsec / 2}] center "Next grind" $fsec [dict get $col text] $inner center bold
                incr y [expr {$fsec + $gap_lg}]

                # Hero: the grind change is the one number the user came for.
                _otext $o $cx [expr {$y + $fhero / 2}] center $hero $fhero [dict get $col text] $inner center bold
                incr y [expr {$fhero + $gap_sm}]

                # "finer by 0.5  .  * medium confidence, 4 shots", centred as
                # one line; the dot alone carries the status colour.
                set ly [expr {$y + $fbody / 2}]
                set parts [list $move [dict get $col text]]
                if {$conf ne ""} {
                    lappend parts $sep [dict get $col muted]
                    if {[dict get $P band] ne ""} { lappend parts "$bullet " $dotcol }
                    lappend parts $conf [dict get $col text]
                }
                # v3.19.1: a 3 px seam between the pieces. Tk pads every
                # text bbox by 1 px a side, so pieces laid end to end had
                # boxes overlapping by 2 px -- invisible, but verify.sh's
                # overlay overlap rule (no tolerance) would fail them.
                set f [_font $fbody]
                set seam 3
                set total [expr {-$seam}]
                foreach {s c} $parts { incr total [expr {[font measure $f $s] + $seam}] }
                set lx [expr {$cx - $total / 2}]
                foreach {s c} $parts {
                    _otext $o $lx $ly w $s $fbody $c $inner left
                    incr lx [expr {[font measure $f $s] + $seam}]
                }
                incr y [expr {$fbody + $gap_xl}]

                _otext $o $cx [expr {$y + $fbody / 2}] center [dict get $P time_line] $fbody [dict get $col body] $inner
                incr y $fbody

                foreach a $alerts h $alert_h {
                    incr y $gap_sm
                    _otext $o $cx $y n $a $fbody [dict get $col warn] $inner center
                    incr y $h
                }
                if {$recipe ne ""} {
                    incr y $gap_lg
                    _otext $o $cx [expr {$y + $fnote / 2}] center [_fit_text $recipe $fnote $inner] $fnote [dict get $col muted] $inner
                }

                # Button row: OK / Why? / Curve / History, identical size,
                # evenly spaced. Four buttons now, so the gap is tightened --
                # at 4 x the old 5%-of-card gap the labels would not fit.
                set bgap [_clamp [expr {int($cw * 0.03)}] 14 36]
                set btnw [expr {int(($cw - 2 * $pad - 3 * $bgap) / 4)}]
                set bty2 [expr {$y1 - $pad}]
                set bty1 [expr {$bty2 - $btnh}]
                set bx0 [expr {$x0 + $pad}]
                _obutton $o $bx0 $bty1 [expr {$bx0 + $btnw}] $bty2 "OK" $fbtn \
                    [list ::plugins::GrindAdvisor::_close_dialog]
                set bx0 [expr {$bx0 + $btnw + $bgap}]
                _obutton $o $bx0 $bty1 [expr {$bx0 + $btnw}] $bty2 "Why?" $fbtn \
                    [list ::plugins::GrindAdvisor::_why_and_stay]
                set bx0 [expr {$bx0 + $btnw + $bgap}]
                _obutton $o $bx0 $bty1 [expr {$bx0 + $btnw}] $bty2 "Curve" $fbtn \
                    [list ::plugins::GrindAdvisor::_curve_and_stay]
                set bx0 [expr {$bx0 + $btnw + $bgap}]
                _obutton $o $bx0 $bty1 [expr {$bx0 + $btnw}] $bty2 "History" $fbtn \
                    [list ::plugins::GrindAdvisor::_history_and_close]
            } else {
                # Error card: warning title + wrapped message + OK/History.
                set etext [dict get $rec error]
                set elines [_text_lines $etext $fbody $inner]
                if {$elines > 8} { set elines 8 }
                set ch [expr {$pad + $fsec + $gap_lg + $elines * $reason_lineh \
                    + $gap_xl + $btnh + $pad}]
                if {$ch > ($H - 40)} { set ch [expr {$H - 40}] }

                set x0 [expr {int(($W - $cw) / 2)}]
                set y0 [expr {int(($H - $ch) / 2)}]
                set x1 [expr {$x0 + $cw}]
                set y1 [expr {$y0 + $ch}]
                set cx [expr {int(($x0 + $x1) / 2)}]

                lassign [_present_card $o $parent glass $x0 $y0 $x1 $y1 $radius $col] \
                    x0 y0 x1 y1 cx

                set y [expr {$y0 + $pad}]
                _otext $o $cx [expr {$y + $fsec / 2}] center "\u26A0 Grind Advisor" $fsec [dict get $col text] $inner center bold
                incr y [expr {$fsec + $gap_lg}]
                _otext $o [expr {$x0 + $pad}] $y nw $etext $fbody [dict get $col text] $inner left

                set bgap [_clamp [expr {int($cw * 0.05)}] 24 56]
                set btnw [expr {int(($cw - 2 * $pad - $bgap) / 2)}]
                set bty2 [expr {$y1 - $pad}]
                set bty1 [expr {$bty2 - $btnh}]
                set bx0 [expr {$x0 + $pad}]
                _obutton $o $bx0 $bty1 [expr {$bx0 + $btnw}] $bty2 "OK" $fbtn \
                    [list ::plugins::GrindAdvisor::_close_dialog]
                set bx0 [expr {$bx0 + $btnw + $bgap}]
                _obutton $o $bx0 $bty1 [expr {$bx0 + $btnw}] $bty2 "History" $fbtn \
                    [list ::plugins::GrindAdvisor::_history_and_close]
            }

            # Win any race with a final skin redraw that might re-raise itself.
            after 200  [list catch [list raise $o]]
            after 600  [list catch [list raise $o]]
        } err]} {
            catch { destroy $o }
            catch { msg "GrindAdvisor: overlay dialog failed: $err" }
            set ok 0
        }
        # The material palette is scoped to THIS draw; the Curve and
        # Why? sub-dialogs run their own glass draws with their own
        # overrides, and History stays on popup_theme (opaque, v3.16.2).
        set _colors_override ""
        return $ok
    }

    # Why? button: redraw the overlay as a read-only explainer built purely
    # from the rec dict already computed and shown (no new SDB reads, no new
    # analysis). Back returns to the popup; OK closes everything.
    proc _why_and_stay {} {
        variable _last_rec_shown
        if {$_last_rec_shown eq "" || ![dict exists $_last_rec_shown ok] || \
            ![dict get $_last_rec_shown ok]} { return }
        _show_why_dialog $_last_rec_shown
    }

    proc _reshow_popup {} {
        variable _last_rec_shown
        if {$_last_rec_shown ne ""} {
            _show_overlay_dialog $_last_rec_shown
        } else {
            _close_dialog
        }
    }

    # ------------------------------------------------------------------
    #  v3.1.0 calibration curve.
    #
    #  A calibration curve is only honest if it shows the scatter and the
    #  residuals, not just a correlation number: a very high R2 can sit on top
    #  of a real bias, and a line drawn through two points always has R2 = 1
    #  while saying nothing about accuracy. So this view draws the shots, the
    #  line the model actually solved, the residuals about that line, and a
    #  caption reporting bias and spread alongside R2.
    #
    #  Everything comes from the rec dict already computed and shown. No SDB
    #  read, no re-analysis, no writes -- same rule as the Why? explainer.
    # ------------------------------------------------------------------

    # The plotted y series MUST be the series the model fitted, or the drawn
    # residuals and the reported R2 would describe different things:
    # _weighted_regression is always called with ynorm=1, so `regression`
    # works in t_norm -- and since v3.11.0 the ladder rungs work in t_norm
    # too. The choice is keyed on the REC's own `normalized` flag rather
    # than hardcoded per rung, because a recommendation saved by 3.10.x was
    # computed from raw time and carries normalized 0: plotting it in
    # t_norm would draw residuals that disagree with its own `next`. (When
    # normalization was never active the two series are identical anyway --
    # _norm_time returns t_norm == t_raw without scale data.) For ladder
    # rungs there is no fitted line, so we draw the one the ladder implies:
    # through the latest shot with slope -s_per_step, because it solves
    # next = grind + (t - target)/s_per_step.
    # Guarantee a rec that carries the bag's shots.
    #
    # A recommendation saved by an older version has no `shots` key -- but the
    # shots themselves are sitting in SDB regardless, and the plugin already
    # knows how to read them. So re-run the same read-only analysis the popup
    # itself uses, rather than asking for a shot that has already been pulled.
    #
    # The whole rec is replaced, not just its shots: captioning a stale R2 and
    # n against freshly gathered points would describe two different fits.
    proc _curve_rec {rec} {
        if {[_dget $rec shots] ne ""} { return $rec }
        if {[catch { set fresh [analyze_latest_shot] } err]} {
            catch { msg "GrindAdvisor: curve could not re-read SDB: $err" }
            return $rec
        }
        if {![dict exists $fresh ok] || ![dict get $fresh ok]} { return $rec }
        if {[_dget $fresh shots] eq ""} { return $rec }
        return $fresh
    }

    proc _curve_model {rec} {
        set shots [_dget $rec shots]
        if {$shots eq "" || [catch { llength $shots }] || [llength $shots] == 0} {
            return [dict create ok 0 why "No shots for this bag could be read from SDB. Check that SDB is enabled and has espresso shots recorded."]
        }

        set method [_dget $rec method]
        set use_norm [expr {$method eq "regression" || [_dget $rec normalized] == 1}]

        set pts {}
        foreach s $shots {
            if {[catch {
                set x [_to_float [dict get $s grind]]
                if {$use_norm} {
                    set y [_to_float [dict get $s t_norm]]
                } else {
                    set y [_to_float [dict get $s t_raw]]
                }
            }]} { continue }
            if {$x eq "" || $y eq ""} { continue }
            lappend pts [list $x $y]
        }
        if {[llength $pts] == 0} {
            return [dict create ok 0 why "No usable grind/time pairs in this recommendation."]
        }

        # The line. shots is newest-first, so index 0 is the latest shot.
        set m [_to_float [_dget $rec m]]
        set b [_to_float [_dget $rec b]]
        if {$m eq "" || $b eq ""} {
            set sps [_to_float [_dget $rec s_per_step]]
            if {$sps eq "" || $sps == 0} {
                set m ""
                set b ""
            } else {
                lassign [lindex $pts 0] lx ly
                # v3.27.0: a repeat stepped from its average: the line goes
                # through that, not through the newest shot alone.
                if {[dict exists $rec same_grind mean]} {
                    set lx [dict get $rec same_grind grind]
                    set ly [dict get $rec same_grind mean]
                }
                set m [expr {-1.0 * $sps}]
                set b [expr {$ly - $m * $lx}]
            }
        }

        # Residuals about that line, and the accuracy the correlation hides.
        #
        # The residuals themselves are always drawable, but bias and spread are
        # only reported at n>=3. Below that the line is pinned to the latest
        # shot by construction (_ladder_small solves through it), so those two
        # numbers describe the construction, not the calibration -- at n=1 they
        # are identically zero and at n=2 they just restate the pair. Printing
        # them beside a verdict that says there is no fit quality yet would
        # contradict it.
        set resid {}
        set bias ""
        set rmse ""
        set maxabs ""
        if {$m ne "" && $b ne ""} {
            set sum 0.0
            set sumsq 0.0
            set mx 0.0
            foreach p $pts {
                lassign $p x y
                set r [expr {$y - ($m * $x + $b)}]
                lappend resid $r
                set sum   [expr {$sum + $r}]
                set sumsq [expr {$sumsq + $r * $r}]
                if {abs($r) > $mx} { set mx [expr {abs($r)}] }
            }
            set k [llength $resid]
            if {$k >= 3} {
                set bias   [expr {$sum / double($k)}]
                set rmse   [expr {sqrt($sumsq / double($k))}]
                set maxabs $mx
            }
        }

        return [dict create ok 1 pts $pts resid $resid m $m b $b \
            normalized $use_norm bias $bias rmse $rmse maxabs $maxabs]
    }

    # Caption under the plot: the point of the whole view. R2 alone is not
    # accuracy, so bias and spread are shown beside it, and a fit that scores
    # well while missing badly is called out rather than left to look good.
    # v3.23.0: superscript two, plus-minus and middle dot from code points
    # (ASCII source); the drawn caption is unchanged.
    proc _curve_caption {rec cm} {
        set parts {}
        set r2 [_dget $rec r2]
        set R2 "R[format %c 0xB2]"
        if {$r2 eq ""} {
            lappend parts "$R2 n/a"
        } else {
            lappend parts "$R2 [format %.3f $r2]"
        }
        if {[dict get $cm bias] ne ""} {
            lappend parts "bias [format %+.2f [dict get $cm bias]]s"
            lappend parts "spread [format %c 0xB1][format %.2f [dict get $cm rmse]]s"
        }
        set n [_dget $rec n]
        if {$n ne ""} { lappend parts "n=$n" }
        return [join $parts "   [format %c 0xB7]   "]
    }

    proc _curve_verdict {rec cm} {
        set npts [llength [dict get $cm pts]]
        if {$npts < 3} {
            return "Fewer than 3 shots on this bag: a line through them fits perfectly by definition, so there is no fit quality to judge yet."
        }
        set r2 [_dget $rec r2]
        set rmse [dict get $cm rmse]
        if {$r2 ne "" && $rmse ne "" && $r2 >= 0.97 && $rmse > 1.0} {
            return "High R[format %c 0xB2] but the residuals are large: the trend is right, the individual predictions are not. Treat the next number as a nudge, not a target."
        }
        if {$rmse ne "" && $rmse > 2.0} {
            return "Residuals are scattered widely, so shot time is being driven by something other than grind alone. Check dose and distribution before chasing the grind."
        }
        if {[dict get $cm bias] ne "" && abs([dict get $cm bias]) > 0.75} {
            return "The line sits off-centre through the points, so the model is consistently over- or under-shooting across the range."
        }
        if {$rmse ne "" && $rmse <= 1.0} {
            return "Residuals are small and evenly spread about the line: this calibration is behaving."
        }
        return "Residuals are moderate. More shots on this bag will tighten the fit."
    }

    # A "nice" tick step (1, 2 or 5 x a power of ten) giving roughly $target
    # intervals across $span, so grind ticks land on readable values like 8.5
    # or 13.0 instead of 8.437.
    proc _nice_step {span target} {
        if {$span <= 0 || $target <= 0} { return 1.0 }
        set raw [expr {double($span) / double($target)}]
        if {$raw <= 0} { return 1.0 }
        set mag [expr {pow(10, floor(log10($raw)))}]
        set n [expr {$raw / $mag}]
        # Round to the NEAREST nice value (breakpoints at the geometric
        # midpoints 1.5 / 3 / 7), not up to the next one. Rounding up halves
        # the tick count: a 3.0-wide grind range wants 0.5 steps -- 8.0, 8.5,
        # 9.0 ... which is how grinders are marked anyway -- but rounding up
        # turns that into whole numbers and three lonely ticks.
        if {$n < 1.5} {
            set s 1.0
        } elseif {$n < 3.0} {
            set s 2.0
        } elseif {$n < 7.0} {
            set s 5.0
        } else {
            set s 10.0
        }
        return [expr {$s * $mag}]
    }

    proc _curve_and_stay {} {
        variable _last_rec_shown
        if {$_last_rec_shown eq "" || ![dict exists $_last_rec_shown ok] || \
            ![dict get $_last_rec_shown ok]} { return }
        _show_curve_dialog $_last_rec_shown
    }

    proc _show_curve_dialog {rec} {
        variable _glass_mat
        variable _colors_override
        lassign [_pgeom] parent W H o
        if {[catch {
            catch { destroy $o }
            # v3.15.0: same glass-or-opaque presentation as the after-shot
            # popup (v3.14.x): glass when the skin offers the material, and
            # the whole draw then follows the MATERIAL's theme through the
            # draw-scoped override so _obutton and the plot agree (v3.14.5
            # rule). Any glass failure falls back to the opaque card.
            set glass [_glass_setup $W $H]
            set _colors_override ""
            if {$glass} { set _colors_override [dict get $_glass_mat theme] }
            set col [_colors]
            set F [_pfonts $H]
            set fsec  [dict get $F section]
            set fbody [dict get $F body]
            set fcap  [dict get $F caption]
            set fbtn  [dict get $F button]

            canvas $o -bg [dict get $col scrim] -highlightthickness 0 -bd 0 \
                -takefocus 0
            # v3.16.1: unplaced until the glass art is drawn (flash fix).
            if {!$glass} {
                place $o -in $parent -x 0 -y 0 -relwidth 1 -relheight 1
            }
            raise $o

            # Wider than the other cards: a plot needs the horizontal room.
            set cw [expr {int($W * 0.78)}]
            if {$cw > ($W - 80)} { set cw [expr {$W - 80}] }
            if {$cw < 320} { set cw [expr {$W - 24}] }
            set pad    [_clamp [expr {int($H * 0.045)}] 24 48]
            set inner  [expr {$cw - 2 * $pad}]
            set gap_sm [_clamp [expr {int($H * 0.012)}] 8 14]
            set gap_lg [_clamp [expr {int($H * 0.025)}] 14 26]
            set btnh   [_clamp [expr {int($H * 0.085)}] 54 70]
            set radius [_clamp [expr {int($H * 0.02)}] 10 20]

            # Fill in the bag's shots from SDB when the stored rec predates
            # them, so the curve works on the shots already pulled.
            set rec [_curve_rec $rec]
            set cm [_curve_model $rec]

            # Plot geometry: main panel plus a short residual strip beneath it,
            # sharing one x axis so a point and its residual line up visually.
            set axis_w [expr {int($fcap * 3.2)}]
            set main_h [_clamp [expr {int($H * 0.30)}] 150 300]
            set res_h  [_clamp [expr {int($H * 0.11)}] 60 120]
            set caption_h [expr {$fcap + $gap_sm}]
            set cap_lineh [expr {int($fcap * 135 / 100)}]

            if {[dict get $cm ok]} {
                # Measure the verdict rather than assuming two lines: it wraps
                # to three on a narrow card, and a fixed guess would push the
                # text into the button row.
                set vlines [_text_lines [_curve_verdict $rec $cm] $fcap $inner]
                if {$vlines > 3} { set vlines 3 }
                set verdict_h [expr {$vlines * $cap_lineh}]
                # main plot | y-label row | residual strip | tick + grind
                # numbers | axis caption row | caption | verdict
                set tickh [_clamp [expr {int($fcap * 0.35)}] 3 7]
                set body_h [expr {$main_h + $gap_sm + $fcap + $gap_sm + $res_h \
                    + $tickh + 2 + $fcap + $gap_sm + $fcap \
                    + $gap_lg + $caption_h + $verdict_h}]
            } else {
                # No plot to draw: a compact message card, not a tall empty one.
                set wlines [_text_lines [dict get $cm why] [dict get $F body] $inner]
                if {$wlines > 6} { set wlines 6 }
                set body_h [expr {$wlines * int([dict get $F body] * 135 / 100)}]
            }

            set ch [expr {$pad + $fsec + $gap_lg + $body_h + $gap_lg + $btnh + $pad}]
            if {$ch > ($H - 24)} { set ch [expr {$H - 24}] }

            set x0 [expr {int(($W - $cw) / 2)}]
            set y0 [expr {int(($H - $ch) / 2)}]
            set x1 [expr {$x0 + $cw}]
            set y1 [expr {$y0 + $ch}]
            set cx [expr {int(($x0 + $x1) / 2)}]

            lassign [_present_card $o $parent glass $x0 $y0 $x1 $y1 $radius $col] \
                x0 y0 x1 y1 cx

            set y [expr {$y0 + $pad}]
            _otext $o $cx [expr {$y + $fsec / 2}] center "Calibration curve" $fsec [dict get $col text] $inner center bold
            incr y [expr {$fsec + $gap_lg}]

            if {![dict get $cm ok]} {
                _otext $o [expr {$x0 + $pad}] $y nw [dict get $cm why] $fbody [dict get $col text] $inner left
            } else {
                set plot_x0 [expr {$x0 + $pad + $axis_w}]
                set plot_x1 [expr {$x1 - $pad}]
                _draw_curve_panels $o $rec $cm $plot_x0 $y $plot_x1 \
                    $main_h $res_h $fcap $gap_sm $col
                # Must match the body_h budget above, term for term.
                incr y [expr {$main_h + $gap_sm + $fcap + $gap_sm + $res_h \
                    + $tickh + 2 + $fcap + $gap_sm + $fcap + $gap_lg}]

                _otext $o $cx [expr {$y + $fcap / 2}] center [_curve_caption $rec $cm] \
                    $fcap [dict get $col info] $inner center bold
                incr y [expr {$fcap + $gap_sm}]
                _otext $o [expr {$x0 + $pad}] $y nw [_curve_verdict $rec $cm] \
                    $fcap [dict get $col muted] $inner left
            }

            set bgap [_clamp [expr {int($cw * 0.05)}] 24 56]
            set btnw [expr {int(($cw - 2 * $pad - $bgap) / 2)}]
            set bty2 [expr {$y1 - $pad}]
            set bty1 [expr {$bty2 - $btnh}]
            set bx0 [expr {$x0 + $pad}]
            _obutton $o $bx0 $bty1 [expr {$bx0 + $btnw}] $bty2 "Back" $fbtn \
                [list ::plugins::GrindAdvisor::_reshow_popup]
            set bx0 [expr {$bx0 + $btnw + $bgap}]
            _obutton $o $bx0 $bty1 [expr {$bx0 + $btnw}] $bty2 "OK" $fbtn \
                [list ::plugins::GrindAdvisor::_close_dialog]

            after 200  [list catch [list raise $o]]
            after 600  [list catch [list raise $o]]
        } err]} {
            catch { destroy $o }
            catch { msg "GrindAdvisor: curve dialog failed: $err" }
            set _colors_override ""
            return 0
        }
        # Draw-scoped, exactly like _show_overlay_dialog (v3.14.5).
        set _colors_override ""
        return 1
    }

    # Scatter + fitted line above, residuals about that line below, on one
    # shared x scale. Drawn with plain canvas primitives (no BLT) because this
    # overlay is a raw Tk canvas in physical pixels, like the rest of the popup.
    proc _draw_curve_panels {o rec cm px0 py0 px1 main_h res_h fcap gap col} {
        set pts   [dict get $cm pts]
        set resid [dict get $cm resid]
        set m     [dict get $cm m]
        set b     [dict get $cm b]

        # x range over the shots, widened to include the recommended grind so
        # the marker for it is always on the plot.
        set xs {}
        set ys {}
        foreach p $pts { lassign $p x yy; lappend xs $x; lappend ys $yy }
        set xmin [::tcl::mathfunc::min {*}$xs]
        set xmax [::tcl::mathfunc::max {*}$xs]
        set nextg [_to_float [_dget $rec next]]
        if {$nextg ne ""} {
            if {$nextg < $xmin} { set xmin $nextg }
            if {$nextg > $xmax} { set xmax $nextg }
        }
        if {$xmax - $xmin < 1e-6} {
            set xmin [expr {$xmin - 0.5}]
            set xmax [expr {$xmax + 0.5}]
        }
        set xpadv [expr {($xmax - $xmin) * 0.10}]
        set xmin [expr {$xmin - $xpadv}]
        set xmax [expr {$xmax + $xpadv}]

        # y range over the shots and the target line.
        set ymin [::tcl::mathfunc::min {*}$ys]
        set ymax [::tcl::mathfunc::max {*}$ys]
        set tgt [_to_float [_dget $rec target]]
        if {$tgt ne ""} {
            if {$tgt < $ymin} { set ymin $tgt }
            if {$tgt > $ymax} { set ymax $tgt }
        }
        if {$ymax - $ymin < 1e-6} {
            set ymin [expr {$ymin - 1.0}]
            set ymax [expr {$ymax + 1.0}]
        }
        set ypadv [expr {($ymax - $ymin) * 0.12}]
        set ymin [expr {$ymin - $ypadv}]
        set ymax [expr {$ymax + $ypadv}]

        set py1 [expr {$py0 + $main_h}]
        set sx [expr {double($px1 - $px0) / double($xmax - $xmin)}]
        set sy [expr {double($main_h) / double($ymax - $ymin)}]

        # Residual strip geometry is needed up here because the grind
        # gridlines run through both panels, and the grid has to be drawn
        # before the data or Tk stacks it on top of the points.
        set ry0 [expr {$py1 + $gap + $fcap + $gap}]
        set ry1 [expr {$ry0 + $res_h}]
        set rmid [expr {($ry0 + $ry1) / 2}]
        set tickh [_clamp [expr {int($fcap * 0.35)}] 3 7]

        # Axes, both panels.
        $o create line $px0 $py0 $px0 $py1 -fill [dict get $col muted] -width 1 -tags gad
        $o create line $px0 $py1 $px1 $py1 -fill [dict get $col muted] -width 1 -tags gad
        $o create line $px0 $ry0 $px0 $ry1 -fill [dict get $col muted] -width 1 -tags gad
        $o create line $px0 $rmid $px1 $rmid -fill [dict get $col muted] -width 1 -tags gad

        # ---- shared grind axis ----
        #
        # Ticks carry the grind numbers, and each runs a faint gridline through
        # BOTH panels, so a point (or its residual) can be traced straight down
        # to the grind that produced it. That is the whole reason the panels
        # share an x scale. Drawn here, before the data, so it sits underneath.
        set step [_nice_step [expr {$xmax - $xmin}] 5]
        set t [expr {ceil($xmin / $step) * $step}]
        while {$t <= $xmax + 1e-9} {
            set tx [expr {$px0 + ($t - $xmin) * $sx}]
            if {$tx >= $px0 - 1 && $tx <= $px1 + 1} {
                $o create line $tx $py0 $tx $py1 -fill [dict get $col border] \
                    -width 1 -dash {1 6} -tags gad
                $o create line $tx $ry0 $tx $ry1 -fill [dict get $col border] \
                    -width 1 -dash {1 6} -tags gad
                $o create line $tx $py1 $tx [expr {$py1 + $tickh}] \
                    -fill [dict get $col muted] -width 1 -tags gad
                $o create line $tx $ry1 $tx [expr {$ry1 + $tickh}] \
                    -fill [dict get $col muted] -width 1 -tags gad
                _otext $o $tx [expr {$ry1 + $tickh + 2}] n [_fmt_num $t] \
                    $fcap [dict get $col muted] 0 center
            }
            set t [expr {$t + $step}]
        }

        # Target-time guide: the horizontal the model is solving for.
        if {$tgt ne ""} {
            set ty [expr {$py1 - ($tgt - $ymin) * $sy}]
            $o create line $px0 $ty $px1 $ty -fill [dict get $col muted] \
                -width 1 -dash {3 4} -tags gad
            _otext $o [expr {$px1 - 4}] [expr {$ty - $fcap}] se \
                "target [_fmt_num $tgt]s" $fcap [dict get $col muted] 0 right
        }

        # The fitted line, evaluated at the plot edges and clipped to the box.
        if {$m ne "" && $b ne ""} {
            set lx0 $xmin
            set lx1 $xmax
            set ly0 [expr {$m * $lx0 + $b}]
            set ly1 [expr {$m * $lx1 + $b}]
            # Clip to [ymin,ymax] by solving for x where the line leaves the box.
            foreach {edge} {0 1} {
                if {$edge == 0} { set ly $ly0 } else { set ly $ly1 }
                if {$ly < $ymin || $ly > $ymax} {
                    set bound [expr {$ly < $ymin ? $ymin : $ymax}]
                    if {abs($m) > 1e-9} {
                        set nx [expr {($bound - $b) / double($m)}]
                        if {$nx >= $xmin && $nx <= $xmax} {
                            if {$edge == 0} {
                                set lx0 $nx; set ly0 $bound
                            } else {
                                set lx1 $nx; set ly1 $bound
                            }
                        }
                    }
                }
            }
            $o create line \
                [expr {$px0 + ($lx0 - $xmin) * $sx}] [expr {$py1 - ($ly0 - $ymin) * $sy}] \
                [expr {$px0 + ($lx1 - $xmin) * $sx}] [expr {$py1 - ($ly1 - $ymin) * $sy}] \
                -fill [dict get $col info] -width 2 -tags gad
        }

        # The recommended grind, as a labelled vertical. On the regression rung
        # this is exactly where the fitted line crosses the target time (then
        # rounded to the grinder's increment), so the crossing of the two
        # dashed guides IS the answer the popup gives -- label it as such
        # rather than leaving the user to read it off the axis.
        if {$nextg ne ""} {
            set nx [expr {$px0 + ($nextg - $xmin) * $sx}]
            $o create line $nx $py0 $nx $py1 -fill [dict get $col info] \
                -width 1 -dash {2 5} -tags gad
            # Label inside the plot, flipped to the other side of the line when
            # the marker sits near the right edge so it cannot run off the card.
            set ntxt "grind [_fmt_num $nextg]"
            if {$nx > ($px0 + $px1) / 2} {
                _otext $o [expr {$nx - 5}] [expr {$py0 + 2}] ne $ntxt $fcap [dict get $col info] 0 right
            } else {
                _otext $o [expr {$nx + 5}] [expr {$py0 + 2}] nw $ntxt $fcap [dict get $col info] 0 left
            }
        }

        # Shot points. Newest first, so index 0 is the latest shot: draw it
        # filled and larger so "where am I now" is readable at a glance.
        set r [_clamp [expr {int($fcap * 0.34)}] 3 7]
        set i 0
        foreach p $pts {
            lassign $p x yy
            set cxp [expr {$px0 + ($x - $xmin) * $sx}]
            set cyp [expr {$py1 - ($yy - $ymin) * $sy}]
            if {$i == 0} {
                set rr [expr {$r + 2}]
                $o create oval [expr {$cxp - $rr}] [expr {$cyp - $rr}] \
                    [expr {$cxp + $rr}] [expr {$cyp + $rr}] \
                    -fill [dict get $col info] -outline [dict get $col panel] \
                    -width 2 -tags gad
            } else {
                $o create oval [expr {$cxp - $r}] [expr {$cyp - $r}] \
                    [expr {$cxp + $r}] [expr {$cyp + $r}] \
                    -fill [dict get $col text] -outline "" -tags gad
            }
            incr i
        }

        # y axis end labels, and the axis caption naming the series actually
        # fitted -- normalized time is not the same thing as shot time.
        _otext $o [expr {$px0 - 6}] $py0 ne [format %.0f $ymax] $fcap [dict get $col muted] 0 right
        _otext $o [expr {$px0 - 6}] $py1 se [format %.0f $ymin] $fcap [dict get $col muted] 0 right
        set ylab "shot time, s"
        if {[dict get $cm normalized]} { set ylab "time (normalized), s" }
        _otext $o $px0 [expr {$py1 + $gap}] nw $ylab $fcap [dict get $col muted] 0 left

        # ---- residual strip data, same x scale (axes and grid already drawn) ----
        _otext $o [expr {$px0 - 6}] $rmid e "0" $fcap [dict get $col muted] 0 right

        if {[llength $resid] > 0} {
            set rmax 0.0
            foreach rv $resid { if {abs($rv) > $rmax} { set rmax [expr {abs($rv)}] } }
            if {$rmax < 1e-6} { set rmax 1.0 }
            set rsy [expr {double($res_h) / 2.0 / ($rmax * 1.15)}]
            set i 0
            foreach p $pts rv $resid {
                lassign $p x yy
                set cxp [expr {$px0 + ($x - $xmin) * $sx}]
                set cyp [expr {$rmid - $rv * $rsy}]
                # Stem to zero: makes a one-sided (biased) pattern obvious.
                $o create line $cxp $rmid $cxp $cyp -fill [dict get $col muted] \
                    -width 1 -tags gad
                set fillc [dict get $col text]
                if {$i == 0} { set fillc [dict get $col info] }
                $o create oval [expr {$cxp - $r}] [expr {$cyp - $r}] \
                    [expr {$cxp + $r}] [expr {$cyp + $r}] \
                    -fill $fillc -outline "" -tags gad
                incr i
            }
            _otext $o [expr {$px0 - 6}] $ry0 ne "+[format %.1f $rmax]" $fcap [dict get $col muted] 0 right
        }

        _otext $o $px0 [expr {$ry1 + $tickh + 2 + $fcap + $gap}] nw \
            "residuals, s" $fcap [dict get $col muted] 0 left
        _otext $o $px1 [expr {$ry1 + $tickh + 2 + $fcap + $gap}] ne \
            "grind setting [format %c 0x2192]" $fcap [dict get $col muted] 0 right
    }

    proc _show_why_dialog {rec} {
        variable _glass_mat
        variable _colors_override
        lassign [_pgeom] parent W H o
        if {[catch {
            catch { destroy $o }
            # v3.16.0: same glass-or-opaque presentation as the popup
            # (v3.14.x) and the Curve (v3.15.0): the material's theme via
            # the draw-scoped override, the shared _present_card call
            # site, the opaque v3.13.x card on any glass failure.
            set glass [_glass_setup $W $H]
            set _colors_override ""
            if {$glass} { set _colors_override [dict get $_glass_mat theme] }
            set col [_colors]
            set F [_pfonts $H]
            set fsec  [dict get $F section]
            set fbody [dict get $F body]
            set fcap  [dict get $F caption]
            set fbtn  [dict get $F button]

            canvas $o -bg [dict get $col scrim] -highlightthickness 0 -bd 0 \
                -takefocus 0
            # v3.16.1: unplaced until the glass art is drawn (flash fix).
            if {!$glass} {
                place $o -in $parent -x 0 -y 0 -relwidth 1 -relheight 1
            }
            raise $o

            set cw [expr {int($W * 0.70)}]
            if {$cw > ($W - 120)} { set cw [expr {$W - 120}] }
            if {$cw < 320} { set cw [expr {$W - 24}] }
            set pad    [_clamp [expr {int($H * 0.055)}] 28 56]
            set inner  [expr {$cw - 2 * $pad}]
            set gap_sm [_clamp [expr {int($H * 0.012)}] 8 14]
            set gap_lg [_clamp [expr {int($H * 0.025)}] 14 26]
            set gap_xl [_clamp [expr {int($H * 0.040)}] 24 40]
            set btnh   [_clamp [expr {int($H * 0.085)}] 54 70]
            set radius [_clamp [expr {int($H * 0.02)}] 10 20]
            set row_pitch [expr {int($fbody * 175 / 100)}]
            set reason_lineh [expr {int($fbody * 135 / 100)}]

            set rows [list \
                "Method" [_forecast_method_label [_dget $rec method]] \
                "Bag shots (n)" "[_dget $rec n] eligible[_forecast_excluded_txt $rec]" \
                "Shot time" "[_fmt_num [dict get $rec actual]]s  (target [_fmt_num [dict get $rec target]]s)"]
            # v3.33.0: a variant's cup, advice first (_fit_text clips the end).
            set cupv [_cup_why $rec]
            if {$cupv ne ""} { lappend rows "Cup" $cupv }
            # v3.19.0: the score left the popup (it shows plain words now).
            if {[dict exists $rec confidence]} {
                # v3.19.1: the popup's word for the band, not GA's internal
                # Poor/Fair/Good/Excellent (confidence_band stays raw for Lumen).
                # v3.24.0 (F23): word first, the score after: "Medium (40%)".
                lappend rows "Confidence" [_conf_words [dict get $rec confidence] [_dget $rec confidence_band]]
            }
            if {[dict get $rec method] eq "regression"} {
                lappend rows "Learned slope" "[_fmt_num [dict get $rec m]] s/grind" \
                    "Model fit R\u00B2" [_forecast_r2_txt $rec] \
                    "Predicted time" "[_fmt_num [dict get $rec predicted_time]]s at [_fmt_num [dict get $rec next]]"
                # v3.18.0: one row, only when the target is out of reach.
                # v3.18.1: advice first, number last -- _fit_text clips the
                # END of a value, and at popup_font_scale 1.25+ it clipped
                # "change dose or yield" itself.
                if {[_reach_out $rec]} {
                    lappend rows "Grind reach" \
                        "change dose or yield (ideal [format %.1f [dict get $rec reach g_target]])"
                }
            } else {
                # v3.11.0: the ladder works in normalized time now. When that
                # differs from the clock, show the number the rung actually
                # used, or the Shot time row above makes the recommendation
                # look like it moved the wrong way.
                # v3.27.0: a repeat at the newest grind stepped from its
                # average (_grind_run): name that, not the newest shot.
                if {[dict exists $rec same_grind count]} {
                    set sg [dict get $rec same_grind]
                    lappend rows "Shot average" \
                        "[_fmt_num [format %.1f [dict get $sg mean]]]s over [dict get $sg count] shots at [_grind_fmt [dict get $sg grind]] (what this rung used)"
                } elseif {[_dget $rec normalized] == 1} {
                    set _tn ""
                    catch { set _tn [dict get [lindex [dict get $rec shots] 0] t_norm] }
                    if {$_tn ne ""} {
                        lappend rows "Normalized time" "[_fmt_num $_tn]s (what this rung used)"
                    }
                }
                lappend rows "Seconds per step" [_fmt_num [dict get $rec s_per_step]]
            }
            # v3.25.0: the choke rule, technical words (the popup has the
            # plain "Choked: ..." line).
            set ctxt [_choke_txt $rec]
            if {$ctxt ne ""} { lappend rows "Choke" $ctxt }
            set stxt [_stopped_txt $rec]
            if {$stxt ne ""} { lappend rows "Stopped early" $stxt }
            set dtxt [_dial_txt $rec]
            if {$dtxt ne ""} { lappend rows "Dial" $dtxt }
            lappend rows "Rounded" "to [_fmt_num [dict get $rec rounding_increment]] \u2192 [_fmt_num [dict get $rec next]]" \
                "Grinder range" "[_fmt_num [dict get $rec grinder_min]] \u2013 [_fmt_num [dict get $rec grinder_max]]"
            set nrows [expr {[llength $rows] / 2}]

            set reason ""
            if {[dict exists $rec reason]} { set reason [dict get $rec reason] }
            set rlines [_text_lines $reason $fbody $inner]
            if {$rlines > 3} { set rlines 3 }

            set reason_h 0
            if {$reason ne ""} {
                set reason_h [expr {$gap_xl + $fcap + $gap_sm + $rlines * $reason_lineh}]
            }
            set fixed_h [expr {$pad + $fsec + $gap_lg + $reason_h + $gap_xl + $btnh + $pad}]
            # v3.18.1: the card is capped at H-40 and the buttons hang from
            # its bottom, so anything over the cap used to come out of the
            # gap above them -- at popup_font_scale 1.4+ the reason's last
            # line ran into Back / OK once the Grind reach row was added.
            # Take the overflow from the row pitch instead, never below one
            # reason line.
            set over [expr {$fixed_h + $nrows * $row_pitch - ($H - 40)}]
            if {$over > 0 && $nrows > 0} {
                set row_pitch [expr {max($reason_lineh, $row_pitch - int(ceil(double($over) / $nrows)))}]
            }
            set ch [expr {$fixed_h + $nrows * $row_pitch}]
            if {$ch > ($H - 40)} { set ch [expr {$H - 40}] }

            set x0 [expr {int(($W - $cw) / 2)}]
            set y0 [expr {int(($H - $ch) / 2)}]
            set x1 [expr {$x0 + $cw}]
            set y1 [expr {$y0 + $ch}]
            set cx [expr {int(($x0 + $x1) / 2)}]

            lassign [_present_card $o $parent glass $x0 $y0 $x1 $y1 $radius $col] \
                x0 y0 x1 y1 cx

            set y [expr {$y0 + $pad}]
            _otext $o $cx [expr {$y + $fsec / 2}] center "Why this recommendation" $fsec [dict get $col text] $inner center bold
            incr y [expr {$fsec + $gap_lg}]

            set lab_x [expr {$x0 + $pad}]
            set val_x [expr {$x0 + $pad + int($inner * 0.40)}]
            set val_w [expr {$x1 - $pad - $val_x}]
            foreach {lab val} $rows {
                set ly [expr {$y + $row_pitch / 2}]
                _otext $o $lab_x $ly w $lab $fbody [dict get $col muted] [expr {$val_x - $lab_x - 10}] left
                _otext $o $val_x $ly w [_fit_text $val $fbody $val_w] $fbody [dict get $col text] $val_w left
                incr y $row_pitch
            }
            if {$reason ne ""} {
                incr y $gap_xl
                _otext $o $lab_x [expr {$y + $fcap / 2}] w "Reason" $fcap [dict get $col muted] $inner left
                incr y [expr {$fcap + $gap_sm}]
                _otext $o $lab_x $y nw $reason $fbody [dict get $col text] $inner left
            }

            set bgap [_clamp [expr {int($cw * 0.05)}] 24 56]
            set btnw [expr {int(($cw - 2 * $pad - $bgap) / 2)}]
            set bty2 [expr {$y1 - $pad}]
            set bty1 [expr {$bty2 - $btnh}]
            set bx0 [expr {$x0 + $pad}]
            _obutton $o $bx0 $bty1 [expr {$bx0 + $btnw}] $bty2 "Back" $fbtn \
                [list ::plugins::GrindAdvisor::_reshow_popup]
            set bx0 [expr {$bx0 + $btnw + $bgap}]
            _obutton $o $bx0 $bty1 [expr {$bx0 + $btnw}] $bty2 "OK" $fbtn \
                [list ::plugins::GrindAdvisor::_close_dialog]

            after 200  [list catch [list raise $o]]
            after 600  [list catch [list raise $o]]
        } err]} {
            catch { destroy $o }
            catch { msg "GrindAdvisor: why dialog failed: $err" }
            set _colors_override ""
            return 0
        }
        # Draw-scoped, exactly like _show_overlay_dialog (v3.14.5).
        set _colors_override ""
        return 1
    }

    proc _clamp {v lo hi} {
        if {$v < $lo} { return $lo }
        if {$v > $hi} { return $hi }
        return $v
    }

    proc _font {size {weight normal}} {
        # Negative sizes in Tk are pixels. This is much more predictable on
        # Android/AndroWish than positive point sizes, which were causing the
        # popup to look enormous on 1340x800 tablets.
        set px [expr {int(abs($size))}]
        if {$px < 8} { set px 8 }
        return [list Helvetica [expr {-$px}] $weight]
    }

    proc _otext {o x y anchor text size fill wrap {justify center} {weight normal}} {
        if {[catch {
            $o create text $x $y -text $text -anchor $anchor -justify $justify \
                -fill $fill -width $wrap -font [_font $size $weight] -tags gad
        }]} {
            $o create text $x $y -text $text -anchor $anchor -justify $justify \
                -fill $fill -width $wrap -tags gad
        }
    }

    # v3.16.6: enabled 0 draws the palette's disabled look (btnoff fill,
    # btnofftext label) and binds no tap -- the pager's unavailable end,
    # the same "disabled, never hidden" rule the dui pages follow.
    proc _obutton {o x0 y0 x1 y1 label size cmd {enabled 1}} {
        variable _btnseq
        set col [_colors]
        set tag "gad_btn_[incr _btnseq]"
        set r [_clamp [expr {int(($y1 - $y0) * 0.22)}] 8 18]
        if {$enabled} {
            set fill [dict get $col btn]
            set edge [dict get $col btnborder]
            set ink  [dict get $col btntext]
        } else {
            set fill [dict get $col btnoff]
            set edge $fill
            set ink  [dict get $col btnofftext]
        }
        # v3.22.0 (F9): the shape alone carries ${tag}_face (the label shares
        # $tag), so a press tints the face and never the text.
        if {[catch {
            _opoly $o $x0 $y0 $x1 $y1 $r $fill $edge [list gad $tag ${tag}_face]
        }]} {
            $o create rectangle $x0 $y0 $x1 $y1 -fill $fill \
                -outline $edge -width 1 -tags [list gad $tag ${tag}_face]
        }
        if {[catch {
            $o create text [expr {($x0 + $x1) / 2}] [expr {($y0 + $y1) / 2}] \
                -text $label -anchor center -fill $ink \
                -font [_font $size bold] -tags [list gad $tag]
        }]} {
            $o create text [expr {($x0 + $x1) / 2}] [expr {($y0 + $y1) / 2}] \
                -text $label -anchor center -fill $ink \
                -tags [list gad $tag]
        }
        # v3.22.0 (F9): tint on touch-down (painted at once), act on release
        # as before. The tones are captured here: the glass/opaque choice is
        # draw-scoped (_colors_override is cleared after each draw).
        if {$enabled} {
            $o bind $tag <ButtonPress-1> [list ::plugins::GrindAdvisor::_obutton_press $o ${tag}_face \
                [dict get $col btnpress] $fill $edge]
            $o bind $tag <ButtonRelease-1> [list ::plugins::GrindAdvisor::_obutton_release $o ${tag}_face \
                $fill $edge $cmd]
        }
    }

    # The outline takes the tone too where it normally matches the fill (the
    # opaque families: one solid shape, like a pressed page button); the
    # glass families keep their deliberate border (review). A safety
    # restore after 2 s covers a touch Android cancels without a release
    # (the face would otherwise stay tinted until the next redraw).
    proc _obutton_press {o face tone fill edge} {
        if {$edge eq $fill} {
            $o itemconfigure $face -fill $tone -outline $tone
        } else {
            $o itemconfigure $face -fill $tone
        }
        update idletasks
        after 2000 [list ::plugins::GrindAdvisor::_obutton_unpress $o $face $fill $edge]
    }

    proc _obutton_unpress {o face fill edge} {
        if {[winfo exists $o] && [llength [$o find withtag $face]] > 0} {
            $o itemconfigure $face -fill $fill -outline $edge
        }
    }

    # The face goes back to its resting fill, then the action runs. Most
    # actions destroy or redraw the overlay, so the restore comes first and
    # only touches the face if the canvas still exists.
    proc _obutton_release {o face fill edge cmd} {
        _obutton_unpress $o $face $fill $edge
        uplevel #0 $cmd
    }

    # Color scheme for the popup. Dark by default to match dark skins; set
    # ::plugins::GrindAdvisor::settings(popup_theme) to "light" for a light one.
    # One layout, two color sets (v2.0.0 added the "muted" secondary text
    # color; everything else unchanged).
    #
    # v3.14.0: optional theme override. The glass popup must follow the
    # MATERIAL's theme (light text on a dark slab and vice versa), so a
    # glass draw passes the skin's theme here; the Popup theme setting
    # keeps governing the opaque popup and every other overlay.
    #
    # v3.14.5: the override is also a DRAW-SCOPED variable, because
    # helpers like _obutton call _colors themselves -- on the tablet the
    # light-material popup rendered dark buttons (owner screenshot,
    # light theme). _show_overlay_dialog sets _colors_override for the
    # duration of a glass draw and clears it before returning (and
    # _close_dialog clears it again, belt and braces), so every helper
    # in that draw agrees on the material's palette. The popup, Curve
    # and Why? glass this way; History and every opaque fallback keep
    # following popup_theme (v3.16.2).
    #
    # v3.16.6: two palette families. GLASS draws (override = the
    # material's theme) keep the v3.14 material palettes byte for byte.
    # OPAQUE draws (no override: History, Bag Stats, the opaque popup,
    # Curve/Why without glass) follow popup_theme with the SHARED PLUGIN
    # PAGE palette -- _apply_palette's values, the ones ShotHistoryEditor,
    # MaintenanceTracker and BeanScanner paint -- instead of the old black
    # #000000 scrim and iOS greys (owner 2026-09-30: "should be the same
    # dark as all the plugins"). New keys: body (secondary card line,
    # text_body) and btnoff/btnofftext (a disabled pager button).
    #
    # v3.16.7 contrast pass: the OPAQUE palettes follow _apply_palette's
    # new values -- light btntext #2b2b2b (white on the periwinkle was
    # 1.7:1) and muted #595959, dark muted #9aa0ad. The GLASS palettes
    # are untouched.
    # v3.22.0 (F9): btnpress, an enabled button's face while a finger is
    # on it (opaque = the pages' btn_press_fill; glass light #D1D1D6 keeps
    # #222222 at 10.5:1, glass dark #48484A keeps #ECECEC at 7.7:1).
    variable _colors_override ""

    proc _colors {{override ""}} {
        variable _colors_override
        if {$override eq ""} { set override $_colors_override }
        # v3.19.0 (F15): status colours only on warnings and the confidence
        # dot, never the hero. v3.23.0 (F21): every family takes the shared
        # roles from _status_roles -- ok (was `good`: #0B6E4F / #34C759),
        # warn (dark #E8B34C everywhere; opaque dark was #e0a860), danger,
        # and info (was `accent`, the Curve's green: a neutral plot no
        # longer reads as "OK"). Text >= 4.5:1 on the panel, the scrim and
        # Lumen's baked glass (worst: light ok 4.75 on the #d5d6e3 scrim,
        # light ok 4.94 on the #D8DBE1 glass); glass art is baked, so
        # check its screenshot.
        if {$override eq "light"} {
            return [dict merge [dict create \
                scrim "#F2F3F5" panel "#FFFFFF" border "#CCCCCC" \
                text "#222222" body "#222222" muted "#6a6a6a" \
                btn "#EFEFEF" btnborder "#999999" btntext "#222222" \
                btnoff "#EFEFEF" btnofftext "#999999" btnpress "#D1D1D6"] \
                [_status_roles 0]]
        }
        if {$override eq "dark"} {
            return [dict merge [dict create \
                scrim "#000000" panel "#1C1C1E" border "#3A3A3C" \
                text "#ECECEC" body "#ECECEC" muted "#A0A0A6" \
                btn "#2C2C2E" btnborder "#48484A" btntext "#ECECEC" \
                btnoff "#2C2C2E" btnofftext "#6A6A6E" btnpress "#48484A"] \
                [_status_roles 1]]
        }
        if {[_setting popup_theme dark] eq "light"} {
            return [dict merge [dict create \
                scrim "#d5d6e3" panel "#FFFFFF" border "#dcdcdc" \
                text "#2b2b2b" body "#444444" muted "#595959" \
                btn "#c0c5e3" btnborder "#c0c5e3" btntext "#2b2b2b" \
                btnoff "#dddddd" btnofftext "#999999" btnpress "#a6acd1"] \
                [_status_roles 0]]
        }
        return [dict merge [dict create \
            scrim "#23252e" panel "#32353f" border "#464b58" \
            text "#e8e9ee" body "#c2c5cf" muted "#9aa0ad" \
            btn "#4a5473" btnborder "#4a5473" btntext "#ffffff" \
            btnoff "#3a3e4a" btnofftext "#999999" btnpress "#5f6a8c"] \
            [_status_roles 1]]
    }

    proc _close_dialog {} {
        variable popup_active
        variable _colors_override
        set _colors_override ""
        # Release the glass grab first (v3.14.1); destroying the overlay
        # would release it too (Tk drops a destroyed window's grab), this
        # is belt and braces.
        catch { _glass_ungrab }
        # Destroy the overlay widget wherever it was parented.
        catch { destroy .grindadvisor_overlay }
        set sc [_get_canvas]
        if {$sc ne ""} {
            set parent [winfo parent $sc]
            if {$parent ne "."} { catch { destroy "$parent.grindadvisor_overlay" } }
            catch { $sc delete grindadvisor_dialog }
        }
        catch { destroy .grindadvisor }
        # Drop the glass photos (v3.14.0) AFTER the widgets that showed
        # them are gone -- they are the only thing an overlay leaves
        # behind.
        catch { _glass_cleanup }
        set popup_active 0
    }

    proc _history_and_close {} {
        # Safe history: do NOT navigate to the skin's history page. Some skins
        # accept a guessed page name but show a blank white screen. Instead,
        # show a small read-only recent-shot list using the same overlay.
        _show_history_dialog
    }

    # ------------------------------------------------------------------
    #  v3.23.0 (design review F21): one date and one count language across
    #  the owner's plugins and Lumen. Copied verbatim from the shared spec;
    #  they replace _format_clock ("2026-09-29 21:29", always 24 h) and
    #  _bag_date_short ("29 Sep"), and the "Shots 1-5 of 25" / "Page 1 / 3"
    #  strings. SDB's shot clock is an INTEGER epoch; anything else reads as
    #  no date.
    # ------------------------------------------------------------------
    # F21 (shared): dates follow Lumen's clock settings when Lumen is the skin, else the
    # core's enable_ampm; day first unless Lumen says mdy. Text is picked with if, never expr ?:.
    proc _clock_24h {} {
        if {[llength [info commands ::lumen::time_format]]} {
            if {[::lumen::time_format] == 12} { return 0 }
            return 1
        }
        if {[info exists ::settings(enable_ampm)] && $::settings(enable_ampm) == 1} { return 0 }
        return 1
    }
    proc _clock_mdy {} {
        if {[llength [info commands ::lumen::date_format]] && [::lumen::date_format] eq "mdy"} { return 1 }
        return 0
    }
    # Same day/time strings as Lumen's own taskbar (zero-padded day and 12 h hour), so a
    # plugin date and Lumen read identically: "Fri 02 Oct 21:29", "Fri Oct 02 09:29 PM".
    # " 2025" is added when the date is not in the current year.
    proc _fmt_when {ts} {
        if {![string is wide -strict $ts] || $ts <= 0} { return {} }
        if {[_clock_mdy]} { set f {%a %b %d} } else { set f {%a %d %b} }
        if {[clock format $ts -format %Y] ne [clock format [clock seconds] -format %Y]} { append f { %Y} }
        if {[_clock_24h]} { append f { %H:%M} } else { append f { %I:%M %p} }
        return [clock format $ts -format $f]
    }
    # Date only, for ranges and tight columns: "29 Sep" / "Sep 29" (+ " 2025" if not this year).
    proc _fmt_day {ts} {
        if {![string is wide -strict $ts] || $ts <= 0} { return {} }
        if {[_clock_mdy]} { set f {%b %d} } else { set f {%d %b} }
        if {[clock format $ts -format %Y] ne [clock format [clock seconds] -format %Y]} { append f { %Y} }
        return [clock format $ts -format $f]
    }
    # Time only (e.g. "comes back at 21:39" / "09:39 PM"): same 12/24 h rule.
    proc _fmt_time {ts} {
        if {![string is wide -strict $ts] || $ts <= 0} { return {} }
        if {[_clock_24h]} { return [clock format $ts -format %H:%M] }
        return [clock format $ts -format {%I:%M %p}]
    }

    # MaintenanceTracker's _fmt_ago, verbatim (the shared relative caption).
    # v0.20.0: human relative time -- minutes up to 59, hours up to 23,
    # then days (owner request; "0 days ago" told you nothing on the day
    # you actually did the task). Singular/plural spelled out; a clock
    # skew into the future reads as "just now".
    proc _fmt_ago {ts} {
        if {![string is wide -strict $ts] || $ts <= 0} { return "" }
        set secs [expr {[clock seconds] - $ts}]
        if {$secs < 60} { return [translate "just now"] }
        set mins [expr {$secs / 60}]
        if {$mins < 60} {
            if {$mins == 1} { return "1 [translate {minute ago}]" }
            return "$mins [translate {minutes ago}]"
        }
        set hours [expr {$secs / 3600}]
        if {$hours < 24} {
            if {$hours == 1} { return "1 [translate {hour ago}]" }
            return "$hours [translate {hours ago}]"
        }
        set days [expr {$secs / 86400}]
        if {$days == 1} { return "1 [translate {day ago}]" }
        return "$days [translate {days ago}]"
    }

    # F21 counts: one pattern per list type (shared spec, verbatim).
    proc _plural {n one {many ""}} {
        if {$many eq ""} { set many "${one}s" }
        if {$n == 1} { return "$n $one" }
        return "$n $many"
    }
    # Card lists: "1-5 of 188 shots" (en dash); "No shots" when empty.
    proc _range_count {first last total one {many ""}} {
        if {$many eq ""} { set many "${one}s" }
        if {$total <= 0} { return "No $many" }
        set word $many
        if {$total == 1} { set word $one }
        return "$first[format %c 0x2013]$last of $total $word"
    }
    # Paged text, grids, menus: "Page 1 of 4" ("" for one page).
    proc _page_count {idx total} {
        if {$total <= 1} { return "" }
        return "Page [expr {$idx + 1}] of $total"
    }

    proc _fmt1 {value suffix} {
        if {$value eq ""} { return "" }
        return "[format %.1f $value]$suffix"
    }

    proc _fmt_num {value} {
        if {$value eq ""} { return "" }
        set out [format %.3f $value]
        set out [string trimright $out 0]
        set out [string trimright $out .]
        if {$out eq "-0"} { set out "0" }
        return $out
    }

    # ------------------------------------------------------------------
    #  v2.0.0 history card list. Same data pipeline as before (read-only
    #  SDB fetch -> valid-espresso filter -> per-shot recommendation).
    #  v3.20.0 (F16): one card dict per shot for _draw_card:
    #    big / cap: the recommended grind, large on the right, the move
    #    l1 (primary): the grind used + the time against the target
    #    l2 (body): date/time, dose, ratio, yields
    #    l3 (caption): bag name, "shot N on this bag", the confidence word
    #       (or "first shot on this bag") -- never the shot time
    #    warn (amber): out of reach, then channeling; warn_short when both
    #  honoring the user's history_show_* display options.
    # ------------------------------------------------------------------
    variable _hist_offset 0
    variable _hist_cards {}

    proc _history_cards {{max_shots 25}} {
        variable GA_ON_TARGET_TOL
        lassign [locate_shot_source] db table fields
        if {$db eq "" || $table eq ""} { return [list] }
        set rows [_fetch_recent $db $table $fields [expr {$max_shots + 35}]]
        set rows [_filter_valid_rows $rows $fields]
        set cards {}
        set nrows [llength $rows]
        for {set pos 0} {$pos < $nrows && [llength $cards] < $max_shots} {incr pos} {
            set r [lindex $rows $pos]
            set g [_to_float [_dget $r grind]]
            set t [_duration_seconds [_dget $r duration]]
            if {$g eq "" || $t eq ""} { continue }
            set d [_to_float [_dget $r dose]]
            set set_y [_to_float [_dget $r set_yield]]
            set actual_y [_to_float [_dget $r actual_yield]]

            set current [_shot_from_row $r]
            set rec [_forecast_rec $rows $fields $pos]
            set bag_shot [_bag_shot_count $current $rows $pos]
            if {$bag_shot ne ""} { dict set rec bag_shot $bag_shot }
            # v3.38.0: the warning and the confidence on one dial, as the popup.
            set drows [dict get [_bag_on_dial $rows $pos] rows]
            set warning [_channel_warning $current $drows [expr {$pos + 1}]]
            if {$warning ne ""} { dict set rec channel_warning $warning }
            # The confidence that shot's popup showed (as _decorate_rec,
            # display only): the plain reason in l3, read only when shown.
            if {[_setting history_show_reason 1]} {
                set conf [_calibration_confidence [lrange $drows $pos end]]
                if {[dict get $conf ok]} { dict set rec confidence_band [dict get $conf band] }
            }

            # v3.20.0 (design review F16, plain words): the recommended grind
            # LARGE on the right with the move under it; the left column
            # leads with what happened -- the grind and the time against the
            # target -- then the recipe, then the bag. Each part still obeys
            # its history_show_* option (History Display Options).
            set P [_plain_words $rec]
            set sep "  [format %c 0xB7]  "
            set card [dict create]
            # Every valid row forecasts (first_shot at least); a rec without
            # `next` only loses its big number, never the whole list.
            if {[_setting history_show_recommended_grind 1] && [_dget $rec next] ne ""} {
                dict set card big [_grind_fmt [dict get $rec next]]
                dict set card cap [dict get $P move]
            }

            set l1 {}
            if {[_setting history_show_set_grind 1]} { lappend l1 "Grind [_grind_fmt $g]" }
            if {[_setting history_show_shot_time 1]} {
                # The time the engine judged (review): the yield-adjusted one
                # when normalization moved it 0.5 s+, labelled as the popup
                # labels it, so "fast" never sits next to "coarser by".
                set tu $t
                set adj 0
                if {[dict get $P used] ne ""} {
                    set tu [dict get $P used]
                    set adj [dict get $P adj]
                }
                set tgt [_dget $rec target]
                if {$tgt eq ""} { set tgt [_setting target_time 28.0] }
                # Judged at the 0.1 s it is printed at, so "30 s ... (2 s
                # slow)" never sits beside a "30 s (on target)".
                set err [expr {round(($tgt - $tu) * 10) / 10.0}]
                if {abs($err) <= $GA_ON_TARGET_TOL} {
                    set how "on target"
                } elseif {$err > 0} {
                    set how "[_num1 $err] s fast"
                } else {
                    set how "[_num1 [expr {-$err}]] s slow"
                }
                # v3.27.0: a repeat stepped from its average: the verdict
                # is the average's, labelled, so "on target" never sits next
                # to "coarser by" (the shot's own time still leads).
                if {[dict exists $rec same_grind mean]} {
                    set am [dict get $rec same_grind mean]
                    set aerr [expr {round(($tgt - $am) * 10) / 10.0}]
                    if {abs($aerr) <= $GA_ON_TARGET_TOL} {
                        set av "on target"
                    } elseif {$aerr > 0} {
                        set av "[_num1 $aerr] s fast"
                    } else {
                        set av "[_num1 [expr {-$aerr}]] s slow"
                    }
                    set how "avg [_num1 $am] s: $av"
                }
                # v3.33.0: a variant is never fast or slow against the target.
                if {[_is_cup_rec $rec]} {
                    set how "[_num1 [dict get $rec cup_yield]] g out, not counted"
                }
                # v3.37.0: a counted 30 g shot, against its cup's own time.
                set chow [_counted_how $rec]
                if {$chow ne "" && ![dict exists $rec same_grind mean]} {
                    set how "$chow for [_num1 [dict get $rec cup_yield]] g out"
                }
                # v3.25.0: a choke's time is when it was stopped, not slow.
                if {[_choke_line $rec] ne ""} {
                    set how "choked: [_num1 [dict get $rec choke yield]] g of [_num1 [dict get $rec choke set_yield]] g"
                }
                # v3.37.2: nor is a shot stopped early fast.
                if {[_stopped_line $rec] ne ""} {
                    set how "stopped early: [_num1 [dict get $rec stopped yield]] g of [_num1 [dict get $rec stopped set_yield]] g"
                }
                if {$adj} {
                    lappend l1 "[_num1 $tu] s yield-adjusted ($how)"
                } else {
                    lappend l1 "[_num1 $tu] s ($how)"
                }
            }
            dict set card l1 [join $l1 $sep]

            set l2 {}
            if {[_setting history_show_datetime 1]} {
                # v3.23.0 (F21): "Mon 29 Sep 21:29" / "Mon Sep 29 09:29 PM"
                # (Lumen's clock settings) leads l2; "4 days ago" is the
                # caption in the l1 row's date column, which ends on one
                # column for the page (datebw, as Bag Stats).
                set ts [string trim [_dget $r timestamp]]
                set dt [_fmt_when $ts]
                if {$dt ne ""} {
                    lappend l2 $dt
                    dict set card date [_fmt_ago $ts]
                }
            }
            if {[_setting history_show_set_dose 1] && $d ne ""} { lappend l2 "[_num1 $d] g in" }
            if {[_setting history_show_set_ratio 1] && $d ne "" && $set_y ne "" && $d > 0} {
                lappend l2 [format "1:%.1f" [expr {$set_y / double($d)}]]
            }
            if {[_setting history_show_set_yield 1] && $set_y ne ""} { lappend l2 "[_num1 $set_y] g target" }
            if {[_setting history_show_actual_yield 0] && $actual_y ne ""} { lappend l2 "[_num1 $actual_y] g out" }
            dict set card l2 [join $l2 $sep]

            # F16: "the bean on line 3" -- shots of two bags must not run
            # together -- so the bag leads, then its shot number, then the
            # reason in plain words: how sure the recommendation was (the
            # time is l1's, under its own Shot Time option; the move is
            # under the big number; the technical reason lives under Why?).
            set l3 {}
            if {[_setting history_show_bag_name 1]} {
                set bl [_bag_label $r]
                if {$bl ne ""} { lappend l3 $bl }
            }
            set bs_shown 0
            if {[_setting history_show_bag_shot 1] && [dict exists $rec bag_shot]} {
                lappend l3 "shot [dict get $rec bag_shot] on this bag"
                set bs_shown 1
            }
            if {[_setting history_show_reason 1]} {
                set bw [_band_plain [dict get $P band]]
                if {$bw ne ""} {
                    lappend l3 "$bw confidence"
                } elseif {[_dget $rec n] eq "1" && !$bs_shown} {
                    # "shot 1 on this bag" already says it when shown.
                    lappend l3 "first shot on this bag"
                }
            }
            dict set card l3 [join $l3 $sep]
            # Warnings in amber, as the popup shows them: the bag's dead end
            # (out of reach, the actionable one) first, then the shot's own
            # (channeling). Both together outgrow a shared row, so the card
            # also carries a short form _draw_card uses when it must.
            set sign [format %c 0x26A0]
            set reach ""
            if {[_reach_out $rec]} {
                set reach "[_num1 [dict get $rec target]] s is out of reach by grind: change dose or yield"
            }
            set chan [dict get $P warning]
            set warns {}
            foreach w [list $reach $chan] { if {$w ne ""} { lappend warns $w } }
            if {[llength $warns] > 0} {
                dict set card warn "$sign [join $warns $sep]"
            }
            if {$reach ne "" && $chan ne ""} {
                dict set card warn_short "$sign $reach${sep}check puck prep"
            }
            lappend cards $card
        }
        return $cards
    }

    # v3.20.0 (design review F16): one card of the History / Bag Stats
    # lists, drawn the same way for both. The number you came for is LARGE
    # and right-aligned (`big`, title size -- or primary size for a word,
    # `bigsize word` -- in `bigrole`'s colour, `cap` under it); the left
    # column keeps the three baselines (l1 bold, l2 body, l3 caption with
    # `warn` appended in amber; stacked, so an empty line leaves no hole),
    # clipped an xl gap short of that block;
    # `date` sits right-aligned in the l1 row, left of the block. Card keys
    # are all optional. Physical px, like every overlay.
    proc _draw_card {o lx rx top pf F col card} {
        set fprim [dict get $F primary]
        set fbody [dict get $F body]
        set fcap  [dict get $F caption]
        set card_h [expr {int(96 * $pf)}]
        set pad_x  [expr {int(18 * $pf)}]
        set xl     [expr {int(32 * $pf)}]
        set lg     [expr {int(24 * $pf)}]
        set seam   3
        _opoly $o $lx $top $rx [expr {$top + $card_h}] [expr {int(12 * $pf)}] \
            [dict get $col panel] [dict get $col border] gad
        set left  [expr {$lx + $pad_x}]
        set right [expr {$rx - $pad_x}]

        lassign [_card_block $card $F [_card_maxbw $lx $rx $pf]] bw big cap bsize
        set role [_dget $card bigrole]
        if {$role eq ""} { set role text }
        if {$big ne ""} {
            _otext $o $right [expr {$top + int(40 * $pf)}] e $big $bsize [dict get $col $role] [expr {$bw + 4}] right bold
        }
        if {$cap ne ""} {
            _otext $o $right [expr {$top + int(80 * $pf)}] e $cap $fcap [dict get $col muted] [expr {$bw + 4}] right
        }
        set text_r [expr {$bw > 0 ? $right - $bw - $xl : $right}]
        set text_w [expr {$text_r - $left}]

        # The left lines stack on the three baselines with no hole: a line
        # whose options are all off (the owner's History has date, dose,
        # ratio and yield off, so l2 is empty) lets the next one move up.
        # Text is picked with if, never `expr ?:` (it rewrites "0715").
        set ys [list [expr {$top + int(30 * $pf)}] [expr {$top + int(56 * $pf)}] [expr {$top + int(80 * $pf)}]]
        set k 0
        set l1 [_dget $card l1]
        set date [_dget $card date]
        if {$l1 ne "" || $date ne ""} {
            set y [lindex $ys $k]
            set l1w $text_w
            if {$date ne ""} {
                # v3.21.0: `datebw` (Bag Stats) is the widest right block
                # on the page, so every date ends on one column (they moved
                # ~70 px between "Out of reach" and number cards).
                set date_r $text_r
                set dbw [_dget $card datebw]
                if {[string is double -strict $dbw] && $dbw > $bw} {
                    set date_r [expr {$right - $dbw - $xl}]
                }
                set dw [font measure [_font $fcap] $date]
                _otext $o $date_r $y e $date $fcap [dict get $col muted] [expr {$dw + 4}] right
                set l1w [expr {$date_r - $dw - $lg - $left}]
            }
            if {$l1 ne ""} {
                _otext $o $left $y w [_fit_text $l1 $fprim $l1w bold] $fprim [dict get $col text] $l1w left bold
            }
            incr k
        }
        set l2 [_dget $card l2]
        if {$l2 ne ""} {
            _otext $o $left [lindex $ys $k] w [_fit_text $l2 $fbody $text_w] $fbody [dict get $col body] $text_w left
            incr k
        }
        # The caption (l3, muted) and the warning (amber). A warning takes
        # its own full-width row when one is free below the caption (the
        # owner's History: l2 off), or the caption's row when there is no
        # caption. Otherwise they share the last row: the warning is
        # budgeted FIRST (up to 60%) and l3 gets what is left, so a long
        # caption never pushes a warning off; it follows l3 an lg gap (+ the
        # bbox seam) on. `warn_short` stands in when `warn` would be cut.
        set fc [_font $fcap]
        set l3 [_dget $card l3]
        set warn [_dget $card warn]
        set wshort [_dget $card warn_short]
        if {$warn eq ""} {
            if {$l3 ne ""} {
                _otext $o $left [lindex $ys $k] w [_fit_text $l3 $fcap $text_w] $fcap [dict get $col muted] $text_w left
            }
            return
        }
        if {$l3 eq "" || $k < 2} {
            if {$l3 ne ""} {
                _otext $o $left [lindex $ys $k] w [_fit_text $l3 $fcap $text_w] $fcap [dict get $col muted] $text_w left
                incr k
            }
            if {$wshort ne "" && [font measure $fc $warn] > $text_w} { set warn $wshort }
            _otext $o $left [lindex $ys $k] w [_fit_text $warn $fcap $text_w] $fcap [dict get $col warn] $text_w left
            return
        }
        set y [lindex $ys $k]
        set wmax [expr {int($text_w * 0.60)}]
        if {$wshort ne "" && [font measure $fc $warn] > $wmax} { set warn $wshort }
        set warn [_fit_text $warn $fcap $wmax]
        set l3w [expr {$text_w - [font measure $fc $warn] - $lg - $seam}]
        set l3t ""
        if {$l3w > 40} { set l3t [_fit_text $l3 $fcap $l3w] }
        set used 0
        if {$l3t ne ""} {
            _otext $o $left $y w $l3t $fcap [dict get $col muted] $l3w left
            set used [expr {[font measure $fc $l3t] + $lg + $seam}]
        }
        _otext $o [expr {$left + $used}] $y w $warn $fcap [dict get $col warn] [expr {$text_w - $used}] left
    }

    # The right block's widest line and its fitted texts: {bw big cap bsize}.
    # One measure for _draw_card and for Bag Stats' date column (datebw).
    proc _card_block {card F maxbw} {
        set fcap [dict get $F caption]
        set bsize [dict get $F title]
        if {[_dget $card bigsize] eq "word"} { set bsize [dict get $F primary] }
        set big [_dget $card big]
        set cap [_dget $card cap]
        set bw 0
        if {$big ne ""} {
            set big [_fit_text $big $bsize $maxbw bold]
            set bw [font measure [_font $bsize bold] $big]
        }
        if {$cap ne ""} {
            set cap [_fit_text $cap $fcap $maxbw]
            set bw [expr {max($bw, [font measure [_font $fcap] $cap])}]
        }
        return [list $bw $big $cap $bsize]
    }

    # The right block's cap: 40% of the card's inner width.
    proc _card_maxbw {lx rx pf} {
        set pad_x [expr {int(18 * $pf)}]
        return [expr {int((($rx - $pad_x) - ($lx + $pad_x)) * 0.40)}]
    }

    # One page of a card list (History, Bag Stats): up to five cards from
    # the list top. v3.21.0: the date column ends on one column, left of the
    # page's widest right block (datebw), not each card's own; v3.23.0 (F21)
    # moved it here so History's "4 days ago" lines up the same way.
    proc _draw_card_page {o lx rx pf F col cards} {
        set list_top [expr {int(168 * $pf)}]
        set card_h [expr {int(96 * $pf)}]
        set card_gap [expr {int(12 * $pf)}]
        set maxbw [_card_maxbw $lx $rx $pf]
        set dbw 0
        foreach c $cards { set dbw [expr {max($dbw, [lindex [_card_block $c $F $maxbw] 0])}] }
        set i 0
        foreach c $cards {
            set top [expr {$list_top + $i * ($card_h + $card_gap)}]
            dict set c datebw $dbw
            _draw_card $o $lx $rx $top $pf $F $col $c
            incr i
        }
    }

    # The card's words in reading order, for tests and logs.
    proc _card_text {card} {
        set out {}
        foreach k {l1 date l2 l3 warn big cap} {
            if {[_dget $card $k] ne ""} { lappend out [_dget $card $k] }
        }
        return [join $out " | "]
    }

    # v3.16.6: page chrome for the full-page card-list overlays (History,
    # Bag Stats), so they read as plugin pages: the GA page header (title
    # 40 bold at y 28, caption subtitle at y 72), Done bottom-left, and the
    # cross-plugin pager bottom-right -- Next's right edge on the right
    # margin, Prev an sm gap to its left, both always drawn, the
    # unavailable end disabled. Physical px: vertical ref px scale by H/800;
    # the bar's x edges come from the dui pages' own virtual tokens
    # (left_x, right_x, btn_w_std, sm) mapped by W/2560, so these buttons
    # land on exactly the pixels of the Help page's Done / Prev / Next.
    proc _overlay_chrome {o W H col title subtitle has_prev has_next prev_cmd next_cmd} {
        variable L
        set F [_pfonts $H 1.0]
        set ftitle [dict get $F title]
        set fcap   [dict get $F caption]
        set fbtn   [dict get $F button]
        set pf [expr {double($H) / 800.0}]
        set mg [expr {int(max($W * 0.036, 32))}]
        set lx $mg
        set rx [expr {$W - $mg}]
        set cx [expr {($lx + $rx) / 2}]
        set content_w [expr {$rx - $lx}]

        _otext $o $cx [expr {int(28 * $pf)}] center $title $ftitle [dict get $col text] $content_w center bold
        if {$subtitle ne ""} {
            _otext $o $cx [expr {int(72 * $pf)}] center [_fit_text $subtitle $fcap $content_w] \
                $fcap [dict get $col muted] $content_w center
        }

        set bar_y0 [expr {int(716 * $pf)}]
        set bar_y1 [expr {int(776 * $pf)}]
        # Virtual tokens (defaults = the 2560x1600 values if layout init
        # has not run), then virtual -> physical.
        set vl 92; set vr 2468; set vw 400; set vg 20
        if {[info exists L(btn_w_std)] && [info exists L(sm)] && [info exists L(right_x)]} {
            set vl $L(left_x); set vr $L(right_x); set vw $L(btn_w_std); set vg $L(sm)
        }
        set hx [expr {double($W) / 2560.0}]
        set done_x0 [expr {int(round($vl * $hx))}]
        set done_x1 [expr {int(round(($vl + $vw) * $hx))}]
        set prev_x0 [expr {int(round(($vr - 2 * $vw - $vg) * $hx))}]
        set prev_x1 [expr {int(round(($vr - $vw - $vg) * $hx))}]
        set next_x0 [expr {int(round(($vr - $vw) * $hx))}]
        set next_x1 [expr {int(round($vr * $hx))}]
        _obutton $o $done_x0 $bar_y0 $done_x1 $bar_y1 "Done" $fbtn \
            [list ::plugins::GrindAdvisor::_close_dialog]
        _obutton $o $prev_x0 $bar_y0 $prev_x1 $bar_y1 \
            "[format %c 0x25C0] Prev" $fbtn $prev_cmd $has_prev
        _obutton $o $next_x0 $bar_y0 $next_x1 $bar_y1 \
            "Next [format %c 0x25B6]" $fbtn $next_cmd $has_next
    }

    proc _show_history_dialog {} {
        variable _hist_offset
        variable _hist_cards
        if {![_popup_allowed]} { return 0 }
        set _hist_offset 0
        set _hist_cards [_history_cards]
        return [_render_history_dialog]
    }

    proc _hist_page {delta} {
        variable _hist_offset
        variable _hist_cards
        set total [llength $_hist_cards]
        set new [expr {$_hist_offset + 5 * $delta}]
        if {$new < 0} { set new 0 }
        if {$new >= $total || $new == $_hist_offset} { return }
        set _hist_offset $new
        _render_history_dialog
    }

    proc _render_history_dialog {} {
        variable _hist_offset
        variable _hist_cards
        lassign [_pgeom] parent W H o
        if {[catch {
            catch { destroy $o }
            # v3.16.2: History is deliberately OPAQUE (owner decision,
            # 2026-09-03, reverting v3.16.0's glass here): the card
            # dialogs keep their material glass, but this full-page list
            # stays on the flat popup_theme scrim.
            set col [_colors]
            set F [_pfonts $H 1.0]
            set fsec  [dict get $F section]
            set fprim [dict get $F primary]
            set fbody [dict get $F body]
            set fcap  [dict get $F caption]
            set fbtn  [dict get $F button]

            canvas $o -bg [dict get $col scrim] -highlightthickness 0 -bd 0 -takefocus 0
            place $o -in $parent -x 0 -y 0 -relwidth 1 -relheight 1
            raise $o

            # Standard page geometry mapped to physical pixels (reference
            # height 800): header, toolbar, 5 cards, bottom bar.
            set pf [expr {double($H) / 800.0}]
            set mg [expr {int(max($W * 0.036, 32))}]
            set lx $mg
            set rx [expr {$W - $mg}]
            set cx [expr {($lx + $rx) / 2}]
            set content_w [expr {$rx - $lx}]

            set total [llength $_hist_cards]
            # v3.16.6: GA page header, Done bottom-left and the standard
            # pager bottom-right (was a 24 px title and a top-right,
            # always-enabled Prev/Next pair).
            _overlay_chrome $o $W $H $col "Recent shot history" "Newest first. Espresso shots only." \
                [expr {$_hist_offset > 0}] [expr {$_hist_offset + 5 < $total}] \
                [list ::plugins::GrindAdvisor::_hist_page -1] \
                [list ::plugins::GrindAdvisor::_hist_page 1]

            set tb0 [expr {int(104 * $pf)}]
            set tb1 [expr {int(152 * $pf)}]
            # v3.23.0 (F21): "1-5 of 25 shots" (en dash) / "No shots", the
            # card-list count every owner plugin uses.
            set last [expr {$_hist_offset + 5}]
            if {$last > $total} { set last $total }
            set count_text [_range_count [expr {$_hist_offset + 1}] $last $total shot]
            _otext $o $lx [expr {($tb0 + $tb1) / 2}] w [_fit_text $count_text $fcap $content_w] \
                $fcap [dict get $col muted] $content_w left

            set list_top [expr {int(168 * $pf)}]
            set card_h [expr {int(96 * $pf)}]
            set card_gap [expr {int(12 * $pf)}]

            # v3.20.0 (F16): the shared card -- next grind large on the right.
            # v3.23.0: through the shared page drawer, so "4 days ago" ends
            # on one column like Bag Stats' dates.
            _draw_card_page $o $lx $rx $pf $F $col \
                [lrange $_hist_cards $_hist_offset [expr {$_hist_offset + 4}]]
            if {$total == 0} {
                _otext $o $cx [expr {$list_top + 2 * ($card_h + $card_gap)}] center \
                    "No valid espresso shots found yet (rinse, flush and steam are skipped)." \
                    $fbody [dict get $col text] $content_w
            }

            after 200  [list catch [list raise $o]]
            after 600  [list catch [list raise $o]]
        } err]} {
            catch { destroy $o }
            catch { msg "GrindAdvisor: history dialog failed: $err" }
            catch { borg toast "History unavailable" }
            return 0
        }
        return 1
    }

    # ------------------------------------------------------------------
    #  v3.6.0 Bag Stats card list -- same overlay mechanism and page
    #  geometry as the history list (5 cards, Prev/Next, Done), fed by
    #  the v3.5.0 per-bag comparison numbers. Read-only, display only.
    # ------------------------------------------------------------------
    variable _bag_offset 0
    variable _bag_cards {}
    variable _bag_summary ""
    # v3.13.0: 1 when _bag_cards leads with the starting-estimate card (which
    # is not a bag and must not be counted as one in the toolbar).
    variable _bag_est_present 0

    # Per-bag comparison cards. Returns {summary <text> cards {{l1 l2 l3}...}}.
    # Structured per-bag data (v3.13.0): the per-bag grouping, eligibility
    # filtering and Theil-Sen ideal-grind fit that Bag Stats has always run,
    # extracted from _bag_cards_data so starting_estimate can read the
    # NUMBERS instead of parsing rendered card strings. The math moved here
    # verbatim (v3.5.0/v3.6.0 code); _bag_cards_data below renders from it
    # and the offline harness asserts the rendered cards are byte-identical
    # to v3.12.0's. READ-ONLY: SELECTs via locate_shot_source only.
    #
    # Returns {ok 0 summary <error>} or {ok 1 target <t> bags <list>}.
    # bags is newest-first; each entry:
    #   key label bag_values profile n excluded spread stt_txt trusted r2
    #   newest_ts oldest_ts  + when trusted: m b ideal drift_txt ideal_raw
    #                          reach_out reach_unassessed reach_untracked
    #                        + when not:     why
    # v3.26.0: onedial 1 (starting_estimate only) reads every grind on
    # today's dial (_recal_onedial) and adds the key `recal`; Bag stats
    # calls it without and sees the dial as recorded, byte for byte.
    proc _bag_data {{onedial 0}} {
        variable GA_REACH_TOL
        variable GA_R2_MIN
        variable GA_REACH_MIN_GRINDS
        variable GA_ON_TARGET_TOL
        variable GA_FIT_MIN_SHOTS
        lassign [locate_shot_source] db table fields
        if {$db eq "" || $table eq ""} {
            return [dict create ok 0 summary "No SDB source detected."]
        }
        if {![dict exists $fields bag_fields]} {
            return [dict create ok 0 summary "No bean/bag columns detected in SDB."]
        }
        set rows [_filter_valid_rows [_fetch_recent $db $table $fields 600] $fields]
        # v3.37.1: bag key -> the range bounds its grinds break, read before
        # any grind is moved to today's dial.
        set broken [dict create]
        foreach r $rows {
            set g [_to_float [_dget $r grind]]
            if {$g eq ""} { continue }
            foreach side [_range_out [list $g]] {
                set k [_bag_key $r]
                if {$k eq ""} { set k "(no bag info)" }
                dict set broken $k $side 1
            }
        }
        set recal {}
        if {$onedial} {
            set recal [_recal_onedial $rows]
            set rows [dict get $recal rows]
            dict unset recal rows
        }
        if {[llength $rows] == 0} {
            if {$onedial} {
                return [dict create ok 0 summary "No valid espresso shots found yet." recal $recal]
            }
            return [dict create ok 0 summary "No valid espresso shots found yet."]
        }
        set target [_forecast_target]

        # Group rows (newest-first) by bag key; bag order = most recent first.
        set order {}
        set bagrows [dict create]
        foreach r $rows {
            set k [_bag_key $r]
            if {$k eq ""} { set k "(no bag info)" }
            if {![dict exists $bagrows $k]} { lappend order $k }
            dict lappend bagrows $k $r
        }

        set bags {}
        foreach k $order {
            set brows [dict get $bagrows $k]

            # Label from the newest row (bean, roaster, and the profile when
            # segmentation is on -- without it the same bean run on two
            # profiles renders as two identical-looking cards).
            set newest [lindex $brows 0]
            set label [_bag_label $newest]
            if {$label eq ""} { set label $k }

            # Eligible shots (newest-first): outliers excluded, normalized
            # time -- the exact dataset the forecast regression fits.
            set pts {}
            set draws {}
            set traws {}
            set excluded 0
            set t_first ""
            # v3.33.0: variants never feed the bag's fit.
            set tk ""
            foreach r $brows {
                if {[_variant_skip $r $brows $fields $newest tk]} { continue }
                if {[_is_outlier $r]} { incr excluded; continue }
                lassign [_norm_time $r] tnorm active
                if {$tnorm eq ""} { continue }
                set sh [_shot_from_row $r]
                if {[dict size $sh] == 0} { continue }
                set g [dict get $sh grind]
                lappend pts [list $g $tnorm]
                # v3.20.0: the time the engine judged, as History shows it
                # (_plain_words' rule: the yield-adjusted time once it moved
                # 0.5 s+), so one shot never gets two verdicts.
                set traw [dict get $sh duration]
                lappend traws [expr {abs($tnorm - $traw) >= 0.5 ? $tnorm : $traw}]
                set ts [_dget $r timestamp]
                if {$ts ne "" && [string is integer -strict $ts]} {
                    lappend draws [list $g $ts $tnorm]
                    set t_first $ts
                }
            }
            set n [llength $pts]

            set gmin ""; set gmax ""
            foreach p $pts {
                set g [lindex $p 0]
                if {$gmin eq "" || $g < $gmin} { set gmin $g }
                if {$gmax eq "" || $g > $gmax} { set gmax $g }
            }
            set spread [expr {$n > 0 ? $gmax - $gmin : 0.0}]

            # Average-R2 feed (same recency-weighted fit as the forecast).
            set r2 ""
            if {$n >= 3} {
                set shots {}
                foreach p $pts {
                    lappend shots [dict create grind [lindex $p 0] \
                        t_raw [lindex $p 1] t_norm [lindex $p 1] norm_active 0]
                }
                set reg [_weighted_regression $shots 1]
                if {[dict get $reg ok] && [dict get $reg r2] ne ""} {
                    set r2 [dict get $reg r2]
                }
            }

            # Shots-to-target: first shot within GA_ON_TARGET_TOL (2 s) on the
            # time the engine judged (traws above), oldest first.
            set stt ""
            set idx 0
            foreach t [lreverse $traws] {
                incr idx
                if {abs($t - $target) <= $GA_ON_TARGET_TOL} { set stt $idx; break }
            }
            if {$stt eq ""} {
                set stt_txt "Never within [_fmt_num $GA_ON_TARGET_TOL]s of target"
            } elseif {$stt == 1} {
                set stt_txt "On target in 1 shot"
            } else {
                set stt_txt "On target in $stt shots"
            }

            # Robust per-bag calibration with the v3.5.0 trust gate.
            set fit [_theil_sen $pts]
            set trusted [expr {$n >= $GA_FIT_MIN_SHOTS && $spread >= 1.0 && $fit ne "" \
                && abs([lindex $fit 0]) >= 0.5}]

            # v3.23.0: the bag's values are text, picked with if.
            set bvals {}
            if {[dict exists $newest bag_values]} { set bvals [dict get $newest bag_values] }
            set bag [dict create key $k label $label \
                bag_values $bvals \
                profile [string trim [_dget $newest profile]] \
                n $n excluded $excluded spread $spread stt_txt $stt_txt \
                trusted $trusted r2 $r2 \
                newest_ts [_dget $newest timestamp] \
                oldest_ts [_dget [lindex $brows end] timestamp]]

            if {$trusted} {
                lassign $fit m b
                dict set bag m $m
                dict set bag b $b
                # v3.18.0: keep the unclamped ideal and say when it is out of
                # the grinder range: a clamped 0.0 read as a real ideal, and
                # fed starting_estimate. v3.18.1: the same range test and
                # tolerance as the rec's `reach` (_reach_miss, GA_REACH_TOL),
                # but on THIS card's own robust fit -- Theil-Sen over every
                # eligible shot, no R2 gate, not recency-weighted -- so its
                # ideal (Bam Bam -4.0) is not the forecast's (-7.7) and the
                # two verdicts can differ. reach_out gates starting_estimate,
                # which consumes this same Theil-Sen ideal.
                # v3.18.2: and the same GA_REACH_MIN_GRINDS gate -- 4 shots at
                # two grinds pass the trust gate but are pair evidence. Such
                # a trend is NOT assessed (reach_unassessed): never shown as
                # out of reach, never as its clamped "Ideal", never a seed.
                set raw [expr {($target - $b) / double($m)}]
                # v3.37.1: without the bounds this bag's grinds break.
                set bout [dict keys [_dget $broken $k]]
                if {[llength $bout] > 0} { dict set bag range_out $bout }
                set range [_open_range $bout]
                lassign $range rlo rhi
                dict set bag ideal_raw $raw
                set gdistinct {}
                foreach p $pts {
                    if {[lsearch -exact $gdistinct [lindex $p 0]] < 0} { lappend gdistinct [lindex $p 0] }
                }
                dict set bag reach_out 0
                dict set bag reach_unassessed 0
                dict set bag reach_untracked 0
                set miss [_reach_miss $m $raw $rlo $rhi]
                if {[llength $miss] == 2 && [lindex $miss 1] > $GA_REACH_TOL} {
                    if {[llength $gdistinct] >= $GA_REACH_MIN_GRINDS} {
                        dict set bag reach_out 1
                    } else {
                        dict set bag reach_unassessed 1
                    }
                } elseif {[llength $miss] == 2 && ($r2 eq "" || $r2 < $GA_R2_MIN)} {
                    # v3.31.6: the trend leaves the grinder range but misses
                    # the target by GA_REACH_TOL or less at its end, so the
                    # clamped end read as the ideal -- even from a fit whose
                    # times do not track the grind (the forecast refuses it).
                    # White bag (The Coffee, Gentle and sweet), 2026-12-05:
                    # Theil-Sen -0.55 s/grind, R2 0.03 over 4 shots, trend
                    # ideal -3.07, shown as "0.0 ideal grind", and a new bag
                    # from that roaster would have started "~0.0". The card
                    # says "No ideal yet" (v3.18.1's untracked wording) and
                    # starting_estimate skips the bag. An ideal inside the
                    # range keeps its number whatever the R2 (unchanged).
                    dict set bag reach_untracked 1
                }
                dict set bag ideal [_clamp_grind $raw $range]
                set drift_txt ""
                if {[llength $draws] >= 6 && $t_first ne ""} {
                    set dpts {}
                    set span_d 0.0
                    foreach p $draws {
                        lassign $p g ts2 t
                        set d [expr {($ts2 - $t_first) / 86400.0}]
                        if {$d > $span_d} { set span_d $d }
                        lappend dpts [list $g $d $t]
                    }
                    if {$span_d >= 3.0} {
                        set c [_drift_fit $dpts]
                        if {$c ne ""} {
                            set drift_txt "drift [format %+.1f $c] s/day"
                        }
                    }
                }
                dict set bag drift_txt $drift_txt
            } else {
                if {$n < $GA_FIT_MIN_SHOTS} {
                    set why "needs ${GA_FIT_MIN_SHOTS}+ shots"
                } elseif {$spread < 1.0} {
                    set why "grind spread only [format %.1f $spread]"
                } else {
                    set why "slope too flat"
                }
                dict set bag why $why
            }
            lappend bags $bag
        }
        if {$onedial} {
            return [dict create ok 1 target $target bags $bags recal $recal]
        }
        return [dict create ok 1 target $target bags $bags]
    }

    proc _bag_cards_data {{max_bags 25}} {
        variable GA_R2_MIN
        variable GA_REACH_MIN_GRINDS
        set data [_bag_data]
        if {![dict get $data ok]} {
            return [dict create summary [dict get $data summary] cards {}]
        }
        set target [dict get $data target]

        set cards {}
        set r2_sum 0.0
        set r2_count 0
        set slopes {}
        set shown 0
        foreach bag [dict get $data bags] {
            if {$shown >= $max_bags} { break }
            incr shown

            if {[dict get $bag r2] ne ""} {
                set r2_sum [expr {$r2_sum + [dict get $bag r2]}]
                incr r2_count
            }

            # v3.20.0 (design review F16): the ideal grind LARGE on the right
            # ("ideal grind" under it), or the reason there is none; the bag
            # name with its dates in the first row; how it went on the second
            # (shots to target, shot count); slope, drift and fit in the
            # caption. The verdict rules are 3.18.x's, unchanged.
            set sep "  [format %c 0xB7]  "
            set card [dict create l1 [dict get $bag label]]
            set cap3 {}
            if {[dict get $bag trusted]} {
                lappend slopes [dict get $bag m]
                lappend cap3 "slope [format %.1f [dict get $bag m]] s/grind"
                if {[dict get $bag drift_txt] ne ""} { lappend cap3 [dict get $bag drift_txt] }
                # r2 is numeric for every trusted bag (n >= 4, a real slope);
                # the "" test only guards a future change of the trust gate.
                set r2b [dict get $bag r2]
                if {$r2b ne ""} { lappend cap3 "fit R2 [format %.2f $r2b]" }
                if {([_dget $bag reach_out] eq "1" && ($r2b eq "" || $r2b < $GA_R2_MIN))
                    || [_dget $bag reach_untracked] eq "1"} {
                    # v3.18.1: never claim "out of reach" from a fit whose times
                    # do not track the grind (the forecast refuses that fit).
                    # v3.31.6: nor its clamped end as the ideal (_bag_data).
                    dict set card big "No ideal yet" ; dict set card bigsize word ; dict set card bigrole muted
                    dict set card cap "times not tracking grind"
                } elseif {[_dget $bag reach_unassessed] eq "1"} {
                    dict set card big "No ideal yet" ; dict set card bigsize word ; dict set card bigrole muted
                    dict set card cap "fewer than $GA_REACH_MIN_GRINDS different grinds"
                } elseif {[_dget $bag reach_out] eq "1"} {
                    dict set card big "Out of reach" ; dict set card bigsize word ; dict set card bigrole warn
                    dict set card cap "trend ideal [format %.1f [dict get $bag ideal_raw]]"
                } else {
                    dict set card big [_grind_fmt [_round_grind [dict get $bag ideal]]]
                    dict set card cap "ideal grind"
                }
            } else {
                dict set card big "No ideal yet" ; dict set card bigsize word ; dict set card bigrole muted
                dict set card cap [dict get $bag why]
            }

            # v3.23.0 (F21): date only on both ends ("30 Sep - 01 Oct" with an
            # en dash; "Sep 30 - Oct 01" when Lumen says mdy; + the year when
            # not this year) -- a timed range would squeeze the bag name.
            if {[dict get $bag n] > 0} {
                set d_new [_fmt_day [string trim [dict get $bag newest_ts]]]
                set d_old [_fmt_day [string trim [dict get $bag oldest_ts]]]
                if {$d_old ne "" && $d_new ne ""} {
                    if {$d_old eq $d_new} {
                        dict set card date $d_new
                    } else {
                        dict set card date "$d_old [format %c 0x2013] $d_new"
                    }
                }
            }
            set ex [dict get $bag excluded]
            set n [dict get $bag n]
            set shots [_plural $n shot]
            if {$ex > 0} { append shots ", $ex left out" }
            dict set card l2 "[dict get $bag stt_txt]$sep$shots"
            dict set card l3 [join $cap3 $sep]
            lappend cards $card
        }

        # v3.23.0: separator, superscript two and the plural from code
        # (ASCII source; "1 reliable bag" no longer reads "1 reliable bags").
        set sep "  [format %c 0xB7]  "
        set sparts [list "Target [format %.0f $target]s"]
        if {[llength $slopes] > 0} {
            lappend sparts "Median slope [format %.1f [_median $slopes]] s/grind ([_plural [llength $slopes] {reliable bag}])"
        }
        if {$r2_count > 0} {
            lappend sparts "Average R[format %c 0xB2] [format %.2f [expr {$r2_sum / double($r2_count)}]]"
        }
        return [dict create summary [join $sparts $sep] cards $cards]
    }

    proc show_bag_stats {} {
        variable _bag_offset
        variable _bag_cards
        variable _bag_summary
        variable _bag_est_present
        if {![_popup_allowed]} { return 0 }
        set _bag_offset 0
        set data [_bag_cards_data]
        set _bag_cards [dict get $data cards]
        set _bag_summary [dict get $data summary]
        # v3.13.0: when the loaded bag has no shots and a starting estimate
        # exists, lead with a card naming the rung and the source bags.
        # Display only; the toolbar counter excludes it from the bag count.
        set _bag_est_present 0
        set est {}
        catch { set est [starting_estimate] }
        if {$est ne "" && [llength $_bag_cards] > 0} {
            # v3.20.0 (F16): the same card shape -- the estimate large on the
            # right, never captioned as a recommendation.
            # v3.26.0: the likely range after the rung.
            set l2 "Borrowed from [dict get $est rung_txt]"
            set rng [_est_range_txt $est]
            if {$rng ne ""} { append l2 "[_sep][string tolower [string index $rng 0]][string range $rng 1 end-1]" }
            set _bag_cards [linsert $_bag_cards 0 [dict create \
                l1 "New bag: starting estimate" \
                l2 $l2 \
                l3 "From: [join [dict get $est sources] {, }]" \
                big "~[_grind_fmt [dict get $est grind]]" cap "starting estimate"]]
            set _bag_est_present 1
        }
        return [_render_bag_stats_dialog]
    }

    proc _bag_page {delta} {
        variable _bag_offset
        variable _bag_cards
        set total [llength $_bag_cards]
        set new [expr {$_bag_offset + 5 * $delta}]
        if {$new < 0} { set new 0 }
        if {$new >= $total || $new == $_bag_offset} { return }
        set _bag_offset $new
        _render_bag_stats_dialog
    }

    proc _render_bag_stats_dialog {} {
        variable _bag_offset
        variable _bag_cards
        variable _bag_summary
        variable _bag_est_present
        lassign [_pgeom] parent W H o
        if {[catch {
            catch { destroy $o }
            set col [_colors]
            set F [_pfonts $H 1.0]
            set fsec  [dict get $F section]
            set fprim [dict get $F primary]
            set fbody [dict get $F body]
            set fcap  [dict get $F caption]
            set fbtn  [dict get $F button]

            canvas $o -bg [dict get $col scrim] -highlightthickness 0 -bd 0 -takefocus 0
            place $o -in $parent -x 0 -y 0 -relwidth 1 -relheight 1
            raise $o

            set pf [expr {double($H) / 800.0}]
            set mg [expr {int(max($W * 0.036, 32))}]
            set lx $mg
            set rx [expr {$W - $mg}]
            set cx [expr {($lx + $rx) / 2}]
            set content_w [expr {$rx - $lx}]

            set total [llength $_bag_cards]
            # v3.16.6: GA page header (the summary is the subtitle), Done
            # bottom-left and the standard pager bottom-right.
            _overlay_chrome $o $W $H $col "Bag stats" $_bag_summary \
                [expr {$_bag_offset > 0}] [expr {$_bag_offset + 5 < $total}] \
                [list ::plugins::GrindAdvisor::_bag_page -1] \
                [list ::plugins::GrindAdvisor::_bag_page 1]

            set tb0 [expr {int(104 * $pf)}]
            set tb1 [expr {int(152 * $pf)}]
            # v3.23.0 (F21): "1-5 of 16 bags" (en dash) / "No bags".
            if {$_bag_est_present} {
                # v3.13.0: card 0 is the starting estimate, not a bag. Cards
                # shown on this page are indices offset..offset+4, i.e. bags
                # max(offset,1)..min(offset+4, nbags) since bag i is card i.
                set nbags [expr {$total - 1}]
                set first [expr {max($_bag_offset, 1)}]
                set last [expr {$_bag_offset + 4}]
                if {$last > $nbags} { set last $nbags }
                set count_text [_range_count $first $last $nbags bag]
            } else {
                set last [expr {$_bag_offset + 5}]
                if {$last > $total} { set last $total }
                set count_text [_range_count [expr {$_bag_offset + 1}] $last $total bag]
            }
            _otext $o $lx [expr {($tb0 + $tb1) / 2}] w [_fit_text $count_text $fcap $content_w] \
                $fcap [dict get $col muted] $content_w left

            set list_top [expr {int(168 * $pf)}]
            set card_h [expr {int(96 * $pf)}]
            set card_gap [expr {int(12 * $pf)}]

            # v3.20.0 (F16): the shared card -- the ideal grind large on the right.
            # v3.21.0: the dates end on one column (now _draw_card_page).
            _draw_card_page $o $lx $rx $pf $F $col \
                [lrange $_bag_cards $_bag_offset [expr {$_bag_offset + 4}]]
            if {$total == 0} {
                _otext $o $cx [expr {$list_top + 2 * ($card_h + $card_gap)}] center \
                    $_bag_summary $fbody [dict get $col text] $content_w
            }

            after 200  [list catch [list raise $o]]
            after 600  [list catch [list raise $o]]
        } err]} {
            catch { destroy $o }
            catch { msg "GrindAdvisor: bag stats dialog failed: $err" }
            catch { borg toast "Bag stats unavailable" }
            return 0
        }
        return 1
    }

    proc _get_canvas {} {
        # Known global first.
        if {[info exists ::can] && [_is_canvas $::can]} { return $::can }
        foreach w {.can .skincanvas .canvas} {
            if {[_is_canvas $w]} { return $w }
        }
        # Otherwise find the largest canvas under the root window.
        set best ""
        set bestarea 0
        foreach w [_all_widgets .] {
            if {[_is_canvas $w]} {
                set a [expr {[winfo width $w] * [winfo height $w]}]
                if {$a > $bestarea} { set bestarea $a; set best $w }
            }
        }
        return $best
    }

    proc _is_canvas {w} {
        if {$w eq ""} { return 0 }
        if {![winfo exists $w]} { return 0 }
        return [expr {[winfo class $w] eq "Canvas"}]
    }

    proc _all_widgets {w} {
        set res [list $w]
        foreach c [winfo children $w] {
            foreach x [_all_widgets $c] { lappend res $x }
        }
        return $res
    }

    # ------------------------------------------------------------------
    #  Secondary UI: a plain Tk toplevel (useful for desktop testing, or any
    #  environment without the shared canvas).
    # ------------------------------------------------------------------
    proc _show_tk_dialog {rec} {
        if {[catch {
            set col [_colors]
            set bg  [dict get $col panel]
            set fg  [dict get $col text]
            catch { destroy .grindadvisor }
            toplevel .grindadvisor
            wm title .grindadvisor "Grind Advisor"
            catch { wm transient .grindadvisor . }
            catch { .grindadvisor configure -bg $bg }

            lassign [_dialog_lines $rec] body bignum tail
            label .grindadvisor.body -text $body -justify center -padx 24 -pady 16 \
                -bg $bg -fg $fg
            pack .grindadvisor.body -fill x
            if {$bignum ne ""} {
                # v3.19.0: neutral hero, like the overlay popup.
                label .grindadvisor.big -text $bignum -justify center \
                    -bg $bg -fg $fg
                catch { .grindadvisor.big configure -font [_font 28 bold] }
                pack .grindadvisor.big -pady {0 12}
            }
            if {$tail ne ""} {
                label .grindadvisor.tail -text $tail -justify center -padx 24 \
                    -bg $bg -fg $fg -wraplength 600
                pack .grindadvisor.tail -fill x -pady {0 8}
            }
            frame .grindadvisor.btns -bg $bg
            button .grindadvisor.btns.ok -text "OK" \
                -command ::plugins::GrindAdvisor::_close_dialog
            button .grindadvisor.btns.hist -text "History" \
                -command ::plugins::GrindAdvisor::_history_and_close
            pack .grindadvisor.btns.ok .grindadvisor.btns.hist \
                -side left -padx 12 -pady 12
            pack .grindadvisor.btns -pady {0 16}
        }]} {
            return 0
        }
        return 1
    }

    # Best-effort: open the skin's shot-history page. The correct page name
    # varies by skin; we try the common ones and quietly stop if none exist.
    proc _open_history {} {
        set attempts {
            {dui page load shot_history}
            {dui page load history_viewer}
            {dui page load DSx_past}
            {dui page load past}
            {dui page load history}
            {load_history_page}
        }
        foreach cmd $attempts {
            if {![catch { uplevel #0 $cmd }]} { return 1 }
        }
        catch { msg "GrindAdvisor: no known history page found for this skin." }
        return 0
    }

    proc _field_debug_value {fields key} {
        if {[dict exists $fields $key]} { return [dict get $fields $key] }
        return "not detected"
    }

    # v3.24.0 (F23): ": " between a state and its reason (was " - ").
    proc _key_debug_value {k} {
        if {$k eq ""} { return "(none: no bean fields set)" }
        return $k
    }

    proc _saved_rec_key_text {} {
        variable last_recommendation
        if {$last_recommendation eq ""} { return "(nothing saved yet)" }
        if {![dict exists $last_recommendation bag_key]} {
            return "(saved before v3.7.0: no key)"
        }
        set k [dict get $last_recommendation bag_key]
        if {$k eq ""} { return "(none)" }
        # Braces, not square brackets: [..] inside a quoted Tcl string is
        # command substitution and would try to run "MATCHES CURRENT".
        if {[last_recommendation_is_current]} { return "$k  (matches current)" }
        return "$k  (stale: different bag or profile)"
    }

    proc detected_fields_text {} {
        variable GA_FETCH_LIMIT
        variable _sdb_source
        lassign [locate_shot_source] db table fields
        if {$table eq ""} {
            set table "not detected"
            set fields {}
        }
        # v3.23.0: text picked with if, never `expr ?:`.
        set hist_check "off (history folder not found)"
        if {[llength [_history_dirs]] > 0} { set hist_check "active (history folder found)" }
        set seg_txt off
        if {[_segment_by_profile]} { set seg_txt on }
        # v3.24.0 (F23): a range takes a spaced en dash (was " - ").
        set nd " [_char endash] "
        # v3.30.0: the source line comes first; Diagnostics pages at 19
        # lines, and DevBridge only reads page 1.
        set lines [list \
            "SDB source: $_sdb_source" \
            "Detected SDB table: $table" \
            "Detected grind column: [_field_debug_value $fields grind]" \
            "Detected set dose column: [_field_debug_value $fields dose]" \
            "Detected actual dose column: [_field_debug_value $fields actual_dose]" \
            "Detected set yield column: [_field_debug_value $fields set_yield]" \
            "Detected actual yield column: [_field_debug_value $fields actual_yield]" \
            "Detected shot time column: [_field_debug_value $fields duration]" \
            "Detected bag fields: [_field_debug_value $fields bag_fields]" \
            "Detected filename column: [_field_debug_value $fields filename]" \
            "Detected removed-flag column: [_field_debug_value $fields removed]" \
            "Deleted-shot file check: $hist_check" \
            "" \
            "Dose/yield source mode: [_dose_yield_mode_label [_setting dose_yield_mode auto]]" \
            "Dose plausibility (Auto): [_fmt_num [_setting dose_min 12.0]]$nd[_fmt_num [_setting dose_max 22.0]] g" \
            "Ratio plausibility (Auto): [_fmt_num [_setting ratio_min 1.0]]$nd[_fmt_num [_setting ratio_max 4.0]]" \
            "" \
            "Detected profile column: [_field_debug_value $fields profile]" \
            "Segment calibration by profile: $seg_txt" \
            "Current bag key: [_key_debug_value [current_bag_key]]" \
            "Saved rec bag key: [_saved_rec_key_text]" \
            "Shot window: $GA_FETCH_LIMIT rows" \
            "" \
            "Per-shot input/intermediate trace: see Calculation details."]
        # v3.32.0: the profile book, sorted by title, then the loaded
        # profile when it is noted but not saved yet (the Current bag key
        # line above has just noted it). Every line inside the page's
        # 115-character wrap width.
        variable _book_pending
        variable GA_BOOK_LINE_MAX
        set book [_book]
        lappend lines ""
        if {[dict size $book] == 0} {
            lappend lines "Profile book: empty (load a profile, then pull a shot or Recalculate)"
        } else {
            lappend lines "Profile book ([_plural [dict size $book] profile]):"
            set rows {}
            dict for {k e} $book {
                set t $k
                if {[_book_is_dict $e] && [dict exists $e title]} { set t [dict get $e title] }
                lappend rows [list $t [_book_line $k $e]]
            }
            foreach r [lsort -dictionary -index 0 $rows] { lappend lines [lindex $r 1] }
        }
        if {[dict size $_book_pending] > 0} {
            set titles {}
            dict for {k e} $_book_pending { lappend titles [dict get $e title] }
            set line "Not saved yet (next shot or Recalculate): [join [lsort -dictionary $titles] {, }]"
            if {[string length $line] > $GA_BOOK_LINE_MAX} {
                set line "[string range $line 0 [expr {$GA_BOOK_LINE_MAX - 2}]]~"
            }
            lappend lines $line
        }
        return [join $lines "\n"]
    }

    # ------------------------------------------------------------------
    #  Shot trace (v2.2.0) -- READ-ONLY diagnostics. Recomputes each recent
    #  shot's recommendation through the exact same procs the popup and
    #  history use (no math duplicated, no math changed) and dumps every
    #  input and intermediate: time/target/error, dose, yield, bag shot,
    #  seconds-per-step + calibration source, cap, raw next, final rec,
    #  and reason. Two lines per shot, newest first.
    # ------------------------------------------------------------------
    proc _shot_trace_text {{limit 5}} {
        lassign [locate_shot_source] db table fields
        if {$db eq "" || $table eq ""} {
            return "Recent shot trace: no SDB source detected."
        }
        set rows [_fetch_recent $db $table $fields [expr {$limit + 35}]]
        set rows [_filter_valid_rows $rows $fields]
        if {[llength $rows] == 0} {
            return "Recent shot trace: no valid espresso shots."
        }
        set lines [list "Recent shot trace (newest first; same engine the popup uses):"]
        # v3.24.0 (F23): a middle dot between the facts of a line (was " | ").
        set d " [_char middot] "
        set nrows [llength $rows]
        set idx 1
        for {set pos 0} {$pos < $nrows && $idx <= $limit} {incr pos} {
            set r [lindex $rows $pos]
            set current [_shot_from_row $r]
            if {[dict size $current] == 0} { continue }
            set bag_shot [_bag_shot_count $current $rows $pos]
            set rec [_forecast_rec $rows $fields $pos]
            if {[dict size $rec] == 0} { continue }

            # v3.23.0 (F21): the shared date ("Mon 29 Sep 21:29" / 12 h per
            # Lumen); text picked with if, never `expr ?:`.
            set dt [_fmt_when [string trim [_dget $r timestamp]]]
            if {$dt eq ""} { set dt "(no timestamp)" }
            set dy [_effective_dose_yield $r]
            set bag_t "-"
            if {$bag_shot ne ""} { set bag_t "#$bag_shot" }
            set ratio_t "-"
            if {[dict get $dy ratio] ne ""} { set ratio_t "1:[dict get $dy ratio]" }

            lappend lines [format "%d) %s%sgrind %s time %ss target %ss err %+.1f%sbag %s" \
                $idx $dt $d [_fmt_num [dict get $rec grind]] [_fmt_num [dict get $rec actual]] \
                [_fmt_num [dict get $rec target]] [dict get $rec error] $d $bag_t]
            lappend lines "   dose [dict get $dy dose_src]${d}yield [dict get $dy yield_src]${d}ratio $ratio_t"
            if {[dict get $rec method] eq "regression"} {
                lappend lines [format "   %s: n=%s m=%s b=%s R2=%s %s rec %s (pred %ss)" \
                    [_forecast_method_label [dict get $rec method]] [dict get $rec n] \
                    [_fmt_num [dict get $rec m]] [_fmt_num [dict get $rec b]] \
                    [_forecast_r2_txt $rec] [_char arrow] [_fmt_num [dict get $rec next]] \
                    [_fmt_num [dict get $rec predicted_time]]]
            } else {
                lappend lines "   [_forecast_method_label [dict get $rec method]]: n=[dict get $rec n] s/step [_fmt_num [dict get $rec s_per_step]] [_char arrow] rec [_fmt_num [dict get $rec next]]"
            }
            incr idx
        }
        return [join $lines "\n"]
    }

    proc _calculation_diagnostics_text {} {
        set rec [analyze_latest_shot]
        if {![dict exists $rec ok] || ![dict get $rec ok]} {
            if {[dict exists $rec error]} {
                return "Calculation diagnostics:\nLatest recommendation unavailable: [string map {\n { }} [dict get $rec error]]"
            }
            return "Calculation diagnostics:\nLatest recommendation unavailable."
        }
        # v3.23.0: text picked with if, never `expr ?:` (it rewrites
        # number-like text: "1.50" -> "1.5").
        set dose_src "n/a"
        if {[dict exists $rec dose_src]} { set dose_src [dict get $rec dose_src] }
        set yield_src "n/a"
        if {[dict exists $rec yield_src]} { set yield_src [dict get $rec yield_src] }
        set ratio_txt "n/a"
        if {[dict exists $rec ratio]} { set ratio_txt "1:[dict get $rec ratio]" }
        set norm_txt "off (no scale data or no correction)"
        if {[dict get $rec normalized]} { set norm_txt "active (yield/dose)" }
        set choke_txt [_choke_txt $rec]
        if {$choke_txt eq ""} { set choke_txt "none" }
        set lines [list \
            "Calculation diagnostics:" \
            "Method: [_forecast_method_label [dict get $rec method]]" \
            "Eligible bag shots (n): [dict get $rec n]" \
            "Outliers excluded: [dict get $rec excluded]" \
            "Choke: $choke_txt" \
            "Normalization: $norm_txt" \
            "Dose/yield source mode: [_dose_yield_mode_label [_setting dose_yield_mode auto]]" \
            "Dose used: $dose_src" \
            "Yield used: $yield_src" \
            "Ratio (yield/dose): $ratio_txt" \
            "Current grind: [_fmt_num [dict get $rec grind]]" \
            "Target time: [_fmt_num [dict get $rec target]]s" \
            "Actual time: [_fmt_num [dict get $rec actual]]s"]
        set stopped_txt [_stopped_txt $rec]
        if {$stopped_txt ne ""} { lappend lines "Stopped early: $stopped_txt" }
        set dial_txt [_dial_txt $rec]
        if {$dial_txt ne ""} { lappend lines "Dial: $dial_txt" }
        if {[dict get $rec method] eq "regression"} {
            lappend lines \
                "Learned slope m: [_fmt_num [dict get $rec m]] s/grind" \
                "Intercept b: [_fmt_num [dict get $rec b]] s" \
                "Model fit R2: [_forecast_r2_txt $rec]" \
                "Ideal grind (predicts target): [_fmt_num [expr {([dict get $rec target] - [dict get $rec b]) / double([dict get $rec m])}]]" \
                "Grind reach: [_reach_txt $rec]" \
                "Predicted time at recommendation: [_fmt_num [dict get $rec predicted_time]]s"
        } else {
            lappend lines "Seconds per step: [_fmt_num [dict get $rec s_per_step]]"
        }
        lappend lines \
            "Rounded final grind: [_fmt_num [dict get $rec next]]" \
            "Rounding increment: [_fmt_num [dict get $rec rounding_increment]]" \
            "Grinder min/max: [_fmt_num [dict get $rec grinder_min]] / [_fmt_num [dict get $rec grinder_max]]" \
            "" \
            "Constants: s/step default 3.0, damping 0.5, decay 0.85, dose sens 1.8 s/g, outlier 2.0 g, min shots 3, choke under 0.5 of set yield."
        return [join $lines "\n"]
    }

    proc _dose_yield_mode_label {mode} {
        switch -- $mode {
            fixed  { return "Fixed (set values)" }
            actual { return "Actual (measured)" }
            default { return "Auto (measured if plausible)" }
        }
    }

    # ------------------------------------------------------------------
    #  v3.6.0 long-text pagination. The full-width text card fits about
    #  20 body lines (~24 caption lines); longer content used to run past
    #  the card and clip under the bottom bar (Help, Calculation
    #  Details). Split on newlines, charge each line its estimated
    #  wrapped-line count, and pack pages conservatively so nothing can
    #  clip; Prev/Next in the bottom bar flips pages.
    # ------------------------------------------------------------------
    # v3.21.0 (F17): word-wrap a paragraph at `width` characters with
    # explicit newlines, so Help reads as a column of <= width characters
    # whatever the card's pixel width (a word longer than width keeps its
    # own line).
    proc _wrap_text {text width} {
        set out {}
        set line ""
        foreach w [split [string trim $text] " "] {
            if {$w eq ""} { continue }
            if {$line eq ""} {
                set line $w
            } elseif {[string length $line] + 1 + [string length $w] <= $width} {
                append line " " $w
            } else {
                lappend out $line
                set line $w
            }
        }
        if {$line ne ""} { lappend out $line }
        return [join $out "\n"]
    }

    proc _paginate_text {text max_lines chars_per_line} {
        set pages {}
        set cur {}
        set used 0
        foreach line [split $text "\n"] {
            set cost 1
            set len [string length $line]
            if {$len > $chars_per_line} {
                set cost [expr {($len + $chars_per_line - 1) / $chars_per_line}]
            }
            if {$used > 0 && $used + $cost > $max_lines} {
                lappend pages [join $cur "\n"]
                set cur {}
                set used 0
            }
            # v3.18.1: a blank line never opens a page (Calculation Details
            # page 2 started with one once Grind reach shifted the text).
            if {$used == 0 && [llength $pages] > 0 && [string trim $line] eq ""} { continue }
            lappend cur $line
            incr used $cost
        }
        if {[llength $cur] > 0} { lappend pages [join $cur "\n"] }
        if {[llength $pages] == 0} { lappend pages "" }
        return $pages
    }

    # Shared bottom-bar pager controls for the long-text sub-pages.
    # Adds Prev/Next (right side) and a page indicator; the caller's
    # namespace provides a _pg {delta} proc.
    # v3.16.6: the cross-plugin pager standard -- Prev sits an sm gap from
    # Next (was lg), the pair ShotHistoryEditor and MaintenanceTracker use;
    # _pager_state disables the unavailable end instead of leaving it live.
    proc _add_pager {page ns} {
        variable L
        set rx $L(right_x)
        set prev_x0 [expr {$rx - 2 * $L(btn_w_std) - $L(sm)}]
        set next_x0 [expr {$rx - $L(btn_w_std)}]
        dui add dtext $page [expr {$prev_x0 - $L(lg)}] [expr {($L(bar_y0) + $L(bar_y1)) / 2}] \
            -tags pg_ind -text "" -font $L(font_caption) -fill $L(text_mut) -anchor e -justify right
        dui add dbutton $page $prev_x0 $L(bar_y0) [expr {$prev_x0 + $L(btn_w_std)}] $L(bar_y1) \
            -tags pg_prev -label "[format %c 0x25C0] [translate "Prev"]" \
            -command [list ::plugins::GrindAdvisor::_tap $page pg_prev [list ${ns}::_pg -1]] -label_font $L(font_button) -style ga_btn
        dui add dbutton $page $next_x0 $L(bar_y0) $rx $L(bar_y1) \
            -tags pg_next -label "[translate "Next"] [format %c 0x25B6]" \
            -command [list ::plugins::GrindAdvisor::_tap $page pg_next [list ${ns}::_pg 1]] -label_font $L(font_button) -style ga_btn
    }

    # Disables the pager end that has no page (MaintenanceTracker's GFC
    # -state pattern: the wildcard tag reaches the shape, the label and the
    # tap rect; ga_btn carries the disabled fills). Called by each text
    # page's _render with the 0-based page index and the page count.
    proc _pager_state {page idx total} {
        # v3.23.0: states picked with if, never `expr ?:`.
        set ps disabled
        if {$idx > 0} { set ps normal }
        set ns disabled
        if {$idx < $total - 1} { set ns normal }
        catch { dui item config $page pg_prev* -state $ps }
        catch { dui item config $page pg_next* -state $ns }
    }

    # v3.17.4 (F22, review): the pager's state for the FIRST frame. Called
    # from load, where the items are hidden: enable_or_disable's -initial 1
    # writes the st: tag that dui's re-show applies (dui.tcl ~7953), so the
    # ends paint greyed from the start; _pager_state sets the live state in
    # show. Safe: GA's pager buttons are never hidden.
    proc _pager_initial {page idx total} {
        catch { dui item enable_or_disable [expr {$idx > 0}] $page pg_prev* -initial 1 }
        catch { dui item enable_or_disable [expr {$idx < $total - 1}] $page pg_next* -initial 1 }
    }

    # ------------------------------------------------------------------
    #  Bag Stats helpers (v3.5.0; the card-list dialog itself is
    #  _bag_cards_data/_render_bag_stats_dialog, v3.6.0) -- READ-ONLY.
    #  _theil_sen: median of pairwise slopes + median-residual intercept,
    #  so one channeled shot can't drag the fit. _drift_fit: least-squares
    #  t = b + m*grind + c*days, Cramer's rule on the 3x3 normal
    #  equations. Nothing here feeds back into any recommendation.
    # ------------------------------------------------------------------
    proc _median {vals} {
        set n [llength $vals]
        if {$n == 0} { return "" }
        set s [lsort -real $vals]
        set mid [expr {$n / 2}]
        if {$n % 2} { return [lindex $s $mid] }
        return [expr {([lindex $s [expr {$mid - 1}]] + [lindex $s $mid]) / 2.0}]
    }

    # Robust line fit: median of pairwise slopes, median-residual intercept.
    # pts = list of {grind time} pairs. Returns {m b} or "" when every shot
    # sits at one grind.
    proc _theil_sen {pts} {
        set slopes {}
        set n [llength $pts]
        for {set i 0} {$i < $n} {incr i} {
            lassign [lindex $pts $i] gi ti
            for {set j [expr {$i + 1}]} {$j < $n} {incr j} {
                lassign [lindex $pts $j] gj tj
                if {abs($gj - $gi) < 1e-9} { continue }
                lappend slopes [expr {($tj - $ti) / double($gj - $gi)}]
            }
        }
        if {[llength $slopes] == 0} { return "" }
        set m [_median $slopes]
        set resid {}
        foreach p $pts {
            lassign $p g t
            lappend resid [expr {$t - $m * $g}]
        }
        return [list $m [_median $resid]]
    }

    # Least-squares t = b + m*grind + c*days; returns the drift c (s/day)
    # or "". pts = list of {grind days time}. Solved by Cramer's rule on
    # the 3x3 normal equations.
    proc _drift_fit {pts} {
        if {[llength $pts] < 3} { return "" }
        foreach v {a11 a12 a13 a22 a23 a33 b1 b2 b3} { set $v 0.0 }
        foreach p $pts {
            lassign $p g d t
            set a11 [expr {$a11 + 1.0}]
            set a12 [expr {$a12 + $g}]
            set a13 [expr {$a13 + $d}]
            set a22 [expr {$a22 + $g * $g}]
            set a23 [expr {$a23 + $g * $d}]
            set a33 [expr {$a33 + $d * $d}]
            set b1 [expr {$b1 + $t}]
            set b2 [expr {$b2 + $g * $t}]
            set b3 [expr {$b3 + $d * $t}]
        }
        set det [expr {$a11*($a22*$a33 - $a23*$a23) - $a12*($a12*$a33 - $a23*$a13) \
            + $a13*($a12*$a23 - $a22*$a13)}]
        if {abs($det) < 1e-9} { return "" }
        set detc [expr {$a11*($a22*$b3 - $b2*$a23) - $a12*($a12*$b3 - $b2*$a13) \
            + $b1*($a12*$a23 - $a22*$a13)}]
        return [expr {$detc / double($det)}]
    }

}

namespace eval ::dui::pages::GrindAdvisor_settings {
    # v2.0.0 main page: content-first label/value grid. All coordinates come
    # from the ::plugins::GrindAdvisor::L token array; nothing is hardcoded.
    variable data
    array set data {
        popup_theme_value {}
        rounding_value {}
        enable_popup_value {}
    }

    proc setup {} {
        set page [namespace tail [namespace current]]
        upvar #0 ::plugins::GrindAdvisor::L L
        ::plugins::GrindAdvisor::_page_bg $page
        set lx $L(left_x)
        set rx $L(right_x)
        set cx $L(center_x)

        # Header (on the grey page background, outside any card).
        dui add dtext $page $cx $L(header_title_y) -tags page_title -text [translate "Grind Advisor"] \
            -font $L(font_title) -width $L(content_w) -fill $L(text_hi) -anchor center -justify center
        dui add dtext $page $cx $L(header_subtitle_y) -tags subtitle \
            -text [translate "Reads your saved shots and recommends the next grind. Never edits your shots."] \
            -font $L(font_caption) -width $L(content_w) -fill $L(text_mut) -anchor center -justify center

        # v3.12.0: page-theme toggle, top-right corner of the header
        # (sun/moon; the popup's own theme stays a separate setting).
        # v3.16.6: y = 11 ref, the box MaintenanceTracker, BeanScanner and
        # ShotHistoryEditor use (was header-centred, 7 px lower).
        set th_y1 [expr {int(round(11 * $L(scale)))}]
        set th_font $L(font_button)
        if {$L(have_icons)} { set th_font $L(font_icon) }
        dui add dbutton $page [expr {$rx - $L(btn_h)}] $th_y1 \
            $rx [expr {$th_y1 + $L(btn_h)}] \
            -tags btn_theme -label [::plugins::GrindAdvisor::_theme_button_face] \
            -command [list ::plugins::GrindAdvisor::_tap $page btn_theme ::plugins::GrindAdvisor::toggle_theme] \
            -label_font $th_font \
            -style ga_btn

        # v2.0.1: stock App-tab section cards, two balanced columns.
        # Precomputed content-driven heights:
        #   stepper card  = pad + title + md + (3*row_pitch - md) + pad
        #   2-row card    = pad + title + md + (2*row_pitch - md) + pad
        #   actions card  = pad + title + md + 2*btn_h + md + pad
        # v3.17.0 (F5): Shot Settings holds three 60 px stepper rows (it held
        # 48 px entries), so History and Bag Stats share the Actions card's
        # second row: the left column ends 64 px above the bottom bar.
        set col_w $L(sec_col_w)
        set c2x $L(sec_col2_x)
        # v3.35.0: Shot settings is one caption line (conf_step_h) plus an
        # md gap taller: the caption under the target stepper says which
        # yield the target time is for (the left column still ends above
        # the bottom bar).
        set note_dy [expr {$L(conf_step_h) + $L(md)}]
        set shot_h [expr {2 * $L(sec_pad) + $L(sec_title_h) + $L(md) + 3 * $L(row_pitch) - $L(md) + $note_dy}]
        set act_h  [expr {2 * $L(sec_pad) + $L(sec_title_h) + $L(md) + 2 * $L(btn_h) + $L(md)}]
        set two_h  [expr {2 * $L(sec_pad) + $L(sec_title_h) + $L(md) + 2 * $L(row_pitch) - $L(md)}]
        set three_h [expr {2 * $L(sec_pad) + $L(sec_title_h) + $L(md) + 3 * $L(row_pitch) - $L(md)}]
        # v3.24.0 (F24): the Recommendation card is one caption line taller
        # for the Confidence row's next step (the right column still ends
        # well above the left one).
        set reco_h [expr {$two_h + $L(conf_step_h)}]

        # --- LEFT column: Shot settings, then Actions.
        set y0 $L(sec_top)
        set rows_y [::plugins::GrindAdvisor::_sec_card $page sec_shot $lx $y0 $col_w $shot_h "Shot settings"]
        set lab_x [expr {$lx + $L(sec_pad)}]
        set step_x2 [expr {$lx + $col_w - $L(sec_pad)}]
        set ry $rows_y
        foreach {key label} {
            target_time "Target shot time (s)"
            grinder_min "Grinder minimum"
            grinder_max "Grinder maximum"
        } {
            dui add dtext $page $lab_x [expr {$ry + $L(btn_h) / 2}] -tags ${key}_label \
                -text [translate $label] -font $L(font_body) \
                -width [expr {$step_x2 - $L(step_w) - $L(lg) - $lab_x}] \
                -fill $L(text_body) -anchor w -justify left
            if {$key eq "target_time"} {
                # v3.35.0: the target stepper also refreshes the caption.
                ::plugins::GrindAdvisor::_add_stepper $page $key $step_x2 $ry \
                    [list ::dui::pages::GrindAdvisor_settings::step_target $page] \
                    [::plugins::GrindAdvisor::_num_text $key]
                # The caption: md below the stepper, one caption line, the
                # card's inner width; empty until load / show fill it.
                dui add dtext $page $lab_x [expr {$ry + $L(btn_h) + $L(md)}] -tags ga_target_note -text "" \
                    -font $L(font_caption) -width [expr {$col_w - 2 * $L(sec_pad)}] \
                    -fill $L(text_mut) -anchor nw -justify left
                set ry [expr {$ry + $note_dy}]
            } else {
                ::plugins::GrindAdvisor::_add_stepper $page $key $step_x2 $ry
            }
            set ry [expr {$ry + $L(row_pitch)}]
        }

        set y0 [expr {$y0 + $shot_h + $L(sec_gap)}]
        set rows_y [::plugins::GrindAdvisor::_sec_card $page sec_actions $lx $y0 $col_w $act_h "Actions"]
        set abtn_x1 [expr {$lx + $L(sec_pad)}]
        set abtn_x2 [expr {$lx + $col_w - $L(sec_pad)}]
        dui add dbutton $page $abtn_x1 $rows_y $abtn_x2 [expr {$rows_y + $L(btn_h)}] \
            -tags show_latest_recommendation -label [translate "Show next grind"] \
            -command [list ::plugins::GrindAdvisor::_tap $page show_latest_recommendation ::plugins::GrindAdvisor::show_latest_recommendation] \
            -label_font $L(font_button) -style ga_btn_primary
        set rows_y [expr {$rows_y + $L(btn_h) + $L(md)}]
        set half_w [expr {($abtn_x2 - $abtn_x1 - $L(lg)) / 2}]
        dui add dbutton $page $abtn_x1 $rows_y [expr {$abtn_x1 + $half_w}] [expr {$rows_y + $L(btn_h)}] \
            -tags recent_shot_history -label [translate "History"] \
            -command [list ::plugins::GrindAdvisor::_tap $page recent_shot_history ::plugins::GrindAdvisor::_show_history_dialog] \
            -label_font $L(font_button) -style ga_btn
        dui add dbutton $page [expr {$abtn_x2 - $half_w}] $rows_y $abtn_x2 [expr {$rows_y + $L(btn_h)}] \
            -tags bag_stats_action -label [translate "Bag stats"] \
            -command [list ::plugins::GrindAdvisor::_tap $page bag_stats_action ::plugins::GrindAdvisor::show_bag_stats] \
            -label_font $L(font_button) -style ga_btn

        # --- RIGHT column: Recommendation (2 rows: rounding control + the
        # --- calibration-accuracy gauge), then Popup. Rows use the
        # --- card-relative grid: label / value / right-aligned button.
        # (v3.0.0: the recommendation-mode selector is gone -- there is one
        # built-in Regression Forecast method, no modes.)
        foreach {card_tag card_title card_y card_h rows} [list \
            sec_reco "Recommendation" $L(sec_top) $reco_h {
                rounding "Grind rounding increment" rounding_value "Next" cycle_rounding
            } \
            sec_popup "Popup" [expr {$L(sec_top) + $reco_h + $L(sec_gap)}] $two_h {
                theme "Popup theme" popup_theme_value "Toggle" toggle_popup_theme
                popup "Automatic popup" enable_popup_value "Toggle" toggle_enable_popup
            }] {
            set rows_y [::plugins::GrindAdvisor::_sec_card $page $card_tag $c2x $card_y $col_w $card_h $card_title]
            set lab_x [expr {$c2x + $L(sec_pad)}]
            set val_x [expr {$c2x + $L(sec_value_dx)}]
            set btn_x2 [expr {$c2x + $col_w - $L(sec_pad)}]
            set btn_x1 [expr {$btn_x2 - $L(sec_btn_w)}]
            set val_w [expr {$btn_x1 - $L(lg) - $val_x}]
            set row 0
            foreach {key label value_tag btn_label btn_cmd} $rows {
                set ry [expr {$rows_y + $row * $L(row_pitch)}]
                set mid [expr {$ry + $L(btn_h) / 2}]
                dui add dtext $page $lab_x $mid -tags ${key}_label -text [translate $label] \
                    -font $L(font_body) -width $L(sec_label_w) -fill $L(text_body) -anchor w -justify left
                dui add dtext $page $val_x $mid -tags $value_tag -text "" \
                    -font $L(font_primary) -width $val_w -fill $L(value_blue) -anchor w -justify left
                dui add dbutton $page $btn_x1 $ry $btn_x2 [expr {$ry + $L(btn_h)}] \
                    -tags ${key}_btn -label [translate $btn_label] \
                    -command [list ::plugins::GrindAdvisor::_tap $page ${key}_btn ::dui::pages::GrindAdvisor_settings::$btn_cmd] \
                    -label_font $L(font_button) -style ga_btn
                incr row
            }
        }

        # Calibration Accuracy gauge: second row of the Recommendation card.
        # 10 rounded segments at the value column; score text (caption size,
        # so "100% -- Excellent" always fits) to their right; no button.
        set reco_rows_y [expr {$L(sec_top) + $L(sec_pad) + $L(sec_title_h) + $L(md)}]
        set gy [expr {$reco_rows_y + 1 * $L(row_pitch)}]
        set gmid [expr {$gy + $L(btn_h) / 2}]
        set glab_x [expr {$c2x + $L(sec_pad)}]
        set gval_x [expr {$c2x + $L(sec_value_dx)}]
        dui add dtext $page $glab_x $gmid -tags conf_label -text [translate "Confidence"] \
            -font $L(font_body) -width $L(sec_label_w) -fill $L(text_body) -anchor w -justify left
        set seg_y0 [expr {$gy + ($L(btn_h) - $L(conf_seg_h)) / 2}]
        set seg_y1 [expr {$seg_y0 + $L(conf_seg_h)}]
        for {set i 0} {$i < $L(conf_segments)} {incr i} {
            set sx0 [expr {$gval_x + $i * ($L(conf_seg_w) + $L(conf_seg_gap))}]
            ::plugins::GrindAdvisor::rounded_rect $page $sx0 $seg_y0 [expr {$sx0 + $L(conf_seg_w)}] $seg_y1 \
                $L(conf_seg_r) -fill $L(conf_empty) -outline $L(conf_empty) -width 1 -tags conf_seg$i
        }
        set conf_text_x [expr {$gval_x + $L(conf_segments) * ($L(conf_seg_w) + $L(conf_seg_gap)) - $L(conf_seg_gap) + $L(lg)}]
        dui add dtext $page $conf_text_x $gmid -tags conf_text -text "" \
            -font $L(font_caption) -width [expr {$c2x + $col_w - $L(sec_pad) - $conf_text_x}] \
            -fill $L(text_body) -anchor w -justify left
        # v3.24.0 (F24): one next step under the row, below High only, from
        # facts GA computes (refresh_confidence; "" when there is none).
        # Top at the row's bottom edge, one caption line (conf_step_h), the
        # card's inner width; the card's sec_pad stays below it.
        dui add dtext $page $glab_x [expr {$gy + $L(btn_h)}] -tags conf_step -text "" \
            -font $L(font_caption) -width [expr {$col_w - 2 * $L(sec_pad)}] \
            -fill $L(text_body) -anchor nw -justify left

        # Bottom bar, outside any card: Done left, Advanced right.
        # v3.21.0 (F17): Help one slot left of Advanced, an md gap apart
        # (BeanScanner's Diagnostics | Help), so Advanced keeps its corner.
        # Tag ga_help: unique across plugins (the press flash repaints a
        # same-named <tag>-btn on every page).
        dui add dbutton $page $lx $L(bar_y0) [expr {$lx + $L(btn_w_std)}] $L(bar_y1) \
            -tags page_done -label [translate "Done"] \
            -command [list ::plugins::GrindAdvisor::_tap $page page_done ::dui::pages::GrindAdvisor_settings::page_done] \
            -label_font $L(font_button) -style ga_btn
        dui add dbutton $page [expr {$rx - $L(btn_w_std)}] $L(bar_y0) $rx $L(bar_y1) \
            -tags advanced -label [translate "Advanced"] \
            -command [list ::plugins::GrindAdvisor::_tap $page advanced {::plugins::GrindAdvisor::open_settings_dialog GrindAdvisor_advanced}] \
            -label_font $L(font_button) -style ga_btn
        set help_x1 [expr {$rx - $L(btn_w_std) - $L(md)}]
        dui add dbutton $page [expr {$help_x1 - $L(btn_w_std)}] $L(bar_y0) $help_x1 $L(bar_y1) \
            -tags ga_help -label [translate "Help"] \
            -command [list ::plugins::GrindAdvisor::_tap $page ga_help {::plugins::GrindAdvisor::open_settings_dialog GrindAdvisor_help}] \
            -label_font $L(font_button) -style ga_btn
    }

    # v3.17.4 (F22): the values are written before the page appears; the
    # Calibration Accuracy gauge reads SDB (200 rows), so load parks it on
    # "Reading shots..." and show fills it, as before (owner 2026-10-01:
    # placeholder, then fill -- no added tap delay, never last visit's score).
    proc load { page_to_hide page_to_show args } {
        return [::plugins::GrindAdvisor::_page_load "settings page" $page_to_show {
            ::plugins::GrindAdvisor::apply_defaults
            _refresh_texts $page_to_show
            _conf_placeholder $page_to_show
            _refresh_target_note $page_to_show 0
        }]
    }

    proc show { page_to_hide page_to_show } {
        variable data
        ::plugins::GrindAdvisor::_capture_return_page $page_to_hide
        if {![::plugins::GrindAdvisor::_page_is_current $page_to_show]} { return }
        ::plugins::GrindAdvisor::apply_defaults
        refresh_values $page_to_show
    }

    proc refresh_values {page} {
        _refresh_texts $page
        refresh_confidence $page
        _refresh_target_note $page
    }

    # v3.35.0: the caption under the target stepper (_target_note). From
    # load with may_read 0: the cached usual yields only, so load never
    # reads SDB; show (refresh_values) fills it after the gauge's read.
    proc _refresh_target_note {page {may_read 1}} {
        dui item config $page ga_target_note -text [::plugins::GrindAdvisor::_target_note $may_read]
    }

    # The target stepper's -/+: the plain step, then the caption follows
    # the new target time.
    proc step_target {page dir} {
        ::plugins::GrindAdvisor::_step $page target_time $dir
        _refresh_target_note $page
    }

    # Everything on the page that needs no database read.
    proc _refresh_texts {page} {
        variable data
        set data(popup_theme_value) [string totitle $::plugins::GrindAdvisor::settings(popup_theme)]
        set data(rounding_value) $::plugins::GrindAdvisor::settings(grind_rounding_increment)
        if {[string is true -strict $::plugins::GrindAdvisor::settings(enable_popup)]} {
            set data(enable_popup_value) [translate "On"]
        } else {
            set data(enable_popup_value) [translate "Off"]
        }
        catch { dui item config $page popup_theme_value -text $data(popup_theme_value) }
        catch { dui item config $page rounding_value -text $data(rounding_value) }
        catch { dui item config $page enable_popup_value -text $data(enable_popup_value) }
        # v3.17.0 (F5): stepper values and their greyed ends.
        foreach key {target_time grinder_min grinder_max} {
            ::plugins::GrindAdvisor::_stepper_refresh $page $key
        }
        # v3.12.0: page-theme button face follows the current theme.
        catch { dui item config $page btn_theme \
            -label [::plugins::GrindAdvisor::_theme_button_face] }
    }

    # v3.17.4 (F22): the gauge empty, its line reading "Reading shots...",
    # until refresh_confidence has read SDB (in show).
    proc _conf_placeholder {page} {
        upvar #0 ::plugins::GrindAdvisor::L L
        for {set i 0} {$i < $L(conf_segments)} {incr i} {
            catch { dui item config $page conf_seg$i -fill $L(conf_empty) -outline $L(conf_empty) }
        }
        # v3.19.1: "Reading..." -- "Reading shots..." was wider than the
        # 114 px gauge column and wrapped. v3.24.0 (F23): the one ellipsis
        # glyph; the next step stays empty until show has read SDB.
        catch { dui item config $page conf_text -text "[translate Reading][::plugins::GrindAdvisor::_char ellipsis]" }
        catch { dui item config $page conf_step -text "" }
    }

    # Calibration Accuracy gauge (v2.1.0, display-only; read-only fetch).
    proc refresh_confidence {page} {
        upvar #0 ::plugins::GrindAdvisor::L L
        set conf [::plugins::GrindAdvisor::calibration_confidence]
        if {[dict exists $conf ok] && [dict get $conf ok]} {
            set score [dict get $conf score]
            set filled [expr {int(round($score / 10.0))}]
            # v3.19.0 (F15 plain words): the word the popup uses; the ten
            # segments already show the score (Why? keeps the number). The
            # old "85% - Excellent" was wider than this column.
            set txt [string totitle [::plugins::GrindAdvisor::_band_plain [dict get $conf band]]]
        } else {
            set filled 0
            set txt [translate "Too few shots"]
        }
        for {set i 0} {$i < $L(conf_segments)} {incr i} {
            set color $L(conf_empty)
            if {$i < $filled} { set color $L(conf_fill) }
            catch { dui item config $page conf_seg$i -fill $color -outline $color }
        }
        catch { dui item config $page conf_text -text $txt }
        # v3.24.0 (F24): the next step ("" at High and above, or with no
        # grounded step; a dict without the key shows none).
        catch { dui item config $page conf_step -text [::plugins::GrindAdvisor::_dget $conf step] }
    }

    proc toggle_enable_popup {} {
        # Flips the same enable_popup 0/1 setting the old checkbox bound to.
        if {[string is true -strict $::plugins::GrindAdvisor::settings(enable_popup)]} {
            set ::plugins::GrindAdvisor::settings(enable_popup) 0
        } else {
            set ::plugins::GrindAdvisor::settings(enable_popup) 1
        }
        save_settings
        refresh_values GrindAdvisor_settings
    }

    proc toggle_popup_theme {} {
        if {$::plugins::GrindAdvisor::settings(popup_theme) eq "light"} {
            set ::plugins::GrindAdvisor::settings(popup_theme) dark
        } else {
            set ::plugins::GrindAdvisor::settings(popup_theme) light
        }
        save_settings
        refresh_values GrindAdvisor_settings
    }

    proc cycle_rounding {} {
        set values {0.1 0.25 0.5 1.0}
        set idx [lsearch -exact $values $::plugins::GrindAdvisor::settings(grind_rounding_increment)]
        if {$idx < 0} { set idx 1 }
        set idx [expr {($idx + 1) % [llength $values]}]
        set ::plugins::GrindAdvisor::settings(grind_rounding_increment) [lindex $values $idx]
        save_settings
        refresh_values GrindAdvisor_settings
    }

    proc save_settings {} {
        ::plugins::GrindAdvisor::save_settings
    }

    proc page_done {} {
        ::plugins::GrindAdvisor::save_settings
        ::plugins::GrindAdvisor::_exit_settings
    }
}

namespace eval ::dui::pages::GrindAdvisor_history_options {
    # v3.17.1 (F19): three cards of full-row toggles in one row (was a
    # two-column grid of 20 px dcheckboxes, box and label separate targets).
    # Each 60 px row: label left, a square / square-check glyph right (value
    # blue when on, muted when off), and one invisible core dbutton over the
    # whole row -- MaintenanceTracker's card-tap mechanism: shape-less,
    # label-less, no press fill. A tap flips the setting and saves at once,
    # as the checkboxes did. The settings, grouped by what they show (v3.20.0
    # adds Bag Name, the eleventh; every card still holds at most four rows).
    # v3.24.0 (F23): every row label in sentence case.
    variable groups {
        sec_hgrind "Grind" {
            history_show_set_grind "Set grind"
            history_show_recommended_grind "Recommended grind"
            history_show_reason "Recommendation reason"
        }
        sec_hdose "Dose and yield" {
            history_show_set_dose "Set dose"
            history_show_set_ratio "Set ratio"
            history_show_set_yield "Set yield"
            history_show_actual_yield "Actual yield"
        }
        sec_hshot "Shot" {
            history_show_datetime "Date & time"
            history_show_shot_time "Shot time"
            history_show_bag_shot "Bag shot number"
            history_show_bag_name "Bag name"
        }
    }

    proc setup {} {
        variable groups
        set page [namespace tail [namespace current]]
        upvar #0 ::plugins::GrindAdvisor::L L
        ::plugins::GrindAdvisor::_page_bg $page
        set lx $L(left_x)
        set cx $L(center_x)

        dui add dtext $page $cx $L(header_title_y) -tags page_title -text [translate "History display options"] \
            -font $L(font_title) -width $L(content_w) -fill $L(text_hi) -anchor center -justify center
        dui add dtext $page $cx $L(header_subtitle_y) -tags subtitle \
            -text [translate "Choose which fields each history card shows."] \
            -font $L(font_caption) -width $L(content_w) -fill $L(text_mut) -anchor center -justify center

        # Equal cards; the tallest holds four rows.
        set card_w $L(hopt_card_w)
        set card_h [expr {2 * $L(sec_pad) + $L(sec_title_h) + $L(md) + 4 * $L(row_pitch) - $L(md)}]
        set tog_font $L(font_body)
        if {[::plugins::GrindAdvisor::_toggle_icons]} { set tog_font $L(font_icon) }
        set c 0
        foreach {tag title rows} $groups {
            set x [expr {$lx + $c * ($card_w + $L(sec_gutter))}]
            set rows_y [::plugins::GrindAdvisor::_sec_card $page $tag $x $L(sec_top) $card_w $card_h $title]
            set x0 [expr {$x + $L(sec_pad)}]
            set x1 [expr {$x + $card_w - $L(sec_pad)}]
            set r 0
            foreach {key label} $rows {
                set ry [expr {$rows_y + $r * $L(row_pitch)}]
                set mid [expr {$ry + $L(btn_h) / 2}]
                dui add dtext $page $x0 $mid -tags ${key}_label -text [translate $label] \
                    -font $L(font_body) -width [expr {$x1 - $L(tog_w) - $L(lg) - $x0}] \
                    -fill $L(text_body) -anchor w -justify left
                dui add dtext $page $x1 $mid -tags ${key}_tog \
                    -text [::plugins::GrindAdvisor::_toggle_face [_on $key]] \
                    -font $tog_font -fill [_tog_fill $key] -anchor e -justify right
                # After the texts, so its tap rect sits above them.
                dui add dbutton $page $x0 $ry $x1 [expr {$ry + $L(btn_h)}] \
                    -tags ${key}_row \
                    -command [list ::dui::pages::GrindAdvisor_history_options::toggle $key]
                incr r
            }
            incr c
        }

        dui add dbutton $page $lx $L(bar_y0) [expr {$lx + $L(btn_w_std)}] $L(bar_y1) \
            -tags page_done -label [translate "Back"] \
            -command [list ::plugins::GrindAdvisor::_tap $page page_done ::dui::pages::GrindAdvisor_history_options::page_done] \
            -label_font $L(font_button) -style ga_btn
    }

    proc _on {key} {
        return [string is true -strict [::plugins::GrindAdvisor::_setting $key 0]]
    }

    proc _tog_fill {key} {
        upvar #0 ::plugins::GrindAdvisor::L L
        if {[_on $key]} { return $L(value_blue) }
        return $L(text_mut)
    }

    # Every row's glyph and colour from its setting and the current palette
    # (show, each tap, and the live theme switch).
    proc render {page} {
        variable groups
        foreach {tag title rows} $groups {
            foreach {key label} $rows {
                catch { dui item config $page ${key}_tog \
                    -text [::plugins::GrindAdvisor::_toggle_face [_on $key]] -fill [_tog_fill $key] }
            }
        }
    }

    proc toggle {key} {
        set ::plugins::GrindAdvisor::settings($key) [expr {[_on $key] ? 0 : 1}]
        ::plugins::GrindAdvisor::save_settings
        render GrindAdvisor_history_options
    }

    proc show { page_to_hide page_to_show } {
        ::plugins::GrindAdvisor::apply_defaults
        render $page_to_show
    }

    # v3.17.2 (F13): Back, one level, to Advanced.
    proc page_done {} {
        ::plugins::GrindAdvisor::save_settings
        ::plugins::GrindAdvisor::_back_to_advanced
    }
}

namespace eval ::dui::pages::GrindAdvisor_advanced {
    # v2.0.0: Advanced gathers the popup tuning values plus every secondary
    # page (History Display Options, Diagnostics, Calculation Details, Help).
    # v3.17.0: the tuning values are steppers (no keyboard).
    proc setup {} {
        set page [namespace tail [namespace current]]
        upvar #0 ::plugins::GrindAdvisor::L L
        ::plugins::GrindAdvisor::_page_bg $page
        set lx $L(left_x)
        set rx $L(right_x)
        set cx $L(center_x)

        dui add dtext $page $cx $L(header_title_y) -tags page_title -text [translate "Advanced"] \
            -font $L(font_title) -width $L(content_w) -fill $L(text_hi) -anchor center -justify center
        dui add dtext $page $cx $L(header_subtitle_y) -tags version_text \
            -text "Grind Advisor $::plugins::GrindAdvisor::version[::plugins::GrindAdvisor::_sep]tuning and tools" \
            -font $L(font_caption) -width $L(content_w) -fill $L(text_mut) -anchor center -justify center

        # v3.0.0 section cards. The Regression Forecast method has no user
        # tuning (its constants are fixed). v3.17.0 (F5): the popup values
        # are steppers. v3.17.3 (F18): grouped by purpose instead of a
        # six-button Tools wall -- SETTINGS (left: the two popup values,
        # then Dose / Yield Source and History Display Options) and INSPECT
        # (right, under Shot Data: Diagnostics, Calculation Details, Help,
        # Bag Stats in a 2x2 grid). Same buttons, tags and commands; the
        # card tags sec_ptun / sec_tools are kept for the retheme walk.
        # v3.21.0 (F17): Help moved to the main page; Inspect holds three.
        set col_w $L(sec_col_w)
        set c2x $L(sec_col2_x)
        set ptun_h [expr {2 * $L(sec_pad) + $L(sec_title_h) + $L(md) + 4 * $L(row_pitch) - $L(md)}]
        set tools_h [expr {2 * $L(sec_pad) + $L(sec_title_h) + $L(md) + 2 * $L(row_pitch) - $L(md)}]
        # Shot data's height (its card is drawn below). v3.26.0: + md and a
        # second button under the note, Grinder recalibrated; the Settings
        # card stretches to end level with Inspect (3.17.3: balanced
        # columns, not one tall wall).
        set data_note_h [expr {int(round(32 * $L(scale)))}]
        set data_h [expr {2 * $L(sec_pad) + $L(sec_title_h) + $L(md) \
                          + $L(btn_h) + $L(md) + $data_note_h + $L(md) + $L(btn_h)}]
        set ptun_h [expr {max($ptun_h, $data_h + $L(sec_gap) + $tools_h)}]

        set rows_y [::plugins::GrindAdvisor::_sec_card $page sec_ptun $lx $L(sec_top) $col_w $ptun_h "Settings"]
        set lab_x [expr {$lx + $L(sec_pad)}]
        set step_x2 [expr {$lx + $col_w - $L(sec_pad)}]
        set row 0
        foreach {key label} {
            popup_delay_ms "Popup delay (ms)"
            popup_font_scale "Popup font scale"
        } {
            set ry [expr {$rows_y + $row * $L(row_pitch)}]
            dui add dtext $page $lab_x [expr {$ry + $L(btn_h) / 2}] -tags ${key}_label \
                -text [translate $label] -font $L(font_body) \
                -width [expr {$step_x2 - $L(step_w) - $L(lg) - $lab_x}] \
                -fill $L(text_body) -anchor w -justify left
            ::plugins::GrindAdvisor::_add_stepper $page $key $step_x2 $ry
            incr row
        }
        # v3.17.3 (F18): the two settings pages, full card width, rows 3-4.
        # v3.24.0 (F23): button labels in sentence case, as the pages' titles.
        foreach {tag label target} [list \
            dose_yield_source "Dose / yield source" GrindAdvisor_dose_yield \
            history_display_options "History display options" GrindAdvisor_history_options] {
            set ry [expr {$rows_y + $row * $L(row_pitch)}]
            dui add dbutton $page $lab_x $ry $step_x2 [expr {$ry + $L(btn_h)}] \
                -tags $tag -label [translate $label] \
                -command [list ::plugins::GrindAdvisor::_tap $page $tag [list ::plugins::GrindAdvisor::open_settings_dialog $target]] \
                -label_font $L(font_button) -style ga_btn
            incr row
        }

        # Shot Data card (v3.9.0), top right. One button plus a status line
        # that starts as its explanation and is replaced by the result.
        # Height budget: pad, title, md, button, md, two caption lines, pad;
        # the note is kept short enough not to wrap past two lines, so the
        # card ends clear of the Inspect card below it. v3.26.0: then md and
        # Grinder recalibrated (data_h above).
        set drows_y [::plugins::GrindAdvisor::_sec_card $page sec_data $c2x $L(sec_top) \
            $col_w $data_h "Shot data"]
        dui add dbutton $page [expr {$c2x + $L(sec_pad)}] $drows_y \
            [expr {$c2x + $col_w - $L(sec_pad)}] [expr {$drows_y + $L(btn_h)}] \
            -tags recalc_from_history -label [translate "Recalculate from history"] \
            -command [list ::plugins::GrindAdvisor::_tap $page recalc_from_history ::dui::pages::GrindAdvisor_advanced::recalculate] \
            -label_font $L(font_button) -style ga_btn
        dui add dtext $page [expr {$c2x + $L(sec_pad)}] \
            [expr {$drows_y + $L(btn_h) + $L(md)}] -tags recalc_note \
            -text [::dui::pages::GrindAdvisor_advanced::_default_note] \
            -font $L(font_caption) -width [expr {$col_w - 2 * $L(sec_pad)}] \
            -fill $L(text_mut) -anchor nw -justify left
        set gy [expr {$drows_y + $L(btn_h) + $L(md) + $data_note_h + $L(md)}]
        dui add dbutton $page [expr {$c2x + $L(sec_pad)}] $gy \
            [expr {$c2x + $col_w - $L(sec_pad)}] [expr {$gy + $L(btn_h)}] \
            -tags grinder_recal -label [translate "Grinder recalibrated"] \
            -command [list ::plugins::GrindAdvisor::_tap $page grinder_recal [list ::plugins::GrindAdvisor::open_settings_dialog GrindAdvisor_recal]] \
            -label_font $L(font_button) -style ga_btn

        # v3.17.3 (F18): INSPECT card, right column under Shot Data, 2x2
        # grid of the read-only views (was the full-width "Tools" card).
        set tools_y [expr {$L(sec_top) + $data_h + $L(sec_gap)}]
        set rows_y [::plugins::GrindAdvisor::_sec_card $page sec_tools $c2x $tools_y $col_w $tools_h "Inspect"]
        set inner_w [expr {$col_w - 2 * $L(sec_pad)}]
        set half_w [expr {($inner_w - $L(lg)) / 2}]
        set bx0 [expr {$c2x + $L(sec_pad)}]
        set bx1 [expr {$bx0 + $half_w + $L(lg)}]
        # v3.21.0 (F17): Help left for the main page's bottom bar (one
        # parent), so Bag Stats moves up into its slot: Diagnostics |
        # Calculation Details over Bag Stats.
        foreach {c r tag label target} [list \
            0 0 diagnostics "Diagnostics" GrindAdvisor_diagnostics \
            1 0 calculation_details "Calculation details" GrindAdvisor_calculation_details] {
            set bx [expr {$c == 0 ? $bx0 : $bx1}]
            set by [expr {$rows_y + $r * $L(row_pitch)}]
            dui add dbutton $page $bx $by [expr {$bx + $half_w}] [expr {$by + $L(btn_h)}] \
                -tags $tag -label [translate $label] \
                -command [list ::plugins::GrindAdvisor::_tap $page $tag [list ::plugins::GrindAdvisor::open_settings_dialog $target]] \
                -label_font $L(font_button) -style ga_btn
        }
        # v3.6.0: Bag Stats opens the overlay card list (same mechanism as
        # History), not a dui page, so it has its own command.
        set by [expr {$rows_y + $L(row_pitch)}]
        dui add dbutton $page $bx0 $by [expr {$bx0 + $half_w}] [expr {$by + $L(btn_h)}] \
            -tags bag_stats -label [translate "Bag stats"] \
            -command [list ::plugins::GrindAdvisor::_tap $page bag_stats ::plugins::GrindAdvisor::show_bag_stats] \
            -label_font $L(font_button) -style ga_btn

        dui add dbutton $page $lx $L(bar_y0) [expr {$lx + $L(btn_w_std)}] $L(bar_y1) \
            -tags page_done -label [translate "Back"] \
            -command [list ::plugins::GrindAdvisor::_tap $page page_done ::dui::pages::GrindAdvisor_advanced::page_done] \
            -label_font $L(font_button) -style ga_btn
    }

    # v3.17.4 (F22): the note and stepper values are reset before the page
    # appears (also on every Back from a tool page, a dui page load); show
    # repeats it for the button states, which need the items visible.
    proc load { page_to_hide page_to_show args } {
        return [::plugins::GrindAdvisor::_page_load "Advanced" $page_to_show {
            _refresh $page_to_show
        }]
    }

    proc show { page_to_hide page_to_show } {
        if {![::plugins::GrindAdvisor::_page_is_current $page_to_show]} { return }
        _refresh $page_to_show
    }

    proc _refresh {page} {
        ::plugins::GrindAdvisor::apply_defaults
        foreach key {popup_delay_ms popup_font_scale} {
            ::plugins::GrindAdvisor::_stepper_refresh $page $key
        }
        # Back to the explanation: a status line from a previous visit would
        # read as the result of something that just happened.
        # v3.16.8: unless a run is still going (the user left and came back
        # while SDB was syncing): then the button stays greyed and the note
        # says so until the next progress line replaces it.
        variable recalc_running
        # v3.23.0: back to the muted ink (a failure's danger ink is for the
        # visit that saw it).
        _note_ink $page 0
        if {$recalc_running} {
            catch { dui item disable $page recalc_from_history* }
            catch { dui item config $page recalc_note -text [_working_note] }
        } else {
            catch { dui item config $page recalc_note -text [_default_note] }
        }
    }

    # v3.24.0 (F23): "Working" and the one ellipsis glyph (was "...").
    proc _working_note {} {
        return "[translate Working][::plugins::GrindAdvisor::_char ellipsis]"
    }

    # Deliberately short: the card's note area is two caption lines, and a
    # third would spill past the card into the Inspect card below.
    proc _default_note {} {
        return [translate "Re-reads edited shots into SDB and recomputes this bag."]
    }

    # v3.16.8 (F4): 1 while this button's run is in progress. Cleared in the
    # finally below, so it can never stick.
    variable recalc_running 0

    # v3.16.8: SDB's progress line ("Synchronizing DB: 120/1203 (9%)") shown
    # in the note while the run lasts; SDB repaints right after setting it.
    proc _progress {args} {
        catch { dui item config GrindAdvisor_advanced recalc_note \
            -text $::plugins::SDB::progress_msg }
    }

    # v3.9.0. The whole chain lives in ::plugins::GrindAdvisor::refresh_from
    # _history; this only reports what it did.
    # v3.16.8 (F4): one run at a time, the way SDB's own Resync works: a tap
    # that arrives while SDB is syncing (populate yields every ten files)
    # does nothing if it is this button's own run, and is refused with a
    # note if SDB is busy for another reason; the button is disabled for the
    # run (dui item disable, SDB_settings::resync_db's call) and the note
    # follows SDB's progress_msg. Everything is restored in `finally`.
    proc recalculate {} {
        variable recalc_running
        set page GrindAdvisor_advanced
        if {$recalc_running} { return }
        if {[::plugins::GrindAdvisor::_sdb_busy]} {
            _note_ink $page 0
            catch { dui item config $page recalc_note \
                -text [translate "SDB is updating its database. Try again when it finishes."] }
            catch { msg "GrindAdvisor: recalculate refused, SDB is busy" }
            return
        }
        set recalc_running 1
        set traced 0
        set status ""
        set failed 0
        try {
            dui item disable $page recalc_from_history*
            catch { dui item config $page recalc_note -text [_working_note] }
            if {[info exists ::plugins::SDB::progress_msg]} {
                trace add variable ::plugins::SDB::progress_msg write \
                    ::dui::pages::GrindAdvisor_advanced::_progress
                set traced 1
            }
            if {[catch { set status [::plugins::GrindAdvisor::refresh_from_history] } err]} {
                catch { msg "GrindAdvisor: recalculate failed: $err" }
                set status [translate "Failed: see the app log"]
                set failed 1
            } elseif {$::plugins::GrindAdvisor::refresh_failed} {
                set failed 1
            }
        } finally {
            # The flag first: nothing after it can leave the button blocked.
            set recalc_running 0
            if {$traced} {
                catch { trace remove variable ::plugins::SDB::progress_msg write \
                    ::dui::pages::GrindAdvisor_advanced::_progress }
            }
            catch { dui item enable $page recalc_from_history* }
            # v3.23.0 (F21): a failure reads in the danger role; anything
            # else stays muted (_refresh puts the muted ink back on load).
            _note_ink $page $failed
            catch { dui item config $page recalc_note -text $status }
        }
    }

    # The note's ink: danger after a failure, else muted (the page's
    # palette at the time of the call).
    proc _note_ink {page failed} {
        upvar #0 ::plugins::GrindAdvisor::L L
        if {![info exists L(text_mut)] || ![info exists L(danger)]} { return }
        set ink $L(text_mut)
        if {$failed} { set ink $L(danger) }
        catch { dui item config $page recalc_note -fill $ink }
    }

    proc page_done {} {
        ::plugins::GrindAdvisor::save_settings
        ::plugins::GrindAdvisor::_exit_subpage
    }
}

namespace eval ::dui::pages::GrindAdvisor_help {
    # v3.21.0 (design review F17): Help in plain words -- three headed
    # sections, one per page (the card title is the section name), each
    # paragraph wrapped at <= 90 characters (the old guide ran 130-160 and
    # explained rungs, damping and decay constants; those live in the README
    # and under Why? / Calculation Details). Opened from the main page's
    # Help button; Back returns there (one load, its only parent).
    variable wrap_chars 90
    variable sections {
        "What it does" {
            {After every espresso, Grind Advisor reads the shot you just pulled and suggests the grind setting for your next one.}
            {It learns from the shots of the bag you have loaded: one shot gives a first nudge, two show how your coffee reacts, and from three shots on it fits a line through them and aims at your target time. A new bag, or a different profile, starts fresh.}
            {As on most grinders, a lower number means finer: "finer by 0.5" is 0.5 lower.}
            {It only reads your shots. It never edits them and never changes anything on the machine.}
        }
        "Daily use" {
            {Pull a shot as usual. A moment later a card shows the next grind and how sure it is, for example "finer by 0.5".}
            {Set your grinder to that number, enter the same number as the grind in the app (your skin's grind setting, or DYE), and pull the next shot. Grind Advisor learns from the grind saved with each shot.}
            {Confidence rises as the bag collects shots that land near your target time.}
            {Why? on the card shows how the number was worked out. History lists your recent shots with the grind each one suggested; Bag stats compares your bags.}
            {A new bag with no shots yet shows a starting estimate ("Start ~4.8") borrowed from bags you have already dialled in on the same profile.}
            {On the main page: your target shot time, your grinder's lowest and highest numbers, how finely the grind is rounded, and the popup's theme and whether it opens by itself.}
        }
        "If something looks wrong" {
            {No card after a shot: check that Automatic popup is On. Rinses, flushes, steam, cleaning and shots under 5 seconds are skipped on purpose, and so is a shot saved without a grind, dose or target yield.}
            {Advice for the wrong coffee, or it starts over: it follows the coffee loaded in the app (bean, roaster and roast date) and the profile. Changing any of them starts fresh, like a new bag.}
            {"Out of reach": even the end of your grinder cannot reach the target time. Change the dose or the yield instead.}
            {"Much faster than recent shots at this grind": check your puck prep.}
            {"4 of 5 shots": a shot whose dose or yield missed its target by more than 2 g is left out. "Choked" is one: almost nothing came out, so it counts as a long shot.}
            {You edited a shot in another plugin: Advanced > Recalculate from history.}
            {The full working is under Why? and Advanced > Calculation details.}
        }
    }

    proc setup {} {
        set page [namespace tail [namespace current]]
        upvar #0 ::plugins::GrindAdvisor::L L
        ::plugins::GrindAdvisor::_page_bg $page
        set lx $L(left_x)
        set cx $L(center_x)

        dui add dtext $page $cx $L(header_title_y) -tags page_title -text [translate "Help"] \
            -font $L(font_title) -width $L(content_w) -fill $L(text_hi) -anchor center -justify center
        dui add dtext $page $cx $L(header_subtitle_y) -tags version_text \
            -text "Grind Advisor $::plugins::GrindAdvisor::version" \
            -font $L(font_caption) -width $L(content_w) -fill $L(text_mut) -anchor center -justify center

        set card_h [expr {$L(bar_y0) - $L(md) - $L(sec_top)}]
        variable sections
        set rows_y [::plugins::GrindAdvisor::_sec_card $page sec_help $lx $L(sec_top) $L(content_w) $card_h \
            [lindex $sections 0]]
        # v3.6.0: text is paginated; v3.21.0: one section per page, its name
        # the card title (sec_help_title), Prev/Next flip sections.
        dui add dtext $page [expr {$lx + $L(sec_pad)}] $rows_y -tags help_text -text "" \
            -font $L(font_body) -width [expr {$L(content_w) - 2 * $L(sec_pad)}] -fill $L(text_body) -anchor nw -justify left

        dui add dbutton $page $lx $L(bar_y0) [expr {$lx + $L(btn_w_std)}] $L(bar_y1) \
            -tags page_done -label [translate "Back"] \
            -command [list ::plugins::GrindAdvisor::_tap $page page_done ::dui::pages::GrindAdvisor_help::page_done] \
            -label_font $L(font_button) -style ga_btn
        ::plugins::GrindAdvisor::_add_pager $page [namespace current]
    }

    # v3.17.4 (F22): page 1 is written before the page appears (it showed
    # the page the user left on, then jumped); the pager state, a raw -state
    # config, stays in show.
    proc load { page_to_hide page_to_show args } {
        return [::plugins::GrindAdvisor::_page_load "Help" $page_to_show {
            variable data
            _first_page
            _render_text $page_to_show
            ::plugins::GrindAdvisor::_pager_initial $page_to_show 0 [llength $data(pages)]
        }]
    }

    proc show { page_to_hide page_to_show } {
        if {![::plugins::GrindAdvisor::_page_is_current $page_to_show]} { return }
        _first_page
        _render $page_to_show
    }

    # v3.21.0: one page per section, paragraphs wrapped at wrap_chars and
    # separated by a blank line. A section that ever outgrows the card (a
    # longer translation, a bigger font) continues on a page titled
    # "<section> (2)" instead of clipping.
    proc _first_page {} {
        variable data
        variable sections
        variable wrap_chars
        set data(pages) {}
        set data(titles) {}
        foreach {title paras} $sections {
            set lines {}
            foreach para $paras {
                if {[llength $lines] > 0} { lappend lines "" }
                # Not translated, like the guide before it: a desktop build
                # appends every translation miss to translation.tcl.
                lappend lines [::plugins::GrindAdvisor::_wrap_text $para $wrap_chars]
            }
            set n 0
            foreach pg [::plugins::GrindAdvisor::_paginate_text [join $lines "\n"] 19 $wrap_chars] {
                incr n
                lappend data(pages) $pg
                if {$n == 1} {
                    lappend data(titles) [translate $title]
                } else {
                    lappend data(titles) "[translate $title] ($n)"
                }
            }
        }
        set data(page_idx) 0
    }

    proc _render_text {page} {
        variable data
        set total [llength $data(pages)]
        catch { dui item config $page help_text -text [lindex $data(pages) $data(page_idx)] }
        catch { dui item config $page sec_help_title -text [lindex $data(titles) $data(page_idx)] }
        # v3.23.0 (F21): "Page 1 of 3" ("" for one page), every pager.
        set ind [::plugins::GrindAdvisor::_page_count $data(page_idx) $total]
        catch { dui item config $page pg_ind -text $ind }
    }

    proc _render {page} {
        variable data
        _render_text $page
        ::plugins::GrindAdvisor::_pager_state $page $data(page_idx) [llength $data(pages)]
    }

    proc _pg {delta} {
        variable data
        set new [expr {$data(page_idx) + $delta}]
        if {$new < 0 || $new >= [llength $data(pages)]} { return }
        set data(page_idx) $new
        _render GrindAdvisor_help
    }

    # v3.21.0 (F17): Help's one parent is the main page (its Help button),
    # so Back is one load of GrindAdvisor_settings -- Advanced's own proven
    # Back (_exit_subpage). It no longer opens from Advanced.
    proc page_done {} {
        ::plugins::GrindAdvisor::_exit_subpage
    }
}

namespace eval ::dui::pages::GrindAdvisor_diagnostics {
    variable data
    array set data {
        diagnostics_text {}
    }

    proc setup {} {
        set page [namespace tail [namespace current]]
        upvar #0 ::plugins::GrindAdvisor::L L
        ::plugins::GrindAdvisor::_page_bg $page
        set lx $L(left_x)
        set cx $L(center_x)

        dui add dtext $page $cx $L(header_title_y) -tags page_title -text [translate "Diagnostics"] \
            -font $L(font_title) -width $L(content_w) -fill $L(text_hi) -anchor center -justify center
        dui add dtext $page $cx $L(header_subtitle_y) -tags subtitle \
            -text [translate "Detected SDB source and columns. Read-only."] \
            -font $L(font_caption) -width $L(content_w) -fill $L(text_mut) -anchor center -justify center

        set card_h [expr {$L(bar_y0) - $L(md) - $L(sec_top)}]
        set rows_y [::plugins::GrindAdvisor::_sec_card $page sec_diag $lx $L(sec_top) $L(content_w) $card_h "Detected fields"]
        dui add dtext $page [expr {$lx + $L(sec_pad)}] $rows_y -tags diagnostics_text -text "" \
            -font $L(font_body) -width [expr {$L(content_w) - 2 * $L(sec_pad)}] -fill $L(text_body) -anchor nw -justify left

        dui add dbutton $page $lx $L(bar_y0) [expr {$lx + $L(btn_w_std)}] $L(bar_y1) \
            -tags page_done -label [translate "Back"] \
            -command [list ::plugins::GrindAdvisor::_tap $page page_done ::dui::pages::GrindAdvisor_diagnostics::page_done] \
            -label_font $L(font_button) -style ga_btn
        ::plugins::GrindAdvisor::_add_pager $page [namespace current]
    }

    # v3.17.4 (F22): the fields come from SDB schema reads, so load parks the
    # text on a placeholder (never the last visit's fields) and show reads.
    proc load { page_to_hide page_to_show args } {
        return [::plugins::GrindAdvisor::_page_load "Diagnostics" $page_to_show {
            ::plugins::GrindAdvisor::_reading_placeholder $page_to_show diagnostics_text
        }]
    }

    proc show { page_to_hide page_to_show } {
        variable data
        if {![::plugins::GrindAdvisor::_page_is_current $page_to_show]} { return }
        set data(pages) [::plugins::GrindAdvisor::_paginate_text \
            [::plugins::GrindAdvisor::detected_fields_text] 19 115]
        set data(page_idx) 0
        _render $page_to_show
    }

    proc _render {page} {
        variable data
        set total [llength $data(pages)]
        catch { dui item config $page diagnostics_text -text [lindex $data(pages) $data(page_idx)] }
        set ind [::plugins::GrindAdvisor::_page_count $data(page_idx) $total]
        catch { dui item config $page pg_ind -text $ind }
        ::plugins::GrindAdvisor::_pager_state $page $data(page_idx) $total
    }

    proc _pg {delta} {
        variable data
        set new [expr {$data(page_idx) + $delta}]
        if {$new < 0 || $new >= [llength $data(pages)]} { return }
        set data(page_idx) $new
        _render GrindAdvisor_diagnostics
    }

    # v3.17.2 (F13): Back, one level, to Advanced.
    proc page_done {} {
        ::plugins::GrindAdvisor::_back_to_advanced
    }
}

namespace eval ::dui::pages::GrindAdvisor_calculation_details {
    variable data
    array set data {
        calculation_text {}
    }

    proc setup {} {
        set page [namespace tail [namespace current]]
        upvar #0 ::plugins::GrindAdvisor::L L
        ::plugins::GrindAdvisor::_page_bg $page
        set lx $L(left_x)
        set cx $L(center_x)

        dui add dtext $page $cx $L(header_title_y) -tags page_title -text [translate "Calculation details"] \
            -font $L(font_title) -width $L(content_w) -fill $L(text_hi) -anchor center -justify center
        dui add dtext $page $cx $L(header_subtitle_y) -tags subtitle \
            -text [translate "How the latest recommendation was computed. Read-only."] \
            -font $L(font_caption) -width $L(content_w) -fill $L(text_mut) -anchor center -justify center

        set card_h [expr {$L(bar_y0) - $L(md) - $L(sec_top)}]
        set rows_y [::plugins::GrindAdvisor::_sec_card $page sec_calcd $lx $L(sec_top) $L(content_w) $card_h "Latest calculation"]
        # v2.2.0: caption font so the per-shot trace fits below the summary
        # block without overflowing the card.
        dui add dtext $page [expr {$lx + $L(sec_pad)}] $rows_y -tags calculation_text -text "" \
            -font $L(font_caption) -width [expr {$L(content_w) - 2 * $L(sec_pad)}] -fill $L(text_body) -anchor nw -justify left

        dui add dbutton $page $lx $L(bar_y0) [expr {$lx + $L(btn_w_std)}] $L(bar_y1) \
            -tags page_done -label [translate "Back"] \
            -command [list ::plugins::GrindAdvisor::_tap $page page_done ::dui::pages::GrindAdvisor_calculation_details::page_done] \
            -label_font $L(font_button) -style ga_btn
        ::plugins::GrindAdvisor::_add_pager $page [namespace current]
    }

    # v3.17.4 (F22): the calculation reads SDB twice, so load parks the text
    # on a placeholder (never the last visit's numbers) and show reads.
    proc load { page_to_hide page_to_show args } {
        return [::plugins::GrindAdvisor::_page_load "Calculation details" $page_to_show {
            ::plugins::GrindAdvisor::_reading_placeholder $page_to_show calculation_text
        }]
    }

    proc show { page_to_hide page_to_show } {
        variable data
        if {![::plugins::GrindAdvisor::_page_is_current $page_to_show]} { return }
        # v3.6.0: summary + 5-shot trace is ~1.5 cards tall at caption
        # size and used to clip under the bottom bar; now paginated.
        set data(pages) [::plugins::GrindAdvisor::_paginate_text \
            "[::plugins::GrindAdvisor::_calculation_diagnostics_text]\n\n[::plugins::GrindAdvisor::_shot_trace_text 5]" 23 135]
        set data(page_idx) 0
        _render $page_to_show
    }

    proc _render {page} {
        variable data
        set total [llength $data(pages)]
        catch { dui item config $page calculation_text -text [lindex $data(pages) $data(page_idx)] }
        set ind [::plugins::GrindAdvisor::_page_count $data(page_idx) $total]
        catch { dui item config $page pg_ind -text $ind }
        ::plugins::GrindAdvisor::_pager_state $page $data(page_idx) $total
    }

    proc _pg {delta} {
        variable data
        set new [expr {$data(page_idx) + $delta}]
        if {$new < 0 || $new >= [llength $data(pages)]} { return }
        set data(page_idx) $new
        _render GrindAdvisor_calculation_details
    }

    # v3.17.2 (F13): Back, one level, to Advanced.
    proc page_done {} {
        ::plugins::GrindAdvisor::_back_to_advanced
    }
}

namespace eval ::dui::pages::GrindAdvisor_dose_yield {
    # v2.3.0 sub-page (under Advanced). Mode selector + the four plausibility
    # bounds (steppers since v3.17.0).
    variable data
    array set data { mode_value {} }

    proc setup {} {
        set page [namespace tail [namespace current]]
        upvar #0 ::plugins::GrindAdvisor::L L
        ::plugins::GrindAdvisor::_page_bg $page
        set lx $L(left_x); set rx $L(right_x); set cx $L(center_x)

        dui add dtext $page $cx $L(header_title_y) -tags page_title -text [translate "Dose / yield source"] \
            -font $L(font_title) -width $L(content_w) -fill $L(text_hi) -anchor center -justify center
        dui add dtext $page $cx $L(header_subtitle_y) -tags subtitle \
            -text [translate "Whether recommendations report set or measured dose and yield."] \
            -font $L(font_caption) -width $L(content_w) -fill $L(text_mut) -anchor center -justify center

        # One full-width card: mode selector row, then the 4 bounds in two
        # columns. v3.17.0 (F5): steppers, each right-aligned in its column.
        set card_h [expr {2 * $L(sec_pad) + $L(sec_title_h) + $L(md) + $L(btn_h) + $L(md) + 2 * $L(row_pitch) - $L(md)}]
        set rows_y [::plugins::GrindAdvisor::_sec_card $page sec_dy $lx $L(sec_top) $L(content_w) $card_h "Source mode"]

        set mid [expr {$rows_y + $L(btn_h) / 2}]
        # v3.6.2: the button's right edge is inset by sec_pad so it keeps
        # the card's inner padding instead of sitting flush on the card
        # border (owner-reported; same rule every other in-card button
        # already follows).
        set btn_x2 [expr {$rx - $L(sec_pad)}]
        set btn_x1 [expr {$btn_x2 - $L(btn_w_std)}]
        dui add dtext $page [expr {$lx + $L(sec_pad)}] $mid -tags mode_label -text [translate "Dose / yield mode"] \
            -font $L(font_body) -width $L(sec_label_w) -fill $L(text_body) -anchor w -justify left
        dui add dtext $page [expr {$lx + $L(sec_value_dx)}] $mid -tags mode_value -text "" \
            -font $L(font_primary) -width [expr {$btn_x1 - $L(lg) - ($lx + $L(sec_value_dx))}] \
            -fill $L(value_blue) -anchor w -justify left
        dui add dbutton $page $btn_x1 $rows_y $btn_x2 [expr {$rows_y + $L(btn_h)}] \
            -tags mode_btn -label [translate "Next"] \
            -command [list ::plugins::GrindAdvisor::_tap $page mode_btn ::dui::pages::GrindAdvisor_dose_yield::cycle_mode] \
            -label_font $L(font_button) -style ga_btn

        set steppers_top [expr {$rows_y + $L(btn_h) + $L(md)}]
        set in_x0 [expr {$lx + $L(sec_pad)}]
        set in_x1 [expr {$rx - $L(sec_pad)}]
        set dcol_w [expr {($in_x1 - $in_x0 - $L(lg)) / 2}]
        foreach {c r key label} [list \
            0 0 dose_min  "Dose min (g)" \
            1 0 ratio_min "Ratio min" \
            0 1 dose_max  "Dose max (g)" \
            1 1 ratio_max "Ratio max"] {
            set label_x [expr {$c == 0 ? $in_x0 : $in_x0 + $dcol_w + $L(lg)}]
            set step_x2 [expr {$label_x + $dcol_w}]
            set ry [expr {$steppers_top + $r * $L(row_pitch)}]
            dui add dtext $page $label_x [expr {$ry + $L(btn_h) / 2}] -tags ${key}_label \
                -text [translate $label] -font $L(font_body) \
                -width [expr {$step_x2 - $L(step_w) - $L(lg) - $label_x}] \
                -fill $L(text_body) -anchor w -justify left
            ::plugins::GrindAdvisor::_add_stepper $page $key $step_x2 $ry
        }

        set cap_y [expr {$L(sec_top) + $card_h + $L(sec_gap)}]
        dui add dtext $page $lx $cap_y -tags dy_help -width $L(content_w) \
            -font $L(font_caption) -fill $L(text_mut) -anchor nw -justify left \
            -text [translate "Fixed always uses your set dose and target yield. Actual uses the measured dose and final yield when present. Auto uses measured values only when the dose is within Dose min/max and the ratio (yield/dose) is within Ratio min/max, otherwise it falls back to the set values; a missing or zero measurement always falls back. Plausibility bounds apply to Auto only. This choice affects what the popup, reason line, and Diagnostics report; it does not change the grind recommendation itself."]

        dui add dbutton $page $lx $L(bar_y0) [expr {$lx + $L(btn_w_std)}] $L(bar_y1) \
            -tags page_done -label [translate "Back"] \
            -command [list ::plugins::GrindAdvisor::_tap $page page_done ::dui::pages::GrindAdvisor_dose_yield::page_done] \
            -label_font $L(font_button) -style ga_btn
    }

    # v3.17.4 (F22): the mode and bounds are written before the page appears
    # (the mode used to paint blank on the first visit).
    proc load { page_to_hide page_to_show args } {
        return [::plugins::GrindAdvisor::_page_load "Dose / yield source" $page_to_show {
            ::plugins::GrindAdvisor::apply_defaults
            refresh_values $page_to_show
        }]
    }

    proc show { page_to_hide page_to_show } {
        if {![::plugins::GrindAdvisor::_page_is_current $page_to_show]} { return }
        ::plugins::GrindAdvisor::apply_defaults
        refresh_values $page_to_show
    }

    proc refresh_values {page} {
        variable data
        set data(mode_value) [::plugins::GrindAdvisor::_dose_yield_mode_label $::plugins::GrindAdvisor::settings(dose_yield_mode)]
        catch { dui item config $page mode_value -text $data(mode_value) }
        foreach key {dose_min dose_max ratio_min ratio_max} {
            ::plugins::GrindAdvisor::_stepper_refresh $page $key
        }
    }

    proc cycle_mode {} {
        set values {fixed actual auto}
        set idx [lsearch -exact $values $::plugins::GrindAdvisor::settings(dose_yield_mode)]
        if {$idx < 0} { set idx 2 }
        set idx [expr {($idx + 1) % [llength $values]}]
        set ::plugins::GrindAdvisor::settings(dose_yield_mode) [lindex $values $idx]
        ::plugins::GrindAdvisor::save_settings
        refresh_values GrindAdvisor_dose_yield
    }

    # v3.17.2 (F13): Back, one level, to Advanced.
    proc page_done {} {
        ::plugins::GrindAdvisor::save_settings
        ::plugins::GrindAdvisor::_back_to_advanced
    }
}

namespace eval ::dui::pages::GrindAdvisor_recal {
    # v3.26.0: the grinder recalibration log (Advanced > Shot data >
    # Grinder recalibrated; the engine side is _recal_onedial). One entry
    # at a time: the pager walks the logged entries, oldest first, then a
    # new one. An entry is the last shot on the old dial (Earlier / Later
    # through GA's valid shots, newest first) and how far the dial's
    # numbers moved (a stepper, -20..+20 in 0.1 steps, or Not sure). Save
    # writes settings(grinder_recal) only when the entry changed; Remove
    # asks for a second tap; Back saves nothing and goes one level up, to
    # Advanced. SELECT only on SDB.
    variable shots {}       ;# {clock label grind}, newest first
    variable log {}         ;# the log in force, oldest first
    variable slot 0         ;# an index into log, or [llength $log] for a new entry
    variable draft_clock "" ;# the draft's last shot on the old dial
    variable draft_d 0.0
    variable draft_unsure 0
    variable ready 0        ;# shots read for this visit
    variable armed 0        ;# Remove's first tap landed
    variable arm_after ""
    variable msg_txt ""     ;# what the last Save / Remove did, until the next tap
    variable GA_RECAL_ARM_MS 5000

    proc setup {} {
        set page [namespace tail [namespace current]]
        upvar #0 ::plugins::GrindAdvisor::L L
        ::plugins::GrindAdvisor::_page_bg $page
        set lx $L(left_x); set rx $L(right_x); set cx $L(center_x)

        dui add dtext $page $cx $L(header_title_y) -tags page_title -text [translate "Grinder recalibrated"] \
            -font $L(font_title) -width $L(content_w) -fill $L(text_hi) -anchor center -justify center
        dui add dtext $page $cx $L(header_subtitle_y) -tags subtitle \
            -text [translate "When the numbers on the grinder move, log it here so new bags start from the right grind."] \
            -font $L(font_caption) -width $L(content_w) -fill $L(text_mut) -anchor center -justify center

        # Two equal cards side by side, two rows each.
        set col_w $L(sec_col_w)
        set c2x $L(sec_col2_x)
        set card_h [expr {2 * $L(sec_pad) + $L(sec_title_h) + $L(md) + 2 * $L(row_pitch) - $L(md)}]

        # Left: the shot (date, grind; then the bag), Earlier / Later under it.
        set rows_y [::plugins::GrindAdvisor::_sec_card $page sec_rshot $lx $L(sec_top) $col_w $card_h \
            "Last shot on the old dial"]
        set x0 [expr {$lx + $L(sec_pad)}]
        set x1 [expr {$lx + $col_w - $L(sec_pad)}]
        dui add dtext $page $x0 $rows_y -tags rshot_when -text "" -font $L(font_primary) \
            -width [expr {$x1 - $x0}] -fill $L(value_blue) -anchor nw -justify left
        dui add dtext $page $x0 [expr {$rows_y + int(round(30 * $L(scale)))}] -tags rshot_bag -text "" \
            -font $L(font_body) -width [expr {$x1 - $x0}] -fill $L(text_body) -anchor nw -justify left
        set by [expr {$rows_y + $L(row_pitch)}]
        set half_w [expr {($x1 - $x0 - $L(lg)) / 2}]
        foreach {tag label dir bx} [list \
            recal_earlier "Earlier" 1 $x0 \
            recal_later "Later" -1 [expr {$x1 - $half_w}]] {
            dui add dbutton $page $bx $by [expr {$bx + $half_w}] [expr {$by + $L(btn_h)}] \
                -tags $tag -label [translate $label] \
                -command [list ::plugins::GrindAdvisor::_tap $page $tag [list ::dui::pages::GrindAdvisor_recal::move_shot $dir]] \
                -label_font $L(font_button) -style ga_btn
        }

        # Right: the jump (a stepper), then the Not sure row (the History
        # display options toggle: label, glyph, one invisible row button).
        set rows_y [::plugins::GrindAdvisor::_sec_card $page sec_rmove $c2x $L(sec_top) $col_w $card_h \
            "Dial moved by"]
        set x0 [expr {$c2x + $L(sec_pad)}]
        set x1 [expr {$c2x + $col_w - $L(sec_pad)}]
        dui add dtext $page $x0 [expr {$rows_y + $L(btn_h) / 2}] -tags recal_d_label \
            -text [translate "New minus old reading"] -font $L(font_body) \
            -width [expr {$x1 - $L(step_w) - $L(lg) - $x0}] -fill $L(text_body) -anchor w -justify left
        ::plugins::GrindAdvisor::_add_stepper $page recal_d $x1 $rows_y \
            [list ::dui::pages::GrindAdvisor_recal::step_d] [_d_text]
        set ry [expr {$rows_y + $L(row_pitch)}]
        set mid [expr {$ry + $L(btn_h) / 2}]
        set tog_font $L(font_body)
        if {[::plugins::GrindAdvisor::_toggle_icons]} { set tog_font $L(font_icon) }
        dui add dtext $page $x0 $mid -tags recal_unsure_label -text [translate "Not sure"] \
            -font $L(font_body) -width [expr {$x1 - $L(tog_w) - $L(lg) - $x0}] \
            -fill $L(text_body) -anchor w -justify left
        dui add dtext $page $x1 $mid -tags recal_unsure_tog \
            -text [::plugins::GrindAdvisor::_toggle_face 0] \
            -font $tog_font -fill $L(text_mut) -anchor e -justify right
        dui add dbutton $page $x0 $ry $x1 [expr {$ry + $L(btn_h)}] \
            -tags recal_unsure_row \
            -command ::dui::pages::GrindAdvisor_recal::toggle_unsure

        # Under the cards: what the entry means (two caption lines at most),
        # then what Save / Remove did or what is pending.
        set cap_y [expr {$L(sec_top) + $card_h + $L(sec_gap)}]
        dui add dtext $page $lx $cap_y -tags recal_help -text "" -width $L(content_w) \
            -font $L(font_caption) -fill $L(text_mut) -anchor nw -justify left
        dui add dtext $page $lx [expr {$cap_y + int(round(40 * $L(scale))) + $L(md)}] -tags recal_note \
            -text "" -width $L(content_w) -font $L(font_body) -fill $L(text_body) -anchor nw -justify left

        # Bottom bar: Back, Save, Remove from the left; the entry pager right.
        dui add dbutton $page $lx $L(bar_y0) [expr {$lx + $L(btn_w_std)}] $L(bar_y1) \
            -tags page_done -label [translate "Back"] \
            -command [list ::plugins::GrindAdvisor::_tap $page page_done ::dui::pages::GrindAdvisor_recal::page_done] \
            -label_font $L(font_button) -style ga_btn
        set x [expr {$lx + $L(btn_w_std) + $L(sm)}]
        dui add dbutton $page $x $L(bar_y0) [expr {$x + $L(btn_w_std)}] $L(bar_y1) \
            -tags recal_save -label [translate "Save"] \
            -command [list ::plugins::GrindAdvisor::_tap $page recal_save ::dui::pages::GrindAdvisor_recal::save] \
            -label_font $L(font_button) -style ga_btn_primary
        set x [expr {$x + $L(btn_w_std) + $L(sm)}]
        dui add dbutton $page $x $L(bar_y0) [expr {$x + $L(btn_w_std)}] $L(bar_y1) \
            -tags recal_remove -label [translate "Remove"] \
            -command [list ::plugins::GrindAdvisor::_tap $page recal_remove ::dui::pages::GrindAdvisor_recal::remove] \
            -label_font $L(font_button) -style ga_btn
        ::plugins::GrindAdvisor::_add_pager $page [namespace current]
    }

    # Before the page appears: last visit's entry gone, the placeholder up,
    # every action greyed until show has read the shots.
    proc load { page_to_hide page_to_show args } {
        return [::plugins::GrindAdvisor::_page_load "Grinder recalibrated" $page_to_show {
            _reset $page_to_show
        }]
    }

    proc show { page_to_hide page_to_show } {
        if {![::plugins::GrindAdvisor::_page_is_current $page_to_show]} { return }
        _read
        _paint $page_to_show
    }

    # Leaving the page (dui runs this after idle, the page already hidden):
    # an armed Remove never survives a page switch.
    proc hide { page_to_hide page_to_show } {
        _disarm
    }

    proc _reset {page} {
        variable ready
        variable msg_txt
        _disarm
        set ready 0
        set msg_txt ""
        ::plugins::GrindAdvisor::_reading_placeholder $page rshot_when
        foreach tag {rshot_bag recal_help recal_note} {
            catch { dui item config $page $tag -text "" }
        }
        _states $page
    }

    # GA's valid shots (the 600 newest, as Bag stats and the estimate read
    # them) and the log in force for them.
    proc _read {} {
        variable shots
        variable log
        variable slot
        variable ready
        set shots {}
        set rows {}
        if {[catch {
            lassign [::plugins::GrindAdvisor::locate_shot_source] db table fields
            if {$db ne "" && $table ne ""} {
                set rows [::plugins::GrindAdvisor::_filter_valid_rows \
                    [::plugins::GrindAdvisor::_fetch_recent $db $table $fields 600] $fields]
            }
        } err]} {
            catch { msg -ERROR "GrindAdvisor: Grinder recalibrated could not read the shots: $err" }
        }
        foreach r $rows {
            set ts [::plugins::GrindAdvisor::_dget $r timestamp]
            if {![string is integer -strict $ts]} { continue }
            lappend shots [list $ts [::plugins::GrindAdvisor::_bag_label $r] \
                [::plugins::GrindAdvisor::_dget $r grind]]
        }
        set log [::plugins::GrindAdvisor::_recal_log $rows]
        # The newest logged entry, or a new one when nothing is logged.
        set slot [llength $log]
        if {$slot > 0} { incr slot -1 }
        set ready 1
        _load_slot
    }

    # The draft from the slot: a logged entry as stored; a new one at the
    # newest shot, no jump yet.
    proc _load_slot {} {
        variable shots
        variable log
        variable slot
        variable draft_clock
        variable draft_d
        variable draft_unsure
        set draft_d 0.0
        set draft_unsure 0
        if {$slot < [llength $log]} {
            lassign [lindex $log $slot] draft_clock d
            if {$d eq "?"} {
                set draft_unsure 1
            } else {
                set draft_d $d
            }
        } else {
            set draft_clock ""
            if {[llength $shots] > 0} { set draft_clock [lindex $shots 0 0] }
        }
    }

    # {index exact}: the shot at the draft's clock, or the newest shot
    # older than it (exact 0: a logged shot deleted since, or older than
    # the 600 read; the oldest shot when none is older). {"" 0} with no
    # shots.
    proc _index_of {clock} {
        variable shots
        set n [llength $shots]
        if {$n == 0 || $clock eq ""} { return [list "" 0] }
        for {set i 0} {$i < $n} {incr i} {
            set ts [lindex $shots $i 0]
            if {$ts == $clock} { return [list $i 1] }
            if {$ts < $clock} { return [list $i 0] }
        }
        return [list [expr {$n - 1}] 0]
    }

    proc _d_text {} {
        variable draft_d
        variable draft_unsure
        if {$draft_unsure} { return "?" }
        if {$draft_d == 0} { return "0.0" }
        return [format %+.1f $draft_d]
    }

    # The entry as the log stores it.
    proc _entry {} {
        variable draft_clock
        variable draft_d
        variable draft_unsure
        if {$draft_unsure} { return [list $draft_clock ?] }
        return [list $draft_clock [format %.1f $draft_d]]
    }

    # {can_save why}: Save only for a real change that the log can hold.
    proc _save_state {} {
        variable ready
        variable shots
        variable log
        variable slot
        variable draft_clock
        variable draft_d
        variable draft_unsure
        if {!$ready || [llength $shots] == 0 || $draft_clock eq ""} { return [list 0 ""] }
        set i 0
        foreach e $log {
            if {$i != $slot && [lindex $e 0] == $draft_clock} {
                return [list 0 [translate "Another entry already uses this shot."]]
            }
            incr i
        }
        if {!$draft_unsure && $draft_d == 0} {
            if {$slot < [llength $log]} {
                return [list 0 [translate "A jump of 0.0 changes nothing: use Remove instead."]]
            }
            return [list 0 ""]
        }
        if {$slot < [llength $log] && [_entry] eq [lindex $log $slot]} { return [list 0 ""] }
        return [list 1 [translate "Not saved yet."]]
    }

    # What the entry means, in the owner's numbers.
    proc _help_text {} {
        variable draft_d
        variable draft_unsure
        variable draft_clock
        variable shots
        if {$draft_unsure} {
            return [translate "Not sure: for new-bag starts, Grind Advisor measures the jump from a bag pulled on both dials, or leaves the older bags out. A bag pulled on both dials goes by its newer shots only."]
        }
        if {$draft_d == 0} {
            return [translate "Set how far the numbers moved: the new reading minus the old one for the same grind. New-bag starts and bags pulled on both dials use this; your shot history is not changed."]
        }
        set g 3.0
        lassign [_index_of $draft_clock] idx exact
        if {$exact} {
            set v [::plugins::GrindAdvisor::_to_float [lindex $shots $idx 2]]
            if {$v ne ""} { set g $v }
        }
        set g_new [expr {round(($g + $draft_d) * 10) / 10.0}]
        return "[_d_text]: a shot at [::plugins::GrindAdvisor::_grind_fmt $g] on the old dial counts as [::plugins::GrindAdvisor::_grind_fmt $g_new] on today's dial. [translate {New-bag starts and bags pulled on both dials use this; your shot history is not changed.}]"
    }

    # A virtual width (2560 basis) in physical pixels, for _fit_text.
    proc _px_w {v} {
        set sw 1340
        if {[llength [info commands ::dui::cget]]} {
            set w [::dui::cget screen_size_width]
            if {[string is double -strict $w] && $w > 1} { set sw $w }
        }
        return [expr {int($v * $sw / 2560.0)}]
    }

    # Every text and state from the draft (show, each tap, Save, Remove).
    proc _paint {{page GrindAdvisor_recal}} {
        upvar #0 ::plugins::GrindAdvisor::L L
        variable shots
        variable log
        variable slot
        variable draft_clock
        variable draft_unsure
        variable ready
        variable msg_txt
        if {!$ready} { return }
        set sep [::plugins::GrindAdvisor::_sep]
        set when ""
        set bag ""
        if {[llength $shots] == 0} {
            set when [translate "No espresso shots yet"]
        } else {
            lassign [_index_of $draft_clock] idx exact
            if {$exact} {
                lassign [lindex $shots $idx] ts label g
                set when "[::plugins::GrindAdvisor::_fmt_when $ts]${sep}grind [::plugins::GrindAdvisor::_grind_fmt [::plugins::GrindAdvisor::_to_float $g]]"
                if {$idx == 0} { append when "${sep}newest shot" }
                set inner [expr {$L(sec_col_w) - 2 * $L(sec_pad)}]
                set px [expr {int(round(19 * $L(font_scale)))}]
                set bag [::plugins::GrindAdvisor::_fit_text $label $px [_px_w $inner]]
            } else {
                set when "[::plugins::GrindAdvisor::_fmt_when $draft_clock]${sep}[translate {not among the recent shots}]"
            }
        }
        catch { dui item config $page rshot_when -text $when }
        catch { dui item config $page rshot_bag -text $bag }
        catch { dui item config $page ga_recal_d_value -text [_d_text] }
        set tog_fill $L(text_mut)
        if {$draft_unsure} { set tog_fill $L(value_blue) }
        catch { dui item config $page recal_unsure_tog \
            -text [::plugins::GrindAdvisor::_toggle_face $draft_unsure] -fill $tog_fill }
        set n [llength $log]
        if {$slot < $n} {
            set ind "[expr {$slot + 1}] of $n logged"
        } else {
            set ind [translate "New entry"]
        }
        catch { dui item config $page pg_ind -text $ind }
        catch { dui item config $page recal_help -text [_help_text] }
        set note $msg_txt
        if {$note eq ""} { set note [lindex [_save_state] 1] }
        catch { dui item config $page recal_note -text $note }
        _states $page
    }

    # Which buttons can act. -initial 1 (F22): the state is also the one
    # the next load paints first. None of these items is ever hidden.
    proc _states {page} {
        variable ready
        variable shots
        variable log
        variable slot
        variable draft_clock
        variable draft_d
        variable draft_unsure
        set n [llength $shots]
        lassign [_index_of $draft_clock] idx exact
        set earlier 0
        set later 0
        if {$ready && $idx ne ""} {
            set earlier [expr {$idx < $n - 1 || !$exact}]
            set later [expr {$idx > 0 || (!$exact && [lindex $shots 0 0] > $draft_clock)}]
        }
        catch { dui item enable_or_disable $earlier $page recal_earlier* -initial 1 }
        catch { dui item enable_or_disable $later $page recal_later* -initial 1 }
        set live [expr {$ready && !$draft_unsure}]
        catch { dui item enable_or_disable [expr {$live && $draft_d > -20}] $page ga_recal_d_dec* -initial 1 }
        catch { dui item enable_or_disable [expr {$live && $draft_d < 20}] $page ga_recal_d_inc* -initial 1 }
        catch { dui item enable_or_disable $ready $page recal_unsure_row* -initial 1 }
        catch { dui item enable_or_disable [lindex [_save_state] 0] $page recal_save* -initial 1 }
        catch { dui item enable_or_disable [expr {$ready && $slot < [llength $log]}] $page recal_remove* -initial 1 }
        if {$ready} {
            ::plugins::GrindAdvisor::_pager_initial $page $slot [expr {[llength $log] + 1}]
        } else {
            ::plugins::GrindAdvisor::_pager_initial $page 0 1
        }
    }

    # Every action but Remove's second tap first drops an armed Remove and
    # the last Save / Remove message.
    proc _touch {} {
        variable msg_txt
        _disarm
        set msg_txt ""
    }

    # Earlier (dir 1, older) / Later (dir -1). Quick taps speed up as the
    # steppers do (GA _accel_mult).
    proc move_shot {dir} {
        variable shots
        variable draft_clock
        variable ready
        _touch
        if {!$ready || [llength $shots] == 0} { return }
        set k [::plugins::GrindAdvisor::_accel_mult recal_shot $dir]
        lassign [_index_of $draft_clock] idx exact
        if {$exact} {
            set i [expr {$idx + $dir * $k}]
        } elseif {$dir > 0} {
            set i [expr {$idx + $k - 1}]
        } else {
            set i [expr {$idx - $k}]
        }
        if {$i < 0} { set i 0 }
        if {$i > [llength $shots] - 1} { set i [expr {[llength $shots] - 1}] }
        set draft_clock [lindex $shots $i 0]
        _paint
    }

    proc step_d {dir} {
        variable draft_d
        variable draft_unsure
        variable ready
        _touch
        if {!$ready || $draft_unsure} { return }
        set v [expr {$draft_d + $dir * 0.1 * [::plugins::GrindAdvisor::_accel_mult recal_d $dir]}]
        set v [::plugins::GrindAdvisor::_num_round [::plugins::GrindAdvisor::_clamp $v -20.0 20.0] 1]
        if {$v == 0} { set v 0.0 }
        set draft_d [format %.1f $v]
        _paint
    }

    proc toggle_unsure {} {
        variable draft_unsure
        variable ready
        _touch
        if {!$ready} { return }
        set draft_unsure [expr {!$draft_unsure}]
        _paint
    }

    # The pager: the logged entries oldest first, then a new one.
    proc _pg {delta} {
        variable slot
        variable log
        variable ready
        _touch
        if {!$ready} { return }
        set s [expr {$slot + $delta}]
        if {$s < 0 || $s > [llength $log]} { return }
        set slot $s
        _load_slot
        _paint
    }

    # The log after a change: written and saved, re-read, the slot on the
    # entry at `clock` (a new entry when none is).
    proc _store {new clock} {
        variable log
        variable slot
        set ::plugins::GrindAdvisor::settings(grinder_recal) [lsort -integer -index 0 $new]
        ::plugins::GrindAdvisor::save_settings
        # v3.38.0: a bag's own answer depends on the log now.
        ::plugins::GrindAdvisor::invalidate_bag_rec_cache
        set log [::plugins::GrindAdvisor::_recal_entries]
        set slot [llength $log]
        set i 0
        foreach e $log {
            if {[lindex $e 0] == $clock} { set slot $i }
            incr i
        }
    }

    proc save {} {
        variable log
        variable slot
        variable msg_txt
        _touch
        if {![lindex [_save_state] 0]} { return }
        set e [_entry]
        set new $log
        if {$slot < [llength $log]} {
            set new [lreplace $new $slot $slot $e]
        } else {
            lappend new $e
        }
        _store $new [lindex $e 0]
        catch { msg "GrindAdvisor: grinder recalibration saved: $e (log now: $log)" }
        _load_slot
        set msg_txt [translate "Saved. New bags start on today's dial; a bag in use is read on it from its next shot."]
        _paint
    }

    # First tap arms (the label asks to confirm, for GA_RECAL_ARM_MS); the
    # second removes and saves. Anything else in between disarms.
    proc remove {} {
        variable log
        variable slot
        variable armed
        variable arm_after
        variable msg_txt
        variable ready
        variable GA_RECAL_ARM_MS
        if {!$ready || $slot >= [llength $log]} {
            _touch
            return
        }
        if {!$armed} {
            _touch
            set armed 1
            catch { dui item config GrindAdvisor_recal recal_remove -label [translate "Confirm remove"] }
            set arm_after [after $GA_RECAL_ARM_MS ::dui::pages::GrindAdvisor_recal::_arm_expired]
            set msg_txt [translate "Tap again to remove this entry. Anything else keeps it."]
            _paint
            return
        }
        _disarm
        set gone [lindex $log $slot]
        set was $slot
        _store [lreplace $log $slot $slot] ""
        if {[llength $log] > 0} { set slot [expr {min($was, [llength $log] - 1)}] }
        catch { msg "GrindAdvisor: grinder recalibration removed: $gone (log now: $log)" }
        _load_slot
        set msg_txt [translate "Removed."]
        _paint
    }

    proc _arm_expired {} {
        variable arm_after
        variable msg_txt
        set arm_after ""
        _disarm
        set msg_txt ""
        if {[::plugins::GrindAdvisor::_page_is_current GrindAdvisor_recal]} { _paint }
    }

    # Configs only: safe while the page is hidden.
    proc _disarm {} {
        variable armed
        variable arm_after
        if {$arm_after ne ""} {
            after cancel $arm_after
            set arm_after ""
        }
        if {$armed} {
            set armed 0
            catch { dui item config GrindAdvisor_recal recal_remove -label [translate "Remove"] }
        }
    }

    # Back, one level, to Advanced. Nothing is saved here: Save and Remove
    # already did.
    proc page_done {} {
        _disarm
        ::plugins::GrindAdvisor::_back_to_advanced
    }
}

