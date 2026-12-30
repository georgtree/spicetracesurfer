oo::class create ::spicetracesurfer::gui::CursorTable {
    classmethod _ruffClassHook {} {
        # Describe the measurement view and its two host callbacks.
        return {preamble {
            A read-only measurement sheet with independent splitlayout pages. Each Cartesian
            PlotWindow owns its measurements. The provider returns a dictionary of windows
            and titles. The optional action prefix receives public cursor subcommands.
            Call reconcile after plot changes and changed on measurement notifications.
        }}
    }
    self method unknown {w args} {
        # Construct a table at a widget path.
        #  w - Frame pathname or class operation.
        #  args - Provider and optional action prefix.
        if {[string match .* $w]} {
            [self] new $w {*}$args
            return $w
        }
        next $w {*}$args
    }
    variable Path Provider Host Layout Pages Trees Preview Pending SyncNeeded
    constructor {path provider {host {}}} {
        # Create a tab strip without independent add, close or rename controls.
        #  path - New frame.
        #  provider - Command returning plot paths and titles.
        #  host - Optional prefix handling cursor actions.
        package require splitlayout
        set Path [ttk::frame $path]
        set Provider $provider
        set Host $host
        set Pages {}
        set Trees {}
        set Preview {}
        set Pending {}
        set SyncNeeded true
        set Layout [::splitlayout::splitlayout $path.tabs -tabmanagement independent -taboverflow scroll\
                -tabaddbutton false -tabclosebutton none -tabrename false]
        ttk::label $path.empty -text {Add a Cartesian plot to display measurements.} -anchor center
        pack $path.empty -fill both -expand true
        rename ::$path ::$path.fr
        rename [self] ::$path
        bind $path <Destroy> +[list [self] destroy]
        bind $path <Map> +[namespace code {my reconcile}]
        bind $Layout <<SplitlayoutTabSelected>> +[namespace code {my Queue}]
    }
    destructor {
        # Cancel pending draws before destroying any child frames.
        after cancel $Pending
        if {[winfo exists $Path]} {
            bind $Path <Destroy> {}
            destroy $Path
        }
    }
    method reconcile {} {
        # Defer layout discovery until splitlayout has completed its edit.
        set SyncNeeded true
        my Queue
    }
    method changed {change} {
        # Retain only the latest drag preview. A committed change clears it.
        #  change - PlotWindowMeasurementsChanged payload.
        set window [dict get $change window]
        set preview [dict get $change preview]
        if {$preview eq {}} {
            dict unset Preview $window
        } else {
            if {![winfo ismapped $Path]} {
                return
            }
            dict set Preview $window $preview
            if {([dict exists $Pages $window]) && ([$Layout selecttab] ne [dict get $Pages $window])} {
                $Layout selecttab [dict get $Pages $window]
            }
        }
        if {[dict getdef $Pages $window {}] eq [$Layout selecttab]} {
            my Queue
        }
    }
    method Queue {} {
        # Coalesce mouse motion and batch operations while the sheet is visible.
        if {($Pending eq {}) && ([winfo ismapped $Path])} {
            set Pending [after idle [namespace code {my Paint}]]
        }
    }
    method Sync {} {
        # Keep stable pages across plot renames, floating and tab reordering.
        if {!$SyncNeeded} {
            return
        }
        set SyncNeeded false
        set plots [{*}$Provider]
        dict for {window page} $Pages {
            if {![dict exists $plots $window]} {
                $Layout deletetab $page
                dict unset Pages $window
                dict unset Trees $page
                dict unset Preview $window
            }
        }
        set selected [$Layout selecttab]
        dict for {window title} $plots {
            if {![dict exists $Pages $window]} {
                set page [$Layout addtab $title]
                dict set Pages $window $page
                my CreateSheet $page
            } else {
                set page [dict get $Pages $window]
                if {[$Layout tabtitle $page] ne $title} {
                    $Layout tabtitle $page $title
                }
            }
        }
        if {[dict size $Pages]} {
            pack forget $Path.empty
            pack $Layout -fill both -expand true
            if {$selected eq {}} {
                set selected [lindex [$Layout tabs] 0]
            }
            if {[$Layout selecttab] ne $selected} {
                $Layout selecttab $selected
            }
        } else {
            pack forget $Layout
            pack $Path.empty -fill both -expand true
        }
    }
    method CreateSheet {page} {
        # Give each plot independent column widths, scroll positions and row selection.
        #  page - New splitlayout page.
        set leaf [$Layout root $page]
        if {$leaf eq {}} {
            set leaf [$Layout addleaf $page]
        }
        set f [$Layout frame $leaf]
        set tree [ttk::treeview $f.sheet -selectmode browse -height 6 -titlecolumns 1\
                -xscrollcommand [list $f.x set] -yscrollcommand [list $f.y set]]
        dict set Trees $page $tree
        $tree heading #0 -text Measurement -anchor w
        $tree column #0 -width 160 -minwidth 90 -stretch false
        ttk::scrollbar $f.x -orient horizontal -command [list $tree xview]
        ttk::scrollbar $f.y -orient vertical -command [list $tree yview]
        grid $tree $f.y -sticky nsew
        grid $f.x -sticky ew
        grid columnconfigure $f 0 -weight 1
        grid rowconfigure $f 0 -weight 1
        bind $tree <Button-3> [namespace code [list my Popup $page %x %X %Y]]
        bind $tree <<Copy>> [namespace code {
            my Copy [$Layout selecttab]
            break
        }]
    }
    method Page {title} {
        # Resolve literal titles, including glob and Tcl metacharacters.
        #  title - Plot title.
        foreach page [$Layout tabs] {
            if {[$Layout tabtitle $page] eq $title} {
                return $page
            }
        }
        error "Unknown Cartesian plot '$title'"
    }
    method Window {page} {
        # Find the plot owning a sheet.
        #  page - Existing page.
        dict for {window candidate} $Pages {
            if {$candidate eq $page} {
                return $window
            }
        }
        error {No Cartesian plot selected}
    }
    method Sheet {page {live false}} {
        # Build the full-precision matrix shared by display, clipboard and commands.
        #  page - Plot page.
        #  live - Include uncommitted pointer feedback for display only.
        set window [my Window $page]
        set preview {}
        if {$live} {
            set preview [dict getdef $Preview $window {}]
        }
        set snapshot [[$window cursors] snapshot $preview]
        set cursors [dict get $snapshot cursors]
        set pairs [dict get $snapshot pairs]
        set columns {}
        set cells {}
        set rows {x X y Y}
        set differences {dx {Delta X} dy {Delta Y} absdx {|Delta X|} absdy {|Delta Y|} reciprocal {1/|Delta X|} slope Slope
                         xratio {X ratio} yratio {Y ratio} gain {Gain (dB)}}
        if {[dict size $pairs]} {
            set rows [dict merge $rows $differences]
        }
        set rows [dict merge $rows {waveform Waveform axis {X axis} yaxis {Y axis} track Track index Sample
                fraction Fraction mode Sampling status Status visible Visible locked Locked}]
        dict for {id item} $cursors {
            dict set columns $id [dict get $item name]
        }
        dict for {id pair} $pairs {
            set a [dict get $columns [dict get $pair from]]
            set b [dict get $columns [dict get $pair to]]
            dict set columns $id "[dict get $pair name]  $a -> $b"
        }
        dict for {id item} [dict merge $cursors $pairs] {
            dict for {field label} $rows {
                if {[dict exists $item $field]} {
                    dict set cells $id $field [dict get $item $field]
                }
            }
            dict for {wave reading} [dict getdef $item readings {}] {
                if {[dict exists $cursors $id]} {
                    set fields {x X y Y status Status}
                } else {
                    set fields $differences
                }
                dict for {field label} $fields {
                    set key [list $wave $field]
                    dict set rows $key "$wave / $label"
                    dict set cells $id $key [dict get $reading $field]
                }
            }
        }
        set scripts [[$window cursors] scripts]
        if {$scripts ne {}} {
            set extra [$scripts rows $snapshot [expr {$preview ne {}}]]
            set rows [dict merge {x X y Y} [dict get $extra rows] $rows]
            dict for {id values} [dict get $extra cells] {
                dict set cells $id [dict merge [dict get $cells $id] $values]
            }
        }
        return [dict create columns $columns rows $rows cells $cells]
    }
    method Paint {} {
        # Refresh the selected view in place without replacing the tree on every motion.
        set Pending {}
        if {![winfo ismapped $Path]} {
            return
        }
        my Sync
        set page [$Layout selecttab]
        if {$page eq {}} {
            return
        }
        my Render $page
    }
    method Render {page} {
        # Populate an individual sheet before display or a scripted viewport operation.
        #  page - Existing page.
        set tree [dict get $Trees $page]
        set data [my Sheet $page true]
        set ids [dict keys [dict get $data columns]]
        if {[$tree cget -columns] ne $ids} {
            set widths {}
            foreach id [$tree cget -columns] {
                dict set widths $id [$tree column $id -width]
            }
            $tree configure -columns $ids
            foreach id $ids {
                $tree column $id -anchor e -minwidth 70 -width [dict getdef $widths $id 145] -stretch false
            }
        }
        dict for {id name} [dict get $data columns] {
            $tree heading $id -text $name
        }
        set rows [dict get $data rows]
        if {![llength $ids]} {
            set rows {empty {No cursors}}
        }
        if {[$tree children {}] ne [dict keys $rows]} {
            $tree delete [$tree children {}]
            dict for {key label} $rows {
                $tree insert {} end -id $key -text $label
            }
        }
        foreach key [dict keys $rows] {
            set values {}
            foreach id $ids {
                set value [dict getdef $data cells $id $key {}]
                if {$value eq {}} {
                    set value -
                } elseif {(![string match row* $key]) && ([string is double -strict $value])} {
                    set value [format %.9g $value]
                }
                lappend values $value
            }
            if {[$tree item $key -values] ne $values} {
                $tree item $key -values $values
            }
        }
    }
    method Copy {page} {
        # Dispatch the copy gesture through the host or handle it locally.
        #  page - Source page.
        set title [$Layout tabtitle $page]
        if {$Host ne {}} {
            return [{*}$Host table copy $title]
        }
        return [my perform copy $title]
    }
    method Popup {page x X Y} {
        # Resolve the clicked column by ID and route edits to the cursor commands.
        #  page - Source page.
        #  x - Local horizontal coordinate.
        #  X - Screen X.
        #  Y - Screen Y.
        set tree [dict get $Trees $page]
        set column [$tree identify column $x 0]
        set title [$Layout tabtitle $page]
        set menu $tree.popup
        destroy $menu
        menu $menu -tearoff false
        $menu add command -label {Copy table} -command [namespace code [list my Copy $page]]
        if {$Host ne {}} {
            my ScriptMenus $menu $title [[my Window $page] cursors]
        }
        if {($Host ne {}) && ($column ni {{} #0})} {
            set id [$tree column $column -id]
            set manager [[my Window $page] cursors]
            $menu add separator
            if {$id in [$manager ids]} {
                set state [$manager configure $id {}]
                set op [expr {[dict get $state visible] ? {hide} : {show}}]
                $menu add command -label [string totitle $op] -command [list {*}$Host $op $title $id]
                set locked [dict get $state locked]
                $menu add command -label Summon -state [expr {$locked ? {disabled} : {normal}}]\
                        -command [list {*}$Host summon $title $id]
                $menu add command -label [expr {$locked ? {Unlock} : {Lock}}]\
                        -command [list {*}$Host configure $title $id -locked [expr {!$locked}]]
                if {[llength [$manager ids]] > 1} {
                    menu $menu.to -tearoff false
                    $menu add cascade -label {Pair with} -menu $menu.to
                    foreach other [$manager ids] {
                        if {$other ne $id} {
                            $menu.to add command -label [dict get [$manager configure $other {}] name]\
                                    -command [list {*}$Host pair add $title $id $other]
                        }
                    }
                }
                $menu add command -label {Remove cursor} -command [list {*}$Host remove $title $id]
            } elseif {$id in [$manager pair list]} {
                $menu add command -label {Reverse pair} -command [list {*}$Host pair reverse $title $id]
                $menu add command -label {Remove pair} -command [list {*}$Host pair remove $title $id]
            }
        }
        ::spicetracesurfer::gui::PresentMenu $menu $X $Y
    }
    method ScriptMenus {menu title manager} {
        # Build script actions even on an empty sheet, before any cursor is created.
        #  menu - Column popup.
        #  title - Current plot title.
        #  manager - Plot-local cursor manager.
        set scripts [$manager scripts]
        foreach {kind label} {row {Measurement rows} callback {Movement callbacks}} {
            set child [menu $menu.$kind -tearoff false]
            $menu add cascade -label $label -menu $child
            set prefix [list {*}$Host $kind]
            $child add command -label {Add...} -command [list {*}$prefix edit $title]
            if {$scripts eq {}} {
                continue
            }
            if {$kind eq {row}} {
                $child add command -label Recalculate -command [list {*}$prefix refresh $title]
            }
            foreach key [$scripts ids $kind] {
                set spec [$scripts get $kind $key]
                set actions [menu $child.$key -tearoff false]
                $child add cascade -label [dict get $spec name] -menu $actions
                $actions add command -label {Edit...} -command [list {*}$prefix edit $title $key]
                set enabled [dict get $spec enabled]
                $actions add command -label [expr {$enabled ? {Disable} : {Enable}}]\
                        -command [list {*}$prefix configure $title $key -enabled [expr {!$enabled}]]
                $actions add command -label Remove -command [list {*}$prefix remove $title $key]
            }
        }
    }
    method Clipboard {data} {
        # Copy tab-separated full precision readings with a single line per row.
        #  data - Committed matrix.
        set headings [dict get $data columns]
        set clean [list \t { } \n { } \r { }]
        set lines [list [join [linsert [lmap name [dict values $headings] {string map $clean $name}] 0 Measurement] \t]]
        dict for {key label} [dict get $data rows] {
            set line [list [string map $clean $label]]
            foreach id [dict keys $headings] {
                lappend line [string map $clean [dict getdef $data cells $id $key {}]]
            }
            lappend lines [join $line \t]
        }
        set text [join $lines \n]
        clipboard clear -displayof $Path
        clipboard append -displayof $Path -- $text
        return $text
    }
    method perform {operation args} {
        # Query or control pages using the same operations as the cursor table command.
        #  operation - Public table action.
        #  args - Validated operation arguments.
        my Sync
        switch -- $operation {
            tabs {
                return [lmap page [$Layout tabs] {$Layout tabtitle $page}]
            }
            current {
                set page [$Layout selecttab]
                if {$page ne {}} {
                    return [$Layout tabtitle $page]
                }
                return
            }
            tabscroll {
                return [$Layout tabscroll {*}$args]
            }
        }
        lassign $args title key field
        set page [my Page $title]
        switch -- $operation {
            select {
                $Layout selecttab $page
                my Queue
                return $title
            }
            move {
                $Layout movetab $page -$key [my Page $field]
                return [my perform tabs]
            }
            values {
                return [my Sheet $page]
            }
            cell {
                set data [my Sheet $page]
                if {(![dict exists $data columns $key]) || (![dict exists $data rows $field])} {
                    error {Unknown measurement column or row}
                }
                return [dict getdef $data cells $key $field {}]
            }
            copy {
                return [my Clipboard [my Sheet $page]]
            }
            view {
                my Render $page
                set tree [dict get $Trees $page]
                $tree ${key}view {*}[lrange $args 2 end]
                return [$tree ${key}view]
            }
            default {
                error "Unknown measurement table operation '$operation'"
            }
        }
    }
    method subwidget {name} {
        # Resolve a child for integration and tests.
        #  name - layout or tree for the selected sheet.
        my Sync
        switch -- $name {
            layout {
                return $Layout
            }
            tree {
                return [dict getdef $Trees [$Layout selecttab] {}]
            }
            default {
                error "Unknown cursor table subwidget '$name'"
            }
        }
    }
}
