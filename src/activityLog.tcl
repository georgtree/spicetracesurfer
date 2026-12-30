# Session activity history. The collector can be used before Tk is started.
oo::class create ::spicetracesurfer::gui::ActivityHistory {
    classmethod _ruffClassHook {} {
        # Describe the collector for Ruff.
        return {preamble {Bounded, chronological activity entries for one session. Tcllib logger
            applies the collection threshold before invoking the in-memory destination.}}
    }
    variable Service Entries Limit Serial Notify
    constructor {notify} {
        # Create a private service without modifying the application's other loggers.
        #  notify - Command prefix receiving the accepted entry, or an empty value after clearing.
        package require logger 0.9.5
        set Entries {}
        set Serial 0
        set Limit 5000
        set Notify $notify
        set Service [::logger::init SpiceTraceSurfer[info object creationid [self]]]
        foreach level [::logger::levels] {
            ${Service}::logproc $level payload [format {%s $payload} [list [self] append $level]]
        }
        ${Service}::setlevel info
    }
    destructor {
        # Remove service procedures and registrations on session shutdown.
        if {[info exists Service]} {
            ${Service}::delete
        }
    }
    method configure {level limit} {
        # Apply preferences and evict old entries immediately.
        #  level - Minimum severity.
        #  limit - Positive maximum entry count.
        if {(![string is integer -strict $limit]) || ($limit < 1)} {
            return -code error {Expected a positive activity history size}
        }
        ${Service}::setlevel $level
        set Limit $limit
        my Trim
    }
    method Trim {} {
        # Remove the oldest entries in insertion order.
        while {[dict size $Entries] > $Limit} {
            dict unset Entries [expr {$Serial - [dict size $Entries] + 1}]
        }
    }
    method write {level category message {details {}}} {
        # Submit a single logical outcome.
        #  level - Tcllib severity.
        #  category - Originating application subsystem.
        #  message - Short user-facing description.
        #  details - Optional metadata dictionary.
        if {$level ni [::logger::levels]} {
            return -code error {Unknown severity}
        }
        ${Service}::$level [list $category $message $details]
        return
    }
    method append {level payload} {
        # Store an accepted message and notify the view.
        #  level - Effective service severity.
        #  payload - Category, text and metadata.
        lassign $payload category message details
        set entry [dict create id [incr Serial] timestamp [clock milliseconds] level $level category $category\
                           message $message details $details]
        dict set Entries $Serial $entry
        my Trim
        if {$Notify ne {}} {
            {*}$Notify $entry
        }
        return
    }
    method clear {} {
        # Drop the history without reusing entry identifiers.
        set Entries {}
        if {$Notify ne {}} {
            {*}$Notify {}
        }
    }
    method entries {{options {}}} {
        # Return matching entries oldest first, limiting to the most recent matches.
        #  options - Optional level, category and limit filters.
        if {$options eq {}} {
            return [dict values $Entries]
        }
        set level [dict getdef $options level debug]
        set category [dict getdef $options category all]
        set selected {}
        dict for {id entry} $Entries {
            if {($category ne {all}) && ([dict get $entry category] ne $category)} {
                continue
            }
            if {[my accepts $level [dict get $entry level]]} {
                lappend selected $entry
            }
        }
        if {[dict exists $options limit]} {
            set selected [lrange $selected [expr {max(0,[llength $selected]-[dict get $options limit])}] end]
        }
        return $selected
    }
    method accepts {minimum level} {
        # Compare two logger levels.
        #  minimum - Inclusive threshold.
        #  level - Message severity.
        set levels [::logger::levels]
        return [expr {[lsearch -exact $levels $level] >= [lsearch -exact $levels $minimum]}]
    }
}

