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
    method restoreEntries {entries} {
        # Import retained rows without dispatching historical notices to the status bar.
        #  entries - Chronological entry dictionaries from an opt-in archive.
        set ids {}
        foreach entry [lrange $entries end-[expr {$Limit-1}] end] {
            if {[dict get $entry level] ni [::logger::levels] ||
                    ![string is entier -strict [dict get $entry timestamp]]} {error "Invalid activity entry"}
            foreach key {category message} {dict get $entry $key}
            dict size [dict get $entry details]
            dict set ids [dict get $entry id] [incr Serial]
            dict set entry id $Serial
            dict set Entries $Serial $entry
        }
        my Trim
        return $ids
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
        set selected [list]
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
        return {preamble {A filterable view of [ActivityHistory] with resizable entry details.
            Hiding the pane suspends row rendering while collection continues.}}
    }
    variable Path Tree History Host Filter Level Category Follow Pending Last PendingResize
    constructor {path history host} {
        # Build the activity controls inside a splitlayout frame.
        #  path - Frame pathname.
        #  history - Session's activity collector.
        #  host - Prefix dispatching log operations through the session.
        set Path [ttk::frame $path]
        set History $history
        set Host $host
        set Pending {}
        set PendingResize {}
        set Last 0
        set Follow true
        set Level debug
        set Category all
        set Filter [dict create level debug category all]
        set bar [ttk::frame $path.controls]
        foreach {key var values} [list level Level [::logger::levels] category Category\
                                         {all session source trace plot editor evaluation export preferences\
                                                  record user}] {
            ttk::combobox $bar.$key -width 11 -state readonly -values $values -textvariable [my varname $var]
            bind $bar.$key <<ComboboxSelected>> [namespace code {my ApplyFilter}]
            pack $bar.$key -side left -padx 2
        }
        foreach {op label} {clear Clear save Save... copy Copy} {
            pack [ttk::button $bar.$op -text $label -width 6 -command [list {*}$Host $op]] -side right -padx 2
        }
        set split [ttk::panedwindow $path.split -orient vertical]
        set rows [ttk::frame $split.rows]
        set detail [ttk::frame $split.detail]
        $split add $rows -weight 1
        $split add $detail -weight 0
        foreach event {<Configure> <ButtonRelease-1>} {
            bind $split $event [namespace code {my QueueResize}]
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
        grid $bar -sticky ew -pady 3
        grid $split -sticky nsew
        grid $Tree $path.y -in $rows -column 1 -sticky nsew
        grid $path.x -in $rows -column 1 -sticky ew
        grid $path.details $path.dy -in $detail -column 1 -sticky nsew
        ::spicetracesurfer::gui::GridScrollbar $path.y
        ::spicetracesurfer::gui::GridScrollbar $path.dy
        foreach pane [list $rows $detail] {
            grid rowconfigure $pane 0 -weight 1
            grid columnconfigure $pane 1 -weight 1
        }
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
        after cancel $PendingResize
    }
    method configure {prefs} {
        # Refresh the view after a preference change.
        #  prefs - Committed session preferences.
        set Follow [dict get $prefs logAutoScroll]
        set dark [expr {[dict get $prefs theme] in {dark plan9-dark}}]
        foreach {level light night} {debug #555555 #aaaaaa notice #135699 #8cc8ff warn #915200 #ffd479 error #ae1414\
                                             #ff9393 critical #950036 #ff87be} {
            $Tree tag configure $level -foreground [expr {$dark ? $night : $light}]
        }
        $Path.details configure -background [ttk::style lookup Treeview -fieldbackground {} white]\
                -foreground [ttk::style lookup Treeview -foreground {} black]
        my queue
    }
    method notify {entry} {
        # Refresh visible rows and immediately remove stale details on clear.
        #  entry - Accepted activity entry or empty on clear.
        if {$entry eq {}} {
            $Tree delete [$Tree children {}]
            my Details
        }
        my queue
    }
    method QueueResize {} {
        # Wait for Tk to finish applying the drag or the new docked geometry.
        if {$PendingResize eq {}} {
            set PendingResize [after idle [namespace code {my Resize}]]
        }
    }
    method Resize {} {
        # Keep the entry list accessible when a large details area moves into a smaller pane.
        set PendingResize {}
        if {[winfo ismapped $Path.split]} {
            my sashpos [$Path.split sashpos 0]
        }
    }
    method WatchSelection {binder script} {
        # Subscribe to row selection and divider gestures for the duration of interface recording.
        #  binder - Session callback for registering a removable widget binding.
        #  script - Script to run when the selection or divider may have changed.
        {*}$binder $Tree <<TreeviewSelect>> $script
        {*}$binder $Path.split <ButtonPress-1> $script
        {*}$binder $Path.split <ButtonRelease-1> $script
    }
    method RecordingState {} {
        # Avoid selection's implicit refresh while sampling the hidden pane.
        set position {}
        if {[winfo ismapped $Path.split]} {
            set position [my sashpos]
        }
        return [list [$Tree selection] $position]
    }
    method sashpos {{position {}}} {
        # Read or move the divider between the list and the selected entry.
        #  position - Optional pixel offset from the top of the list.
        # Returns: Actual divider position in pixels.
        if {![winfo ismapped $Path.split]} {
            return -code error {Show the activity log before positioning its divider}
        }
        if {$position ne {}} {
            set height [winfo height $Path.split]
            set minimum [expr {min(70,$height / 2)}]
            set maximum [expr {max($minimum,$height - 40)}]
            set position [expr {max($minimum,min($maximum,$position))}]
            if {$position != [$Path.split sashpos 0]} {
                return [$Path.split sashpos 0 $position]
            }
        }
        return [$Path.split sashpos 0]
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
        set added [list]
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
        set rows [list]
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
