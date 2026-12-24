#
# Bean Scanner -- a plugin for the Decent Espresso DE1app
# Copyright (C) 2026 Blastize
#
# This program is free software: you can redistribute it and/or modify it
# under the terms of the GNU General Public License as published by the Free
# Software Foundation, either version 3 of the License, or (at your option)
# any later version.
#
# This program is distributed in the hope that it will be useful, but WITHOUT
# ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or
# FITNESS FOR A PARTICULAR PURPOSE. See the GNU General Public License for
# more details. You should have received a copy of the GNU General Public
# License along with this program. If not, see <https://www.gnu.org/licenses/>.
#
# ---------------------------------------------------------------------------
#
# Bean Scanner -- implementation
#
# Pipeline:  camera preview -> JPEG capture -> base64 -> vision API (Anthropic
# or OpenAI) -> strict JSON -> review page -> DYE next-shot update on Accept.
#
# Safety: no SQL of any kind, no history/ or history_v2/ access, no direct
# ::settings writes. The single write path is
# ::plugins::DYE::shots::source_next_from, called only from the review page's
# Accept button.
#
# Network: only api.anthropic.com or api.openai.com, through the private URL
# scheme bsapi:// (see _api_socket): certificate chain checked against the
# app's allcerts.pem, SNI per connection. The app's https handler and the tls
# package defaults are never registered, changed or removed. Two requests
# exist: the scan (POST, the photos) and, since v0.14.0, Anthropic's model
# list (GET /v1/models, no user data); the key travels in a header.
#

package require http
package require tls
package require json

namespace eval ::plugins::BeanScanner {

    # ==================================================================
    #  Navigation state
    #
    #  These MUST have namespace-level defaults. _exit_settings reads
    #  _settings_return_page without a catch, so when it had no default and
    #  the plugin was entered at a sub-page (nothing had assigned it yet),
    #  Done threw "can't read _settings_return_page: no such variable" and
    #  silently did nothing -- a button that looked dead with no error on
    #  screen. Declaring them here makes that failure impossible.
    # ==================================================================

    variable _settings_return_page ""
    variable _entered_at_subpage   0

    # ==================================================================
    #  Settings helpers
    # ==================================================================

    proc apply_defaults {} {
        variable settings
        foreach {k v} {
            provider            anthropic
            model_anthropic     auto
            model_openai        gpt-4o
            api_key_anthropic   {}
            api_key_openai      {}
            max_tokens          1500
            request_timeout_ms  90000
            camera_pref         front
            preview_size        640x480
            capture_size        1600x1200
            capture_retries     24
            capture_poll_ms     250
            preview_poll_ms     150
            max_image_bytes     4000000
            import_dir          /sdcard/DCIM/Camera
            max_photos          6
            screen_flash_ms     600
            apply_bean_brand    1
            apply_bean_type     1
            apply_roast_date    1
            apply_roast_level   1
            apply_bean_notes    1
            overwrite_existing  1
        } {
            if {![info exists settings($k)] || $settings($k) eq ""} {
                # Empty string is a legitimate value for the API keys.
                if {$k in {api_key_anthropic api_key_openai}} {
                    if {![info exists settings($k)]} { set settings($k) $v }
                } else {
                    set settings($k) $v
                }
            }
        }
        # v0.5.0: UI theme. "" (follow the skin) is a legitimate value,
        # so it lives outside the empty-resets loop above.
        if {![info exists settings(theme)] || $settings(theme) ni {{} light dark}} {
            set settings(theme) {}
        }
        # v0.8.0: flash_mode (off/on/auto) replaces the v0.6-0.7 boolean
        # flash_enabled; an enabled flash migrates to "on".
        if {![info exists settings(flash_mode)] || $settings(flash_mode) ni {off on auto}} {
            set settings(flash_mode) off
            if {[info exists settings(flash_enabled)] \
                    && [string is true -strict $settings(flash_enabled)]} {
                set settings(flash_mode) on
            }
        }
        unset -nocomplain settings(flash_enabled)
        # v0.10.0: exposure metering. "screen" = the camera judges
        # brightness on the part of the frame the screen shows; "camera" =
        # the camera's factory metering, untouched (the v0.9.12 state).
        if {![info exists settings(metering)] || $settings(metering) ni {screen camera}} {
            set settings(metering) screen
        }
        # v0.8.3: the shipped capture_size default rose to 1600x1200 for
        # label detail; an install still sitting on the old 1280x960
        # default is lifted once. Any other explicit choice is kept.
        if {$settings(capture_size) eq "1280x960"} {
            set settings(capture_size) 1600x1200
        }
        # v0.12.0: the shipped Anthropic model moved to Claude Opus 5.5.
        # Before this version the model could not be chosen on the
        # tablet, so a saved claude-opus-5 is the old default, not a
        # choice: lift it once. Any other value is kept.
        if {$settings(model_anthropic) eq "claude-opus-5"} {
            set settings(model_anthropic) claude-opus-5-5
        }
        # v0.14.0: a new install starts on "auto" (the newest Opus in the
        # list fetched from Anthropic). A model that is already saved,
        # claude-opus-5-5 included, is a choice and is kept as it is.
    }

    # v0.12.0: the models the settings page's Change button cycles through,
    # per provider. A saved model that is not in the list is shown as is
    # and the next tap starts the list. v0.14.0: Anthropic's list is "auto"
    # (the newest Opus) and then the models fetched from Anthropic
    # (models_refresh); the three built-in ids only while nothing has been
    # fetched yet.
    proc model_choices {provider} {
        if {$provider eq "openai"} { return {gpt-4o} }
        set ids [list auto]
        foreach e [_models_cached] { lappend ids [lindex $e 0] }
        if {[llength $ids] == 1} {
            lappend ids claude-opus-5-5 claude-sonnet-5-5 claude-haiku-4-5-20251001
        }
        return $ids
    }

    # A readable name for the Model row (short, so it fits one line beside
    # Change; the Provider row already says Anthropic); unknown ids as is.
    # v0.14.0: a fetched model shows the API's display name without "Claude".
    proc model_label {id} {
        # "Latest Opus": "Newest Opus" is a few pixels too wide for the row and
        # wrapped onto a second line on the tablet.
        if {$id eq "auto"} { return "Latest Opus" }
        foreach e [_models_cached] {
            if {[lindex $e 0] eq $id} { return [_model_short_name [lindex $e 1] $id] }
        }
        switch -- $id {
            claude-opus-5-5           { return "Opus 5.5" }
            claude-sonnet-5-5         { return "Sonnet 5.5" }
            claude-haiku-4-5-20251001 { return "Haiku 4.5" }
            gpt-4o                    { return "GPT-4o" }
        }
        return $id
    }

    # ------------------------------------------------------------------
    #  Anthropic model list (v0.14.0)
    #
    #  GET /v1/models (platform.claude.com/docs/en/api/models/list, read
    #  2026-12-23): {data:[{id, display_name, created_at, lifecycle, line,
    #  capabilities:{image_input:{supported}}, ...}], has_more, ...}, the
    #  most recently released model first. The list is cached in the
    #  plugin's settings so the tablet works offline, and nothing here
    #  blocks: a failed or slow fetch leaves the cached list in place.
    # ------------------------------------------------------------------

    # One level of a parsed JSON object, "" when the key is missing or the
    # value above it is not an object (JSON null arrives as the word null).
    proc _jget {d args} {
        foreach k $args {
            if {[catch { dict exists $d $k } ok] || !$ok} { return "" }
            set d [dict get $d $k]
        }
        return $d
    }

    # The model line. The API's own field wins (its docs say not to infer
    # the line from the id, and null means the model has no line); the id
    # is read only when a reply has no such field at all.
    proc _model_line {id line} {
        if {$line eq "null"} { return "" }
        if {$line ne ""} { return $line }
        if {[regexp {^claude-([a-z]+)-[0-9]} $id -> word]} { return $word }
        return ""
    }

    # {major minor} from an id such as claude-opus-5-10 or
    # claude-haiku-4-5-20251001; a trailing date is not a minor version.
    proc _model_version {id} {
        set major 0
        set minor 0
        if {[regexp {^claude-[a-z]+-([0-9]+)(?:-([0-9]+))?} $id -> a b]} {
            scan $a %d major
            if {$b ne "" && [string length $b] < 4} { scan $b %d minor }
        }
        return [list $major $minor]
    }

    # created_at ("2026-09-21T00:00:00Z") as 14 sortable digits, "" when it
    # is missing, unreadable or the epoch placeholder the API documents for
    # an unknown release date.
    proc _model_stamp {created} {
        if {![regexp {^([0-9]{4})-([0-9]{2})-([0-9]{2})[Tt ]([0-9]{2}):([0-9]{2}):([0-9]{2})} \
                $created -> y mo d h mi s]} { return "" }
        if {$y < "2000"} { return "" }
        return "$y$mo$d$h$mi$s"
    }

    # Newest first. By release date, then by the version in the id; when
    # any entry has no usable date the version alone decides, so a model
    # with an unknown date is not ranked as the oldest.
    proc _models_sort {entries} {
        set dated 1
        foreach e $entries {
            if {[_model_stamp [lindex $e 2]] eq ""} { set dated 0 }
        }
        set keyed [list]
        foreach e $entries {
            lassign [_model_version [lindex $e 0]] major minor
            set ver [format %05d%05d $major $minor]
            if {$dated} {
                lappend keyed [list "[_model_stamp [lindex $e 2]]$ver" $e]
            } else {
                lappend keyed [list $ver $e]
            }
        }
        set out [list]
        foreach k [lsort -decreasing -index 0 $keyed] { lappend out [lindex $k 1] }
        return $out
    }

    # The API's display name for the Model row: no "Claude " prefix, cut to
    # what fits beside the Change button (11 characters; "Sonnet 5.6" takes
    # 137 of the 164 px on the tablet); the id when there is no name.
    proc _model_short_name {name id} {
        set name [string trim [regsub -all {\s+} $name " "]]
        regsub {^Claude } $name "" name
        if {$name eq ""} { return $id }
        if {[string length $name] > 11} { return "[string range $name 0 8]..." }
        return $name
    }

    # A models-list reply -> the entries worth offering, each
    # {id display_name created_at line}: Claude models that are active, take
    # image input and belong to a current line, the newest two of each line.
    # A missing lifecycle or capabilities field counts as usable, so a reply
    # in an older shape still works. Raises an error on anything that is not
    # a models list.
    proc _models_from_json {raw} {
        set d [::json::json2dict $raw]
        if {[catch { dict exists $d data } ok] || !$ok} { error "no data list in the reply" }
        set by_line [dict create]
        foreach m [dict get $d data] {
            set id [_jget $m id]
            if {![regexp {^claude-[a-z0-9.-]{1,70}$} $id]} { continue }
            set life [_jget $m lifecycle]
            if {$life ne "" && $life ne "active"} { continue }
            set img [_jget $m capabilities image_input supported]
            if {$img ne "" && ![string is true -strict $img]} { continue }
            set line [_model_line $id [_jget $m line]]
            if {$line ni {opus sonnet haiku fable}} { continue }
            set name [string range [_jget $m display_name] 0 39]
            if {![regexp {^[A-Za-z0-9 ._()+-]*$} $name]} { set name "" }
            dict lappend by_line $line [list $id $name [_jget $m created_at] $line]
        }
        set out [list]
        foreach line {opus sonnet haiku fable} {
            if {![dict exists $by_line $line]} { continue }
            lappend out {*}[lrange [_models_sort [dict get $by_line $line]] 0 1]
        }
        return $out
    }

    # The cached list, {} when nothing usable is stored.
    proc _models_cached {} {
        variable settings
        if {![info exists settings(models_anthropic)]} { return {} }
        set v $settings(models_anthropic)
        if {[catch { llength $v } n] || $n == 0} { return {} }
        set out [list]
        foreach e $v {
            if {[catch { llength $e } m] || $m != 4} { continue }
            if {![regexp {^claude-[a-z0-9.-]{1,70}$} [lindex $e 0]]} { continue }
            lappend out $e
        }
        return $out
    }

    # What "auto" sends: the newest Opus in the cached list, and
    # claude-opus-5-5 while there is no list.
    proc _newest_opus {} {
        set opus [list]
        foreach e [_models_cached] {
            if {[lindex $e 3] eq "opus"} { lappend opus $e }
        }
        if {![llength $opus]} { return claude-opus-5-5 }
        return [lindex [_models_sort $opus] 0 0]
    }

    # Asks Anthropic for its model list unless the cached one is younger
    # than max_age seconds. Same host, headers and bsapi:// socket as the
    # scan request; the key travels in the x-api-key header only. Returns 1
    # when a request went out. Called from page loads, never from preload.
    proc models_refresh {{max_age 86400}} {
        variable models_fetch
        if {[_setting provider anthropic] ne "anthropic"} { return 0 }
        if {$models_fetch(busy)} { return 0 }
        set now [clock seconds]
        set at [_setting_int models_anthropic_at 0]
        if {[llength [_models_cached]] && $at <= $now && $now - $at < $max_age} { return 0 }
        # One attempt a minute at most, also when it keeps failing.
        if {$models_fetch(tried) <= $now && $now - $models_fetch(tried) < 60} { return 0 }
        set key [api_key]
        if {$key eq ""} { return 0 }
        # Never fall back to an unchecked connection.
        set ca [_ca_file]
        if {$ca eq "" || ![file readable $ca]} { return 0 }
        set models_fetch(tried) $now
        # Idempotent; touches only urlTypes(bsapi).
        ::http::register bsapi 443 ::plugins::BeanScanner::_api_socket
        if {[catch {
            ::http::geturl "bsapi://api.anthropic.com/v1/models?limit=100" \
                -headers [list x-api-key $key anthropic-version "2023-06-01"] \
                -binary 1 \
                -timeout 20000 \
                -command ::plugins::BeanScanner::_on_models_done
        } err]} {
            set models_fetch(status) "failed ([_short $err 120])"
            catch { msg "BeanScanner: model list not refreshed: $models_fetch(status)" }
            return 0
        }
        set models_fetch(busy) 1
        return 1
    }

    proc _on_models_done {token} {
        variable settings
        variable models_fetch
        set models_fetch(busy) 0
        set status ""
        set code 0
        set data ""
        set herr ""
        # Everything is read before cleanup, and decoded, as in _on_http_done.
        catch { set status [::http::status $token] }
        catch { set code   [::http::ncode $token] }
        catch { set data   [::http::data $token] }
        set data [encoding convertfrom utf-8 $data]
        catch { set herr   [lindex [::http::error $token] 0] }
        if {[llength [info commands ::http::registerError]] && [info exists ${token}(sock)]} {
            ::http::registerError [set ${token}(sock)] {}
        }
        catch { ::http::cleanup $token }
        if {$status ne "ok" || $code != 200} {
            set models_fetch(status) "failed (status=$status code=$code)"
            if {$herr ne ""} { set models_fetch(status) "failed ([_short $herr 120])" }
            catch { msg "BeanScanner: model list not refreshed: $models_fetch(status)" }
            return
        }
        if {[catch { set kept [_models_from_json $data] } err]} {
            set models_fetch(status) "failed (unreadable reply)"
            catch { msg "BeanScanner: model list not refreshed: unreadable reply: [_short $err 120]" }
            return
        }
        if {![llength $kept]} {
            set models_fetch(status) "failed (no usable model in the reply)"
            catch { msg "BeanScanner: model list not refreshed: $models_fetch(status)" }
            return
        }
        set settings(models_anthropic) $kept
        set settings(models_anthropic_at) [clock seconds]
        set models_fetch(status) "ok"
        save_settings
        catch { msg "BeanScanner: model list refreshed: [llength $kept] models, newest Opus [_newest_opus]" }
        if {[_page_is_current BeanScanner_settings]} {
            ::dui::pages::BeanScanner_settings::refresh BeanScanner_settings
        }
    }

    proc _setting {key default} {
        variable settings
        if {[info exists settings($key)] && $settings($key) ne ""} {
            return $settings($key)
        }
        return $default
    }

    proc _setting_int {key default} {
        set v [_setting $key $default]
        if {![string is integer -strict $v]} { return $default }
        return $v
    }