oo::class create ::spicetracesurfer::gui::ActivityLog {
    classmethod _ruffClassHook {} {
        # Describe the activity view for Ruff.
        return {preamble {A filterable view of [ActivityHistory] with a separate status bar notification.
            Hiding the pane suspends row rendering while collection continues.}}
    }
    variable Path Tree History Host Status Counts Filter Level Category Follow Pending Timer Message Severity Warnings Errors Last
    constructor {path history host} {
        # Build the activity controls inside a splitlayout frame.
        #  path - Frame pathname.
        #  history - Session's activity collector.
        #  host - Prefix dispatching log operations through the session.
        set Path [ttk::frame $path]
        set History $history
        set Host $host
        set Pending {}
        set Timer {}
        set Last 0
        set Follow true
        set Level debug
        set Category all
        set Filter [dict create level debug category all]
        set Message {}
        set Severity {}
        set Warnings 0
        set Errors 0
        set bar [ttk::frame $path.controls]
        foreach {key var values} [list level Level [::logger::levels] category Category\
                                         {all session source trace plot editor evaluation export preferences record user}] {
            ttk::combobox $bar.$key -width 11 -state readonly -values $values -textvariable [my varname $var]
            bind $bar.$key <<ComboboxSelected>> [namespace code {my ApplyFilter}]
            pack $bar.$key -side left -padx 2
        }
        foreach {op label} {clear Clear save Save... copy Copy} {
            pack [ttk::button $bar.$op -text $label -width 6 -command [list {*}$Host $op]] -side right -padx 2
        }
        set Tree [ttk::treeview $path.entries -columns {time level category message} -show headings -height 8]
        foreach {column title width} {time Time 110 level Level 80 category Category 105 message Message 340} {
            $Tree heading $column -text $title -anchor w
            $Tree column $column -width $width -stretch [expr {$column eq {message}}]
        }
        ttk::scrollbar $path.y -command [list $Tree yview]
        ttk::scrollbar $path.x -orient horizontal -command [list $Tree xview]
        $Tree configure -yscrollcommand [list $path.y set] -xscrollcommand [list $path.x set]
        text $path.details -height 4 -width 1 -wrap word -state disabled -font TkFixedFont\
                -yscrollcommand [list $path.dy set]
        ttk::scrollbar $path.dy -command [list $path.details yview]
        grid $bar -columnspan 2 -sticky ew -pady 3
        grid $Tree $path.y -sticky nsew
        grid $path.x -sticky ew
        grid $path.details $path.dy -sticky nsew
        grid rowconfigure $path 1 -weight 1
        grid columnconfigure $path 0 -weight 1
        bind $Tree <<TreeviewSelect>> [namespace code {my Details}]
        bind $Tree <<Copy>> [list {*}$Host copy]
        bind $Tree <Map> [namespace code {my queue}]
        pack $Path -fill both -expand 1
    }
    destructor {
        # Cancel callbacks before the session destroys the widget hierarchy.
        after cancel $Pending
        after cancel $Timer
    }
    method statusBar {bar} {
        # Match the embedded console's recessed fields while keeping a fixed row in the main window.
        #  bar - Session status frame, outside the movable pane hierarchy.
        set Status [ttk::label $bar.activity -anchor w -width 1 -relief sunken -padding {6 2}]
        set Counts [ttk::label $bar.counts -anchor e -relief sunken -padding {6 2}]
        pack $Counts -side right -fill y
        pack $Status -side left -fill both -expand true
        foreach field [list $Status $Counts] {
            $field configure -cursor hand2
            bind $field <ButtonRelease-1> [list {*}$Host show]
        }
        bind $Status <Configure> [namespace code {my Display}]
        ::tooltip::tooltip $Counts {Unacknowledged warnings and errors. Click to open the activity log.}
        my Display
    }
    method configure {prefs} {
        # Refresh the view after a preference change.
        #  prefs - Committed session preferences.
        set Follow [dict get $prefs logAutoScroll]
        set dark [expr {[dict get $prefs theme] eq {dark}}]
        foreach {level light night} {debug #555555 #aaaaaa notice #135699 #8cc8ff warn #915200 #ffd479
                                     error #ae1414 #ff9393 critical #950036 #ff87be} {
            $Tree tag configure $level -foreground [expr {$dark ? $night : $light}]
        }
        $Path.details configure -background [ttk::style lookup Treeview -fieldbackground {} white]\
                -foreground [ttk::style lookup Treeview -foreground {} black]
        my queue
    }
    method notify {entry threshold} {
        # Count unseen issues independently of temporary messages.
        #  entry - New entry or empty on clear.
        #  threshold - Minimum severity for a status bar notification.
        my queue
        if {$entry eq {}} {
            $Tree delete [$Tree children {}]
            my Details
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
    method ApplyFilter {} {
        # Send both selectors through the public command.
        {*}$Host filter -level $Level -category $Category
    }
    method filter {options} {
        # Query or update the view without discarding collected entries.
        #  options - New minimum severity and/or category.
        if {[dict size $options]} {
            set Filter [dict merge $Filter $options]
            set Level [dict get $Filter level]
            set Category [dict get $Filter category]
            $Tree delete [$Tree children {}]
            set Last 0
            my queue
        }
        return $Filter
    }
    method queue {} {
        # Coalesce bursts and defer work for a hidden pane.
        if {($Pending eq {}) && ([winfo ismapped $Tree])} {
            set Pending [after idle [namespace code {my Refresh}]]
        }
    }
    method Refresh {} {
        # Append new rows, retiring entries evicted by the bounded history.
        set Pending {}
        set entries [$History entries]
        set first [dict getdef [lindex $entries 0] id 0]
        foreach id [$Tree children {}] {
            if {($first > 0) && ($id >= $first)} {
                break
            }
            $Tree delete $id
        }
        set added {}
        foreach entry [lreverse $entries] {
            set id [dict get $entry id]
            if {$id <= $Last} {
                break
            }
            lappend added $entry
        }
        set tail {}
        foreach entry [lreverse $added] {
            set Last [dict get $entry id]
            set level [dict get $entry level]
            set category [dict get $entry category]
            if {(($Category ne {all}) && ($Category ne $category)) || (![$History accepts $Level $level])} {
                continue
            }
            set tail [$Tree insert {} end -id $Last -tags $level -values [my Values $entry]]
        }
        if {($Follow) && ($tail ne {})} {
            $Tree see $tail
        }
    }
    method Values {entry} {
        # Format the four display fields in local time.
        #  entry - Activity dictionary.
        set ms [dict get $entry timestamp]
        set time [clock format [expr {$ms / 1000}] -format %H:%M:%S]
        return [list [format {%s.%03d} $time [expr {$ms % 1000}]] [dict get $entry level]\
                        [dict get $entry category] [dict get $entry message]]
    }
    method Details {} {
        # Show the complete message, including multiline stack traces.
        set selected [$Tree selection]
        set text {}
        if {[llength $selected]} {
            set text [my format $selected]
        }
        $Path.details configure -state normal
        $Path.details delete 1.0 end
        $Path.details insert end $text
        $Path.details configure -state disabled
    }
    method format {{ids {}}} {
        # Format visible history for copying or saving.
        #  ids - Optional selected entry identifiers.
        set rows {}
        foreach entry [$History entries $Filter] {
            if {([llength $ids] > 0) && ([dict get $entry id] ni $ids)} {
                continue
            }
            lappend rows [join [my Values $entry] \t]
            dict for {key value} [dict get $entry details] {
                lappend rows "    $key = $value"
            }
        }
        return [join $rows \n]
    }
    method selection {{options {}}} {
        # Select rows by stable entry ID or read the current selection.
        #  options - Optional ids list. An empty list clears selection.
        if {($Pending ne {}) || (![winfo ismapped $Tree])} {
            after cancel $Pending
            my Refresh
        }
        if {[dict exists $options ids]} {
            set ids [dict get $options ids]
            foreach id $ids {
                if {($id eq {}) || (![$Tree exists $id])} {
                    return -code error "Unknown or filtered activity entry '$id'"
                }
            }
            $Tree selection set $ids
            if {[llength $ids]} {
                $Tree see [lindex $ids end]
            }
        }
        return [$Tree selection]
    }
    method copy {} {
        # Copy selected rows, or the filtered history when nothing is selected.
        set text [my format [my selection]]
        clipboard clear -displayof $Tree
        clipboard append -displayof $Tree -- $text
        return $text
    }
}
