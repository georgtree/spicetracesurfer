proc ::spicetracesurfer::gui::SortDataHeading {ns column} {
    # Tk queues heading commands with after 0. The originating panel may already be gone.
    #  ns - Original DataPanel object namespace, independent of a reused widget pathname.
    #  column - Logical column name.
    if {[namespace exists $ns]} {
        namespace inscope $ns my SortHeading $column
    }
}

oo::configurable create ::spicetracesurfer::gui::DataPanel {
    classmethod _ruffClassHook {} {
        # Supply the class overview and property descriptions to Ruff.
        #
        # Returns: Class documentation dictionary.
        return {
            preamble {
                Displays sources, RAW plots and traces in a tree. Model rows retain their object command IDs.
                Synthetic `typeGroup` rows have no model object. The panel reports context requests through
                `<<DataPanelContext>>` and leaves destination selection to the session. The Axis column shows local
                names for file defaults. For calculated traces and overridden file traces it shows the full path of the
                axis, independent of the legend format. For example, `input.raw plot0 time` and `input.csv time`
                identify different axes. A projected axis appears as `calculation {real(ac.raw plot0 FREQUENCY)}`.
                The column grows to fit calculated paths until manually resized. Missing axes leave it blank.

                Use `data columns` to show, hide or reorder metadata and `data column` to configure individual
                columns. The hierarchy is always first. Setting `data column axis -autowidth true` restores automatic
                sizing after a manual resize. Click a heading to toggle the direction of `data sort`.
                Shift-click a heading to restore model order. Sorting preserves item IDs and fold states.

                The filter row uses the same settings as `data filter`. Its `filterEnabled`, `filterEntry`
                and `filterMode` subwidgets control matching. Hidden rows keep their original IDs.

                The toolbar button shows the next action. A plus expands all sources, plots and groups. A minus
                collapses them when any source is open. Plots hidden under closed sources do not affect the action. The
                tooltip follows the icon. Both [expandAll] and [collapseAll] preserve selection.
            }
            propertydescriptions {
                -groupbytype {
                    Group traces under grey italic physical type headings, enabled by default.
                    Changing this option moves existing rows without replacing their trace objects.
                }
                -showheadings {
                    Show the column headings while retaining the tree column.
                }
            }
        }
    }
    property groupbytype -get {
        return $GroupByType
    } -set {
        if {![string is boolean -strict $value]} {
            return -code error {Expected boolean for -groupbytype}
        }
        if {$GroupByType != $value} {
            set GroupByType [expr {!!$value}]
            foreach source [$Subwidgets(treeview) children {}] {
                my refreshDataSource $source
            }
            my PositionEditor
        }
    }
    property showheadings -get {
        return [expr {{headings} in [$Subwidgets(treeview) cget -show]}]
    } -set {
        if {![string is boolean -strict $value]} {
            return -code error {Expected boolean for -showheadings}
        }
        $Subwidgets(treeview) configure -show [expr {$value ? {tree headings} : {tree}}]
        if {[info exists Subwidgets(vscroll)]} {
            my AlignScrollbar
        }
    }
    self method unknown {w args} {
        # Construct the megawidget for a dot-prefixed pathname and delegate other class calls.
        #  w - Requested widget pathname or unrecognised class subcommand.
        #  args - Constructor arguments or arguments forwarded to the next implementation.
        #
        # Returns: The widget pathname on successful construction or the delegated result.
        if {[string match .* $w]} {
            set instance [[self] new $w {*}$args]
            if {$instance eq {}} {
                return
            }
            return $w
        }
        next $w {*}$args
    }
    variable Subwidgets CollapseIcon FoldAction AutoAxisWidth ColumnGesture EditItem EditCommand EditOwner RejectedName\
            CheckingName NameCommand ActionCommand GroupByType GroupFont
    variable Filter FilterPattern FilterEnabled FilterMode FilterAfter
    variable Sort SortIcon
    initialize {
        variable ColumnsNames
        const ColumnsNames [dict create type Type numtype {Num. type} length Length axis Axis]
    }
    constructor {frameName args} {
        # Build the source tree, its scrollbars and the data panel controls.
        #  frameName - New panel widget pathname.
        #  args - Panel properties and an optional -actioncommand prefix receiving data tree operations.
        #    The optional -submitnamecommand prefix returns true when the host handled an inline submission.
        classvariable ColumnsNames
        if {[llength $args] % 2} {
            return -code error {Expected option/value pairs}
        }
        set ActionCommand [dict getdef $args -actioncommand {}]
        set NameCommand [dict getdef $args -submitnamecommand {}]
        set args [dict remove $args -actioncommand -submitnamecommand]
        namespace path [linsert [namespace path] 0 ::spicetracesurfer::gui]
        set Subwidgets(frame) [ttk::frame $frameName]
        ttk::style configure Treeview -indent 12
        set Subwidgets(toolbarFrame) [ttk::frame $frameName.toolbarFr]
        set GroupByType 1
        set GroupFont [font create]
        set CollapseIcon [image create photo]
        set FoldAction {}
        set Subwidgets(collapseButton) [ttk::button $Subwidgets(toolbarFrame).collapse -style Toolbutton\
                                                -image $CollapseIcon -padding {1 2}\
                                                -command [namespace code {my ToggleBranches}]]
        bind $Subwidgets(collapseButton) <<ThemeChanged>> [namespace code {my RefreshCollapseIcon}]
        set Sort {column none direction ascending}
        set SortIcon [image create photo]
        my CreateFilter
        set Subwidgets(treeviewFrame) [ttk::frame $frameName.treeviewFr]
        set Subwidgets(treeview) [ttk::treeview $Subwidgets(treeviewFrame).treeview -columns [dict keys $ColumnsNames]\
                                          -yscrollcommand [namespace code {my TreeScroll}]\
                                          -xscrollcommand [namespace code {my TreeHorizontalScroll}]]
        if {[llength $args]} {
            my configure {*}$args
        }
        my refreshGroupStyle
        $Subwidgets(treeview) column #0 -width 125 -stretch false
        set sortCommand [list ::spicetracesurfer::gui::SortDataHeading [self namespace]]
        dict for {columnId columnLabel} $ColumnsNames {
            $Subwidgets(treeview) heading $columnId -text $columnLabel -command [list {*}$sortCommand $columnId]
            $Subwidgets(treeview) column $columnId -width 100 -stretch false
        }
        $Subwidgets(treeview) heading #0 -text Name -command [list {*}$sortCommand name]
        bind $Subwidgets(treeview) <Shift-ButtonPress-1> [namespace code {
            if {[$Subwidgets(treeview) identify region %x %y] eq {heading}} {
                my SortHeading none
                break
            }
        }]
        set AutoAxisWidth [$Subwidgets(treeview) column axis -width]
        bind $Subwidgets(treeview) <ButtonPress-1> [namespace code {my BeginColumnGesture %x %y}]
        bind $Subwidgets(treeview) <ButtonRelease-1> [namespace code {my EndColumnGesture}]
        set Subwidgets(vscroll) [ttk::scrollbar $Subwidgets(treeviewFrame).vscroll -orient vertical\
                                          -command [list $Subwidgets(treeview) yview]]
        set Subwidgets(hscroll) [ttk::scrollbar $Subwidgets(treeviewFrame).hscroll -orient horizontal\
                                          -command [list $Subwidgets(treeview) xview]]
        pack $Subwidgets(vscroll) -side [::spicetracesurfer::gui::ScrollbarSide] -fill y
        pack $Subwidgets(hscroll) -side bottom -fill x
        pack $Subwidgets(treeview) -side left -fill both -expand true
        bind $Subwidgets(treeview) <Configure> [namespace code {my PositionEditor}]
        foreach event {<Map> <<ThemeChanged>>} {
            bind $Subwidgets(treeview) $event [namespace code {my AlignScrollbar}]
        }
        bind $Subwidgets(treeview) <Unmap> [namespace code {
            # Revealing a hidden console briefly detaches the tree during validation.
            if {![info exists CheckingName] || !$CheckingName} {
                my CloseEditor
            }
        }]
        # Deleting the selected source can leave the scrollbar fractions unchanged.
        bind $Subwidgets(treeview) <<ThemeChanged>> +[namespace code {my refreshGroupStyle}]
        bind $Subwidgets(treeview) <<ThemeChanged>> +[namespace code {my RefreshSortIcon}]
        bind $Subwidgets(treeview) <<TreeviewSelect>> [namespace code {my SyncFoldButton}]
        bind $Subwidgets(collapseButton) <Enter> [namespace code {my SyncFoldButton}]
        my SyncFoldButton
        pack $Subwidgets(toolbarFrame) -side top -fill x
        pack $Subwidgets(collapseButton) -side left
        pack $Subwidgets(filterFrame) -side top -fill x -pady {2 4}
        pack $Subwidgets(treeviewFrame) -side top -after $Subwidgets(filterFrame) -fill both -expand yes
        # context menu event on treeview
        bind $Subwidgets(treeview) <ButtonPress-3> [namespace code {my ContextMenu %x %y %X %Y}]
        # Finish construction of the megawidget command.
        rename ::$frameName ::$frameName.fr
        rename [self] ::$frameName
        bind $frameName <Destroy> +[list [self] destroy]
    }
    ### Trace name filtering
    method CreateFilter {} {
        # Keep the editor draft separate from the last valid filter applied to the tree.
        set Filter {enabled false mode glob pattern {}}
        set FilterEnabled false
        set FilterMode glob
        set FilterPattern {}
        set row [ttk::frame $Subwidgets(frame).filter]
        set Subwidgets(filterFrame) $row
        set Subwidgets(filterEnabled) [ttk::checkbutton $row.enabled -onvalue true -offvalue false\
                                               -variable [my varname FilterEnabled]\
                                               -command [namespace code {my SubmitFilter}]]
        set Subwidgets(filterEntry) [ttk::entry $row.pattern -width 5 -placeholder {Filter traces}\
                                             -textvariable [my varname FilterPattern]]
        set Subwidgets(filterMode) [ttk::button $row.mode -style TMenubutton -width 6 -text Glob\
                                            -command [namespace code {my PostFilterMenu}]]
        set menu [menu $row.mode.menu -tearoff 0]
        foreach mode {glob regexp} {
            $menu add radiobutton -label [string totitle $mode] -value $mode -variable [my varname FilterMode]\
                    -command [namespace code {my SubmitFilter}]
        }
        if {![catch {package require tooltip}]} {
            ::tooltip::tooltip $row.enabled {Enable trace name filtering}
        }
        bind $row.mode <Down> [namespace code {my PostFilterMenu}]
        bind $row.pattern <Return> [namespace code {my SubmitFilter}]
        bind $row.pattern <Escape> [namespace code {my SyncFilter}]
        trace add variable [my varname FilterPattern] write [namespace code {my QueueFilter}]
        pack $row.enabled -side left
        pack $row.mode -side right
        pack $row.pattern -side left -expand true -fill x -padx 2
        set Subwidgets(filterError) [ttk::label $Subwidgets(toolbarFrame).error -text {Invalid regexp}]
    }
    method PostFilterMenu {} {
        # Post the same themed menu for the button and menu post filter.
        set button $Subwidgets(filterMode)
        if {![winfo viewable $button]} {
            return -code error {The data filter is not visible}
        }
        ::spicetracesurfer::gui::PresentTarget filter $button.menu [winfo rootx $button]\
                [expr {[winfo rooty $button] + [winfo height $button]}]
    }
    method QueueFilter {args} {
        # Coalesce typing and clipboard edits. Programmatic field updates already match Filter.
        #  args - Variable trace arguments.
        if {[info exists FilterAfter]} {
            after cancel $FilterAfter
            unset FilterAfter
        }
        if {$FilterPattern ne [dict get $Filter pattern] || [$Subwidgets(filterEntry) instate invalid]} {
            set FilterAfter [after 150 [namespace code {my SubmitFilter}]]
        }
    }
    method SyncFilter {} {
        # Reflect a command or discard an incomplete edit without submitting another change.
        if {[info exists FilterAfter]} {
            after cancel $FilterAfter
            unset FilterAfter
        }
        set FilterEnabled [dict get $Filter enabled]
        set FilterMode [dict get $Filter mode]
        if {$FilterPattern ne [dict get $Filter pattern]} {
            set FilterPattern [dict get $Filter pattern]
        }
        $Subwidgets(filterMode) configure -text [string totitle $FilterMode]
        $Subwidgets(filterEntry) state !invalid
        pack forget $Subwidgets(filterError)
    }
    method SubmitFilter {} {
        # Keep incomplete regular expressions editable without changing the applied filter or recorder.
        if {[info exists FilterAfter]} {
            after cancel $FilterAfter
            unset FilterAfter
        }
        set enabled [expr {$FilterEnabled ? {true} : {false}}]
        if {$enabled && $FilterMode eq {regexp} && [catch {regexp -nocase -- $FilterPattern {}}]} {
            $Subwidgets(filterMode) configure -text Regexp
            $Subwidgets(filterEntry) state invalid
            pack $Subwidgets(filterError) -side right -padx 4
            return
        }
        set options [dict create enabled $enabled mode $FilterMode pattern $FilterPattern]
        if {$options eq $Filter} {
            my SyncFilter
        } elseif {$ActionCommand eq {}} {
            my FilterSettings $options
        } else {
            uplevel #0 [list {*}$ActionCommand filter -enabled $enabled -mode $FilterMode -pattern $FilterPattern]
        }
    }
    method FilterSettings {{options {}}} {
        # Read or update the shared filter, validating before changing either the controls or the rows.
        #  options - Parsed enabled, mode and pattern fields.
        if {![dict size $options]} {
            return $Filter
        }
        set next [dict merge $Filter $options]
        dict set next enabled [expr {[dict get $next enabled] ? {true} : {false}}]
        if {[dict get $next enabled] && [dict get $next mode] eq {regexp}} {
            regexp -nocase -- [dict get $next pattern] {}
        }
        set changed [expr {$next ne $Filter && ([dict get $next enabled] || [dict get $Filter enabled])}]
        set Filter $next
        my SyncFilter
        if {$changed} {
            foreach source [$Subwidgets(treeview) children {}] {
                my FilterRows $source
            }
            my PositionEditor
        }
        return
    }
    method FilterRows {parent} {
        # Apply the filter below one source, RAW plot or group without touching model ownership.
        #  parent - Existing branch item.
        #
        # Returns: True if the branch has a match or filtering is inactive.
        set tree $Subwidgets(treeview)
        set pattern [dict get $Filter pattern]
        set active [expr {[dict get $Filter enabled] && $pattern ne {}}]
        set glob [expr {[dict get $Filter mode] eq {glob}}]
        set any [expr {!$active}]
        set hide [list]
        set show [list]
        foreach row [$tree children $parent] {
            if {![$tree tag has trace $row]} {
                set match [my FilterRows $row]
            } elseif {!$active} {
                set match true
            } elseif {$glob} {
                set match [string match -nocase $pattern [$row configure -name]]
            } else {
                set match [regexp -nocase -- $pattern [$row configure -name]]
            }
            if {$match} {
                set any true
                lappend show $row
            } else {
                lappend hide $row
            }
        }
        if {[llength $hide]} {
            $tree hide $hide
        }
        if {[llength $show]} {
            $tree unhide $show
        }
        return $any
    }
    method editName {item command} {
        # Edit a source or trace name in the first column of the tree.
        #  item - Live object used as the row ID.
        #  command - Command prefix accepting the new name. Raise an error to reject it.
        my CloseEditor
        set tree $Subwidgets(treeview)
        if {![$tree exists $item] || [$tree tag has typeGroup $item]} {
            return
        }
        $tree see $item
        $tree xview moveto 0
        set entry [ttk::entry $tree.rename]
        event generate $Subwidgets(frame) <<NameOpened>> -data $entry
        set EditItem $item
        set EditCommand $command
        set CheckingName 0
        set EditOwner [winfo toplevel $tree]
        $entry insert 0 [$item configure -name]
        $entry selection range 0 end
        $entry icursor end
        my PositionEditor
        if {![winfo exists $entry]} {
            return
        }
        foreach key {Return KP_Enter} {
            bind $entry <$key> [namespace code {
                my SubmitName true
                break
            }]
        }
        bind $entry <Escape> [namespace code {
            my CloseEditor
            break
        }]
        bind $entry <FocusOut> [namespace code {
            if {[focus -displayof %W] ne {%W}} {
                my SubmitName false
            }
        }]
        # A click on a frame can leave keyboard focus in the entry.
        bind $EditOwner <ButtonPress-1> +[namespace code {my OutsideClick %W}]
        focus $entry
    }
    method OutsideClick {widget} {
        # Finish the edit when a click lands outside the entry.
        #  widget - Recipient of the mouse press.
        if {$widget ne "$Subwidgets(treeview).rename"} {
            my SubmitName false
        }
    }
    method PositionEditor {} {
        # Follow the row during scrolling and dismiss the editor if the row disappears.
        if {![info exists EditItem]} {
            return
        }
        set tree $Subwidgets(treeview)
        if {![$tree exists $EditItem]} {
            my CloseEditor
            return
        }
        set box [$tree bbox $EditItem #0]
        if {$box eq {}} {
            my CloseEditor
            return
        }
        lassign $box x y width height
        place $tree.rename -x $x -y $y -width $width -height $height
    }
    method RecordingCommit {prefix} {
        # Switch the host submission route and report the potential live draft.
        #  prefix - Host submission callback, or empty to restore the widget's ordinary commit path.
        set NameCommand $prefix
        return $Subwidgets(treeview).rename
    }
    method NameDraft {} {
        # Return the live tree item and its entry text, or empty after dismissal or removal.
        set tree $Subwidgets(treeview)
        if {![info exists EditItem] || ![winfo exists $tree.rename] ||\
                    ![$tree exists $EditItem] || ![info object isa object $EditItem]} {
            return {}
        }
        return [list $EditItem [$tree.rename get]]
    }
    method SetNameDraft {name} {
        # Replace the active tree entry without submitting it or moving focus.
        #  name - Literal replacement text, including empty.
        # Returns: Current entry text.
        set entry $Subwidgets(treeview).rename
        $entry delete 0 end
        $entry insert 0 $name
        $entry icursor end
        return [$entry get]
    }
    method SubmitName {keep {report true}} {
        # Apply a changed draft through the host callback and report validation errors to TkCon.
        #  keep - True for Enter, false when leaving the editor.
        #  report - Print GUI errors or propagate command errors to the caller.
        if {![info exists EditItem] || $CheckingName} {
            return
        }
        set tree $Subwidgets(treeview)
        set entry $tree.rename
        set name [$entry get]
        if {![$tree exists $EditItem] || ![info object isa object $EditItem] ||\
                    ($name eq [$EditItem configure -name]) ||\
                    (!$keep && [info exists RejectedName] && ($name eq $RejectedName))} {
            my CloseEditor
            return
        }
        try {
            # An interactive host may resubmit via session commitname. The inner call uses report=false.
            if {$report && ($NameCommand ne {}) && [{*}$NameCommand]} {
                return
            }
            set CheckingName 1
            {*}$EditCommand $name
        } on error {message options} {
            if {!$report} {
                set RejectedName $name
                return -options $options $message
            }
            event generate $Subwidgets(frame) <<ValidationFailed>> -data $message
            puts stderr "Name not accepted: $message"
            if {$keep && [winfo exists $entry]} {
                set RejectedName $name
                focus $entry
                return
            }
        } finally {
            set CheckingName 0
        }
        my CloseEditor
    }
    method CloseEditor {} {
        # Drop the draft and remove only this panel's temporary outside-click binding.
        if {![info exists EditItem]} {
            return
        }
        event generate $Subwidgets(frame) <<NameClosing>>
        unset EditItem EditCommand
        unset -nocomplain RejectedName
        if {[winfo exists $EditOwner]} {
            set script [namespace code {my OutsideClick %W}]
            set lines [split [bind $EditOwner <ButtonPress-1>] \n]
            bind $EditOwner <ButtonPress-1> [join [lsearch -all -inline -not -exact $lines $script] \n]
        }
        set tree $Subwidgets(treeview)
        if {[winfo exists $tree.rename]} {
            if {[focus -displayof $tree] eq "$tree.rename"} {
                focus $tree
            }
            destroy $tree.rename
        }
        event generate $Subwidgets(frame) <<NameClosed>>
    }
    method collapseAll {} {
        # Close all branches, including plots below already closed sources.
        my SetBranches false
    }
    method expandAll {} {
        # Open all sources, RAW plots and type groups without changing selection or loading vectors.
        my SetBranches true
    }
    method SetBranches {open} {
        # Apply the requested state to branch rows only.
        #  open - Boolean expansion state.
        set tree $Subwidgets(treeview)
        foreach tag {source rawplot typeGroup} {
            foreach item [$tree tag has $tag] {
                $tree item $item -open $open
            }
        }
        my SyncFoldButton
    }
    method ToggleBranches {} {
        # Read live expansion state even when a script has just modified the tree before redraw.
        set action [my NextFoldAction]
        if {$ActionCommand eq {}} {
            return [my $action]
        }
        set operation [expr {$action eq {expandAll} ? {expand} : {collapse}}]
        return [uplevel #0 [list {*}$ActionCommand $operation]]
    }
    method NextFoldAction {} {
        # Return the current toolbar action for a standalone panel or its host session.
        my SyncFoldButton
        return $FoldAction
    }
    method TreeHorizontalScroll {first last} {
        # Follow horizontal movement of the name column.
        #  first - First visible fraction.
        #  last - Last visible fraction.
        $Subwidgets(hscroll) set $first $last
        event generate $Subwidgets(treeview) <<DataViewportChanged>>
        my PositionEditor
    }
    method AlignScrollbar {} {
        # Start the scrollbar below the fixed heading and the tree field's top border.
        set tree $Subwidgets(treeview)
        set offset 0
        if {{headings} in [$tree cget -show]} {
            set offset [expr {[$tree cget -headingheight] + 1}]
        }
        pack configure $Subwidgets(vscroll) -side [::spicetracesurfer::gui::ScrollbarSide] -pady [list $offset 0]
    }
    method TreeScroll {first last} {
        # Synchronise the toolbar when the visible row range changes, including programmatic opens.
        #  first - First visible fraction reported by the tree.
        #  last - Last visible fraction reported by the tree.
        $Subwidgets(vscroll) set $first $last
        event generate $Subwidgets(treeview) <<DataViewportChanged>>
        my PositionEditor
        my SyncFoldButton
    }
    method SyncFoldButton {} {
        # Offer collapse when any source is open. Only inspect top-level rows, never individual traces.
        set tree $Subwidgets(treeview)
        set button $Subwidgets(collapseButton)
        set sources [$tree children {}]
        set action expandAll
        foreach source $sources {
            if {[$tree item $source -open]} {
                set action collapseAll
                break
            }
        }
        $button state [expr {[llength $sources] ? {!disabled} : {disabled}}]
        if {$action eq $FoldAction} {
            return
        }
        set FoldAction $action
        set label [expr {$action eq {expandAll} ? {Expand all} : {Collapse all}}]
        $button configure -text $label
        if {![catch {package require tooltip}]} {
            ::tooltip::tooltip $button $label
        }
        my RefreshCollapseIcon
    }
    method RefreshCollapseIcon {} {
        # Render the next action in the current theme's foreground colour.
        set color [ttk::style lookup Toolbutton -foreground {} [ttk::style lookup TLabel -foreground]]
        Icons render $CollapseIcon $FoldAction $color
    }
    method ContextMenu {x y X Y} {
        # Identify the row under the pointer and report its item ID, tags and screen coordinates.
        #  x - Horizontal coordinate relative to the event widget.
        #  y - Vertical coordinate relative to the event widget.
        #  X - Horizontal screen coordinate.
        #  Y - Vertical screen coordinate.
        set tree $Subwidgets(treeview)
        set item [$tree identify item $x $y]
        if {$item eq {}} {
            return
        }
        set tags [my GetItemTags $item]
        event generate $Subwidgets(frame) <<DataPanelContext>> -data [dict create item $item tags $tags X $X Y $Y]
    }
    method GetItemTags {item} {
        # Collect the recognised model tags for a tree item.
        #  item - Treeview item ID.
        #
        # Returns: Model tags or `typeGroup` for a synthetic heading.
        set tags [list]
        foreach tag {object source rawplot trace typeGroup} {
            if {[$Subwidgets(treeview) tag has $tag $item]} {
                lappend tags $tag
            }
        }
        return $tags
    }
    method addDataSource {source} {
        # Insert the source and its traces, using intermediate raw plot rows when present.
        #  source - Data source object command.
        set sourceName [$source configure -name]
        $Subwidgets(treeview) insert {} end -id $source -text $sourceName -tags {object source}
        $Subwidgets(treeview) set $source type [$source configure -type]
        my refreshDataSource $source
    }
    method refreshDataSource {source} {
        # Reconcile one source branch without recreating surviving rows or changing their open state.
        #  source - Registered file or calculation source.
        set tree $Subwidgets(treeview)
        set plots [$source getRawPlots]
        if {[dict size $plots]} {
            dict for {name plot} $plots {
                if {![$tree exists $plot]} {
                    $tree insert $source end -id $plot -text $name -tags {object rawplot}
                }
                my OrderTraces $plot true
            }
            my ReconcileRows $source [dict values $plots]
        } else {
            my OrderTraces $source true
        }
        my PositionEditor
        if {[dict get $Filter enabled] && [dict get $Filter pattern] ne {}} {
            my FilterRows $source
        }
        my SyncFoldButton
    }
    method ReconcileRows {parent rows} {
        # Remove obsolete children and apply the requested sibling order after surviving rows have moved.
        #  parent - Source, RAW plot or type group.
        #  rows - Ordered list of direct child IDs.
        set tree $Subwidgets(treeview)
        set previous [$tree children $parent]
        if {$previous eq $rows} {
            return
        }
        set keep [dict create]
        foreach row $rows {
            dict set keep $row 1
        }
        set removed [list]
        foreach row $previous {
            if {![dict exists $keep $row]} {
                lappend removed $row
            }
        }
        if {[llength $removed]} {
            $tree delete $removed
            my PositionEditor
        }
        $tree children $parent $rows
    }
    method refreshGroupStyle {} {
        # Keep group headings legible after theme or application font changes.
        set tree $Subwidgets(treeview)
        set base [ttk::style lookup Treeview -font {} TkDefaultFont]
        font configure $GroupFont {*}[font actual $base] -slant italic
        lassign [winfo rgb $tree [ttk::style lookup Treeview -background {} white]] r g b
        set colour [expr {$r + $g + $b < 3 * 32768 ? {#adadad} : {#666666}}]
        $tree tag configure typeGroup -font $GroupFont -foreground $colour
    }
    method GroupId {owner type} {
        # Use list quoting so arbitrary type labels cannot collide with other owners or object IDs.
        #  owner - Source or RAW plot object.
        #  type - Displayed physical type.
        return [list typeGroup $owner $type]
    }
    method TraceParent {owner trace} {
        # Create a presentation row on first use, scoped to the owner and literal physical type.
        #  owner - RAW plot, CSV source or calculation source.
        #  trace - Trace object whose metadata supplies the group name.
        if {!$GroupByType} {
            return $owner
        }
        set tree $Subwidgets(treeview)
        set type [$trace configure -type]
        if {$type eq {}} {
            set type unknown
        }
        set group [my GroupId $owner $type]
        if {![$tree exists $group]} {
            $tree insert $owner end -id $group -text $type -tags typeGroup -open true
        }
        return $group
    }
    ### Trace sorting
    method SortHeading {column} {
        # Toggle a logical column, or restore model order for a Shift-click.
        #  column - Logical column name or none.
        set direction ascending
        if {($column ne {none}) && ($column eq [dict get $Sort column]) &&\
                    ([dict get $Sort direction] eq {ascending})} {
            set direction descending
        }
        if {$ActionCommand ne {}} {
            uplevel #0 [list {*}$ActionCommand sort -column $column -direction $direction]
        } else {
            my SortSettings [dict create column $column direction $direction]
        }
    }
    method SortSettings {{options {}}} {
        # Read or apply the session's ordering without changing trace ownership or visibility.
        #  options - Validated column and/or direction.
        if {![dict size $options]} {
            return $Sort
        }
        set next [dict merge $Sort $options]
        if {[dict get $next column] eq {none}} {
            dict set next direction ascending
        } elseif {![dict exists $options direction] && [dict get $next column] ne [dict get $Sort column]} {
            dict set next direction ascending
        }
        if {$next eq $Sort} {
            return
        }
        set tree $Subwidgets(treeview)
        set previous [dict get $Sort column]
        if {$previous ne {none}} {
            $tree heading [expr {$previous eq {name} ? {#0} : $previous}] -image {}
        }
        set Sort $next
        my RefreshSortIcon
        foreach source [$tree children {}] {
            set plots [$source getRawPlots]
            if {[dict size $plots]} {
                dict for {name plot} $plots {
                    my OrderTraces $plot
                }
            } else {
                my OrderTraces $source
            }
        }
        my PositionEditor
    }
    method RefreshSortIcon {} {
        # Leave heading text unchanged for clipboard export and column measurement.
        set column [dict get $Sort column]
        if {$column eq {none}} {
            return
        }
        set color [ttk::style lookup Treeview.Heading -foreground {} [ttk::style lookup TLabel -foreground]]
        if {[ttk::style theme use] in {plan9 plan9-dark}} {
            set direction [expr {[dict get $Sort direction] eq {ascending} ? {up} : {down}}]
            set arrow [::ttk::theme::plan9::arrow $direction $color 12 10]
            $SortIcon blank
            $SortIcon copy $arrow -shrink
            image delete $arrow
        } else {
            lassign [winfo rgb $Subwidgets(treeview) $color] r g b
            set fill [format "#%02x%02x%02x" [expr {$r >> 8}] [expr {$g >> 8}] [expr {$b >> 8}]]
            set path [expr {[dict get $Sort direction] eq {ascending} ? {M1 8 L6 2 L11 8 Z} : {M1 2 L6 8 L11 2 Z}}]
            $SortIcon configure -format svg -data [format {<svg width="12" height="10"><path fill="%s" d="%s"/></svg>}\
                                                           $fill $path]
        }
        $Subwidgets(treeview) heading [expr {$column eq {name} ? {#0} : $column}] -image $SortIcon
    }
    method OrderTraces {owner {refresh false}} {
        # Rebuild sibling lists in model order so equal keys never depend on a previous sort.
        #  owner - Data source or RAW plot owning the trace rows.
        #  refresh - Also reconcile changed metadata and group membership.
        set tree $Subwidgets(treeview)
        set children [dict create $owner {}]
        dict for {name trace} [$owner getTraces] {
            if {$refresh} {
                set parent [my TraceParent $owner $trace]
                if {![$tree exists $trace]} {
                    $tree insert $parent end -id $trace -tags {object trace}
                } elseif {[$tree parent $trace] ne $parent} {
                    $tree move $trace $parent end
                }
                my SetTraceValues $trace
            } else {
                set parent [$tree parent $trace]
            }
            if {![dict exists $children $parent]} {
                dict lappend children $owner $parent
            }
            dict lappend children $parent $trace
        }
        set column [dict get $Sort column]
        set order [expr {[dict get $Sort direction] eq {ascending} ? {-increasing} : {-decreasing}}]
        dict for {parent rows} $children {
            # In grouped mode Type orders headings. Other columns order leaves within each group.
            set groups [expr {$GroupByType && $parent eq $owner}]
            if {($column ne {none}) && (!$GroupByType || $groups == ($column eq {type})) && [llength $rows] > 1} {
                set keys [lmap row $rows {
                    if {$groups} {
                        $tree item $row -text
                    } elseif {$column eq {name}} {
                        $row configure -name
                    } else {
                        $tree set $row $column
                    }
                }]
                set mode [expr {$column eq {length} ? {-integer} : {-dictionary}}]
                set rows [lmap index [lsort $order $mode -indices $keys] {lindex $rows $index}]
            }
            my ReconcileRows $parent $rows
        }
    }
    method removeDataSource {source} {
        # Remove the source row, its descendants and its tooltip. The session owns the data.
        #  source - DataSource object used as the root row ID.
        set tree $Subwidgets(treeview)
        ::tooltip::tooltip clear $tree,$source
        $tree delete [list $source]
        my PositionEditor
        my SyncFoldButton
    }
    method addTrace {trace} {
        # Insert a trace beneath its owner and display its metadata and optional axis name.
        #  trace - Trace object command.
        set owner [$trace getOwner]
        $Subwidgets(treeview) insert [my TraceParent $owner $trace] end -id $trace -tags {object trace}
        my SetTraceValues $trace
        if {[dict get $Sort column] ne {none}} {
            my OrderTraces $owner
            my PositionEditor
        }
        if {[dict get $Filter enabled] && [dict get $Filter pattern] ne {}} {
            set tree $Subwidgets(treeview)
            set parent [$tree parent $owner]
            my FilterRows [expr {$parent eq {} ? $owner : $parent}]
        }
    }
    method SetTraceValues {trace} {
        # Refresh a trace row after insertion or reload.
        #  trace - Trace object used as the row ID.
        set tree $Subwidgets(treeview)
        $tree set $trace type [$trace configure -type] numtype [$trace configure -numtype]\
                length [$trace configure -length]
        set label [$trace configure -name]
        if {[$trace configure -stale]} {
            set label "\[stale\] $label"
        }
        $tree item $trace -text $label
        my SetAxisValue $trace
    }
    method refreshAxisOverrides {} {
        # Refresh cross-source paths and defaults after a rename, reload or removal.
        set owners {}
        foreach trace [$Subwidgets(treeview) tag has axisOverride] {
            my SetAxisValue $trace
            dict set owners [$trace getOwner] 1
        }
        if {[dict get $Sort column] eq {axis}} {
            foreach owner [dict keys $owners] {
                my OrderTraces $owner
            }
            my PositionEditor
        }
    }
    method refreshAxis {trace} {
        # Refresh one axis and maintain the current order after an override.
        #  trace - Edited trace.
        my SetAxisValue $trace
        if {[dict get $Sort column] eq {axis}} {
            my OrderTraces [$trace getOwner]
            my PositionEditor
        }
    }
    method SetAxisValue {trace} {
        # Update the Axis column and index rows with an active override.
        #  trace - Trace object used as the tree row ID.
        set tree $Subwidgets(treeview)
        set override [$trace configure -axisoverride]
        if {$override ne {}} {
            $tree tag add axisOverride [list $trace]
        } elseif {[$tree tag has axisOverride $trace]} {
            $tree tag remove axisOverride [list $trace]
        }
        set axis [$trace configure -axis]
        if {$axis eq {}} {
            set label {}
        } elseif {($override ne {}) || ([[$trace configure -source] configure -type] eq {calculation})} {
            set label [$axis path]
            set operation [$trace configure -axisrepresentation]
            if {($operation ne {}) && !(($operation eq {real}) && [$axis complexFrequency])} {
                set label "${operation}($label)"
            }
            my FitAxisColumn $label
        } else {
            set label [$axis configure -name]
        }
        $tree set $trace axis $label
    }
    method DisplayColumns {{options {}}} {
        # Read or replace the visible columns. The hierarchy always comes first.
        #  options - Optional dictionary with the requested order of logical names.
        #
        # Returns: The current order including the name column.
        classvariable ColumnsNames
        set tree $Subwidgets(treeview)
        if {[dict exists $options order]} {
            set order [dict get $options order]
            if {([lindex $order 0] ne {name}) || ([llength $order] != [llength [lsort -unique $order]])} {
                return -code error {Expected unique columns starting with name}
            }
            set visible [lrange $order 1 end]
            foreach column $visible {
                if {![dict exists $ColumnsNames $column]} {
                    return -code error "Unknown data column '$column'"
                }
            }
            $tree configure -displaycolumns $visible
            my PositionEditor
        }
        set visible [$tree cget -displaycolumns]
        if {[lindex $visible 0] eq {#all}} {
            set visible [dict keys $ColumnsNames]
        }
        return [linsert $visible 0 name]
    }
    method ColumnSettings {column {options {}}} {
        # Read live Tk values or apply validated settings in one column update.
        #  column - Logical column name independent of display position.
        #  options - Parsed settings dictionary without leading dashes.
        #
        # Returns: Current settings on a read.
        classvariable ColumnsNames
        set tree $Subwidgets(treeview)
        if {$column eq {name}} {
            set id #0
        } elseif {[dict exists $ColumnsNames $column]} {
            set id $column
        } else {
            return -code error "Unknown data column '$column'"
        }
        set width [$tree column $id -width]
        set minimum [$tree column $id -minwidth]
        set settings [dict create width $width minwidth $minimum anchor [$tree column $id -anchor]]
        if {$column eq {axis}} {
            dict set settings autowidth [expr {$width == $AutoAxisWidth}]
        } elseif {[dict exists $options autowidth]} {
            return -code error {-autowidth is available only for axis}
        }
        if {![dict size $options]} {
            return $settings
        }
        set minimum [dict getdef $options minwidth $minimum]
        set width [dict getdef $options width [expr {max($minimum, $width)}]]
        if {($minimum < 1) || ($width < $minimum) || ($width > 32767)} {
            return -code error {Expected 1 <= minwidth <= width <= 32767 pixels}
        }
        set auto [dict getdef $options autowidth false]
        if {$auto && [dict exists $options width]} {
            return -code error {Cannot set a fixed width with -autowidth true}
        }
        if {$auto} {
            set width [expr {max(100, $minimum)}]
            set font [ttk::style lookup Treeview -font {} TkDefaultFont]
            foreach row [$tree tag has trace] {
                set width [expr {max($width, [font measure $font [$tree set $row axis]] + 16)}]
            }
        }
        set anchor [dict getdef $options anchor [dict get $settings anchor]]
        $tree column $id -width $width -minwidth $minimum -anchor $anchor
        if {$column eq {axis}} {
            if {[dict getdef $options autowidth [dict get $settings autowidth]] && ![dict exists $options width]} {
                set AutoAxisWidth $width
            } else {
                set AutoAxisWidth {}
            }
        }
        my PositionEditor
    }
    method BeginColumnGesture {x y} {
        # Remember the pre-drag value before the Treeview class binding runs.
        #  x - Horizontal coordinate inside the tree.
        #  y - Vertical coordinate inside the tree.
        unset -nocomplain ColumnGesture
        set tree $Subwidgets(treeview)
        switch -- [$tree identify region $x $y] {
            heading {
                set ColumnGesture [list columns [my DisplayColumns]]
            }
            separator {
                set id [$tree column [$tree identify column $x $y] -id]
                set ColumnGesture [list column [$tree column $id -width] $id]
            }
        }
    }
    method EndColumnGesture {} {
        # Send only final changes through the same command path as a console edit.
        if {![info exists ColumnGesture]} {
            return
        }
        lassign $ColumnGesture operation before id
        unset ColumnGesture
        if {$operation eq {columns}} {
            set after [my DisplayColumns]
            set args [list $after]
        } else {
            set after [$Subwidgets(treeview) column $id -width]
            if {$id eq {#0}} {
                set id name
            }
            set args [list $id -width $after]
        }
        if {$after eq $before} {
            return
        }
        if {$ActionCommand ne {}} {
            uplevel #0 [list {*}$ActionCommand $operation {*}$args]
        } elseif {$operation eq {column}} {
            my ColumnSettings $id [dict create width $after]
        }
    }
    method FitAxisColumn {label} {
        # Grow the Axis column for a full path until the user chooses a width.
        #  label - Full display path of the associated axis.
        set tree $Subwidgets(treeview)
        if {[$tree column axis -width] != $AutoAxisWidth} {
            return
        }
        set font [ttk::style lookup Treeview -font {} TkDefaultFont]
        set width [expr {[font measure $font $label] + 16}]
        if {$width > $AutoAxisWidth} {
            $tree column axis -width $width
            set AutoAxisWidth $width
        }
    }
    method subwidget {name} {
        # Look up a named child of the panel.
        #  name - Subwidget key such as `treeview`.
        #
        # Returns: The Tk pathname. An unknown name raises an error.
        if {[info exists Subwidgets($name)]} {
            return $Subwidgets($name)
        } else {
            return -code error "Widget with name '$name' does not exist in a list of availible subwidgets"
        }
    }
    method treeview {args} {
        # Forward a subcommand to the underlying treeview.
        #  args - Treeview subcommand and its arguments.
        #
        # Returns: The result of the treeview command.
        tailcall $Subwidgets(treeview) {*}$args
    }
    method getTrace {item} {
        # Resolve an item tagged as a trace.
        #  item - Treeview item ID.
        #
        # Returns: The trace object command or an empty string for another row type.
        if {[$Subwidgets(treeview) tag has trace $item]} {
            return $item
        } else {
            return
        }
    }
    destructor {
        # Release the editor, toolbar image and any frame created during construction.
        if {[info exists FilterAfter]} {
            after cancel $FilterAfter
        }
        my CloseEditor
        if {[info exists GroupFont]} {
            font delete $GroupFont
        }
        if {[info exists SortIcon]} {
            image delete $SortIcon
        }
        if {[info exists CollapseIcon]} {
            image delete $CollapseIcon
        }
        if {[info exists Subwidgets(frame)] && [winfo exists $Subwidgets(frame)]} {
            bind $Subwidgets(frame) <Destroy> {}
            destroy $Subwidgets(frame)
        }
    }
}