    proc _is_true {key} {
        variable settings
        if {![info exists settings($key)]} { return 0 }
        return [string is true -strict $settings($key)]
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

    # v0.12.3 (de1app PR #374 review, point 4): the key file is user data, so
    # it is read from this plugin's data folder -- the folder the core keeps
    # its settings.tdb in (old core plugins.tcl:9-10 under homedir, upstream
    # plugins.tcl:12-13 under data_directory) -- resolved from the data
    # root, not from [info script]. On Android today both give the same
    # folder (the plugin's own), so an existing key file is still found.
    # Read-only: never creates the folder.
    proc _data_dir {} {
        if {[llength [info commands ::plugin_settings_file]]} {
            return [file dirname [::plugin_settings_file BeanScanner]]
        }
        return [file join [_data_root] plugins BeanScanner]
    }

    proc _key_file {provider} {
        return [file join [_data_dir] "api_key_$provider.txt"]
    }

    # The key file's contents for one provider, "" when there is none. Only
    # the path is ever logged, never the contents. v0.13.4: only a readable
    # plain file is opened, and the channel is closed on a failed read; this
    # runs on every Settings, Diagnostics and _redact. v0.13.5: read as UTF-8
    # TEXT again (0.13.4's raw-byte read kept a Notepad BOM or a no-break
    # space inside the key, so authentication failed).
    proc _file_key {provider} {
        set f [_key_file $provider]
        if {![file isfile $f] || ![file readable $f]} { return "" }
        if {[catch { set k [_trim_key [_read_utf8 $f]] } err]} {
            catch { msg "BeanScanner: ERROR reading $f: $err" }
            return ""
        }
        return $k
    }

    proc _read_utf8 {path} {
        set fd [open $path r]
        if {[catch {
            fconfigure $fd -encoding utf-8
            set data [read $fd]
        } err opts]} {
            catch {close $fd}
            return -options $opts $err
        }
        close $fd
        return $data
    }

    # Trims the 30 characters of Tcl 8.6's default string-trim set (TIP 318;
    # this list was read off Tcl 8.6.18, the tablet's 8.6.10 was not checked
    # separately): space, tab, newline, vertical tab, form feed, carriage
    # return, NUL, NEL, NBSP, U+1680, U+180E, U+2000-U+200B, U+2028/2029,
    # U+202F, U+205F, U+2060, U+3000 and the BOM. Spelled out so the list is
    # pinned and tested. v0.13.6: 0.13.5 trimmed only 11 of them, so e.g. a
    # trailing narrow no-break space (U+202F) from a web page stayed in the key.
    proc _trim_key {s} {
        set chars " \t\n\r\v\f"
        foreach cp {0x00 0x85 0xA0 0x1680 0x180E 0x2000 0x2001 0x2002 0x2003 0x2004
                    0x2005 0x2006 0x2007 0x2008 0x2009 0x200A 0x200B 0x2028 0x2029
                    0x202F 0x205F 0x2060 0x3000 0xFEFF} {
            append chars [format %c $cp]
        }
        return [string trim $s $chars]
    }

    # API key: the settings entry wins; otherwise a plain text file in the
    # data folder (api_key_anthropic.txt / api_key_openai.txt) so a long key
    # can be pushed to the tablet instead of typed on the Android keyboard.
    proc api_key {} {
        set provider [_setting provider anthropic]
        set k [string trim [_setting api_key_$provider ""]]
        if {$k ne ""} { return $k }
        return [_file_key $provider]
    }

    # settings | file | file_empty (the file exists but holds no key or
    # cannot be read: v0.13.2, it used to read as "file") | missing.
    proc api_key_source {} {
        set provider [_setting provider anthropic]
        if {[string trim [_setting api_key_$provider ""]] ne ""} { return "settings" }
        if {[file exists [_key_file $provider]]} {
            if {[_file_key $provider] ne ""} { return "file" }
            return "file_empty"
        }
        return "missing"
    }

    # v0.12.3: the plugin's status and error texts (set_stage, set_error),
    # the stored API reply, the http error text, every _short excerpt and
    # the Diagnostics page pass through here. Any configured key (typed or
    # in a file, either provider) becomes <key>; anything shaped like an
    # API key becomes sk-<redacted>: "sk-" and 12+ key characters, anywhere
    # (v0.13.2: no word boundary, so "%3Ask-..." or "Xsk-..." is caught too;
    # 12+ keeps words like "task-1234" or "risk-free" intact). That covers
    # the masked fragment OpenAI echoes in a 401. Anthropic and OpenAI keys
    # all start with "sk-". v0.13.5: back to this broad pattern after
    # 0.13.4's narrower one missed real keys (their base64url bodies mix
    # '-' and '_'). It may also blank a hyphenated word such as a roaster
    # "Whisk-and-Kettle-Roasters" -> "Whisk-<redacted>"; that is the
    # accepted trade-off -- never narrow it at the cost of missing a key.
    proc _redact {s} {
        set map {}
        foreach p {anthropic openai} {
            foreach k [list [string trim [_setting api_key_$p ""]] [_file_key $p]] {
                if {[string length $k] >= 8} { lappend map $k "<key>" }
            }
        }
        if {[llength $map]} { set s [string map $map $s] }
        regsub -all {sk-[A-Za-z0-9_*.-]{12,}} $s {sk-<redacted>} s
        return $s
    }

    # The saved choice for the current provider; for Anthropic it can be
    # "auto" (v0.14.0).
    proc model_choice {} {
        set provider [_setting provider anthropic]
        if {$provider eq "openai"} { return [_setting model_openai gpt-4o] }
        return [_setting model_anthropic auto]
    }

    # The model id that is sent: the choice, with "auto" resolved.
    proc model_id {} {
        set choice [model_choice]
        if {$choice eq "auto" && [_setting provider anthropic] ne "openai"} {
            return [_newest_opus]
        }
        return $choice
    }

    # ==================================================================
    #  Layout tokens
    #
    #  Coordinates are VIRTUAL (2560x1600 fixed constants -- the dui
    #  framework rescales them). Fonts are PHYSICAL pixels derived from the
    #  detected screen, because Tk font objects bypass the coordinate
    #  rescale. Mixing the two sources is the classic half-size-UI bug.
    #
    #  vpx converts a physical pixel count into virtual units, which is
    #  needed for the camera preview: a Tk photo image renders at its own
    #  pixel size, not at a rescaled canvas size.
    # ==================================================================

    # ------------------------------------------------------------------
    #  Theme palette (v0.5.0). Three modes via settings(theme):
    #  "" (default) = the pre-v0.5.0 behavior -- stock light look, with
    #  the active skin's palette adopted when it publishes one;
    #  "light" / "dark" = the explicit palettes, overriding adoption.
    #  The sun-moon toggle on the settings page flips light<->dark based
    #  on the EFFECTIVE darkness (page_bg luminance), so it also works
    #  when the starting point is an adopted skin palette.
    #  v0.9.14: muted text, the dark button label and the light value
    #  blue take the plugin family's shared contrast values (the same as
    #  GrindAdvisor, ShotHistoryEditor and MaintenanceTracker), so every
    #  label reaches WCAG AA at its rendered size in both palettes. The
    #  API key entry's text has its own token, entry_fg: its box
    #  (entry_bg) is never adopted from a skin, so its text is not either
    #  (a skin accent on the near-white box fell as low as 1.2:1).
    # ------------------------------------------------------------------

    # v0.11.0 (design review F21): the four status roles shared by every
    # owner plugin and Lumen, copied from GrindAdvisor 3.23.0. Text
    # colours, >= 4.5:1 on every surface they reach; never on a button
    # label. BeanScanner uses warn ("will be cleared" on the review page).
    proc _status_roles {dark} {
        if {$dark} {
            return [dict create ok "#2FD3A4" warn "#E8B34C" danger "#ff8a80" info "#8ab4ff"]
        }
        return [dict create ok "#086750" warn "#7a4b00" danger "#962219" info "#2753bb"]
    }

    # Picks a string without expr ?: (which canonicalises numeric-looking
    # text: "1.50" -> "1.5"). ShotHistoryEditor's _pick.
    proc _pick {cond a b} {
        if {$cond} { return $a }
        return $b
    }

    # F21 counts (shared, MaintenanceTracker's _plural verbatim).
    proc _plural {n one {many ""}} {
        if {$many eq ""} { set many "${one}s" }
        if {$n == 1} { return "$n $one" }
        return "$n $many"
    }

    # v0.13.0: F21 dates, copied verbatim from GrindAdvisor 3.23.0 (the
    # shared spec) for the import page's "Taken" line.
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

    proc _apply_palette {} {
        variable L
        variable settings
        set theme ""
        catch { set theme $settings(theme) }
        # v0.11.0 (F21): L(ok) L(warn) L(danger) L(info); fg_warn IS warn,
        # unless the adopted skin brings its own (below).
        dict for {role c} [_status_roles [expr {$theme eq "dark"}]] { set L($role) $c }
        # DEFAULTS: the stock light settings-page look, used on every skin.
        set L(sec_fill) "#FFFFFF"
        set L(sec_outline) "#dcdcdc"
        set L(page_bg)  "#d5d6e3"   ;# matches the stock settings-page grey
        set L(fg_title) "#2b2b2b"
        set L(fg_body)  "#2b2b2b"
        set L(fg_muted) "#595959"   ;# v0.9.14: was #666666 (3.98:1 on the page)
        set L(fg_warn)  $L(warn)    ;# v0.11.0 (F21): was #a33a00
        set L(on_card_title) "#2b2b2b"   ;# on a white section card
        set L(on_card_label) "#444444"
        set L(on_card_value) "#2753bb"   ;# v0.9.14: was #4e85f4 (3.51:1 on the white cards)
        set L(entry_bg) "#fbfaff"
        set L(entry_fg) "#2753bb"        ;# v0.9.14: key entry text, never adopted
        set L(btn_fill) "#c0c5e3"        ;# matches the stock dbutton default
        set L(btn_disabled_fill) "#dddddd"
        set L(btn_label_fill) "#2b2b2b"
        if {$theme eq "dark"} {
            set L(sec_fill) "#32353f"
            set L(sec_outline) "#464b58"
            set L(page_bg)  "#23252e"
            set L(fg_title) "#e8e9ee"
            set L(fg_body)  "#d0d3db"
            set L(fg_muted) "#9aa0ad"   ;# v0.9.14: was #8d92a0
            set L(fg_warn)  $L(warn)    ;# v0.11.0 (F21): was #ff9e6b
            set L(on_card_title) "#e8e9ee"
            set L(on_card_label) "#c2c5cf"
            set L(on_card_value) "#8ab4ff"
            set L(entry_bg) "#3a3e4a"
            set L(entry_fg) "#8ab4ff"
            set L(btn_fill) "#4a5473"
            set L(btn_disabled_fill) "#3a3e4a"
            set L(btn_label_fill) "#ffffff"   ;# v0.9.14: was #e8e9ee
        } elseif {$theme ne "light"} {
            # No explicit choice yet: follow the active skin's palette
            # when it publishes one (the pre-v0.5.0 behavior).
            _adopt_skin_palette
        }
        # v0.11.0 (F9): the press tone, GrindAdvisor 3.22.0's values -- a
        # step lighter than the dark slate (white label 5.35:1), a step
        # darker than the light periwinkle (#2b2b2b label 6.37:1). An
        # adopted skin palette gets the one matching its page.
        if {[_is_dark_color $L(page_bg)]} {
            set L(btn_press_fill) "#5f6a8c"
        } else {
            set L(btn_press_fill) "#a6acd1"
        }
        # v0.11.0 (F10): the one primary action per page, MaintenanceTracker's
        # green with a white label in both themes (5.30:1), pressed darker.
        # BeanScanner deletes nothing, so there is no danger button face.
        set L(btn_primary_fill)  "#0a7a5f"
        set L(btn_primary_label) "#ffffff"
        set L(btn_primary_press) "#075c48"
        # How long a pressed button keeps its press tone after its command
        # returns (DrinkMenu's 120 ms).
        set L(press_ms) 120
    }

    # Perceived luminance below mid-grey = dark. Guards return 0 (light)
    # on anything that is not a plain #rrggbb.
    proc _is_dark_color {c} {
        if {![regexp {^#([0-9a-fA-F]{2})([0-9a-fA-F]{2})([0-9a-fA-F]{2})$} $c -> r g b]} {
            return 0
        }
        scan $r %x r
        scan $g %x g
        scan $b %x b
        return [expr {(0.299 * $r + 0.587 * $g + 0.114 * $b) < 128}]
    }

    proc _effective_dark {} {
        variable L
        if {![info exists L(page_bg)]} { return 0 }
        return [_is_dark_color $L(page_bg)]
    }

    proc _glyph_for {name} {
        set glyph ""
        catch {
            if {[dui symbol exists $name]} { set glyph [dui symbol get $name] }
        }
        return $glyph
    }

    # Moon when the effective look is light (tap for dark), sun-bright
    # when dark; text fallback when the icon font is unavailable.
    proc _theme_button_face {} {
        variable L
        set dark [_effective_dark]
        if {[info exists L(have_icons)] && $L(have_icons)} {
            set g [_glyph_for [_pick $dark "sun-bright" "moon"]]
            if {$g ne ""} { return $g }
        }
        return [_pick $dark [translate "Light"] [translate "Dark"]]
    }

    proc toggle_theme {} {
        variable settings
        set settings(theme) [_pick [_effective_dark] "light" "dark"]
        save_settings
        _apply_palette
        _retheme_all
        catch { ::dui::pages::BeanScanner_settings::refresh BeanScanner_settings }
        catch { dui item config BeanScanner_settings btn_theme -label [_theme_button_face] }
        catch { msg "BeanScanner: theme switched to $settings(theme)" }
    }

    # Repaint every palette-coloured item by bare tag; every call is
    # guarded so a missing item can never break the walk. Buttons are
    # restyled through their -btn shape tags (every segment of a round
    # dbutton carries the tag with -fill AND -outline) and their -lbl
    # label tags (this plugin's button labels are dark-on-light, so
    # they must follow the theme too).
    proc _retheme_all {} {
        variable L
        # BeanScanner_capture is absent on purpose (v0.8.0): it is a
        # camera screen with fixed dark chrome in both themes.
        foreach p {BeanScanner_settings BeanScanner_apikey BeanScanner_import
                   BeanScanner_review BeanScanner_diagnostics BeanScanner_help} {
            catch { dui item config $p page_bg -fill $L(page_bg) -outline $L(page_bg) }
            catch { dui item config $p page_title -fill $L(fg_title) }
            catch { dui item config $p subtitle -fill $L(fg_muted) }
        }
        # Settings page: section cards + label/value rows.
        foreach sec {sec_scan sec_apply sec_ai sec_cam} {
            catch { dui item config BeanScanner_settings ${sec}_bg \
                -fill $L(sec_fill) -outline $L(sec_outline) }
            catch { dui item config BeanScanner_settings ${sec}_title -fill $L(on_card_title) }
        }
        foreach k {notes overwrite provider model apikey camera capsize} {
            catch { dui item config BeanScanner_settings ${k}_label -fill $L(on_card_label) }
            catch { dui item config BeanScanner_settings ${k}_value -fill $L(on_card_value) }
        }
        # API key page.
        catch { dui item config BeanScanner_apikey provider_label -fill $L(fg_body) }
        catch { dui item config BeanScanner_apikey key_help -fill $L(fg_muted) }
        catch { dui item config BeanScanner_apikey key_entry \
            -bg $L(entry_bg) -foreground $L(entry_fg) }
        # Review / diagnostics / help texts.
        foreach t {roaster_value_label bean_value_label date_value_label level_value_label notes_label} {
            catch { dui item config BeanScanner_review $t -fill $L(fg_muted) }
        }
        foreach t {roaster_value bean_value date_value level_value} {
            catch { dui item config BeanScanner_review $t -fill $L(fg_title) }
        }
        catch { dui item config BeanScanner_review notes_value -fill $L(fg_body) }
        catch { dui item config BeanScanner_diagnostics diag_text -fill $L(fg_body) }
        catch { dui item config BeanScanner_help help_text -fill $L(fg_body) }
        # v0.13.0: Use Latest Photo preview page.
        catch { dui item config BeanScanner_import bsc_import_frame -fill $L(sec_fill) -outline $L(sec_outline) }
        foreach t {bsc_import_file bsc_import_taken bsc_import_size bsc_import_folder} {
            catch { dui item config BeanScanner_import $t -fill $L(fg_body) }
        }
        catch { dui item config BeanScanner_import bsc_import_note -fill $L(fg_muted) }
        catch { dui item config BeanScanner_import bsc_import_status -fill $L(fg_muted) }
        # Buttons: shape + label, both theme-dependent here. v0.11.0 (F10):
        # by role (Scan Bean Bag and Accept are primary), through the same
        # painter the press restore uses.
        foreach {p tags} {
            BeanScanner_settings {scan_bean_bag use_latest_photo last_result
                                  notes_btn overwrite_btn provider_btn apikey_btn
                                  camera_btn capsize_btn page_done page_diag
                                  page_help btn_theme}
            BeanScanner_apikey {page_done page_clear}
            BeanScanner_import {bsc_send_photo bsc_import_cancel}
            BeanScanner_review {accept_btn rescan_btn page_done}
            BeanScanner_diagnostics {page_done probe_btn}
            BeanScanner_help {page_done}
        } {
            foreach t $tags {
                catch { _paint_btn $p $t }
            }
        }
    }

    # ------------------------------------------------------------------
    #  v0.11.0 (design review F9 / F10): press feedback and button roles,
    #  copied from GrindAdvisor 3.22.0.
    #
    #  dui runs a dbutton's -command at touch-down, synchronously, and Tk
    #  repaints only after it returns, so a slow command (opening the
    #  camera, a page load, a capture) looked like a missed tap. Every
    #  BeanScanner button is created with -command [list
    #  ::plugins::BeanScanner::_tap $page $tag <cmd>]: _tap tints THIS
    #  page's face (<tag>-btn, page-scoped through dui item config) to the
    #  role's press tone, paints it now (update idletasks, never a full
    #  update), arms the restore BEFORE running the command (an error
    #  cannot strand the tint), then runs it. The restore repaints through
    #  _paint_btn from the palette and role AT RESTORE TIME, so a tap that
    #  switches the theme restores in the new one. The core's -pressfill
    #  is never used: it restores the creation fill and recolours
    #  same-named buttons in other plugins (page_done, btn_theme ...).
    #
    #  Roles (F10): neutral everywhere, one primary per page at most --
    #  Scan Bean Bag (settings) and Accept (review). The camera page keeps
    #  its fixed dark chrome (cam, cam_shutter, cam_send): only the face
    #  fill is tinted there; label colours (flash, sun) follow state.
    # ------------------------------------------------------------------
    variable btn_roles
    array set btn_roles {
        BeanScanner_settings,scan_bean_bag primary
        BeanScanner_review,accept_btn      primary
        BeanScanner_import,bsc_send_photo  primary
        BeanScanner_capture,page_done      cam
        BeanScanner_capture,flash_btn      cam
        BeanScanner_capture,bsc_meter_btn  cam
        BeanScanner_capture,cam_btn        cam
        BeanScanner_capture,clear_btn      cam
        BeanScanner_capture,capture_btn    cam_shutter
        BeanScanner_capture,send_btn       cam_send
    }
    variable press_after
    array set press_after {}

    proc _btn_role {page tag} {
        variable btn_roles
        if {[info exists btn_roles($page,$tag)]} { return $btn_roles($page,$tag) }
        return neutral
    }

    # The one writer of a button's colours after creation: the theme
    # repaint and the press restore. Camera-page ovals get -fill only
    # (dui draws them with Tk's own outline); the round Send pill is
    # segments, so -fill and -outline as for every palette button.
    proc _paint_btn {page tag} {
        variable L
        switch -- [_btn_role $page $tag] {
            cam {
                dui item config $page ${tag}-btn -fill $L(cam_circle)
                return
            }
            cam_shutter {
                dui item config $page ${tag}-btn -fill $L(cam_shutter_fill)
                return
            }
            cam_send {
                dui item config $page ${tag}-btn -fill $L(cam_send_fill) -outline $L(cam_send_fill)
                return
            }
            primary {
                set f $L(btn_primary_fill)
                set ink $L(btn_primary_label)
            }
            default {
                set f $L(btn_fill)
                set ink $L(btn_label_fill)
            }
        }
        dui item config $page ${tag}-btn -fill $f -outline $f \
            -disabledfill $L(btn_disabled_fill) -disabledoutline $L(btn_disabled_fill)
        dui item config $page ${tag}-lbl -fill $ink
    }

    proc _press_tone {page tag} {
        variable L
        switch -- [_btn_role $page $tag] {
            primary     { return $L(btn_primary_press) }
            cam         { return $L(cam_circle_press) }
            cam_shutter { return $L(cam_shutter_press) }
            cam_send    { return $L(cam_send_press) }
        }
        return $L(btn_press_fill)
    }

    proc _tap {page tag cmd} {
        variable L
        variable press_after
        set key $page,$tag
        if {[info exists press_after($key)]} { after cancel $press_after($key) }
        set p [_press_tone $page $tag]
        if {[_btn_role $page $tag] in {cam cam_shutter}} {
            dui item config $page ${tag}-btn -fill $p
        } else {
            dui item config $page ${tag}-btn -fill $p -outline $p
        }
        update idletasks
        set press_after($key) [after $L(press_ms) [list ::plugins::BeanScanner::_tap_restore $page $tag]]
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

        set sw 2560
        set sh 1600
        set scale [expr {double($sh) / 800.0}]

        # v0.11.0 (F8): ONE scale source with the coordinates -- the canvas
        # size the core rescales to (dui cget screen_size_width/height,
        # 1340x800 on the tablet), as GrindAdvisor 3.23.0. Never `winfo
        # screenheight`: 736 there, so every font drew at 92% and vpx_y was
        # 8.7% off. No dui (offline) or no number: 1340x800.
        set psw 1340
        set psh 800
        if {[llength [info commands ::dui::cget]]} {
            set v [::dui::cget screen_size_width]
            if {[string is double -strict $v] && $v > 1} { set psw $v }
            set v [::dui::cget screen_size_height]
            if {[string is double -strict $v] && $v > 1} { set psh $v }
        }
        set font_scale [expr {double($psh) / 800.0}]

        set L(screen_w) $sw
        set L(screen_h) $sh
        set L(phys_w) $psw
        set L(phys_h) $psh
        set L(scale) $scale
        set L(font_scale) $font_scale
        # Virtual units per physical pixel (for sizing photo images).
        set L(vpx_x) [expr {double($sw) / double($psw)}]
        set L(vpx_y) [expr {double($sh) / double($psh)}]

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

        # Section cards (stock App-tab pattern: white rounded blocks on grey).
        set L(sec_top) [expr {int(round(104 * $scale))}]
        set L(sec_gutter) $L(lg)
        set L(sec_col_w) [expr {($L(content_w) - $L(sec_gutter)) / 2}]
        set L(sec_col2_x) [expr {$L(left_x) + $L(sec_col_w) + $L(sec_gutter)}]
        set L(sec_pad) $L(lg)
        set L(sec_gap) $L(lg)
        set L(sec_title_h) [expr {int(round(24 * $scale))}]
        # 180, not 220: the label column is subtracted from the value column,
        # and at 220 the value column came to only ~121 physical px -- one
        # pixel-width short of the longest value the UI can produce
        # ("2048x1536" at font_primary), which wrapped onto a second line and
        # collided with the row below. The longest label ("Overwrite
        # existing") still fits comfortably in 180.
        set L(sec_label_w) [expr {int(round(180 * $scale))}]
        set L(sec_value_dx) [expr {$L(sec_pad) + $L(sec_label_w) + $L(lg)}]
        set L(sec_btn_w) [expr {int(round(150 * $scale))}]
        # Colour tokens. Two surfaces exist: the page background and the
        # section cards, and text must be coloured for whichever it sits on
        # -- getting that backwards makes items invisible rather than merely
        # ugly. This plugin paints its own page background (see _page_bg)
        # rather than inheriting the active skin theme's, so the contrast is
        # deterministic on any skin.
        #
        # v0.5.0: every colour lives in _apply_palette (light / dark /
        # follow-the-skin), so the sun-moon toggle can swap it at runtime.
        _apply_palette

        set L(btn_w_std) [expr {int(round(200 * $scale))}]
        set L(btn_w_wide) [expr {int(round(260 * $scale))}]
        set L(btn_h) [expr {int(max(60, round(60 * $scale)))}]
        set L(btn_radius) [expr {int(round(12 * $scale))}]
        set L(sec_radius) $L(btn_radius)

        # v0.8.0: camera-app chrome for the capture page. Deliberately
        # fixed (NOT part of _apply_palette): a camera screen is dark in
        # both themes, so the capture page is excluded from _retheme_all.
        # Tk has no alpha, so the "translucent" circles are solid dark.
        set L(cam_bg)        "#000000"
        set L(cam_circle)    "#26262b"   ;# floating control circles / pills
        set L(cam_icon)      "#ffffff"
        set L(cam_icon_dim)  "#6f7278"   ;# flash glyph when no flash exists
        set L(cam_flash_on)  "#ffd60a"   ;# yellow bolt (on / auto)
        set L(cam_send_fill) "#f2f2f4"
        set L(cam_send_text) "#17181c"
        set L(cam_shutter_fill) "#ffffff"
        # v0.11.0 (F9): press tones for the camera chrome -- a visible step
        # from each face, the label/icon on it still well above 4.5:1.
        set L(cam_circle_press)  "#4a4b55"
        set L(cam_shutter_press) "#b9bac2"
        set L(cam_send_press)    "#c9cad3"
        set L(cam_margin)    60          ;# edge inset for floating controls
        set L(cam_circle_d)  128         ;# small circles (cancel/flash/clear)
        set L(cam_flip_d)    152         ;# camera-flip circle
        set L(cam_ring_d)    180         ;# shutter ring outer diameter
        set L(cam_shutter_d) 132         ;# shutter button (white disc)
        set L(cam_row_cy)    1400        ;# bottom control row centre line
        set L(cam_pill_w)    1000        ;# status pill width, centred
        set L(cam_pill_h)    72          ;# status pill height (slim, per mock)
        set L(cam_send_w)    360
        set L(cam_badge_d)   88          ;# count badge inside the Send pill
        # v0.9.15: bottom row mirrored for two thumbs -- shutter in the
        # bottom-left corner with flip beside it, Send in the bottom-right
        # corner with the trash beside it.
        set L(cam_side_inset)  154       ;# shutter ring / Send pill outer edge from the screen edge
        set L(cam_ctrl_gap)    $L(xxl)   ;# ring -> flip and trash -> Send (tap rect to tap rect)
        set L(cam_shutter_pad) 24        ;# tap pad: the whole ring takes the picture, not just the disc
        set L(cam_ring_w)      5         ;# shutter ring outline width
        set L(cam_badge_inset) 24        ;# count badge, from the Send pill's left end
        set L(cam_plane_dx)    66        ;# paper plane centre, from the Send pill's right end

        set L(header_title_y) [expr {int(round(28 * $scale))}]
        set L(header_subtitle_y) [expr {int(round(72 * $scale))}]
        set L(toolbar_y0) [expr {int(round(104 * $scale))}]
        set L(list_top) [expr {int(round(168 * $scale))}]
        set L(row_h) $L(btn_h)
        set L(row_gap) $L(md)
        set L(row_pitch) [expr {$L(row_h) + $L(row_gap)}]
        set L(bar_y0) [expr {int(round(716 * $scale))}]
        set L(bar_y1) [expr {int(round(776 * $scale))}]

        # v0.13.0: Use Latest Photo preview page -- the photo in a box on the
        # left, one text line per fact in the column on the right.
        set L(imp_box_x0) $L(left_x)
        set L(imp_box_y0) $L(list_top)
        set L(imp_box_x1) [expr {$L(left_x) + int(round($L(content_w) * 0.56))}]
        set L(imp_box_y1) [expr {$L(bar_y0) - $L(lg)}]
        set L(imp_col_x)  [expr {$L(imp_box_x1) + $L(xl)}]
        set L(imp_col_w)  [expr {$L(right_x) - $L(imp_col_x)}]

        # Fonts: physical pixels (negative Tk size = pixels), 16px floor.
        set L(font_title) Helv_20_bold
        set L(font_section) Helv_18_bold
        set L(font_primary) Helv_10_bold
        set L(font_body) Helv_9
        set L(font_caption) Helv_8
        set L(font_button) Helv_10_bold
        catch {
            foreach {name ref bold} {title 40 1 section 24 1 primary 22 1 body 19 0 caption 16 0 button 20 1} {
                set px [expr {int(max(16, round($ref * $font_scale)))}]
                set fname "BSC_$name"
                set weight [expr {$bold ? "bold" : "normal"}]
                if {[lsearch -exact [font names] $fname] >= 0} {
                    font configure $fname -size [expr {-$px}] -weight $weight
                } else {
                    font create $fname -family Helvetica -size [expr {-$px}] -weight $weight
                }
                set L(font_$name) $fname
            }
        }

        # v0.5.0: icon font for the theme toggle's sun/moon face (the
        # app's own FA6 Pro file, dui's loader). Text fallback when
        # unavailable -- have_icons stays 0.
        set L(have_icons) 0
        set L(font_icon) $L(font_button)
        catch {
            set fam [dui::font::add_or_get_familyname "Font Awesome 6 Pro-Regular-400.otf"]
            if {$fam ne ""} {
                set px [expr {int(max(16, round(26 * $font_scale)))}]
                if {[lsearch -exact [font names] BSC_icon] >= 0} {
                    font configure BSC_icon -family $fam -size [expr {-$px}]
                } else {
                    font create BSC_icon -family $fam -size [expr {-$px}]
                }
                set L(font_icon) BSC_icon
                set L(have_icons) 1
                # Smaller icon size for inline accents (the Send plane).
                set px [expr {int(max(14, round(20 * $font_scale)))}]
                if {[lsearch -exact [font names] BSC_icon_sm] >= 0} {
                    font configure BSC_icon_sm -family $fam -size [expr {-$px}]
                } else {
                    font create BSC_icon_sm -family $fam -size [expr {-$px}]
                }
                set L(font_icon_sm) BSC_icon_sm
            }
        }
        if {![info exists L(font_icon_sm)]} { set L(font_icon_sm) $L(font_caption) }

        # One shared button style. Label fonts are passed per instance via
        # -label_font; the aspect font_size key is not honored on the tablet.
        #
        # -theme default is REQUIRED here and is the whole bugfix behind
        # v0.1.2. "dui aspect set" writes into the *current* theme, which by
        # the time this plugin's preload runs is the skin's theme (DSx2), but
        # the pages below are created with "-theme default". Aspect lookup
        # falls back from a named theme toward "default", never the other
        # way, so a style registered under DSx2 is simply not found when a
        # default-theme page renders: shape resolved empty (no button
        # background drawn at all) and the label fell back to the theme
        # default white, invisible on the white section cards.
        # Tablet-confirmed: the diagnostic build logged "theme=DSx2".
        catch {
            dui aspect set -theme default -type dbutton -style bsc_btn [list \
                shape round radius $L(btn_radius) \
                fill $L(btn_fill) disabledfill $L(btn_disabled_fill)]
            dui aspect set -theme default -type dbutton_label -style bsc_btn [list \
                fill $L(btn_label_fill) disabledfill "#999999"]
            # v0.11.0 (F10): the primary role (GrindAdvisor's ga_btn_primary).
            # No pressfill on any style: _tap does the press instead.
            dui aspect set -theme default -type dbutton -style bsc_btn_primary [list \
                shape round radius $L(btn_radius) \
                fill $L(btn_primary_fill) disabledfill $L(btn_disabled_fill)]
            dui aspect set -theme default -type dbutton_label -style bsc_btn_primary [list \
                fill $L(btn_primary_label) disabledfill "#999999"]
        }
    }

    # Full-page background, drawn as the first item of every page so the
    # plugin's contrast never depends on which skin theme happens to be
    # active (the fpdialog pages inherit a dark background under DSx2, which
    # made dark-on-light text unreadable).
    proc _page_bg {page} {
        variable L
        dui add canvas_item rect $page 0 0 $L(screen_w) $L(screen_h) \
            -fill $L(page_bg) -outline $L(page_bg) -tags page_bg
    }

    # Rounded-rectangle backdrop (no rounded-rect primitive exists in core).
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

    # White section card with a title. Returns the y of the first content row.
    #   h = 2*sec_pad + sec_title_h + md + <content height>
    proc _sec_card {page tag x y w h title} {
        variable L
        rounded_rect $page $x $y [expr {$x + $w}] [expr {$y + $h}] $L(sec_radius) \
            -fill $L(sec_fill) -outline $L(sec_outline) -width 2 -tags ${tag}_bg
        dui add dtext $page [expr {$x + $L(sec_pad)}] [expr {$y + $L(sec_pad) + $L(sec_title_h) / 2}] \
            -tags ${tag}_title -text [translate $title] -font $L(font_section) \
            -width [expr {$w - 2 * $L(sec_pad)}] -fill $L(on_card_title) -anchor w -justify left
        return [expr {$y + $L(sec_pad) + $L(sec_title_h) + $L(md)}]
    }

    proc preload_settings_page {} {
        package require de1_dui 1.0
        catch { plugins load_settings BeanScanner }
        # No save here (CLAUDE.md: no save_settings in preload). The
        # migrations in apply_defaults run in memory on every start and
        # persist with the next settings change.
        apply_defaults
        _init_layout
        foreach p {BeanScanner_settings BeanScanner_apikey BeanScanner_capture \
                   BeanScanner_import BeanScanner_review BeanScanner_diagnostics \
                   BeanScanner_help} {
            dui page add $p -namespace true -theme default -type fpdialog
        }
        return BeanScanner_settings
    }

    proc open_page {page} {
        foreach cmd [list \
            [list dui page open_dialog $page] \
            [list dui page load $page] \
            [list dui page show $page]] {
            if {![catch { uplevel #0 $cmd }]} { return 1 }
        }
        catch { msg "BeanScanner: could not open page $page" }
        return 0
    }

    # v0.10.1 (F22): show hooks run after idle, so one queued for a page the
    # user has already left must not repaint it. Copied verbatim from
    # GrindAdvisor 3.17.4 (itself from MaintenanceTracker's _page_is_current).
    proc _page_is_current {page} {
        set cur ""
        catch { set cur [dui page current] }
        return [expr {$cur eq $page}]
    }

    # v0.10.1 (F22): a page's load hook, copied from GrindAdvisor 3.17.4.
    # dui page load runs it synchronously BEFORE the page appears (dui.tcl
    # ~6448); show runs after idle, when the last visit's content is already
    # on screen. So the refresh goes here. Rules (dui.tcl ~6449-6458,
    # 6618): skip until the page is set up (a late-enabled plugin loads
    # before its setup); never let an error escape (open_page's cascade
    # would fall back to `dui page show`, which skips load, and hide the
    # error); ALWAYS return 1 -- a body ending in a caught catch returns 0,
    # and 0 cancels the open. The page's items are hidden during load: no
    # -state here (show re-applies state).
    proc _page_load {what page script} {
        if {![dui page is_setup $page]} { return 1 }
        if {[catch { uplevel 1 $script } err]} {
            catch { msg -ERROR "BeanScanner: $what load refresh failed: $err" }
        }
        return 1
    }

    # ==================================================================
    #  Navigation (the app's own mechanism; no custom bookkeeping)
    # ==================================================================

    proc _is_transient_name {name} {
        if {$name eq ""} { return 1 }
        return [regexp -nocase {espresso|steam|water|rinse|flush|clean|cleaning|descale|purge} $name]
    }

    # page_to_hide is the real previous page per dui::page::load. Skip
    # transient machine-state pages (a flush/rinse interruption re-shows this
    # page and would otherwise clobber the real target) and skip this
    # plugin's own pages (returning from a sub-page would otherwise make Done
    # ping-pong back into it).
    proc _capture_return_page {page_to_hide} {
        variable _settings_return_page
        if {$page_to_hide eq ""} { return }
        if {[string match "BeanScanner_*" $page_to_hide]} { return }
        if {![_is_transient_name $page_to_hide]} {
            set _settings_return_page $page_to_hide
        }
    }

    # Adopts the active skin's palette when that skin publishes one, so the
    # plugin stops looking like a stock settings page pasted into a themed
    # skin. Everything is guarded and falls back to the defaults already set
    # by the caller, so an absent or partial palette changes nothing.
    #
    # Only ::lumen is recognised today; the shape is a plain colour array, so
    # any other skin can opt in by exposing the same keys.
    proc _adopt_skin_palette {} {
        variable L
        if { ![info exists ::lumen::C(bg)] } { return }

        # Maps skin token -> our token. Text tokens must come from the skin's
        # "on dark/light panel" inks, not its page inks, because our body
        # text sits on the section cards rather than the page.
        # entry_bg and entry_fg are left out on purpose: the API key entry
        # keeps its own box and text in every mode (v0.9.14).
        foreach { ours theirs } {
            page_bg        bg
            sec_fill       glass
            sec_outline    glass_brd
            fg_title       ink
            fg_body        ink
            fg_muted       ink_3
            fg_warn        warn
            on_card_title  ink
            on_card_label  ink_3
            on_card_value  crema
            btn_fill       glass_2
            btn_label_fill ink
        } {
            if { [info exists ::lumen::C($theirs)] } {
                set v [set ::lumen::C($theirs)]
                if { [string match "#*" $v] } { set L($ours) $v }
            }
        }
        # No direct equivalent: a disabled button should read as the card
        # surface, one step back from the live button fill.
        if { [info exists ::lumen::C(glass)] } {
            set L(btn_disabled_fill) $::lumen::C(glass)
        }
        catch { msg -INFO "BeanScanner: adopted the Lumen palette" }
    }

    # Records the page a sub-page should return to. Callers that jump
    # straight to a sub-page (a skin putting "Scan bag" on its home screen,
    # for example) set this so Cancel goes back where the user came from
    # instead of stranding them on the settings page.
    proc set_return_page {page} {
        variable _settings_return_page
        variable _entered_at_subpage
        if {$page eq "" || [_is_transient_name $page]} { return 0 }
        if {[string match "BeanScanner_*" $page]} { return 0 }
        set _settings_return_page $page
        set _entered_at_subpage 1
        return 1
    }

    proc _navigate_done {target} {
        set ok 0
        if {$target ne "" && ![_is_transient_name $target]} {
            catch { set ok [dui page exists $target] }
        }
        if {$ok} {
            if {[catch { uplevel #0 [list dui page load $target] } err]} {
                catch { msg "BeanScanner: ERROR navigating to $target: $err" }
                catch { dui page close_dialog }
            }
        } else {
            catch { dui page close_dialog }
        }
    }

    proc _exit_settings {} {
        variable _settings_return_page
        variable _entered_at_subpage
        set _entered_at_subpage 0
        _navigate_done $_settings_return_page
    }

    # Sub-pages normally hand back to the settings page, because that is how
    # they are reached. But when the plugin was entered directly AT a
    # sub-page, the settings page was never shown and returning to it strands
    # the user one extra tap from where they started -- so go straight home.
    proc _exit_subpage {} {
        variable _settings_return_page
        variable _entered_at_subpage
        if {$_entered_at_subpage && $_settings_return_page ne ""} {
            set _entered_at_subpage 0
            _navigate_done $_settings_return_page
            return
        }
        _navigate_done BeanScanner_settings
    }

    # ==================================================================
    #  Camera (AndroWish borg camera; see AndroWish "Android facilities")
    # ==================================================================

    proc camera_probe {} {
        variable cam
        set lines [list]
        set n -1
        if {[catch { set n [borg camera numcameras] } err]} {
            lappend lines "numcameras: FAILED ($err)"
        } else {
            lappend lines "numcameras: $n"
        }
        set state "?"
        catch { set state [borg camera state] }
        lappend lines "state: $state"
        set perms_camera "unknown"
        if {[catch {
            set all [borg checkpermission]
            if {[lsearch -exact $all android.permission.CAMERA] >= 0} {
                set granted [borg checkpermission android.permission.CAMERA]
                set perms_camera "declared, granted=$granted"
            } else {
                set perms_camera "NOT DECLARED in the app manifest"
            }
        } err]} {
            set perms_camera "check failed ($err)"
        }
        lappend lines "android.permission.CAMERA: $perms_camera"
        set cam(probe) [join $lines "\n"]
        return $cam(probe)
    }

    # front / back / auto -> camera index. borg camera info reports the
    # facing of the currently opened camera, so with "auto" (or when the
    # preference cannot be honored) we simply use camera 0.
    proc _pick_camera {} {
        set pref [_setting camera_pref front]
        set n 1
        catch { set n [borg camera numcameras] }
        if {![string is integer -strict $n] || $n < 1} { set n 1 }
        if {$pref eq "back"} { return 0 }
        if {$pref eq "front"} {
            # Android convention: 0 = back, 1 = front on multi-camera devices.
            if {$n > 1} { return 1 }
            return 0
        }
        return 0
    }

    proc _ensure_photo {} {
        variable cam
        if {$cam(photo) ne "" && [lsearch -exact [image names] $cam(photo)] >= 0} {
            return $cam(photo)
        }
        set cam(photo) ""
        catch { set cam(photo) [image create photo BeanScanner_preview] }
        return $cam(photo)
    }

    # The photo shown on the canvas: the raw preview photo, or -- when
    # the preview is display-zoomed -- a second photo that _preview_tick
    # fills with an integer-zoomed copy of each frame.
    proc _display_photo {} {
        variable cam
        if {$cam(zoom) eq "1 1"} { return [_ensure_photo] }
        if {$cam(photo_disp) ne "" && [lsearch -exact [image names] $cam(photo_disp)] >= 0} {
            return $cam(photo_disp)
        }
        set cam(photo_disp) ""
        catch { set cam(photo_disp) [image create photo BeanScanner_preview_disp] }
        if {$cam(photo_disp) eq ""} { return [_ensure_photo] }
        return $cam(photo_disp)
    }

    proc camera_open {} {
        variable cam
        if {$cam(open)} { return 1 }
        set idx [_pick_camera]
        set ok 0
        if {[catch { set ok [borg camera open $idx] } err]} {
            set_error "Camera open failed: $err"
            return 0
        }
        if {!$ok} {
            set_error "Camera $idx could not be opened. Check that the app has the CAMERA permission (see Diagnostics)."
            return 0
        }
        set cam(open) 1
        set cam(index) $idx

        # One read of the camera's Camera.Parameters ("borg camera
        # parameters" with no arguments returns them as a key-value list)
        # feeds both the flash detection and the preview-size choice.
        array set __cp {}
        catch { array set __cp [borg camera parameters] }

        # Hardware flash detection, per camera: flash-capable cameras
        # report flash-mode-values (comma separated, e.g.
        # "off,auto,on,torch"). Front cameras normally have none -- there
        # the flash setting means screen flash instead.
        set cam(flash_hw) ""
        set cam(flash_modes) {}
        if {[info exists __cp(flash-mode-values)]} {
            set cam(flash_modes) [split $__cp(flash-mode-values) ","]
        }
        foreach __m {torch on} {
            if {[lsearch -exact $cam(flash_modes) $__m] >= 0} {
                set cam(flash_hw) $__m
                break
            }
        }
        catch { msg "BeanScanner: camera $idx flash modes {$cam(flash_modes)} using [_pick [expr {$cam(flash_hw) eq {}}] {screen flash} $cam(flash_hw)]" }

        # v0.10.0: how many metering areas this camera accepts (the Tab A9
        # reports 1 on both cameras). Empty = not reported; then the write
        # is still tried and its read-back decides.
        set cam(meter_max) ""
        set cam(meter_actual) ""
        if {[info exists __cp(max-num-metering-areas)]} {
            set cam(meter_max) $__cp(max-num-metering-areas)
        }

        # Preview and capture resolution, set BEFORE the preview starts.
        # v0.8.0: the preview fills the screen, so pick the largest size
        # the camera offers that fits the physical display. Camera1's
        # flattened key for the supported list is preview-size-values
        # (v0.8.1 fix -- v0.8.0 read "preview-sizes", which does not
        # exist, so the preview silently stayed at the 640x480 fallback).
        # Device-specific failures are logged, not fatal -- the camera
        # keeps its own defaults.
        set __psizes ""
        foreach __k {preview-size-values preview-sizes} {
            if {[info exists __cp($__k)]} {
                set __psizes $__cp($__k)
                break
            }
        }
        set psize [_pick_preview_size $__psizes]
        catch { msg "BeanScanner: camera $idx preview sizes {$__psizes} -> $psize" }
        set __csizes ""
        foreach __k {picture-size-values picture-sizes} {
            if {[info exists __cp($__k)]} {
                set __csizes $__cp($__k)
                break
            }
        }
        set csize [_pick_picture_size $__csizes]
        catch { msg "BeanScanner: camera $idx capture sizes {$__csizes} -> $csize (wanted [_setting capture_size 1600x1200])" }
        if {[catch { borg camera parameters preview-size $psize } err]} {
            catch { msg "BeanScanner: preview-size $psize rejected: $err" }
        }
        if {[catch { borg camera parameters picture-size $csize } err]} {
            catch { msg "BeanScanner: picture-size $csize rejected: $err" }
        }
        # v0.9.11: no 3A parameter writes here. Ten rounds of the
        # back-camera freeze saga (fps pin, focus modes, scene, anti-
        # banding, stabilization, AF boxes -- each dump-verified applied,
        # none curative, some suspect) taught the workspace lesson the
        # hard way: converge on the proven mechanism. The camera's
        # factory automatics stay untouched; the plugin sets what the
        # user controls (sizes, flash) and -- v0.10.0, owner-approved,
        # switchable back to factory on the capture page -- ONE metering
        # area matching the visible screen (_metering_apply, after start).

        # What the camera ACTUALLY accepted is authoritative -- a
        # rejected size silently keeps the camera's own default, and the
        # display maths below must work from the real frame size.
        catch {
            array set __cp2 [borg camera parameters]
            if {[info exists __cp2(preview-size)]} { set psize $__cp2(preview-size) }
        }
        catch { msg "BeanScanner: camera $idx actual preview-size $psize" }

        # Display scale, v0.8.3: 1:1 whenever the preview covers or
        # nearly fills the screen (a covering preview is centre-cropped
        # by the screen edges -- sharp and borderless). Integer x2 zoom
        # ONLY for genuinely small previews (no covering size reported):
        # zoom replicates every source pixel, so nothing is thrown away.
        # Fractional zoom/subsample is banned -- subsample discards
        # pixels first, which is what pixelated v0.8.2.
        variable L
        set cam(zoom) {1 1}
        if {[regexp {^(\d+)x(\d+)$} $psize -> __pw __ph]} {
            set __sw 1340
            if {[info exists L(phys_w)]} { set __sw $L(phys_w) }
            if {$__pw * 4 <= $__sw * 3} { set cam(zoom) {2 1} }
        }
        catch { msg "BeanScanner: display scale [join $cam(zoom) /] for $psize" }
        set cam(meter_box) [_metering_box $psize]

        if {[catch { borg camera start } err]} {
            set_error "Camera start failed: $err"
            camera_close
            return 0
        }
        set cam(started) 1
        _flash_apply
        _metering_apply
        return 1
    }

    # Preview size choice, v0.8.3: Tk photos can only scale by integer
    # factors (fractional zoom/subsample DESTROYS resolution -- it drops
    # pixels before replicating them, which is what pixelated v0.8.2).
    # So the preview is shown at 1:1 and full-bleed comes from the
    # camera itself: prefer the SMALLEST reported size that covers the
    # screen (shown centre-cropped, sharp, borderless), else the largest
    # that fits, else the setting.
    proc _pick_preview_size {sizes_csv} {
        variable L
        set fallback [_setting preview_size 640x480]
        set sw 1340
        set sh 800
        if {[info exists L(phys_w)]} { set sw $L(phys_w) }
        if {[info exists L(phys_h)]} { set sh $L(phys_h) }
        set best_cover ""
        set best_cover_area -1
        set best_cover_aligned 0
        set best_fit $fallback
        set best_fit_area 0
        foreach s [split $sizes_csv ","] {
            set s [string trim $s]
            if {![regexp {^(\d+)x(\d+)$} $s -> w h]} { continue }
            set area [expr {$w * $h}]
            # v0.9.5: prefer hardware-aligned modes (both dimensions
            # divisible by 8). The Tab A9 back camera's screen-exact
            # 1340x800 mode (1340 is not) hiccuped ~1x/second on-device
            # while the front's aligned 1600x960 ran smoothly -- exotic
            # sizes go through slower HAL scaler paths.
            set aligned [expr {($w % 8) == 0 && ($h % 8) == 0}]
            if {$w >= $sw && $h >= $sh} {
                if {($aligned && !$best_cover_aligned) \
                        || ($aligned == $best_cover_aligned \
                            && ($best_cover_area < 0 || $area < $best_cover_area))} {
                    set best_cover $s
                    set best_cover_area $area
                    set best_cover_aligned $aligned
                }
            } elseif {$w <= $sw && $h <= $sh && $area > $best_fit_area} {
                set best_fit $s
                set best_fit_area $area
            }
        }
        if {$best_cover ne ""} { return $best_cover }
        return $best_fit
    }

    # Capture (JPEG) size: the smallest reported picture size that is at
    # least the requested capture_size, so "high res" in Settings really
    # captures at that detail; when the camera cannot reach it, its
    # largest size is used. Absent list -> the setting as-is.
    proc _pick_picture_size {sizes_csv} {
        set want [_setting capture_size 1600x1200]
        if {![regexp {^(\d+)x(\d+)$} $want -> ww wh]} { return $want }
        set want_area [expr {$ww * $wh}]
        set best ""
        set best_area -1
        set biggest ""
        set biggest_area 0
        foreach s [split $sizes_csv ","] {
            set s [string trim $s]
            if {![regexp {^(\d+)x(\d+)$} $s -> w h]} { continue }
            set area [expr {$w * $h}]
            if {$area > $biggest_area} {
                set biggest $s
                set biggest_area $area
            }
            if {$area >= $want_area && ($best_area < 0 || $area < $best_area)} {
                set best $s
                set best_area $area
            }
        }
        if {$best ne ""} { return $best }
        if {$biggest ne ""} { return $biggest }
        return $want
    }

    proc _is_front_camera {} {
        return [expr {[_setting camera_pref front] eq "front"}]
    }

    # (v0.9.1's _pick_fps_range pin lived here; removed in v0.9.9 -- the
    # fixed floor correlated with the light-in-frame stall on both
    # cameras, and the HAL's own variable range handles dim scenes.)

    # (The freeze-saga camera_debug.txt dump and on-screen frame stats
    # lived here through v0.9.6-v0.9.11; removed once the diagnosis
    # closed. Verdict: the preview stalls when a bright PWM light
    # source dominates the frame, on BOTH cameras, on a completely
    # clean camera configuration -- a device/HAL behavior below what
    # Camera1 parameters or AndroWish can reach. It does not occur in
    # normal scanning conditions, and captures are unaffected.)

    # ==================================================================
    #  Exposure metering (v0.10.0)
    # ==================================================================

    # The preview is shown 1:1 (or integer-zoomed) and centre-cropped by
    # the screen. Left alone, the camera meters its WHOLE frame -- on the
    # Tab A9 about 44% of the front camera's view never reaches the
    # screen -- so a bag that fills the screen still sits in darker
    # surroundings the user cannot see: exposure rises and the label
    # clips. Camera1 area coordinates run -1000..1000 across the preview
    # frame, centred, so the visible part is +-1000 x (visible/displayed)
    # on each axis. The box is symmetric, so front-camera mirroring
    # cannot move it. "" when the whole frame is on screen.
    proc _metering_box {psize} {
        variable cam
        if {![regexp {^(\d+)x(\d+)$} $psize -> pw ph]} { return "" }
        lassign $cam(zoom) z s
        set dw [expr {double($pw) * $z / $s}]
        set dh [expr {double($ph) * $z / $s}]
        lassign [_canvas_size] cw ch
        set fx [expr {min(1.0, $cw / $dw)}]
        set fy [expr {min(1.0, $ch / $dh)}]
        if {$fx >= 0.98 && $fy >= 0.98} { return "" }
        set ax [expr {int(round(1000 * $fx))}]
        set ay [expr {int(round(1000 * $fy))}]
        return "(-$ax,-$ay,$ax,$ay,1000)"
    }

    # The canvas's real physical size. Not winfo screenheight: on the Tab
    # A9 that reports 736 (800 minus the Android bar) while the app's
    # canvas is a full 1340x800.
    proc _canvas_size {} {
        variable L
        set w $L(phys_w)
        set h $L(phys_h)
        set c [dui canvas]
        if {[winfo exists $c]} {
            set cw [winfo width $c]
            set ch [winfo height $c]
            if {$cw > 1 && $ch > 1} {
                set w $cw
                set h $ch
            }
        }
        return [list $w $h]
    }

    # Applies the metering setting to the running camera, after EVERY
    # preview start (open, and the restart after each capture): a HAL may
    # re-seed its own areas when the preview starts (the back camera
    # reported a stray box after start in v0.9.2). With "camera" nothing
    # is written, except restore=1 -- the capture-page toggle switching
    # back -- which puts the factory "(0,0,0,0,0)" back over our box.
    proc _metering_apply {{restore 0}} {
        variable cam
        if {!$cam(started)} { return }
        if {[_setting metering screen] ne "screen"} {
            if {$restore} { _metering_set "(0,0,0,0,0)" }
            return
        }
        if {$cam(meter_box) eq ""} { return }
        if {[string is integer -strict $cam(meter_max)] && $cam(meter_max) < 1} {
            set cam(meter_actual) "not supported"
            return
        }
        _metering_set $cam(meter_box)
    }

    # One key per call (Camera1 validates a parameter set all-or-nothing,
    # so one bad key would drop the others), then read back: a rejected
    # value can be silent. Logged when the read-back changes.
    proc _metering_set {box} {
        variable cam
        if {[catch { borg camera parameters metering-areas $box } err]} {
            catch { msg "BeanScanner: metering-areas $box rejected: $err" }
            set cam(meter_actual) "rejected"
            return
        }
        set got "?"
        catch {
            array set __p [borg camera parameters]
            if {[info exists __p(metering-areas)]} { set got $__p(metering-areas) }
        }
        if {$got ne $cam(meter_actual)} {
            catch { msg "BeanScanner: camera $cam(index) metering-areas $box -> reads back $got" }
        }
        set cam(meter_actual) $got
    }

    # Capture-page exposure button: screen <-> camera (factory). Persists.
    proc metering_toggle {} {
        variable settings
        variable scan
        if {$scan(busy)} {
            set_stage sending [translate "Already working -- please wait."]
            return
        }
        if {[_setting metering screen] eq "screen"} {
            set settings(metering) camera
        } else {
            set settings(metering) screen
        }
        save_settings
        _metering_apply 1
        _update_capture_ui
        if {[_setting metering screen] eq "screen"} {
            set_stage preview [translate "Exposure is set for what the screen shows."]
        } else {
            set_stage preview [translate "Exposure: the camera's own metering (whole view)."]
        }
    }

    # Exposure button face: {label colour}. Yellow (the active-flash
    # yellow) = exposure follows the screen; white = factory metering.
    proc _meter_button_face {} {
        variable L
        set g [_glyph_or brightness "Exp"]
        if {[_setting metering screen] eq "screen"} {
            return [list $g $L(cam_flash_on)]
        }
        return [list $g $L(cam_icon)]
    }

    proc camera_close {} {
        variable cam
        preview_stop
        if {$cam(flash_after) ne ""} {
            catch { after cancel $cam(flash_after) }
            set cam(flash_after) ""
        }
        _screen_flash_end
        if {$cam(started)} { _flash_hw_set off }
        if {$cam(started)} { catch { borg camera stop } }
        if {$cam(open)}    { catch { borg camera close } }
        set cam(started) 0
        set cam(open) 0
        set cam(index) -1
        # flash_hw / flash_modes are deliberately kept: they describe the
        # last-opened camera for the Diagnostics page, and every user of
        # them also checks cam(open)/cam(started).
    }

    # ==================================================================
    #  Flash: hardware torch on cameras that have one, screen flash
    #  (white overlay + full brightness) on those that do not.
    # ==================================================================

    # Low-level: set the Camera1 flash-mode on the running camera.
    # Rejections are logged, never fatal.
    proc _flash_hw_set {mode} {
        variable cam
        if {!$cam(open) || $cam(flash_hw) eq ""} { return }
        if {[catch { borg camera parameters flash-mode $mode } err]} {
            catch { msg "BeanScanner: flash-mode $mode rejected: $err" }
        }
    }

    # Applies the flash_mode setting (off/on/auto) to the running camera.
    # "on" uses torch when available -- it lights the preview too, so what
    # you see is what gets captured; "auto" lets the camera decide at
    # capture time. Cameras without hardware flash are handled at capture
    # (screen flash, front camera only), so nothing to do here.
    proc _flash_apply {} {
        variable cam
        if {$cam(flash_hw) eq ""} { return }
        switch -- [_setting flash_mode off] {
            on      { _flash_hw_set $cam(flash_hw) }
            auto    { _flash_hw_set auto }
            default { _flash_hw_set off }
        }
    }

    # The states the flash button can cycle through on the current camera:
    # front camera has no light meter for its screen flash, so no "auto";
    # a back camera without hardware flash has no flash at all (the screen
    # faces away from the subject there, so screen flash is pointless).
    proc _flash_states {} {
        variable cam
        if {[_is_front_camera]} { return {off on} }
        if {$cam(flash_hw) eq ""} { return {} }
        if {[lsearch -exact $cam(flash_modes) auto] >= 0} { return {off on auto} }
        return {off on}
    }

    proc flash_cycle {} {
        variable settings
        set states [_flash_states]
        if {[llength $states] == 0} {
            catch { borg toast [translate "This camera has no flash."] }
            return
        }
        set i [lsearch -exact $states [_setting flash_mode off]]
        set settings(flash_mode) [lindex $states [expr {($i + 1) % [llength $states]}]]
        save_settings
        _flash_apply
        _update_capture_ui
    }

    # Glyph from the app's icon font, or a plain-text stand-in when the
    # font is unavailable (then EVERY face is text, so the button's
    # creation font always matches).
    proc _glyph_or {name fallback} {
        variable L
        if {[info exists L(have_icons)] && $L(have_icons)} {
            set g [_glyph_for $name]
            if {$g ne ""} { return $g }
        }
        return [translate $fallback]
    }

    # Flash button face: {label colour}. White slashed bolt = off, yellow
    # bolt = on, yellow bolt-A = auto, dimmed = this camera has no flash.
    proc _flash_button_face {} {
        variable L
        if {[llength [_flash_states]] == 0} {
            return [list [_glyph_or bolt-slash "no fl"] $L(cam_icon_dim)]
        }
        switch -- [_setting flash_mode off] {
            on   { return [list [_glyph_or bolt "fl on"] $L(cam_flash_on)] }
            auto { return [list [_glyph_or bolt-auto "fl A"] $L(cam_flash_on)] }
        }
        return [list [_glyph_or bolt-slash "fl off"] $L(cam_icon)]
    }

    # Flip front <-> back from the capture page. The pending photos are
    # kept -- they show the same bag, whichever camera took them -- and
    # camera_open re-detects the new camera's flash hardware, so an
    # enabled flash switches between torch and screen flash by itself.
    proc camera_flip {} {
        variable settings
        variable scan
        if {$scan(busy)} {
            set_stage sending [translate "Already working -- please wait."]
            return
        }
        if {[_setting camera_pref front] eq "front"} {
            set settings(camera_pref) back
        } else {
            set settings(camera_pref) front
        }
        save_settings
        restart_camera
    }

    # (Re)start the camera for the capture page: used by the page's show{}
    # and by camera_flip. camera_close first is safe when nothing is open,
    # and cancels a pending screen-flash timer if a flip lands mid-flash.
    proc restart_camera {} {
        variable photos
        variable cam
        camera_close
        # Fresh preview photos for every (re)start: reusing one Tk photo
        # across cameras let a smaller new preview SHRINK it in place,
        # and the canvas never repainted the vacated area -- the old
        # camera's last frame stayed on screen as garbage (seen on the
        # first on-device flip of v0.8.3). A brand-new photo only ever
        # grows, and re-configuring the item repaints the old extent.
        if {$cam(photo) ne ""} { catch { image delete $cam(photo) } }
        if {$cam(photo_disp) ne ""} { catch { image delete $cam(photo_disp) } }
        set cam(photo) ""
        set cam(photo_disp) ""
        set_stage idle [translate "Starting the camera..."]
        set opened [camera_open]
        # After open: flash hardware of THIS camera is known, so the
        # flash face (yellow/white/dimmed) can be brought up to date.
        _update_capture_ui
        if {!$opened} { return }
        set photo [_ensure_photo]
        if {$photo ne ""} {
            catch { dui item config BeanScanner_capture cam_preview -image [_display_photo] }
        }
        preview_start
        set n [llength $photos]
        if {$n > 0} {
            set_stage preview "[_plural $n photo] taken. Capture another side, or tap Send."
        } else {
            set_stage preview [translate "Ready. Tap the shutter."]
        }
    }

    # Screen flash: cover the whole page with a white rectangle and push
    # the tablet brightness to maximum via the app's own brightness proc
    # (which also re-hides the system bar). Balanced by _screen_flash_end
    # on every exit path, including errors and page hides.
    proc _screen_flash_begin {} {
        variable cam
        if {$cam(screenflash)} { return }
        set cam(screenflash) 1
        catch { dui item show BeanScanner_capture flash_overlay -initial 1 }
        catch {
            set b [get_set_tablet_brightness]
            if {[string is integer -strict $b]} { set cam(saved_brightness) $b }
            get_set_tablet_brightness 100
        }
    }

    proc _screen_flash_end {} {
        variable cam
        if {!$cam(screenflash)} { return }
        set cam(screenflash) 0
        catch { dui item hide BeanScanner_capture flash_overlay -initial 1 }
        if {$cam(saved_brightness) ne ""} {
            catch { get_set_tablet_brightness $cam(saved_brightness) }
        }
        set cam(saved_brightness) ""
    }

    # v0.10.1 (F22): wipes the preview photos so the capture page never
    # opens on the previous visit's last frame. Tk's photo blank makes the
    # image fully transparent; restart_camera replaces both photos anyway.
    proc _blank_preview {} {
        variable cam
        foreach p [list $cam(photo) $cam(photo_disp)] {
            if {$p ne "" && [lsearch -exact [image names] $p] >= 0} {
                $p blank
            }
        }
    }

    proc preview_start {} {
        variable cam
        if {$cam(preview)} { return }
        if {[_ensure_photo] eq ""} { return }
        set cam(preview) 1
        _preview_tick
    }

    proc preview_stop {} {
        variable cam
        set cam(preview) 0
        if {$cam(after) ne ""} {
            catch { after cancel $cam(after) }
            set cam(after) ""
        }
    }

    # Plain fixed-rate poll (v0.9.13, reverted to the v0.8.x mechanism
    # the owner preferred): one grab per preview_poll_ms. The v0.9.x
    # frame-driven <<ImageCapture>> path chased the camera's full rate
    # and, at 30-50 ms of main-thread cost per grab on this tablet,
    # made the UI laggy; ~7 fps with a responsive UI feels better.
    proc _preview_tick {} {
        variable cam
        if {!$cam(preview)} { return }
        catch { borg camera image $cam(photo) }
        if {$cam(zoom) ne "1 1" && $cam(photo_disp) ne ""} {
            lassign $cam(zoom) __z __s
            catch { $cam(photo_disp) copy $cam(photo) -zoom $__z $__z -subsample $__s $__s }
        }
        set cam(after) [after [_setting_int preview_poll_ms 150] ::plugins::BeanScanner::_preview_tick]
    }

    # Takes one photo and adds it to the pending set. The camera stays
    # open between shots so several sides of the same bag can be captured;
    # nothing is sent until send_photos.
    proc capture_jpeg {} {
        variable cam
        variable scan
        variable photos
        if {$scan(busy)} {
            set_stage sending [translate "Already working -- please wait."]
            return
        }
        if {!$cam(started)} {
            set_error "Camera is not running."
            return
        }
        set maxp [_setting_int max_photos 6]
        if {[llength $photos] >= $maxp} {
            set_stage preview "All $maxp photo slots are used. Tap Send, or Clear to start over."
            return
        }
        preview_stop
        set_stage capturing "Taking picture [expr {[llength $photos] + 1}]..."
        set delay 0
        if {[_setting flash_mode off] ne "off" && $cam(flash_hw) eq "" \
                && [_is_front_camera]} {
            # Screen flash: FRONT camera only -- the screen faces away
            # from the subject on the back camera, so it never fires
            # there. Light the scene with the screen and give the
            # auto-exposure a moment to adapt.
            _screen_flash_begin
            set delay [_setting_int screen_flash_ms 600]
        }
        if {$delay > 0} {
            # The timer is remembered so a page hide mid-wait cancels it.
            set cam(flash_after) [after $delay ::plugins::BeanScanner::_do_takejpeg]
        } else {
            _do_takejpeg
        }
    }

    proc _do_takejpeg {} {
        variable cam
        set cam(flash_after) ""
        if {!$cam(started)} {
            # The page was hidden (e.g. a flush screen) while waiting.
            _screen_flash_end
            return
        }
        if {[catch { borg camera takejpeg } err]} {
            _screen_flash_end
            set_error "takejpeg failed: $err"
            return
        }
        _poll_jpeg 0
    }

    proc _poll_jpeg {tries} {
        variable cam
        variable photos
        set max [_setting_int capture_retries 24]
        set data ""
        catch { set data [borg camera jpeg] }
        set len [string length $data]
        if {$len > 2000} {
            _screen_flash_end
            set cam(last_bytes) $len
            set limit [_setting_int max_image_bytes 4000000]
            if {$len > $limit} {
                set_error "That photo is [_fmt_bytes $len], over the [_fmt_bytes $limit] limit -- not added. Lower the capture size in Settings."
                _resume_preview
                return
            }
            lappend photos $data
            _resume_preview
            _update_capture_ui
            set n [llength $photos]
            set_stage preview "[_plural $n photo] taken. Capture another side, or tap Send."
            return
        }
        if {$tries >= $max} {
            _screen_flash_end
            set_error "No JPEG returned after [expr {$max * [_setting_int capture_poll_ms 250]}] ms."
            return
        }
        after [_setting_int capture_poll_ms 250] \
            [list ::plugins::BeanScanner::_poll_jpeg [expr {$tries + 1}]]
    }

    # Camera1 halts the preview after a still capture; restarting is
    # harmless when it did not. Errors are logged, never fatal.
    proc _resume_preview {} {
        variable cam
        if {!$cam(open)} { return }
        if {[catch { borg camera start } err]} {
            catch { msg "BeanScanner: preview restart failed: $err" }
        }
        set cam(started) 1
        _metering_apply
        preview_start
    }

    # Send badge / flash button faces on the capture page. The photo
    # count lives in the dark badge inside the Send pill (mock design),
    # shown only while at least one photo is pending.
    proc _update_capture_ui {} {
        variable photos
        set n [llength $photos]
        if {$n > 0} {
            catch { dui item config BeanScanner_capture send_badge_n -text $n }
            catch { dui item show BeanScanner_capture send_badge -initial 1 }
            catch { dui item show BeanScanner_capture send_badge_n -initial 1 }
        } else {
            catch { dui item hide BeanScanner_capture send_badge -initial 1 }
            catch { dui item hide BeanScanner_capture send_badge_n -initial 1 }
        }
        lassign [_flash_button_face] fl_label fl_fill
        catch { dui item config BeanScanner_capture flash_btn -label $fl_label }
        catch { dui item config BeanScanner_capture flash_btn-lbl -fill $fl_fill }
        lassign [_meter_button_face] mt_label mt_fill
        catch { dui item config BeanScanner_capture bsc_meter_btn-lbl -fill $mt_fill }
    }

    proc clear_photos {} {
        variable photos
        set photos [list]
        _update_capture_ui
    }

    # Sends every pending photo as ONE vision request.
    proc send_photos {} {
        variable photos
        variable scan
        if {$scan(busy)} {
            set_stage sending [translate "Already working -- please wait."]
            return
        }
        if {[llength $photos] == 0} {
            set_error "No photos yet -- tap the shutter first."
            return
        }
        # The pending set is kept until the response parses, so a network
        # error never costs the photos -- Send can simply be tapped again.
        camera_close
        send_images $photos
    }

    # ------------------------------------------------------------------
    #  Use Latest Photo (v0.13.0, John Buckman's review of de1app PR #374,
    #  point 5). Fallback path: take the photo with the tablet's own camera
    #  app, then use the newest JPEG in the import folder; it works even if
    #  the app has no CAMERA permission. The photo is shown on the
    #  BeanScanner_import page first and is uploaded only when Send is
    #  tapped there, and the bytes sent are exactly the bytes shown.
    # ------------------------------------------------------------------

    # Finds the newest JPEG in the import folder. Read-only, never sends.
    # Returns a dict: ok 1 with dir, path, mtime and size, or ok 0 with a
    # message (and the file facts when a file was found but is too big).
    proc _newest_import {} {
        set dir [_setting import_dir /sdcard/DCIM/Camera]
        if {![file isdirectory $dir]} {
            return [dict create ok 0 dir $dir msg "Import folder not found: $dir"]
        }
        set files [list]
        catch { set files [lsort -unique [glob -nocomplain -directory $dir *.jpg *.JPG *.jpeg *.JPEG]] }
        if {[llength $files] == 0} {
            return [dict create ok 0 dir $dir msg "No JPEG files in $dir"]
        }
        set newest ""
        set newest_t 0
        foreach f $files {
            set t 0
            catch { set t [file mtime $f] }
            if {$t > $newest_t} { set newest_t $t; set newest $f }
        }
        if {$newest eq ""} {
            return [dict create ok 0 dir $dir msg "Could not determine the newest photo in $dir"]
        }
        set sz 0
        catch { set sz [file size $newest] }
        set r [dict create ok 1 dir $dir path $newest mtime $newest_t size $sz msg ""]
        set limit [_setting_int max_image_bytes 4000000]
        if {$sz > $limit} {
            dict set r ok 0
            dict set r msg "[file tail $newest] is [_fmt_bytes $sz], over the [_fmt_bytes $limit] limit, so it cannot be sent."
        }
        return $r
    }

    # v0.13.3: the channel is closed on a failed read too.
    proc _read_binary {path} {
        set fd [open $path rb]
        if {[catch {
            fconfigure $fd -translation binary
            set data [read $fd]
        } err opts]} {
            catch {close $fd}
            return -options $opts $err
        }
        close $fd
        return $data
    }

    # Full-size decode. A proc of its own so the offline test can stand in
    # for tkimg (the core loads img::jpeg, main.tcl:4). -fast is a bare
    # flag in tkimg's jpeg reader (jpegReadOptions in AndroWish's jpeg.c
    # take no value: "jpeg -fast 1" fails on the "1").
    proc _decode_jpeg {bytes} {
        return [image create photo -data $bytes -format {jpeg -fast}]
    }

    # Drops the page's photo and bytes. Bumping gen makes any fill still
    # queued for an earlier visit a no-op (stale show-hook trap).
    proc _import_clear {} {
        variable import
        incr import(gen)
        foreach {k v} {dir {} path {} mtime 0 size 0 bytes {} ready 0 shown 0} { set import($k) $v }
        catch { dui item config BeanScanner_import bsc_import_photo -image {} }
        if {$import(photo) ne "" && $import(photo) in [image names]} { image delete $import(photo) }
        set import(photo) ""
    }

    proc _import_line {page tag text} {
        catch { dui item config $page $tag -text $text }
    }

    # Load hook body: cheap work only (a glob and a stat) before the page
    # appears; the read and the decode follow in _import_fill, once the
    # page and its "Loading" note are on screen.
    proc _import_prepare {page} {
        variable import
        _import_clear
        set r [_newest_import]
        set import(dir) [dict get $r dir]
        foreach k {path mtime size} {
            if {[dict exists $r $k]} { set import($k) [dict get $r $k] }
        }
        set when ""
        if {$import(mtime) > 0} { set when [_fmt_when $import(mtime)] }
        _import_line $page bsc_import_file   "File: [_pick [expr {$import(path) eq {}}] {none} [file tail $import(path)]]"
        _import_line $page bsc_import_taken  "Taken: [_pick [expr {$when eq {}}] {unknown} $when]"
        _import_line $page bsc_import_size   "Size: [_pick [expr {$import(path) eq {}}] {-} [_fmt_bytes $import(size)]]"
        _import_line $page bsc_import_folder "Folder: $import(dir)"
        catch { dui item enable_or_disable 0 $page bsc_send_photo* -initial 1 }
        if {![dict get $r ok]} {
            _import_line $page bsc_import_note [dict get $r msg]
            _import_line $page bsc_import_status [translate "Nothing can be sent."]
            return
        }
        _import_line $page bsc_import_note [translate "Loading the preview..."]
        _import_line $page bsc_import_status [translate "Check that this is the bag, then tap Send."]
        after 50 [list ::plugins::BeanScanner::_import_fill $import(gen)]
    }

    # v0.13.3 (review of 0.13.0): Send stays disabled unless the photo was
    # shown. A photo that cannot be read, has changed since the page described
    # it, or cannot be decoded is never sendable from here.
    proc _import_fail {page note} {
        _import_line $page bsc_import_note $note
        _import_line $page bsc_import_status [translate "Nothing can be sent."]
    }

    proc _import_fill {gen} {
        variable import
        variable L
        set page BeanScanner_import
        if {$gen != $import(gen) || ![_page_is_current $page]} { return }
        # Paint the page and its "Loading" note before the slow decode.
        update idletasks
        if {$gen != $import(gen) || ![_page_is_current $page]} { return }
        if {[catch { set bytes [_read_binary $import(path)] } err]} {
            _import_fail $page "Could not read [file tail $import(path)]: $err"
            return
        }
        # The bytes must still be the file the page describes (name, time
        # and size were taken in load) and within the size limit.
        set mt 0
        catch { set mt [file mtime $import(path)] }
        if {[string length $bytes] != $import(size) || $mt != $import(mtime)} {
            _import_fail $page [translate "The photo changed while it was loading. Go back and tap Use Latest Photo again."]
            return
        }
        set limit [_setting_int max_image_bytes 4000000]
        if {[string length $bytes] > $limit} {
            _import_fail $page "[file tail $import(path)] is over the [_fmt_bytes $limit] limit, so it cannot be sent."
            return
        }
        set t0 [clock milliseconds]
        set full ""
        set disp ""
        if {[catch {
            set full [_decode_jpeg $bytes]
            set iw [image width $full]
            set ih [image height $full]
            # Fit the box at the photo's own physical pixels: integer
            # subsample only (Tk scales no other way).
            set bw [expr {($L(imp_box_x1) - $L(imp_box_x0) - 2 * $L(md)) / $L(vpx_x)}]
            set bh [expr {($L(imp_box_y1) - $L(imp_box_y0) - 2 * $L(md)) / $L(vpx_y)}]
            set n [expr {max(1, int(ceil(max($iw / $bw, $ih / $bh))))}]
            set disp [image create photo]
            $disp copy $full -subsample $n $n
        } err]} {
            # Free whatever was made; nothing escapes this timer callback.
            foreach img [list $full $disp] {
                if {$img ne "" && $img in [image names]} { image delete $img }
            }
            _import_fail $page [translate "This photo can't be shown, so it can't be sent from here. Take it again with the camera app, or use Scan Bean Bag."]
            catch { msg "BeanScanner: import preview failed: $err" }
            return
        }
        image delete $full
        catch { dui item config $page bsc_import_photo -image $disp }
        # v0.13.4: Send needs the photo actually on the page's image item,
        # read back, not just a config call that went through.
        set on_item ""
        catch { set on_item [dui item cget $page bsc_import_photo -image] }
        if {$on_item ne $disp} {
            image delete $disp
            _import_fail $page [translate "This photo can't be shown, so it can't be sent from here. Take it again with the camera app, or use Scan Bean Bag."]
            catch { msg "BeanScanner: import preview not attached to the page" }
            return
        }
        set import(shown) 1
        set import(bytes) $bytes
        set import(photo) $disp
        _import_line $page bsc_import_note ""
        catch { msg "BeanScanner: import preview ${iw}x${ih} shown at 1/$n, [expr {[clock milliseconds] - $t0}] ms" }
        # Paint the photo now, and enable Send only a moment later: taps made
        # during the decode are already queued, and Tk delivers them as soon
        # as this callback returns. They must land on a disabled Send, not
        # upload a photo that was never on screen.
        update idletasks
        after 300 [list ::plugins::BeanScanner::_import_enable $gen]
    }

    proc _import_enable {gen} {
        variable import
        if {$gen != $import(gen) || ![_page_is_current BeanScanner_import] || $import(bytes) eq ""} { return }
        if {!$import(shown)} { return }
        set import(ready) 1
        catch { dui item enable_or_disable 1 BeanScanner_import bsc_send_photo* -initial 1 }
    }

    # Send on the import page: exactly the bytes behind the preview, and only
    # once that preview has been on screen (import(ready)).
    proc _import_send {} {
        variable import
        variable scan
        if {$scan(busy)} {
            set_stage sending [translate "Already working -- please wait."]
            return
        }
        if {!$import(ready) || !$import(shown) || $import(bytes) eq ""} {
            catch { msg "BeanScanner: import Send ignored, no photo shown yet" }
            return
        }
        clear_result
        send_image $import(bytes)
    }

    proc _fmt_bytes {n} {
        if {$n >= 1048576} { return "[format %.1f [expr {$n / 1048576.0}]] MB" }
        if {$n >= 1024}    { return "[expr {$n / 1024}] kB" }
        return "$n B"
    }

    # ==================================================================
    #  Encoding helpers
    # ==================================================================

    proc _b64 {bytes} {
        set out ""
        if {![catch { set out [binary encode base64 $bytes] }]} {
            return [string map {"\n" "" "\r" ""} $out]
        }
        if {[catch {
            package require base64
            set out [::base64::encode -maxlen 0 $bytes]
        } err]} {
            error "base64 encoding unavailable: $err"
        }
        return [string map {"\n" "" "\r" ""} $out]
    }

    # JSON string literal. Everything outside printable ASCII becomes \uXXXX
    # so the request body stays pure ASCII and no charset negotiation is
    # needed on the way out.
    proc _jstr {s} {
        set out ""
        foreach ch [split $s ""] {
            switch -exact -- $ch {
                "\"" { append out "\\\"" ; continue }
                "\\" { append out "\\\\" ; continue }
                "\n" { append out "\\n"  ; continue }
                "\r" { append out "\\r"  ; continue }
                "\t" { append out "\\t"  ; continue }
            }
            scan $ch %c code
            if {$code < 32 || $code > 126} {
                append out [format {\u%04x} $code]
            } else {
                append out $ch
            }
        }
        return "\"$out\""
    }

    proc _prompt_text {} {
        return [join {
            "You are reading one or more photographs of the SAME bag of roasted coffee beans, taken from different sides of the bag."
            "Combine the information printed across all of the photographs into one answer."
            "Extract only what is actually printed on the bag."
            "Reply with a single JSON object and nothing else - no prose, no markdown, no code fences."
            "Use exactly these keys: roaster, bean, roast_date, roast_level, origin, process, varietal, notes."
            "roaster is the roasting company. bean is the coffee's name or blend name."
            "roast_date must be YYYY-MM-DD; if only a roast week or month is printed, use the first day of it."
            "roast_level is one of Light, Medium-Light, Medium, Medium-Dark, Dark, or Omniroast, whichever the bag states or clearly implies."
            "origin is the country and region. process is e.g. Washed, Natural, Honey, Anaerobic."
            "varietal is the cultivar. notes is the printed tasting notes, comma separated."
            "Use null for anything not legible or not printed. Never guess and never invent a value."
        } " "]
    }

    # ==================================================================
    #  Vision API request (Anthropic or OpenAI, switchable)
    # ==================================================================

    proc send_image {jpeg_bytes} {
        send_images [list $jpeg_bytes]
    }

    proc send_images {jpeg_list} {
        variable scan
        set key [api_key]
        if {$key eq ""} {
            set_error "No API key. Add one in Settings > API Key, or put it in [_key_file [_setting provider anthropic]]."
            return
        }
        # Never fall back to an unchecked connection.
        set ca [_ca_file]
        if {$ca eq "" || ![file readable $ca]} {
            set_error "The app's certificate list (allcerts.pem) was not found, so nothing was sent."
            return
        }
        set b64s [list]
        set total 0
        foreach jpeg_bytes $jpeg_list {
            incr total [string length $jpeg_bytes]
            if {[catch { lappend b64s [_b64 $jpeg_bytes] } err]} {
                set_error $err
                return
            }
        }
        set provider [_setting provider anthropic]
        set model [model_id]
        set n [llength $b64s]
        set_stage sending "Sending [_plural $n photo] ([_fmt_bytes $total]) to $model..."

        if {$provider eq "openai"} {
            set url  "bsapi://api.openai.com/v1/chat/completions"
            set headers [list Authorization "Bearer $key"]
            set body [_openai_body $model $b64s]
        } else {
            set url  "bsapi://api.anthropic.com/v1/messages"
            set headers [list x-api-key $key anthropic-version "2023-06-01"]
            set body [_anthropic_body $model $b64s]
        }

        if {[catch { _post_json $url $headers $body } err]} {
            set_error "Request failed: $err"
        }
    }

    proc _anthropic_body {model b64list} {
        set prompt [_jstr [_prompt_text]]
        set mt [_setting_int max_tokens 1500]
        set imgs ""
        foreach b64 $b64list {
            if {$imgs ne ""} { append imgs "," }
            append imgs "{\"type\":\"image\",\"source\":{\"type\":\"base64\",\"media_type\":\"image/jpeg\",\"data\":\"$b64\"}}"
        }
        return "{\"model\":[_jstr $model],\"max_tokens\":$mt,\"messages\":\[{\"role\":\"user\",\"content\":\[$imgs,{\"type\":\"text\",\"text\":$prompt}\]}\]}"
    }

    # No output-token cap is sent to OpenAI on purpose: the parameter name
    # differs across their model generations (max_tokens vs
    # max_completion_tokens) and the expected reply is a short JSON object
    # well under any default.
    proc _openai_body {model b64list} {
        set prompt [_jstr [_prompt_text]]
        set imgs ""
        foreach b64 $b64list {
            append imgs ",{\"type\":\"image_url\",\"image_url\":{\"url\":\"data:image/jpeg;base64,$b64\"}}"
        }
        return "{\"model\":[_jstr $model],\"messages\":\[{\"role\":\"user\",\"content\":\[{\"type\":\"text\",\"text\":$prompt}$imgs\]}\]}"
    }

    # ------------------------------------------------------------------
    #  HTTPS transport (v0.12.2, John Buckman's review of de1app PR #374)
    #
    #  The API hosts need SNI, which the app's own https registration
    #  (main.tcl: ::tls::socket -require true -cafile [homedir]/allcerts.pem)
    #  does not send. Rather than replace that registration or set tls::init
    #  defaults (both global), requests go through a private URL scheme,
    #  bsapi://, that only this plugin uses. Its socket command opens a plain
    #  socket and stacks TLS on it with the app's own verification options
    #  plus -servername for that one connection. This plugin never registers,
    #  re-registers or unregisters https and never calls tls::init.
    # ------------------------------------------------------------------

    # The app's certificate list. It is a shipped file, so it lives under
    # the code root, exactly where main.tcl reads it.
    proc _ca_file {} {
        if {[llength [info commands ::homedir]]} {
            return [file join [::homedir] allcerts.pem]
        }
        return ""
    }

    # Socket command of the bsapi scheme. http::geturl calls it as
    # `_api_socket -async ?-myaddr addr? host port` (http.tcl, geturl:
    # `eval $defcmd $sockopts $targetAddr`). Same socket + tls::import
    # pattern as the core-bundled mqtt plugin (plugins/mqtt/plugin.tcl,
    # create_socket). tls::import never reads tls::init defaults, so another
    # plugin's tls::init cannot change these options. tls 1.6.9 checks the
    # certificate chain, not the host name. Do not use -autoservername: in
    # AndroWish's tls 1.6.9 that branch of tls::socket drops every option.
    # v0.13.1: TLS 1.2 or newer only (the floor v0.12.1 set globally through
    # tls::init, now for these connections alone), and -command _tls_cb.
    proc _api_socket {args} {
        variable api_hosts
        set host [lindex $args end-1]
        if {$host ni $api_hosts} {
            return -code error "Bean Scanner only connects to [join $api_hosts { or }], not '$host'"
        }
        set ca [_ca_file]
        if {$ca eq "" || ![file readable $ca]} {
            return -code error "certificate list not found: '$ca'"
        }
        set chan [::socket {*}$args]
        if {[catch {::tls::import $chan -require 1 -cafile $ca -servername $host \
                -ssl2 0 -ssl3 0 -tls1 0 -tls1.1 0 \
                -command ::plugins::BeanScanner::_tls_cb} err]} {
            # Keep the import error even if closing fails too.
            if {$chan in [chan names]} { catch {close $chan} }
            return -code error $err
        }
        return $chan
    }

    # v0.13.1: tls -command callback, the core-bundled mqtt plugin's
    # tls_callback pattern. "verify" returns tls's own verdict unchanged
    # ($status), so the chain check is exactly the one -require 1 makes.
    # "error" hands the TLS reason to http::registerError, the hook http 2.9
    # has for TclTLS (http.tcl, Connected: "https handshake errors come
    # here"), so ::http::error names it instead of "failed to use socket".
    # Without a callback tls raises it as a background error, which the
    # app's bgerror passes on to Tk's modal error dialog (logging.tcl
    # _logging_bgerror). "info" (handshake progress) is ignored.
    proc _tls_cb {option args} {
        switch -- $option {
            verify {
                lassign $args chan depth cert status err
                return $status
            }
            error {
                lassign $args chan msg
                if {[llength [info commands ::http::registerError]]} {
                    ::http::registerError $chan $msg
                }
            }
        }
        return
    }

    # The app's https handler as http::register stored it ({port command}),
    # or "" when none is registered. Read-only; `info exists` never throws,
    # also when visualizer_upload has just unregistered https.
    proc _https_handler {} {
        if {[info exists ::http::urlTypes(https)]} { return $::http::urlTypes(https) }
        return ""
    }

    # For Diagnostics. Other code (visualizer_upload, log_upload,
    # print_the_shot) re-registers https on its own, so "replaced" does not
    # by itself mean anything is wrong; the per-request check below is the
    # one that speaks for this plugin.
    proc _https_state {} {
        set h [_https_handler]
        if {$h eq ""} { return "absent" }
        if {[llength [info commands ::homedir]]} {
            set core [list 443 [list ::tls::socket -require true -cafile "[::homedir]/allcerts.pem"]]
            if {$h eq $core} { return "present, as main.tcl registers it" }
        }
        return "present, re-registered since startup by other code"
    }

    # Asynchronous POST: -command keeps the Tk event loop alive so the tablet
    # UI does not freeze (and Android does not flag the app as unresponsive)
    # while a multi-megabyte upload is in flight.
    proc _post_json {url headers body} {
        variable scan
        variable last_http
        variable https_before
        set last_http ""
        # Idempotent; touches only urlTypes(bsapi).
        ::http::register bsapi 443 ::plugins::BeanScanner::_api_socket
        set https_before [_https_handler]
        set tmo [_setting_int request_timeout_ms 90000]
        set scan(busy) 1
        set scan(token) [::http::geturl $url \
            -headers $headers \
            -method POST \
            -type "application/json" \
            -query $body \
            -binary 1 \
            -timeout $tmo \
            -command ::plugins::BeanScanner::_on_http_done]
    }

    proc _on_http_done {token} {
        variable scan
        variable last_http
        variable https_before
        variable https_check
        set scan(busy) 0
        set scan(token) ""
        set status ""
        set code 0
        set data ""
        set herr ""
        # Everything is read before cleanup: afterwards the token is gone and
        # a certificate failure would look like a plain network error.
        catch { set status [::http::status $token] }
        catch { set code   [::http::ncode $token] }
        catch { set data   [::http::data $token] }
        # v0.14.1: JSON is UTF-8, but the reply names no charset, so http
        # decoded it as Latin-1 and accented letters came out as two wrong
        # ones. -binary 1 on the request gives the raw bytes; they are decoded
        # here, once, before anything redacts, cuts or parses them. Never one
        # without the other: a reply that does name its charset would then be
        # decoded twice.
        set nbytes [string length $data]
        set data [encoding convertfrom utf-8 $data]
        catch { set herr   [lindex [::http::error $token] 0] }
        # v0.13.3: drop any TLS reason _tls_cb registered for this socket
        # that http did not consume (only Connected reads it); the entry
        # would otherwise stay in http's table for the session.
        if {[llength [info commands ::http::registerError]] && [info exists ${token}(sock)]} {
            ::http::registerError [set ${token}(sock)] {}
        }
        catch { ::http::cleanup $token }
        set herr [_redact $herr]
        set last_http "status=$status code=$code bytes=$nbytes"
        if {$herr ne ""} { append last_http " error=$herr" }

        # Did the app's https handler stay as it was while this request ran?
        if {[_https_handler] eq $https_before} { set same yes } else { set same no }
        set https_check $same
        catch { msg "BeanScanner: app https handler unchanged by this request: $same ([_https_state])" }

        if {$status eq "timeout"} {
            set_error "The request timed out. Increase the timeout or lower the capture size."
            return
        }
        if {$status ne "ok"} {
            if {$herr ne ""} {
                set_error "Could not reach the API: $herr"
            } else {
                set_error "HTTP $status. Check the tablet's network connection."
            }
            return
        }
        if {$code < 200 || $code >= 300} {
            set_error "API returned HTTP $code: [_short $data 300]"
            return
        }
        _handle_response $data
    }

    # v0.13.2: redacts BEFORE it truncates. Cut first, a configured key
    # split at the boundary no longer matched _redact's exact-match map.
    proc _short {s n} {
        set s [_redact $s]
        set s [string map {"\n" " " "\r" " "} $s]
        if {[string length $s] > $n} { return "[string range $s 0 $n]..." }
        return $s
    }

    # ==================================================================
    #  Response parsing
    # ==================================================================

    proc _handle_response {raw} {
        variable last_raw
        # Kept only for Diagnostics, so it is stored redacted.
        set last_raw [_redact $raw]
        if {[catch { set text [_extract_text $raw] } err]} {
            set_error "Could not read the API response: $err"
            return
        }
        if {[string trim $text] eq ""} {
            set_error "The model returned no text. Try again with a sharper photo."
            return
        }
        if {[catch { set fields [_parse_fields $text] } err]} {
            set_error "The model did not return usable JSON: $err"
            return
        }
        _store_fields $fields
        # The scan succeeded, so the pending photos have served their
        # purpose (they are kept across send errors so Send can be retried).
        clear_photos
        set_stage done "Bag read."
        open_page BeanScanner_review
    }

    # Anthropic: content is a list of blocks; take the first "text" block
    # (thinking blocks may precede it and carry no text). OpenAI:
    # choices[0].message.content is the string.
    proc _extract_text {raw} {
        set d [::json::json2dict $raw]
        if {[dict exists $d content]} {
            foreach block [dict get $d content] {
                if {[catch { set t [dict get $block type] }]} { continue }
                if {$t eq "text" && [dict exists $block text]} {
                    set txt [dict get $block text]
                    if {[string trim $txt] ne ""} { return $txt }
                }
            }
        }
        if {[dict exists $d choices]} {
            set choices [dict get $d choices]
            if {[llength $choices] > 0} {
                set first [lindex $choices 0]
                if {[dict exists $first message content]} {
                    return [dict get $first message content]
                }
            }
        }
        if {[dict exists $d error message]} {
            error [dict get $d error message]
        }
        error "unrecognized response shape"
    }

    # Strip markdown fences and any prose around the JSON object, then parse.
    proc _parse_fields {text} {
        set t [string trim $text]
        regsub -all {```[a-zA-Z]*} $t "" t
        regsub -all {```} $t "" t
        set start [string first "\{" $t]
        set end   [string last  "\}" $t]
        if {$start < 0 || $end <= $start} {
            error "no JSON object in: [_short $t 160]"
        }
        set t [string range $t $start $end]
        return [::json::json2dict $t]
    }

    proc _dget {d k} {
        if {![dict exists $d $k]} { return "" }
        set v [string trim [dict get $d $k]]
        set blanks [list null none "n/a" unknown "not printed" "not legible" "not specified"]
        if {[lsearch -exact $blanks [string tolower $v]] >= 0} { return "" }
        return $v
    }

    proc _store_fields {d} {
        variable scan
        foreach k {roaster bean roast_date roast_level origin process varietal notes} {
            set scan($k) [_dget $d $k]
        }
        set scan(have_result) 1
    }

    proc clear_result {} {
        variable scan
        foreach k {roaster bean roast_date roast_level origin process varietal notes} {
            set scan($k) ""
        }
        set scan(have_result) 0
    }

    # Composed bean_notes: origin / process / varietal, then tasting notes.
    proc composed_notes {} {
        variable scan
        set parts [list]
        foreach k {origin process varietal} {
            if {$scan($k) ne ""} { lappend parts $scan($k) }
        }
        set head [join $parts " | "]
        if {$scan(notes) ne "" && $head ne ""} { return "$head\n$scan(notes)" }
        if {$scan(notes) ne ""} { return $scan(notes) }
        return $head
    }

    # ==================================================================
    #  Status / error reporting
    # ==================================================================

    proc set_stage {stage text} {
        variable scan
        set text [_redact $text]
        set scan(stage) $stage
        set scan(status) $text
        catch { dui item config BeanScanner_capture scan_status -text $text }
        catch { dui item config BeanScanner_import bsc_import_status -text $text }
        catch { msg "BeanScanner: $stage - $text" }
    }

    proc set_error {text} {
        variable scan
        variable last_error
        set text [_redact $text]
        set last_error $text
        set scan(busy) 0
        set scan(stage) error
        set scan(status) $text
        catch { dui item config BeanScanner_capture scan_status -text $text }
        catch { dui item config BeanScanner_import bsc_import_status -text $text }
        catch { msg -ERROR "BeanScanner: $text" }
        catch { borg toast "Bean Scanner: $text" 1 }
    }

    # ==================================================================
    #  DYE integration (the only write this plugin performs)
    # ==================================================================

    proc dye_available {} {
        if {[info procs ::plugins::DYE::shots::source_next_from] eq ""} { return 0 }
        if {[info procs ::plugins::DYE::shots::get_next] eq ""} { return 0 }
        return 1
    }

    # Maps the scanned values onto the app's bean metadata fields.
    #
    # A scan describes ONE bag, so with "Overwrite existing" on, every
    # enabled field is written -- including the ones the bag does not state,
    # which are written as EMPTY. Skipping empties (as v0.1.x did) left the
    # previous bag's roaster sitting next to the new bag's bean name, which
    # is then saved to shot history as a record of a bag that never existed.
    #
    # With "Overwrite existing" off the intent is the opposite -- fill only
    # what is currently blank -- so nothing is ever cleared in that mode.
    #
    # Guard: if the scan recognized nothing at all, no write happens, so a
    # failed read can never wipe the next-shot description.
    proc apply_to_dye {} {
        variable scan
        if {!$scan(have_result)} {
            set_error "Nothing to apply -- scan a bag first."
            return 0
        }
        if {![dye_available]} {
            set_error "DYE is not loaded. Enable the DYE plugin in Settings > App > Extensions."
            return 0
        }

        if {[catch { array set nx [::plugins::DYE::shots::get_next] } err]} {
            set_error "Could not read DYE's next shot: $err"
            return 0
        }
        # get_next leaves clock empty; source_next_from compares it numerically.
        set nx(clock) 0

        set proposed [list \
            bean_brand  $scan(roaster) \
            bean_type   $scan(bean) \
            roast_date  $scan(roast_date) \
            roast_level $scan(roast_level) \
            bean_notes  [composed_notes]]

        # Refuse to write when the scan produced nothing at all -- otherwise
        # a failed read would clear the whole next-shot description.
        set recognized 0
        foreach {field value} $proposed {
            if {$value ne ""} { set recognized 1; break }
        }
        if {!$recognized} {
            set_error "Nothing was recognized on the bag, so nothing was changed. Try again with a sharper, better-lit photo."
            return 0
        }

        set fields [list]
        set cleared [list]
        set overwrite [_is_true overwrite_existing]
        foreach {field value} $proposed {
            if {![_is_true apply_$field]} { continue }
            if {$overwrite} {
                # Write every enabled field, empty ones included: this bag
                # does not have that detail, so neither should the shot.
                if {$value eq "" && [info exists nx($field)] \
                        && [string trim $nx($field)] ne ""} {
                    lappend cleared $field
                }
                set nx($field) $value
                lappend fields $field
            } else {
                if {$value eq ""} { continue }
                if {[info exists nx($field)] && [string trim $nx($field)] ne ""} {
                    continue
                }
                set nx($field) $value
                lappend fields $field
            }
        }

        if {[llength $fields] == 0} {
            if {!$overwrite} {
                set_error "Overwrite existing is off and every field already has a value, so nothing was changed."
            } else {
                set_error "Nothing to apply: no field is enabled in Apply To Next Shot."
            }
            return 0
        }

        if {[catch { ::plugins::DYE::shots::source_next_from {} nx $fields } err]} {
            set_error "DYE rejected the update: $err"
            return 0
        }
        catch {
            if {[llength $cleared] > 0} {
                msg "BeanScanner: applied to DYE next shot: $fields (cleared: $cleared)"
            } else {
                msg "BeanScanner: applied to DYE next shot: $fields"
            }
        }
        catch { borg toast [translate "Bean details sent to your next shot"] 1 }
        return 1
    }
}

# ======================================================================
#  Pages
# ======================================================================

namespace eval ::dui::pages::BeanScanner_settings {

    proc setup {} {
        set page [namespace tail [namespace current]]
        upvar #0 ::plugins::BeanScanner::L L
        ::plugins::BeanScanner::_page_bg $page
        set lx $L(left_x)
        set rx $L(right_x)
        set cx $L(center_x)

        dui add dtext $page $cx $L(header_title_y) -tags page_title \
            -text [translate "Bean Scanner"] -font $L(font_title) \
            -width $L(content_w) -fill $L(fg_title) -anchor center -justify center
        dui add dtext $page $cx $L(header_subtitle_y) -tags subtitle \
            -text [translate "Photograph a bag, confirm what the AI reads, send it to your next shot."] \
            -font $L(font_caption) -width $L(content_w) -fill $L(fg_muted) \
            -anchor center -justify center

        # v0.5.0: theme toggle, top-right corner (the design system's
        # mode-button slot; same placement as MaintenanceTracker's).
        set th_y1 [expr {int(round(11 * $L(scale)))}]
        dui add dbutton $page [expr {$rx - $L(btn_h)}] $th_y1 \
            $rx [expr {$th_y1 + $L(btn_h)}] \
            -tags btn_theme -label [::plugins::BeanScanner::_theme_button_face] \
            -command [list ::plugins::BeanScanner::_tap $page btn_theme ::plugins::BeanScanner::toggle_theme] \
            -label_font [expr {$L(have_icons) ? $L(font_icon) : $L(font_button)}] \
            -style bsc_btn

        set col_w $L(sec_col_w)
        set c2x $L(sec_col2_x)
        set scan_h  [expr {2 * $L(sec_pad) + $L(sec_title_h) + $L(md) + 3 * $L(btn_h) + 2 * $L(md)}]
        set two_h   [expr {2 * $L(sec_pad) + $L(sec_title_h) + $L(md) + 2 * $L(row_pitch) - $L(md)}]
        set three_h [expr {2 * $L(sec_pad) + $L(sec_title_h) + $L(md) + 3 * $L(row_pitch) - $L(md)}]

        # ---- LEFT: actions, then what gets applied ----
        set y0 $L(sec_top)
        set ry [::plugins::BeanScanner::_sec_card $page sec_scan $lx $y0 $col_w $scan_h "Scan"]
        set bx1 [expr {$lx + $L(sec_pad)}]
        set bx2 [expr {$lx + $col_w - $L(sec_pad)}]
        foreach {label cmd} {
            "Scan Bean Bag"    "::plugins::BeanScanner::open_page BeanScanner_capture"
            "Use Latest Photo" "::plugins::BeanScanner::start_import"
            "Last Result"      "::plugins::BeanScanner::open_page BeanScanner_review"
        } {
            set tag [string map {" " _} [string tolower $label]]
            # v0.11.0 (F10): Scan Bean Bag is the page's one primary action.
            set style bsc_btn
            if {[::plugins::BeanScanner::_btn_role $page $tag] eq "primary"} { set style bsc_btn_primary }
            dui add dbutton $page $bx1 $ry $bx2 [expr {$ry + $L(btn_h)}] \
                -tags $tag -label [translate $label] \
                -command [list ::plugins::BeanScanner::_tap $page $tag $cmd] \
                -label_font $L(font_button) -style $style
            set ry [expr {$ry + $L(btn_h) + $L(md)}]
        }

        set y0 [expr {$y0 + $scan_h + $L(sec_gap)}]
        _rows_card $page sec_apply $lx $y0 $col_w $two_h "Apply To Next Shot" {
            notes     "Include bag notes" notes_value     "Toggle" toggle_notes
            overwrite "Overwrite existing" overwrite_value "Toggle" toggle_overwrite
        }

        # ---- RIGHT: provider, then camera ----
        _rows_card $page sec_ai $c2x $L(sec_top) $col_w $three_h "AI Provider" {
            provider "Provider"  provider_value "Switch" toggle_provider
            model    "Model"     model_value    "Change" cycle_model
            apikey   "API key"   apikey_value   "Set"    open_apikey
        }
        set y0 [expr {$L(sec_top) + $three_h + $L(sec_gap)}]
        _rows_card $page sec_cam $c2x $y0 $col_w $two_h "Camera" {
            camera   "Camera"       camera_value  "Switch" toggle_camera
            capsize  "Capture size" capsize_value "Change" cycle_capture_size
        }

        # ---- Bottom bar ----
        dui add dbutton $page $lx $L(bar_y0) [expr {$lx + $L(btn_w_std)}] $L(bar_y1) \
            -tags page_done -label [translate "Done"] \
            -command [list ::plugins::BeanScanner::_tap $page page_done ::dui::pages::BeanScanner_settings::page_done] \
            -label_font $L(font_button) -style bsc_btn
        set b2 [expr {$rx - $L(btn_w_std)}]
        dui add dbutton $page $b2 $L(bar_y0) $rx $L(bar_y1) \
            -tags page_help -label [translate "Help"] \
            -command [list ::plugins::BeanScanner::_tap $page page_help {::plugins::BeanScanner::open_page BeanScanner_help}] \
            -label_font $L(font_button) -style bsc_btn
        set b1 [expr {$b2 - $L(md) - $L(btn_w_wide)}]
        dui add dbutton $page $b1 $L(bar_y0) [expr {$b1 + $L(btn_w_wide)}] $L(bar_y1) \
            -tags page_diag -label [translate "Diagnostics"] \
            -command [list ::plugins::BeanScanner::_tap $page page_diag {::plugins::BeanScanner::open_page BeanScanner_diagnostics}] \
            -label_font $L(font_button) -style bsc_btn
    }

    # label / value / optional right-aligned button, inside a section card.
    proc _rows_card {page tag x y w h title rows} {
        upvar #0 ::plugins::BeanScanner::L L
        set ry [::plugins::BeanScanner::_sec_card $page $tag $x $y $w $h $title]
        set lab_x [expr {$x + $L(sec_pad)}]
        set val_x [expr {$x + $L(sec_value_dx)}]
        set btn_x2 [expr {$x + $w - $L(sec_pad)}]
        set btn_x1 [expr {$btn_x2 - $L(sec_btn_w)}]
        set val_w [expr {$btn_x1 - $L(lg) - $val_x}]
        set row 0
        foreach {key label value_tag btn_label btn_cmd} $rows {
            set y1 [expr {$ry + $row * $L(row_pitch)}]
            set mid [expr {$y1 + $L(btn_h) / 2}]
            # A row without a button gives its value the full width to the
            # card edge; otherwise a long value (e.g. a model id) wraps onto
            # a second line and collides with the next row.
            if {$btn_label ne "" && $btn_cmd ne ""} {
                set this_val_w $val_w
            } else {
                set this_val_w [expr {$btn_x2 - $val_x}]
            }
            dui add dtext $page $lab_x $mid -tags ${key}_label -text [translate $label] \
                -font $L(font_body) -width $L(sec_label_w) -fill $L(on_card_label) \
                -anchor w -justify left
            dui add dtext $page $val_x $mid -tags $value_tag -text "" \
                -font $L(font_primary) -width $this_val_w -fill $L(on_card_value) -anchor w -justify left
            if {$btn_label ne "" && $btn_cmd ne ""} {
                dui add dbutton $page $btn_x1 $y1 $btn_x2 [expr {$y1 + $L(btn_h)}] \
                    -tags ${key}_btn -label [translate $btn_label] \
                    -command [list ::plugins::BeanScanner::_tap $page ${key}_btn ::dui::pages::BeanScanner_settings::$btn_cmd] \
                    -label_font $L(font_button) -style bsc_btn
            }
            incr row
        }
    }

    # v0.10.1 (F22): values are written before the page appears; show keeps
    # the navigation bookkeeping and repeats the refresh.
    proc load {page_to_hide page_to_show args} {
        return [::plugins::BeanScanner::_page_load "settings page" $page_to_show {
            ::plugins::BeanScanner::apply_defaults
            refresh $page_to_show
            # v0.14.0: opening Settings brings the model list up to date
            # (asynchronous; the row repaints when the reply arrives).
            ::plugins::BeanScanner::models_refresh 600
        }]
    }

    proc show {page_to_hide page_to_show} {
        ::plugins::BeanScanner::_capture_return_page $page_to_hide
        # Reached through the settings page, so sub-pages should hand back
        # here rather than jumping past it.
        set ::plugins::BeanScanner::_entered_at_subpage 0
        if {![::plugins::BeanScanner::_page_is_current $page_to_show]} { return }
        ::plugins::BeanScanner::apply_defaults
        refresh $page_to_show
    }

    proc refresh {page} {
        set p [::plugins::BeanScanner::_setting provider anthropic]
        set pname [::plugins::BeanScanner::_pick [expr {$p eq "openai"}] "OpenAI" "Anthropic"]
        catch { dui item config $page provider_value -text $pname }
        catch { dui item config $page model_value -text \
            [::plugins::BeanScanner::model_label [::plugins::BeanScanner::model_choice]] }
        switch -- [::plugins::BeanScanner::api_key_source] {
            settings { set ks [translate "Set"] }
            file       { set ks [translate "From file"] }
            file_empty { set ks [translate "File empty"] }
            default    { set ks [translate "Missing"] }
        }
        catch { dui item config $page apikey_value -text $ks }
        catch { dui item config $page camera_value -text \
            [string totitle [::plugins::BeanScanner::_setting camera_pref front]] }
        catch { dui item config $page capsize_value -text \
            [::plugins::BeanScanner::_setting capture_size 1600x1200] }
        catch { dui item config $page notes_value -text [_onoff apply_bean_notes] }
        catch { dui item config $page overwrite_value -text [_onoff overwrite_existing] }
        # v0.5.0: theme button face follows the effective theme.
        catch { dui item config $page btn_theme \
            -label [::plugins::BeanScanner::_theme_button_face] }
    }

    proc _onoff {key} {
        if {[::plugins::BeanScanner::_is_true $key]} { return [translate "On"] }
        return [translate "Off"]
    }

    proc _toggle {key} {
        if {[::plugins::BeanScanner::_is_true $key]} {
            set ::plugins::BeanScanner::settings($key) 0
        } else {
            set ::plugins::BeanScanner::settings($key) 1
        }
        ::plugins::BeanScanner::save_settings
        refresh BeanScanner_settings
    }

    proc toggle_notes {}     { _toggle apply_bean_notes }
    proc toggle_overwrite {} { _toggle overwrite_existing }

    proc toggle_provider {} {
        if {[::plugins::BeanScanner::_setting provider anthropic] eq "anthropic"} {
            set ::plugins::BeanScanner::settings(provider) openai
        } else {
            set ::plugins::BeanScanner::settings(provider) anthropic
        }
        ::plugins::BeanScanner::save_settings
        refresh BeanScanner_settings
    }

    proc toggle_camera {} {
        set values {front back auto}
        set cur [::plugins::BeanScanner::_setting camera_pref front]
        set idx [lsearch -exact $values $cur]
        if {$idx < 0} { set idx 0 }
        set ::plugins::BeanScanner::settings(camera_pref) \
            [lindex $values [expr {($idx + 1) % [llength $values]}]]
        ::plugins::BeanScanner::save_settings
        refresh BeanScanner_settings
    }

    proc cycle_capture_size {} {
        set values {640x480 1024x768 1280x960 1600x1200 2048x1536}
        set cur [::plugins::BeanScanner::_setting capture_size 1600x1200]
        set idx [lsearch -exact $values $cur]
        if {$idx < 0} { set idx 2 }
        set ::plugins::BeanScanner::settings(capture_size) \
            [lindex $values [expr {($idx + 1) % [llength $values]}]]
        ::plugins::BeanScanner::save_settings
        refresh BeanScanner_settings
    }

    # v0.12.0: cycle the current provider's model list; the choice is
    # saved per provider (model_anthropic / model_openai).
    proc cycle_model {} {
        set p [::plugins::BeanScanner::_setting provider anthropic]
        if {$p ne "openai"} { set p anthropic }
        set values [::plugins::BeanScanner::model_choices $p]
        set cur [::plugins::BeanScanner::model_choice]
        set idx [lsearch -exact $values $cur]
        set ::plugins::BeanScanner::settings(model_$p) \
            [lindex $values [expr {($idx + 1) % [llength $values]}]]
        ::plugins::BeanScanner::save_settings
        refresh BeanScanner_settings
    }

    proc open_apikey {} { ::plugins::BeanScanner::open_page BeanScanner_apikey }

    proc page_done {} {
        ::plugins::BeanScanner::save_settings
        ::plugins::BeanScanner::_exit_settings
    }
}

namespace eval ::dui::pages::BeanScanner_apikey {
    # The entry sits in the top half of the screen: the Android keyboard
    # covers the bottom half.
    variable key_text ""

    proc setup {} {
        set page [namespace tail [namespace current]]
        upvar #0 ::plugins::BeanScanner::L L
        ::plugins::BeanScanner::_page_bg $page
        set lx $L(left_x)
        set rx $L(right_x)
        set cx $L(center_x)

        dui add dtext $page $cx $L(header_title_y) -tags page_title \
            -text [translate "API Key"] -font $L(font_title) \
            -width $L(content_w) -fill $L(fg_title) -anchor center -justify center
        dui add dtext $page $cx $L(header_subtitle_y) -tags subtitle \
            -text [translate "A ChatGPT or Claude subscription is not API access -- create a key with pay-as-you-go credit."] \
            -font $L(font_caption) -width $L(content_w) -fill $L(fg_muted) \
            -anchor center -justify center

        set y $L(list_top)
        dui add dtext $page $lx $y -tags provider_label -text "" \
            -font $L(font_primary) -width $L(content_w) -fill $L(fg_body) \
            -anchor w -justify left

        set y [expr {$y + $L(row_pitch)}]
        dui add entry $page $lx $y -tags key_entry \
            -textvariable ::dui::pages::BeanScanner_apikey::key_text \
            -width 46 -font $L(font_body) -canvas_anchor w \
            -borderwidth 1 -bg $L(entry_bg) -foreground $L(entry_fg) -relief flat

        set y [expr {$y + $L(row_pitch)}]
        dui add dtext $page $lx $y -tags key_help \
            -text [translate "Alternatively, put the key in api_key_anthropic.txt or api_key_openai.txt in the plugin's data folder on the tablet (Diagnostics shows the path) -- easier than typing it here. The settings entry wins when both exist."] \
            -font $L(font_caption) -width $L(content_w) -fill $L(fg_muted) \
            -anchor nw -justify left

        dui add dbutton $page $lx $L(bar_y0) [expr {$lx + $L(btn_w_std)}] $L(bar_y1) \
            -tags page_done -label [translate "Save"] \
            -command [list ::plugins::BeanScanner::_tap $page page_done ::dui::pages::BeanScanner_apikey::page_done] \
            -label_font $L(font_button) -style bsc_btn
        dui add dbutton $page [expr {$rx - $L(btn_w_std)}] $L(bar_y0) $rx $L(bar_y1) \
            -tags page_clear -label [translate "Clear"] \
            -command [list ::plugins::BeanScanner::_tap $page page_clear ::dui::pages::BeanScanner_apikey::clear_key] \
            -label_font $L(font_button) -style bsc_btn
    }

    # v0.10.1 (F22): the key and provider line are written before the page
    # appears, so the entry never shows the last visit's text.
    proc load {page_to_hide page_to_show args} {
        return [::plugins::BeanScanner::_page_load "API key page" $page_to_show {
            _refresh $page_to_show
        }]
    }

    proc show {page_to_hide page_to_show} {
        if {![::plugins::BeanScanner::_page_is_current $page_to_show]} { return }
        _refresh $page_to_show
    }

    proc _refresh {page} {
        variable key_text
        set p [::plugins::BeanScanner::_setting provider anthropic]
        set key_text [::plugins::BeanScanner::_setting api_key_$p ""]
        if {$p eq "openai"} {
            set pname "OpenAI"
        } else {
            set pname "Anthropic"
        }
        catch { dui item config $page provider_label \
            -text "[translate {Key for}] $pname" }
    }

    proc clear_key {} {
        variable key_text
        set key_text ""
    }

    proc page_done {} {
        variable key_text
        set p [::plugins::BeanScanner::_setting provider anthropic]
        set ::plugins::BeanScanner::settings(api_key_$p) [string trim $key_text]
        ::plugins::BeanScanner::save_settings
        ::plugins::BeanScanner::_exit_subpage
    }
}

namespace eval ::dui::pages::BeanScanner_capture {

    # v0.8.0: camera-app layout. Full-bleed preview on black, floating
    # circular controls (Tk has no alpha, so they are solid dark), the
    # shutter is a white disc in a ring, flash and flip are icon circles.
    # This page is deliberately theme-independent -- camera screens are
    # dark everywhere -- so it is excluded from _retheme_all.
    proc setup {} {
        set page [namespace tail [namespace current]]
        upvar #0 ::plugins::BeanScanner::L L
        set sw $L(screen_w)
        set sh $L(screen_h)
        set cx $L(center_x)
        set m  $L(cam_margin)
        set d  $L(cam_circle_d)
        set cy $L(cam_row_cy)
        set ifont [expr {$L(have_icons) ? $L(font_icon) : $L(font_button)}]
        set G ::plugins::BeanScanner::_glyph_or

        # Fixed black backdrop (NOT _page_bg: that one follows the theme).
        dui add canvas_item rect $page 0 0 $sw $sh \
            -fill $L(cam_bg) -outline $L(cam_bg) -tags page_bg

        # The preview is a Tk photo image: it renders at its own PHYSICAL
        # pixel size (camera_open asks for the largest preview that fits
        # the screen), anchored at the centre of the whole page.
        dui add canvas_item image $page $cx [expr {$sh / 2}] \
            -tags cam_preview -anchor center

        # --- top row: Cancel (x), status pill, flash ---
        dui add dbutton $page $m $m [expr {$m + $d}] [expr {$m + $d}] \
            -tags page_done -shape oval -fill $L(cam_circle) \
            -label [$G xmark "X"] -label_font $ifont -label_fill $L(cam_icon) \
            -command [list ::plugins::BeanScanner::_tap $page page_done ::dui::pages::BeanScanner_capture::page_done]
        # Slim status pill (per the mock), centred on the top row's axis.
        # A TRUE capsule, composed of two end ovals and a middle rect --
        # both the smooth-polygon helper and dui's round shape render
        # visibly squarer corners than their radius argument promises.
        set px0 [expr {$cx - $L(cam_pill_w) / 2}]
        set px1 [expr {$cx + $L(cam_pill_w) / 2}]
        set pcy [expr {$m + $d / 2}]
        set ph  $L(cam_pill_h)
        set py0 [expr {$pcy - $ph / 2}]
        set py1 [expr {$pcy + $ph / 2}]
        dui add canvas_item oval $page $px0 $py0 [expr {$px0 + $ph}] $py1 \
            -fill $L(cam_circle) -outline $L(cam_circle) -tags status_pill_l
        dui add canvas_item oval $page [expr {$px1 - $ph}] $py0 $px1 $py1 \
            -fill $L(cam_circle) -outline $L(cam_circle) -tags status_pill_r
        dui add canvas_item rect $page [expr {$px0 + $ph / 2}] $py0 \
            [expr {$px1 - $ph / 2}] $py1 \
            -fill $L(cam_circle) -outline $L(cam_circle) -tags status_pill_c
        dui add dtext $page $cx $pcy -tags scan_status \
            -text "" -font $L(font_caption) -width [expr {$L(cam_pill_w) - $L(lg)}] \
            -fill $L(cam_icon) -anchor center -justify center
        dui add dbutton $page [expr {$sw - $m - $d}] $m [expr {$sw - $m}] [expr {$m + $d}] \
            -tags flash_btn -shape oval -fill $L(cam_circle) \
            -label [$G bolt-slash "fl off"] -label_font $ifont -label_fill $L(cam_icon) \
            -command [list ::plugins::BeanScanner::_tap $page flash_btn ::plugins::BeanScanner::flash_cycle]
        # v0.10.0: exposure metering toggle, one gap left of the flash.
        # Yellow = exposure follows what the screen shows (default),
        # white = the camera's factory metering. bsc_ prefix: dui's press
        # handling reaches same-named tags on every plugin's pages.
        set mx1 [expr {$sw - $m - $d - $L(cam_ctrl_gap)}]
        lassign [::plugins::BeanScanner::_meter_button_face] mt_label mt_fill
        dui add dbutton $page [expr {$mx1 - $d}] $m $mx1 [expr {$m + $d}] \
            -tags bsc_meter_btn -shape oval -fill $L(cam_circle) \
            -label $mt_label -label_font $ifont -label_fill $mt_fill \
            -command [list ::plugins::BeanScanner::_tap $page bsc_meter_btn ::plugins::BeanScanner::metering_toggle]

        # --- bottom row (v0.9.15): shutter + flip under the left thumb,
        # trash + Send under the right thumb, the middle left clear ---
        set in  $L(cam_side_inset)
        set gap $L(cam_ctrl_gap)

        set rr [expr {$L(cam_ring_d) / 2}]
        set shut_cx [expr {$in + $rr}]
        dui add canvas_item oval $page [expr {$shut_cx - $rr}] [expr {$cy - $rr}] \
            [expr {$shut_cx + $rr}] [expr {$cy + $rr}] \
            -outline "#ffffff" -width $L(cam_ring_w) -fill {} -tags shutter_ring
        set sr [expr {$L(cam_shutter_d) / 2}]
        # The shutter is label-free by design; the single space keeps a
        # real label sub-item in existence (empty-label dbuttons can
        # never be relabelled later -- the sub-item is simply not built).
        # The tap pad grows the target from the disc out to the ring.
        dui add dbutton $page [expr {$shut_cx - $sr}] [expr {$cy - $sr}] \
            [expr {$shut_cx + $sr}] [expr {$cy + $sr}] \
            -tags capture_btn -shape oval -fill $L(cam_shutter_fill) \
            -label " " -label_font $L(font_button) \
            -tap_pad $L(cam_shutter_pad) \
            -command [list ::plugins::BeanScanner::_tap $page capture_btn ::plugins::BeanScanner::capture_jpeg]

        # Flip: the plain two-arrow loop (per the mock -- arrows-rotate,
        # not the camera-with-arrows glyph), one gap right of the ring.
        set fr [expr {$L(cam_flip_d) / 2}]
        set flip_cx [expr {$shut_cx + $rr + $gap + $fr}]
        dui add dbutton $page [expr {$flip_cx - $fr}] [expr {$cy - $fr}] \
            [expr {$flip_cx + $fr}] [expr {$cy + $fr}] \
            -tags cam_btn -shape oval -fill $L(cam_circle) \
            -label [$G arrows-rotate "Flip"] -label_font $ifont \
            -label_fill $L(cam_icon) \
            -command [list ::plugins::BeanScanner::_tap $page cam_btn ::plugins::BeanScanner::camera_flip]

        set sy0 [expr {$cy - $L(btn_h) / 2}]
        set sy1 [expr {$cy + $L(btn_h) / 2}]
        set snd_x1 [expr {$sw - $in}]
        set snd_x0 [expr {$snd_x1 - $L(cam_send_w)}]
        # -radius equals the FULL button height on purpose: dui's round
        # shape draws corner circles whose DIAMETER is the radius value,
        # so height-sized "radius" (clamped to the height internally) is
        # what actually renders as a capsule.
        dui add dbutton $page $snd_x0 $sy0 $snd_x1 $sy1 \
            -tags send_btn -shape round -radius $L(btn_h) \
            -fill $L(cam_send_fill) \
            -label [translate "Send"] -label_font $L(font_button) \
            -label_fill $L(cam_send_text) \
            -command [list ::plugins::BeanScanner::_tap $page send_btn ::plugins::BeanScanner::send_photos]
        # Inside the pill, per the mock: a dark count badge on the left
        # (hidden until a photo exists) and a paper plane on the right.
        # The badge stays on the left in the corner position too: the
        # right thumb comes in from the edge and covers the plane end,
        # never the count. Both sit ON TOP of the button, so their taps
        # are forwarded to send_photos with a raw canvas tag binding below.
        set bd $L(cam_badge_d)
        set bx0 [expr {$snd_x0 + $L(cam_badge_inset)}]
        dui add canvas_item oval $page $bx0 [expr {$cy - $bd / 2}] \
            [expr {$bx0 + $bd}] [expr {$cy + $bd / 2}] \
            -fill $L(cam_send_text) -outline $L(cam_send_text) \
            -tags send_badge -initial_state hidden
        dui add dtext $page [expr {$bx0 + $bd / 2}] $cy -tags send_badge_n \
            -text "0" -font $L(font_button) -fill $L(cam_send_fill) \
            -anchor center -justify center -initial_state hidden
        # Plane: smaller than the other icons, centred between the end of
        # the "Send" label and the pill's right wall.
        dui add dtext $page [expr {$snd_x1 - $L(cam_plane_dx)}] $cy -tags send_plane \
            -text [$G paper-plane ">"] \
            -font [expr {$L(have_icons) ? $L(font_icon_sm) : $L(font_button)}] \
            -fill $L(cam_send_text) \
            -anchor center -justify center
        catch {
            set can [dui canvas]
            foreach t {send_badge send_badge_n send_plane} {
                $can bind $t <ButtonRelease-1> [list ::plugins::BeanScanner::_tap $page send_btn ::plugins::BeanScanner::send_photos]
            }
        }
        # Trash: one gap left of the Send pill.
        set clr_x1 [expr {$snd_x0 - $gap}]
        dui add dbutton $page [expr {$clr_x1 - $d}] [expr {$cy - $d / 2}] \
            $clr_x1 [expr {$cy + $d / 2}] \
            -tags clear_btn -shape oval -fill $L(cam_circle) \
            -label [$G trash-can "Clr"] -label_font $ifont -label_fill $L(cam_icon) \
            -command [list ::plugins::BeanScanner::_tap $page clear_btn ::dui::pages::BeanScanner_capture::clear_pressed]

        # Screen-flash overlay: created LAST so it covers everything,
        # starts hidden (st:hidden via -initial_state, so page loads never
        # flash it), and is pure white -- it is a light source, not a
        # surface, so _retheme_all must not touch it.
        dui add canvas_item rect $page 0 0 $sw $sh \
            -fill "#ffffff" -outline "#ffffff" -tags flash_overlay \
            -initial_state hidden
    }

    # v0.10.1 (F22): cheap visual resets only, before the page appears --
    # no count badge, "Starting the camera..." instead of the last status,
    # and the last visit's frame wiped (a blanked photo is transparent, so
    # the black backdrop shows). The camera itself is NOT opened here:
    # borg open/start is slow and synchronous, and a capture hide still
    # queued from a quick leave-and-return would close a camera opened in
    # load. show opens it, as before.
    proc load {page_to_hide page_to_show args} {
        return [::plugins::BeanScanner::_page_load "camera page" $page_to_show {
            ::plugins::BeanScanner::clear_photos
            ::plugins::BeanScanner::set_stage idle [translate "Starting the camera..."]
            ::plugins::BeanScanner::_blank_preview
            # v0.14.0: before a scan, refresh a model list older than a day.
            ::plugins::BeanScanner::models_refresh
        }]
    }

    proc show {page_to_hide page_to_show} {
        if {![::plugins::BeanScanner::_page_is_current $page_to_show]} { return }
        # A fresh visit is a fresh scan: pending photos from an interrupted
        # or cancelled session must not leak into this one (mode/page
        # switches reset input state).
        ::plugins::BeanScanner::clear_photos
        ::plugins::BeanScanner::restart_camera
    }

    # Always release the camera when this page goes away -- including when a
    # flush/rinse/steam screen takes over, which the framework routes here.
    # camera_close also cancels a pending screen-flash timer and restores
    # the brightness if a screen flash was mid-way.
    proc hide {page_to_hide page_to_show} {
        ::plugins::BeanScanner::camera_close
    }

    proc clear_pressed {} {
        ::plugins::BeanScanner::clear_photos
        ::plugins::BeanScanner::set_stage preview [translate "Photos cleared. Tap the shutter."]
    }

    proc page_done {} {
        ::plugins::BeanScanner::camera_close
        ::plugins::BeanScanner::clear_photos
        ::plugins::BeanScanner::_exit_subpage
    }
}

namespace eval ::dui::pages::BeanScanner_review {

    proc setup {} {
        set page [namespace tail [namespace current]]
        upvar #0 ::plugins::BeanScanner::L L
        ::plugins::BeanScanner::_page_bg $page
        set lx $L(left_x)
        set rx $L(right_x)
        set cx $L(center_x)

        dui add dtext $page $cx $L(header_title_y) -tags page_title \
            -text [translate "Check The Bag Details"] -font $L(font_title) \
            -width $L(content_w) -fill $L(fg_title) -anchor center -justify center
        dui add dtext $page $cx $L(header_subtitle_y) -tags subtitle \
            -text [translate "Nothing is saved until you press Accept. Blank means the model could not read it."] \
            -font $L(font_caption) -width $L(content_w) -fill $L(fg_muted) \
            -anchor center -justify center

        set y $L(list_top)
        foreach {tag label} {
            roaster_value    "Roaster"
            bean_value       "Beans"
            date_value       "Roasted"
            level_value      "Roast level"
        } {
            set mid [expr {$y + $L(btn_h) / 2}]
            dui add dtext $page $lx $mid -tags ${tag}_label -text [translate $label] \
                -font $L(font_body) -width $L(label_col_w) -fill $L(fg_muted) \
                -anchor w -justify left
            dui add dtext $page $L(value_x) $mid -tags $tag -text "" \
                -font $L(font_primary) -width [expr {$rx - $L(value_x)}] \
                -fill $L(fg_title) -anchor w -justify left
            set y [expr {$y + $L(row_pitch)}]
        }
        # Notes can wrap over several lines, so it is anchored top-left.
        dui add dtext $page $lx [expr {$y + $L(sm)}] -tags notes_label \
            -text [translate "Notes"] -font $L(font_body) -width $L(label_col_w) \
            -fill $L(fg_muted) -anchor nw -justify left
        dui add dtext $page $L(value_x) [expr {$y + $L(sm)}] -tags notes_value \
            -text "" -font $L(font_body) -width [expr {$rx - $L(value_x)}] \
            -fill $L(fg_body) -anchor nw -justify left

        dui add dbutton $page $lx $L(bar_y0) [expr {$lx + $L(btn_w_wide)}] $L(bar_y1) \
            -tags accept_btn -label [translate "Accept"] \
            -command [list ::plugins::BeanScanner::_tap $page accept_btn ::dui::pages::BeanScanner_review::accept] \
            -label_font $L(font_button) -style bsc_btn_primary
        set b2 [expr {$rx - $L(btn_w_std)}]
        dui add dbutton $page $b2 $L(bar_y0) $rx $L(bar_y1) \
            -tags page_done -label [translate "Cancel"] \
            -command [list ::plugins::BeanScanner::_tap $page page_done ::plugins::BeanScanner::_exit_subpage] \
            -label_font $L(font_button) -style bsc_btn
        set b1 [expr {$b2 - $L(md) - $L(btn_w_std)}]
        dui add dbutton $page $b1 $L(bar_y0) [expr {$b1 + $L(btn_w_std)}] $L(bar_y1) \
            -tags rescan_btn -label [translate "Rescan"] \
            -command [list ::plugins::BeanScanner::_tap $page rescan_btn {::plugins::BeanScanner::open_page BeanScanner_capture}] \
            -label_font $L(font_button) -style bsc_btn
    }

    # v0.10.1 (F22): the scan's fields and "will be cleared" marks are
    # written before the page appears, never the previous scan's.
    proc load {page_to_hide page_to_show args} {
        return [::plugins::BeanScanner::_page_load "review page" $page_to_show {
            _refresh $page_to_show
        }]
    }

    proc show {page_to_hide page_to_show} {
        if {![::plugins::BeanScanner::_page_is_current $page_to_show]} { return }
        _refresh $page_to_show
    }

    proc _refresh {page_to_show} {
        upvar #0 ::plugins::BeanScanner::scan scan
        upvar #0 ::plugins::BeanScanner::L L
        set dash "—"
        set overwrite [::plugins::BeanScanner::_is_true overwrite_existing]

        # In overwrite mode a blank field is not "left alone", it is cleared
        # -- so show that explicitly rather than letting Accept do it
        # silently. Only fields that currently hold a value are flagged.
        array set cur {}
        if {$overwrite && [::plugins::BeanScanner::dye_available]} {
            catch { array set cur [::plugins::DYE::shots::get_next] }
        }

        foreach {tag key field} {
            roaster_value roaster     bean_brand
            bean_value    bean        bean_type
            date_value    roast_date  roast_date
            level_value   roast_level roast_level
            notes_value   {}          bean_notes
        } {
            if {$key eq ""} {
                set v [::plugins::BeanScanner::composed_notes]
            } else {
                set v $scan($key)
            }
            set fill $L(fg_title)
            if {$tag eq "notes_value"} { set fill $L(fg_body) }
            if {$v eq ""} {
                if {$overwrite && [::plugins::BeanScanner::_is_true apply_$field] \
                        && [info exists cur($field)] \
                        && [string trim $cur($field)] ne ""} {
                    set v "$dash  [translate {will be cleared}]"
                    set fill $L(fg_warn)
                } else {
                    set v $dash
                }
            }
            catch { dui item config $page_to_show $tag -text $v -fill $fill }
        }

        if {$overwrite} {
            set sub [translate "Nothing is saved until you press Accept. Blank fields are cleared, because these details belong to one bag."]
        } else {
            set sub [translate "Nothing is saved until you press Accept. Blank fields are left as they are (Overwrite existing is off)."]
        }
        catch { dui item config $page_to_show subtitle -text $sub }
    }

    proc accept {} {
        if {[::plugins::BeanScanner::apply_to_dye]} {
            ::plugins::BeanScanner::_exit_subpage
        }
    }
}

# v0.13.0 (de1app PR #374 review, point 5): Use Latest Photo shows the photo,
# its file name, time and size before anything is uploaded. Send uploads
# exactly the bytes behind the preview; Cancel uploads nothing.
namespace eval ::dui::pages::BeanScanner_import {

    proc setup {} {
        set page [namespace tail [namespace current]]
        upvar #0 ::plugins::BeanScanner::L L
        ::plugins::BeanScanner::_page_bg $page
        set lx $L(left_x)
        set rx $L(right_x)
        set cx $L(center_x)

        dui add dtext $page $cx $L(header_title_y) -tags page_title \
            -text [translate "Send this photo?"] -font $L(font_title) \
            -width $L(content_w) -fill $L(fg_title) -anchor center -justify center
        dui add dtext $page $cx $L(header_subtitle_y) -tags subtitle \
            -text [translate "This is the newest photo in the import folder. Nothing is uploaded until you tap Send."] \
            -font $L(font_caption) -width $L(content_w) -fill $L(fg_muted) \
            -anchor center -justify center

        # Photo box (left). The note sits in the box while the photo loads,
        # or says why there is no preview.
        set x0 $L(imp_box_x0)
        set y0 $L(imp_box_y0)
        set x1 $L(imp_box_x1)
        set y1 $L(imp_box_y1)
        ::plugins::BeanScanner::rounded_rect $page $x0 $y0 $x1 $y1 $L(sec_radius) \
            -fill $L(sec_fill) -outline $L(sec_outline) -width 2 -tags bsc_import_frame
        set bcx [expr {($x0 + $x1) / 2}]
        set bcy [expr {($y0 + $y1) / 2}]
        dui add canvas_item image $page $bcx $bcy -tags bsc_import_photo -anchor center
        dui add dtext $page $bcx $bcy -tags bsc_import_note -text "" \
            -font $L(font_body) -width [expr {$x1 - $x0 - 2 * $L(lg)}] \
            -fill $L(fg_muted) -anchor center -justify center

        # Facts (right), one text item per line.
        set y $L(imp_box_y0)
        foreach tag {bsc_import_file bsc_import_taken bsc_import_size bsc_import_folder} {
            dui add dtext $page $L(imp_col_x) [expr {$y + $L(btn_h) / 2}] -tags $tag -text "" \
                -font $L(font_body) -width $L(imp_col_w) -fill $L(fg_body) \
                -anchor w -justify left
            set y [expr {$y + $L(row_pitch)}]
        }
        dui add dtext $page $L(imp_col_x) [expr {$y + $L(md)}] -tags bsc_import_status -text "" \
            -font $L(font_caption) -width $L(imp_col_w) -fill $L(fg_muted) \
            -anchor nw -justify left

        dui add dbutton $page $lx $L(bar_y0) [expr {$lx + $L(btn_w_std)}] $L(bar_y1) \
            -tags bsc_send_photo -label [translate "Send"] \
            -command [list ::plugins::BeanScanner::_tap $page bsc_send_photo ::plugins::BeanScanner::_import_send] \
            -label_font $L(font_button) -style bsc_btn_primary
        # v0.13.3: bsc_ prefix for this page's own tags (canvas tags are
        # global across plugins; page_title/subtitle keep the shared names
        # the retheme walk uses on every BeanScanner page).
        dui add dbutton $page [expr {$rx - $L(btn_w_std)}] $L(bar_y0) $rx $L(bar_y1) \
            -tags bsc_import_cancel -label [translate "Cancel"] \
            -command [list ::plugins::BeanScanner::_tap $page bsc_import_cancel ::plugins::BeanScanner::_exit_subpage] \
            -label_font $L(font_button) -style bsc_btn
    }

    # File facts and the "Loading" note before the page appears; the photo
    # itself is read and decoded after it is on screen (_import_fill).
    proc load {page_to_hide page_to_show args} {
        return [::plugins::BeanScanner::_page_load "import page" $page_to_show {
            ::plugins::BeanScanner::_import_prepare $page_to_show
            # v0.14.0: before a scan, refresh a model list older than a day.
            ::plugins::BeanScanner::models_refresh
        }]
    }

    # A return that skipped load (e.g. a dialog closing over this page)
    # finds the state cleared by hide; prepare again then.
    proc show {page_to_hide page_to_show} {
        if {![::plugins::BeanScanner::_page_is_current $page_to_show]} { return }
        if {$::plugins::BeanScanner::import(dir) eq ""} {
            ::plugins::BeanScanner::_import_prepare $page_to_show
        }
    }

    # Leaving the page drops the photo and its bytes (mode switches reset
    # state); a fill still queued for this visit becomes a no-op.
    proc hide {page_to_hide page_to_show} {
        ::plugins::BeanScanner::_import_clear
    }
}

namespace eval ::dui::pages::BeanScanner_diagnostics {

    proc setup {} {
        set page [namespace tail [namespace current]]
        upvar #0 ::plugins::BeanScanner::L L
        ::plugins::BeanScanner::_page_bg $page
        set lx $L(left_x)
        set rx $L(right_x)
        set cx $L(center_x)

        dui add dtext $page $cx $L(header_title_y) -tags page_title \
            -text [translate "Bean Scanner Diagnostics"] -font $L(font_title) \
            -width $L(content_w) -fill $L(fg_title) -anchor center -justify center

        dui add dtext $page $lx $L(toolbar_y0) -tags diag_text -text "" \
            -font $L(font_caption) -width $L(content_w) -fill $L(fg_body) \
            -anchor nw -justify left

        dui add dbutton $page $lx $L(bar_y0) [expr {$lx + $L(btn_w_std)}] $L(bar_y1) \
            -tags page_done -label [translate "Done"] \
            -command [list ::plugins::BeanScanner::_tap $page page_done ::plugins::BeanScanner::_exit_subpage] \
            -label_font $L(font_button) -style bsc_btn
        dui add dbutton $page [expr {$rx - $L(btn_w_wide)}] $L(bar_y0) $rx $L(bar_y1) \
            -tags probe_btn -label [translate "Probe Camera"] \
            -command [list ::plugins::BeanScanner::_tap $page probe_btn ::dui::pages::BeanScanner_diagnostics::probe] \
            -label_font $L(font_button) -style bsc_btn
    }

    # v0.10.1 (F22): the report is written before the page appears.
    proc load {page_to_hide page_to_show args} {
        return [::plugins::BeanScanner::_page_load "diagnostics page" $page_to_show {
            refresh $page_to_show
        }]
    }

    proc show {page_to_hide page_to_show} {
        if {![::plugins::BeanScanner::_page_is_current $page_to_show]} { return }
        refresh $page_to_show
    }

    proc probe {} {
        ::plugins::BeanScanner::camera_probe
        refresh BeanScanner_diagnostics
    }

    proc refresh {page} {
        upvar #0 ::plugins::BeanScanner::cam cam
        set lines [list]
        lappend lines "Version: $::plugins::BeanScanner::version"
        set mline "Provider: [::plugins::BeanScanner::_setting provider anthropic]   Model: [::plugins::BeanScanner::model_id]"
        if {[::plugins::BeanScanner::model_choice] eq "auto"} { append mline " (auto: latest Opus)" }
        lappend lines $mline
        # v0.14.0: where Anthropic's model list stands.
        set nm [llength [::plugins::BeanScanner::_models_cached]]
        if {$nm} {
            set mline "Model list: $nm from Anthropic, fetched [::plugins::BeanScanner::_fmt_when [::plugins::BeanScanner::_setting_int models_anthropic_at 0]]"
        } else {
            set mline "Model list: built-in (nothing fetched from Anthropic yet)"
        }
        set mfs $::plugins::BeanScanner::models_fetch(status)
        if {$mfs ne ""} { append mline "   Last fetch: $mfs" }
        lappend lines $mline
        # v0.12.3: where the key comes from and the file path, never the key.
        set kf [::plugins::BeanScanner::_key_file [::plugins::BeanScanner::_setting provider anthropic]]
        switch -- [::plugins::BeanScanner::api_key_source] {
            settings { lappend lines "API key: settings entry" }
            file       { lappend lines "API key: file $kf" }
            file_empty { lappend lines "API key: missing ($kf is empty or unreadable)" }
            default    { lappend lines "API key: missing (no settings entry, no $kf)" }
        }
        lappend lines "DYE loaded: [::plugins::BeanScanner::_pick [::plugins::BeanScanner::dye_available] {yes} {NO - enable DYE in Extensions}]"
        lappend lines "Camera preference: [::plugins::BeanScanner::_setting camera_pref front]   Capture: [::plugins::BeanScanner::_setting capture_size 1600x1200]"
        set fl [::plugins::BeanScanner::_setting flash_mode off]
        if {$cam(flash_modes) ne ""} {
            set fhw [::plugins::BeanScanner::_pick [expr {$cam(flash_hw) eq ""}] "none - screen flash" $cam(flash_hw)]
            lappend lines "Flash: $fl   Hardware (last camera): $fhw (modes: [join $cam(flash_modes) {, }])"
        } else {
            lappend lines "Flash: $fl   Hardware: unknown until a camera is opened (front cameras use screen flash)"
        }
        set mline "Exposure metering: [::plugins::BeanScanner::_setting metering screen]"
        if {$cam(meter_box) ne ""} { append mline "   box $cam(meter_box)" }
        if {$cam(meter_actual) ne ""} { append mline "   camera reads back $cam(meter_actual)" }
        if {$cam(meter_max) ne ""} { append mline "   max areas $cam(meter_max)" }
        lappend lines $mline
        lappend lines "Import folder: [::plugins::BeanScanner::_setting import_dir /sdcard/DCIM/Camera]"
        lappend lines ""
        if {$cam(probe) eq ""} {
            lappend lines "Camera probe: not run yet - tap Probe Camera."
        } else {
            lappend lines "Camera probe:"
            lappend lines $cam(probe)
        }
        if {$cam(last_bytes) > 0} {
            lappend lines "Last capture: [::plugins::BeanScanner::_fmt_bytes $cam(last_bytes)]"
        }
        lappend lines ""
        set ca [::plugins::BeanScanner::_ca_file]
        set caok [::plugins::BeanScanner::_pick [expr {$ca ne {} && [file readable $ca]}] {found} {MISSING - scans are refused}]
        lappend lines "TLS: tls [package provide tls], http [package provide http]   Certificate list: $caok ($ca)"
        set hc $::plugins::BeanScanner::https_check
        lappend lines "App https handler: [::plugins::BeanScanner::_https_state]   Unchanged by the last request: [::plugins::BeanScanner::_pick [expr {$hc eq {}}] {no request yet} $hc]"
        set lh $::plugins::BeanScanner::last_http
        set le $::plugins::BeanScanner::last_error
        lappend lines "Last HTTP: [::plugins::BeanScanner::_pick [expr {$lh eq {}}] {none} $lh]"
        lappend lines "Last error: [::plugins::BeanScanner::_pick [expr {$le eq {}}] {none} $le]"
        if {$::plugins::BeanScanner::last_raw ne ""} {
            lappend lines "Last response: [::plugins::BeanScanner::_short $::plugins::BeanScanner::last_raw 400]"
        }
        # v0.12.3: the stored texts are already redacted; the page text is
        # redacted once more as a whole, so nothing added later can leak.
        catch { dui item config $page diag_text -text [::plugins::BeanScanner::_redact [join $lines "\n"]] }
    }
}

namespace eval ::dui::pages::BeanScanner_help {

    proc setup {} {
        set page [namespace tail [namespace current]]
        upvar #0 ::plugins::BeanScanner::L L
        ::plugins::BeanScanner::_page_bg $page
        set lx $L(left_x)
        set cx $L(center_x)

        dui add dtext $page $cx $L(header_title_y) -tags page_title \
            -text [translate "Bean Scanner Help"] -font $L(font_title) \
            -width $L(content_w) -fill $L(fg_title) -anchor center -justify center

        set body [join {
            "1. Put your API key in Settings > API key, or push a file named api_key_anthropic.txt (or api_key_openai.txt) into the plugin's data folder (Diagnostics shows the path). A ChatGPT Plus or Claude Pro subscription does NOT include API access -- create a key with pay-as-you-go credit instead. One scan costs a fraction of a cent."
            ""
            "2. Tap Scan Bean Bag. The screen becomes a camera: the white circle at the bottom left takes a picture. Photograph every side of the bag that has printing on it -- the roast date is often on the back -- then tap Send (bottom right) to have all the photos read together. The trash circle drops the photos and starts over; the X (top left) cancels. Good light and a steady hand matter more than resolution. The sun circle next to the flash sets how the camera judges brightness: yellow (default) = on what the screen shows, white = the camera's own metering of its whole view."
            ""
            "The lightning circle (top right) is the flash: slashed white = off, yellow = on, yellow with an A = auto (back camera only). On the back camera the real flash is used as a steady light; the front camera has no flash, so the whole screen turns white while the picture is taken -- the screen never flashes for the back camera. The two-arrow circle flips between the front and back camera without leaving the page; photos already taken are kept."
            ""
            "Known tablet quirk: pointing the camera straight at a bright LED or lamp in a dark room can make the live preview stutter. That is the tablet's camera itself, not the plugin, and it does not affect the captured photos -- scan bags in normal light and it never comes up."
            ""
            "3. Check what came back. Blank fields mean the model could not read them -- it is told never to guess. Tap Rescan for another photo, or Accept to send the details to DYE's next shot."
            ""
            "A scan describes one bag, so a blank field is CLEARED rather than left holding the previous bag's value -- otherwise a bag with no roaster printed on it would inherit the last roaster and your shot history would record a bag that never existed. The review page marks every field that is about to be cleared. If you would rather keep whatever is already there and only fill in the blanks, turn Overwrite existing off."
            ""
            "4. If the camera will not start, open Diagnostics and tap Probe Camera. If it reports that android.permission.CAMERA is not declared in the app manifest, this build of the app cannot use the camera directly: take the photo with the tablet's own camera app instead, then tap Use Latest Photo: it shows the photo before anything is sent."
            ""
            "Nothing is written until you press Accept, and the only thing written is DYE's next-shot description. Your shot database and history files are never touched."
        } "\n"]
        dui add dtext $page $lx $L(list_top) -tags help_text -text [translate $body] \
            -font $L(font_caption) -width $L(content_w) -fill $L(fg_body) \
            -anchor nw -justify left

        dui add dbutton $page $lx $L(bar_y0) [expr {$lx + $L(btn_w_std)}] $L(bar_y1) \
            -tags page_done -label [translate "Done"] \
            -command [list ::plugins::BeanScanner::_tap $page page_done ::plugins::BeanScanner::_exit_subpage] \
            -label_font $L(font_button) -style bsc_btn
    }
}

# Entry point used by the settings page's "Use Latest Photo" button. v0.13.0:
# opens the import page, which shows the newest photo in the import folder;
# nothing is uploaded until Send is tapped there.
proc ::plugins::BeanScanner::start_import {} {
    open_page BeanScanner_import
}
