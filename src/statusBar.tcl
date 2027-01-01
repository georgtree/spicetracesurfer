oo::class create ::spicetracesurfer::gui::StatusBar {
    classmethod _ruffClassHook {} {
        # Describe the main window status line for Ruff.
        return {preamble {Displays the current activity and counts unacknowledged warnings and errors.
            Either field invokes the supplied command to reveal the log.}}
    }
    variable Path Status Counts History Timer Message Severity Warnings Errors
    self method unknown {w args} {
        # Construct at a Tk pathname or forward an unknown class operation.
        #  w - Widget pathname or class operation.
        #  args - Constructor or class arguments.
        # Returns: Widget pathname or delegated result.
        if {[string match .* $w]} {
            [self] new $w {*}$args
            return $w
        }
        next $w {*}$args
    }
    constructor {path history command} {
        # Build the two activity fields independently of the console and log pane.
        #  path - Frame pathname.
        #  history - Activity history providing severity comparisons.
        #  command - Command to reveal the activity log.
        set Path [ttk::frame $path]
        set History $history
        set Timer {}
        set Message {}
        set Severity {}
        set Warnings 0
        set Errors 0
        set Status [ttk::label $Path.activity -anchor w -width 1]
        set Counts [ttk::label $Path.counts -anchor e]
        ttk::frame $Path.divider -width 1 -style StatusDivider.TFrame
        pack $Counts -side right -fill y
        pack $Status -side left -fill both -expand true
        foreach field [list $Status $Counts] {
            $field configure -cursor hand2
            bind $field <ButtonRelease-1> $command
        }
        bind $Path <<ThemeChanged>> [namespace code {my ApplyTheme}]
        my ApplyTheme
        bind $Status <Configure> [namespace code {my Display}]
        ::tooltip::tooltip $Counts {Unacknowledged warnings and errors. Click to open the activity log.}
        my Display
        rename ::$path ::$path.fr
        rename [self] ::$path
        bind $path <Destroy> +[list [self] destroy]
    }
    destructor {
        # Cancel any pending message expiry.
        after cancel $Timer
        if {[winfo exists $Path]} {
            bind $Path <Destroy> {}
            destroy $Path
        }
    }
    method ApplyTheme {} {
        # Leave both existing labels in place to retain clicks, tooltips and pending notifications.
        if {[ttk::style theme use] in {plan9 plan9-dark}} {
            foreach field [list $Status $Counts] {
                $field configure -relief flat -padding {4 1}
            }
            pack $Path.divider -before $Status -side right -fill y -pady 2
        } else {
            pack forget $Path.divider
            foreach field [list $Status $Counts] {
                $field configure -relief sunken -padding {6 2}
            }
        }
    }
    method notify {entry threshold} {
        # Count unseen issues independently of temporary messages.
        #  entry - New entry or empty on clear.
        #  threshold - Minimum severity for a status bar notification.
        if {$entry eq {}} {
            my acknowledge
            return
        }
        set level [dict get $entry level]
        if {$level eq {warn}} {
            incr Warnings
        } elseif {[$History accepts error $level]} {
            incr Errors
        }
        if {([$History accepts $threshold $level]) && (($Severity eq {}) || ([$History accepts $Severity $level]))} {
            after cancel $Timer
            set Severity $level
            set Message [dict get $entry message]
            set delay [dict getdef {debug 3000 info 3000 notice 5000 warn 8000} $level 0]
            if {$delay} {
                set Timer [after $delay [namespace code {my Expire}]]
            }
        }
        if {($level eq $Severity) || ([$History accepts warn $level])} {
            my Display
        }
    }
    method Display {} {
        # Keep counts visible even when a long message needs truncation.
        set label {Activity log}
        if {$Message ne {}} {
            set label "[string toupper $Severity]  [lindex [split $Message \n] 0]"
        }
        $Counts configure -text "Warnings $Warnings    Errors $Errors"
        # Limit the text to the available space. Tooltip and history keep the full message.
        set width [expr {max(80,[winfo width $Status] - 28)}]
        set font [ttk::style lookup TLabel -font {} TkDefaultFont]
        if {[string length $label] > 256} {
            set label "[string range $label 0 252]..."
        }
        if {[font measure $font $label] > $width} {
            set start 0
            set end [string length $label]
            while {$start < $end} {
                set middle [expr {($start + $end) / 2}]
                if {[font measure $font [string range $label 0 $middle]] <= $width} {
                    set start [expr {$middle + 1}]
                } else {
                    set end $middle
                }
            }
            set label "[string range $label 0 [expr {$start - 1}]]..."
        }
        $Status configure -text $label
        set hint {Open activity log}
        if {$Message ne {}} {
            set hint "[string toupper $Severity] - $Message"
        }
        ::tooltip::tooltip $Status $hint
    }
    method Expire {} {
        # Remove temporary feedback without resetting counters.
        set Message {}
        set Severity {}
        my Display
    }
    method acknowledge {} {
        # Dismiss the current notification and reset both counters.
        after cancel $Timer
        set Warnings 0
        set Errors 0
        my Expire
    }
    method status {} {
        # Return the same information exposed in the status bar.
        return [dict create warnings $Warnings errors $Errors level $Severity message $Message]
    }
}
