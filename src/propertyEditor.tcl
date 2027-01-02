oo::class create ::spicetracesurfer::gui::PropertyEditor {
    classmethod _ruffClassHook {} {
        # Supply the class overview for Ruff.
        #
        # Returns: Class documentation dictionary.
        return {
            preamble {
                Display a two-column property sheet in the Inspector. The caller supplies the rows and
                callbacks that apply or reset a value. The widget owns the current draft, selection and
                column widths. Use [display] to change the inspected object and [cancel] to discard a draft.
            }
        }
    }
    variable Frame Table Cells Rows Apply Reset Key Index Viewport NaturalWidth Initial ChoiceKeys ExplicitChoice
    variable CommitCommand ColumnDrag ManualWidths PickCommand CheckDraft
    self method unknown {w args} {
        # Construct an editor at a widget path.
        #  w - Frame pathname or class method.
        #  args - Remaining class arguments.
        if {[string match .* $w]} {
            [self] new $w {*}$args
            return $w
        }
        next $w {*}$args
    }
    constructor {w {pickCommand {}} {commitCommand {}}} {
        # Build a two-column property sheet independent of the inspected objects.
        #  w - Frame pathname.
        #  pickCommand - Optional prefix receiving a colour property key when its swatch is clicked.
        #  commitCommand - Optional host callback returning true when it handled the submission.
        set CommitCommand $commitCommand
        set PickCommand $pickCommand
        package require Tktable 2.12
        set Frame [ttk::frame $w -style InspectorProperties.TFrame -padding {1 0 0 0}]
        set Key {}
        set Rows {}
        set Apply {}
        set Reset {}
        set Index {}
        set ColumnDrag {}
        set ManualWidths {}
        # TkTable scrolls by column. Pan the table in pixels to expose the end of wide cells.
        # Leave the tree field's right and bottom edges visible next to the scrollbars.
        ttk::frame $w.edge -style InspectorProperties.TFrame
        set Viewport [canvas $w.viewport -width 1 -height 1 -highlightthickness 0 -borderwidth 0\
                              -xscrollcommand [namespace code {my ScrollChanged x}]]
        set Table [::table $w.table -variable [my varname Cells] -cols 2 -rows 2 -titlerows 1\
                           -width 2 -height 8 -colstretchmode last -selectmode browse -selecttype row\
                           -state disabled -relief flat -borderwidth 0 -highlightthickness 0 -anchor w\
                           -padx 0 -pady 0 -ipadx 4 -resizeborders none -multiline 0 -drawmode slow\
                           -yscrollcommand [namespace code {my ScrollChanged y}]]
        ttk::label $w.title -anchor w -padding 4 -text {Choose Properties... from a menu}
        $Viewport create window 0 0 -anchor nw -window $Table -tags sheet
        # Let TkTable position the themed headings just like any other embedded cell.
        foreach id {0 1} column {property value} label {Property Value} {
            set Cells(0,$id) $label
            set heading [ttk::label $Table.$column -style Treeview.Heading -text $label -anchor center]
            $Table window configure 0,$id -window $heading -sticky nsew -padx 0 -pady 0
            bind $heading <Motion> [namespace code {my HeadingCursor %W %x}]
            bind $heading <ButtonPress-1> [namespace code {my BeginResize %W %x %X}]
            bind $heading <Double-Button-1> [namespace code {my FitColumn %W %x}]
            bind $heading <B1-Motion> [namespace code {my ResizeColumn %X}]
            bind $heading <ButtonRelease-1> [namespace code {
                set ColumnDrag {}
                my HeadingCursor %W %x
            }]
        }
        set modifier [expr {[tk windowingsystem] eq {aqua} ? {Option} : {Alt}}]
        foreach target [list $Table $Table.property $Table.value] {
            bind $target <$modifier-Double-Button-1> [namespace code {
                my FitColumns
                break
            }]
        }
        bind $Viewport <Configure> [namespace code {my FitTable}]
        ttk::frame $w.corner
        ttk::scrollbar $w.y -orient vertical -command [list $Table yview]
        ttk::scrollbar $w.x -orient horizontal -command [list $Viewport xview]
        ttk::button $w.reset -text {Reset to defaults} -command [namespace code {my ResetSheet}]
        grid $w.title -row 0 -column 0 -columnspan 3 -sticky ew
        grid $w.edge -row 1 -column 1 -sticky nsew
        grid $Viewport -row 1 -column 1 -sticky nsew -padx {0 1} -pady 1
        grid $w.corner -row 1 -column 2 -sticky new
        grid $w.y -row 1 -column 2 -sticky ns
        ::spicetracesurfer::gui::GridScrollbar $w.corner
        ::spicetracesurfer::gui::GridScrollbar $w.y
        grid $w.x -row 2 -column 1 -sticky ew
        grid columnconfigure $w 1 -weight 1
        grid rowconfigure $w 1 -weight 1
        my refreshStyle
        bind $Table <<ThemeChanged>> [namespace code {my refreshStyle}]
        foreach event {<KeyRelease> <ButtonRelease-1>} {
            bind $Table $event +[list event generate $Frame <<PropertyNavigation>>]
        }
        bind $Table <Button-1> [namespace code {my cancel}]
        bind $Table <Double-Button-1> [namespace code {
            set cell [%W index @%x,%y]
            lassign [%W bbox $cell] x y width height
            if {%y < $y + $height && %x < $x + $width} {
                my EditRow [%W index $cell row]
            }
        }]
        foreach key {Return F2} {
            bind $Table <$key> [namespace code {
                if {![catch {%W index active row} row]} {
                    my EditRow $row
                }
                break
            }]
        }
        bind $Table <Unmap> [namespace code {my cancel}]
        rename ::$w ::$w.fr
        rename [self] ::$w
        bind $w <Destroy> [list [self] destroy]
    }
    destructor {
        # Remove the destruction binding before releasing the property sheet frame.
        if {[info exists Frame] && [winfo exists $Frame]} {
            bind $Frame <Destroy> {}
            destroy $Frame
        }
    }
    method refreshStyle {} {
        # Match the classic table and its selection tags to the current ttk palette and fonts.
        set bg [ttk::style lookup Treeview -background {} white]
        set fg [ttk::style lookup TLabel -foreground {} black]
        set accent [ttk::style lookup Treeview -background {selected focus} #356893]
        set selected [ttk::style lookup Treeview -foreground {selected focus} white]
        set height [expr {[font metrics TkDefaultFont -linespace] + 12}]
        $Table configure -font TkDefaultFont -background $bg -foreground $fg -rowheight -$height
        # Extend the fixed heading over the scrollbar and track changes in the row height.
        # Treeview adds two pixels to the heading layout unless the theme sets an explicit height.
        set heading [ttk::style lookup Treeview -headingheight]
        if {($heading eq {}) || ([winfo pixels $Table $heading] <= 0)} {
            set heading [expr {[winfo reqheight $Table.property] + 2}]
        } else {
            set heading [winfo pixels $Table $heading]
        }
        $Table height 0 -$heading
        set offset [expr {$heading + 1}]
        $Frame.corner configure -height $offset
        grid configure $Frame.y -pady [list $offset 0]
        foreach tag {sel active} {
            $Table tag configure $tag -background $accent -foreground $selected -relief flat
        }
        $Viewport configure -background $bg
        dict for {key row} $Index {
            if {[winfo exists $Table.chip$row]} {
                my StyleSwatch $key
            }
        }
        my MeasureTable
    }
    method MeasureTable {} {
        # Size each column for its widest literal value, including padding and the heading.
        set label [font measure TkHeadingFont Property]
        set value [font measure TkHeadingFont Value]
        dict for {key row} $Index {
            set label [expr {max($label, [font measure TkDefaultFont $Cells($row,0)])}]
            set width [font measure TkDefaultFont $Cells($row,1)]
            if {[llength [dict get $Rows $key]] == 4} {
                set caption [dict getdef [my colorOptions $key] $Cells($row,1) $Cells($row,1)]
                set width [expr {[font measure TkDefaultFont $caption] + [font metrics TkDefaultFont -linespace] + 10}]
            }
            set value [expr {max($value, $width)}]
        }
        incr label 12
        incr value 16
        set label [dict getdef $ManualWidths property $label]
        set value [dict getdef $ManualWidths value $value]
        $Table width 0 -$label 1 -$value
        set NaturalWidth [expr {$label + $value}]
        my FitTable
    }
    method FitTable {} {
        # Fill the viewport when the two columns fit and scroll the excess otherwise.
        set width $NaturalWidth
        if {![dict exists $ManualWidths value]} {
            set width [expr {max($width, [winfo width $Viewport])}]
        }
        set height [winfo height $Viewport]
        $Viewport itemconfigure sheet -width $width -height $height
        $Viewport configure -scrollregion [list 0 0 $width $height]
    }
    method HeadingCursor {heading x} {
        # Resolve either side of the shared separator and the outer edge of Value.
        #  heading - Embedded heading label.
        #  x - Local pointer coordinate.
        set column {}
        if {$x >= [winfo width $heading] - 5} {
            set column [winfo name $heading]
        } elseif {($heading eq "$Table.value") && ($x < 5)} {
            set column property
        }
        $heading configure -cursor [expr {$column eq {} ? {} : {sb_h_double_arrow}}]
        return $column
    }
    method BeginResize {heading x rootX} {
        # Capture the displayed width, including any spare space occupied by Value.
        #  heading - Embedded heading label.
        #  x - Local pointer coordinate.
        #  rootX - Screen coordinate at the start of the drag.
        set ColumnDrag {}
        set column [my HeadingCursor $heading $x]
        if {$column ne {}} {
            set ColumnDrag [list $column $rootX [winfo width $Table.$column]]
        }
    }
    method FitColumns {} {
        # Restore both automatic widths in one measurement and cancel a pending separator drag.
        # Returns: Requested pixel widths before Value stretches into spare space.
        set ColumnDrag {}
        set ManualWidths {}
        event generate $Frame <<PropertyNavigation>>
        my MeasureTable
        return [dict create property [my SheetColumn {column property}] value [my SheetColumn {column value}]]
    }
    method FitColumn {heading x} {
        # Restore automatic sizing only when the double-click hits a separator.
        #  heading - Embedded heading label.
        #  x - Local pointer coordinate.
        set ColumnDrag {}
        set column [my HeadingCursor $heading $x]
        if {$column ne {}} {
            my SheetColumn [dict create column $column width auto]
        }
    }
    method ResizeColumn {rootX} {
        # Use screen coordinates so scrolling the canvas cannot change the drag distance.
        #  rootX - Current pointer position on screen.
        if {$ColumnDrag ne {}} {
            lassign $ColumnDrag column start width
            set pixels [expr {max(24, min(32767, $width + $rootX - $start))}]
            my SheetColumn [dict create column $column width $pixels]
        }
    }
    method ResetSheet {} {
        # Discard any draft before restoring the inspected object.
        if {$Reset ne {}} {
            my cancel
            return [uplevel #0 [list {*}$Reset]]
        }
    }
    method StyleSwatch {key} {
        # Refresh the displayed chip and literal value after a theme or font change.
        #  key - Colour field on the current sheet.
        set row [dict get $Index $key]
        set f $Table.chip$row
        set bg [$Table cget -background]
        set fg [$Table cget -foreground]
        set size [font metrics TkDefaultFont -linespace]
        $f configure -background $bg
        $f.value configure -background $bg -foreground $fg -text $Cells($row,1)
        $f.sample configure -width $size -height $size -highlightbackground $fg
        $f.sample delete all
        set color $Cells($row,1)
        if {[catch {winfo rgb $f $color}]} {
            $f.sample configure -background $bg
            $f.sample create line 0 $size $size 0 -fill $fg
            $f.value configure -text [dict getdef [my colorOptions $key] $color $color]
        } else {
            $f.sample configure -background $color
        }
    }
    method Swatch {key} {
        # Let TkTable scroll the clickable sample and its text as one value cell.
        #  key - Property identifier.
        if {($PickCommand eq {}) || ([llength [dict get $Rows $key]] != 4)} {
            return
        }
        set row [dict get $Index $key]
        set f [frame $Table.chip$row -borderwidth 0]
        pack [canvas $f.sample -cursor hand2 -highlightthickness 1 -takefocus 1] -side left -padx 4
        pack [label $f.value -font TkDefaultFont -anchor w -padx 0 -borderwidth 0] -side left -fill both -expand true
        my StyleSwatch $key
        if {![catch {package require tooltip}]} {
            ::tooltip::tooltip $f.sample "Choose colour ([$f.value cget -text])"
        }
        foreach event {<Button-1> <Return> <space>} {
            bind $f.sample $event [list {*}$PickCommand $key]
        }
        bind $f.value <Double-Button-1> [namespace code [list my edit $key]]
        $Table window configure $row,1 -window $f -sticky nsew -padx 0 -pady 0
    }
    method colorOptions {key} {
        # Return supported special values for an editable colour field.
        #  key - Property identifier.
        set row [my Field $key]
        if {[llength $row] != 4} {
            error "Property '$key' is not a colour"
        }
        return [lindex $row 3]
    }
    method display {title rows command {force true} {reset {}}} {
        # Replace the sheet. Each key identifies one row independently of its caption.
        #  title - Description of the current target.
        #  rows - Ordered dictionary of keys to lists containing caption, value and optional editor.
        #    A fourth item on a text row supplies a colour policy dictionary and enables the swatch.
        #    Omit the editor for read-only rows. Use text or a list starting with choice followed by values.
        #    For dynamic choices supply dynamic, a command prefix returning a list and optionally
        #    the stored setting when it differs from the displayed value. For mapped choices supply
        #    mapped, a prefix returning a value-to-label dictionary, the effective value and the
        #    stored value. The callback receives the underlying value even for duplicate labels.
        #    For checks supply a key-to-label dictionary and a toggle prefix taking the draft and clicked key.
        #    A fifth row item supplies display text independently of the value. Leave the fourth empty then.
        #  command - Command prefix receiving the key and proposed value. Return false to reject.
        #  force - Set false for a refresh to preserve an unchanged sheet and any pending edit.
        #  reset - Optional command prefix for restoring this target's defaults.
        if {!$force && ($rows eq $Rows) && ($title eq [$Frame.title cget -text]) &&\
                    ($command eq $Apply) && ($reset eq $Reset)} {
            return
        }
        my cancel
        set Reset $reset
        if {$Reset eq {}} {
            grid forget $Frame.reset
        } else {
            grid $Frame.reset -row 3 -column 0 -columnspan 3 -sticky ew -padx 4 -pady 4
        }
        set ColumnDrag {}
        set ManualWidths {}
        set Rows $rows
        set Apply $command
        $Frame.title configure -text $title
        $Table selection clear all
        $Table activate {}
        foreach n [dict values $Index] {
            if {[winfo exists $Table.chip$n]} {
                $Table window delete $n,1
            }
            unset -nocomplain Cells($n,0) Cells($n,1)
        }
        set Index [dict create]
        set n 0
        $Table configure -rows [expr {max(2, 1 + [dict size $Rows])}]
        dict for {key spec} $Rows {
            incr n
            dict set Index $key $n
            lassign $spec label value editor
            if {$editor ne {}} {
                append label { ✎}
            }
            set Cells($n,0) $label
            if {[llength $spec] == 5} {
                set Cells($n,1) [lindex $spec 4]
            } else {
                set Cells($n,1) $value
            }
            my Swatch $key
        }
        my MeasureTable
        $Viewport xview moveto 0
        $Table yview moveto 0
    }
    method ActiveField {} {
        # Resolve the current table row to a key without exposing numeric indices.
        if {![catch {$Table index active row} row] && ($row > 0)} {
            return [lindex [dict keys $Index] $row-1]
        }
        return
    }
    method NavigateRow {field action} {
        # Make a row visible. Explicit activation discards an existing draft like a click.
        #  field - Validated property key.
        #  action - Activate or see.
        set cell [dict get $Index $field],1
        if {$action eq {activate}} {
            my cancel
            $Table selection clear all
            $Table activate $cell
            $Table selection set $cell
        }
        $Table see $cell
        return
    }
    method SheetColumn {opts} {
        # Read or set a TkTable pixel width and keep the canvas scroll region in sync.
        #  opts - Column name and optional pixel width or auto to resume content sizing.
        set column [dict get $opts column]
        set id [expr {$column eq {value}}]
        if {[dict exists $opts width]} {
            event generate $Frame <<PropertyNavigation>>
            set width [dict get $opts width]
            if {$width eq {auto}} {
                dict unset ManualWidths $column
                my MeasureTable
            } else {
                if {![string is integer -strict $width] || ($width < 1) || ($width > 32767)} {
                    return -code error {Expected width from 1 to 32767 pixels or auto}
                }
                dict set ManualWidths $column $width
                $Table width $id -$width
                set NaturalWidth [expr {abs([$Table width 0]) + abs([$Table width 1])}]
                my FitTable
            }
        }
        return [expr {abs([$Table width $id])}]
    }
    method ScrollChanged {axis first last} {
        # Update the appropriate scrollbar and notify listeners of property navigation.
        #  axis - Scroll direction, x or y.
        #  first - First visible fraction.
        #  last - Last visible fraction.
        $Frame.$axis set $first $last
        event generate $Frame <<PropertyNavigation>>
    }
    method SheetView {axis request} {
        # Return viewport fractions after an optional movement.
        #  axis - x for the canvas or y for TkTable.
        #  request - Validated Tk scrolling arguments.
        set widget [expr {$axis eq {x} ? $Viewport : $Table}]
        if {[llength $request]} {
            $widget ${axis}view {*}$request
        }
        return [$widget ${axis}view]
    }
    method Fields {} {
        # Return public row keys in display order.
        return [dict keys $Rows]
    }
    method CanReset {} {
        # Report whether the current sheet offers a reset button.
        return [expr {$Reset ne {}}]
    }
    method Field {key} {
        # Resolve a row without changing the active editor.
        #  key - Property key.
        if {![dict exists $Rows $key]} {
            return -code error "Unknown property '$key'"
        }
        return [dict get $Rows $key]
    }
    method CheckWritable {key} {
        # Reject read-only fields without discarding an existing draft.
        #  key - Property key.
        if {[lindex [my Field $key] 2] eq {}} {
            return -code error "Property '$key' is read-only"
        }
    }
    method Choices {editor} {
        # Resolve the choices for a single field only when requested.
        #  editor - Field editor specification.
        switch -- [lindex $editor 0] {
            checks {
                return [dict keys [lindex $editor 1]]
            }
            mapped -
            dynamic {
                return [{*}[lindex $editor 1]]
            }
            default {
                return [lrange $editor 1 end]
            }
        }
    }
    method InputValue {} {
        # Keep transient filter text out of inspection, validation and recording.
        if {[lindex [dict get $Rows $Key] 2] eq {text}} {
            return [$Table.input get]
        }
        return [$Table.input draft]
    }
    method FieldInfo {key} {
        # Describe one row without exposing callbacks, widget names or model objects.
        #  key - Property key.
        lassign [my Field $key] label value editor
        set editing [expr {$key eq $Key}]
        set choices {}
        if {$editing} {
            set draft [my InputValue]
            if {[lindex $editor 0] eq {checks}} {
                set draft $CheckDraft
                set choices [my Choices $editor]
            } elseif {[llength $ChoiceKeys]} {
                set choices $ChoiceKeys
                set index [$Table.input current]
                if {$index >= 0} {
                    set draft [lindex $choices $index]
                }
            } elseif {$editor ne {text}} {
                set choices [$Table.input cget -values]
            }
        } else {
            set choices [my Choices $editor]
            if {[lindex $editor 0] eq {mapped}} {
                set choices [dict keys $choices]
            }
        }
        set result [dict create label $label value $value editable [expr {$editor ne {}}] choices $choices\
                            editing $editing]
        if {[llength [my Field $key]] == 4} {
            dict set result colors [my colorOptions $key]
        } elseif {[llength [my Field $key]] == 5} {
            dict set result display $Cells([dict get $Index $key],1)
        }
        if {$editing} {
            dict set result draft $draft
        }
        return $result
    }
    method value {key} {
        # Read a committed value.
        #  key - Property key.
        return [lindex [my Field $key] 1]
    }
    method EditRow {row} {
        # Translate a mouse or keyboard request into a property key.
        #  row - Numeric table row below the title.
        if {($row > 0) && ($row <= [dict size $Rows])} {
            set input [my edit [lindex [dict keys $Rows] $row-1]]
            if {($input ne {}) && ([winfo class $input] eq {TCombobox})} {
                bind $input <Map> {%W post}
            }
        }
    }
    method edit {key} {
        # Embed the appropriate ttk editor in a writable value cell.
        #  key - Property key.
        #
        # Returns: Input pathname or empty for read-only properties.
        my cancel
        lassign [dict get $Rows $key] label value editor
        if {$editor eq {}} {
            return
        }
        set cell [dict get $Index $key],1
        if {[winfo exists $Table.chip[dict get $Index $key]]} {
            $Table window delete $cell
        }
        $Table activate $cell
        $Table see $cell
        if {$NaturalWidth > [winfo width $Viewport]} {
            set start [lindex [$Table bbox $cell] 0]
            $Viewport xview moveto [expr {double($start) / $NaturalWidth}]
        }
        set Initial $value
        set ExplicitChoice false
        set ChoiceKeys {}
        set input $Table.input
        if {$editor eq {text}} {
            ttk::entry $input
            $input insert 0 $value
            $input selection range 0 end
            $input icursor end
            bind $input <FocusOut> [namespace code {my cancel}]
        } else {
            set type [lindex $editor 0]
            set choices [my Choices $editor]
            if {$type eq {mapped}} {
                set effective [lindex $editor 2]
                set Initial [lindex $editor 3]
                set ChoiceKeys [dict keys $choices]
                set choices [dict values $choices]
            } elseif {$type eq {checks}} {
                set choices [dict values [lindex $editor 1]]
            } elseif {$type eq {dynamic} && [llength $editor] > 2} {
                set Initial [lindex $editor 2]
            }
            ::spicetracesurfer::gui::FilterCombobox $input -values $choices
            if {$type eq {checks}} {
                $input checklist [namespace code {my ToggleCheck}] [namespace code {my commit}] [namespace code {my cancel}]
                my SetChecks $editor $value
            } elseif {($type eq {mapped}) && ([set index [lsearch -exact $ChoiceKeys $effective]] >= 0)} {
                $input current $index
            } else {
                $input set $value
            }
            bind $input <<FilterChanged>> [list event generate $Frame <<PropertyNavigation>>]
            bind $input <<FilterClearing>> [list event generate $Frame <<PropertyEditChanged>>]
            bind $input <<ComboboxSelected>> [namespace code {my commit true}]
        }
        foreach keysym {Return KP_Enter} {
            bind $input <$keysym> +[namespace code {
                my commit
                break
            }]
        }
        bind $input <Escape> +[namespace code {
            my cancel
            focus $Table
            break
        }]
        set Key $key
        # Keep the arrow and insertion point visible even when a different row is very wide.
        set sticky nsew
        if {$NaturalWidth > [winfo width $Viewport]} {
            set sticky nsw
            set chars [expr {max(1, ([winfo width $Viewport] - 32) / [font measure TkTextFont 0])}]
            $input configure -width $chars
        }
        $Table window configure $cell -window $input -sticky $sticky -padx 0 -pady 0
        focus $input
        event generate $Frame <<PropertyOpened>> -data $input
        event generate $Frame <<PropertyEditChanged>>
        return $input
    }
    method SetChecks {editor value} {
        # Stage a list of stable keys, retaining the filter and the order supplied by a script.
        #  editor - Checklist specification.
        #  value - List of checked keys.
        set choices [lindex $editor 1]
        set keys [dict keys $choices]
        set indices {}
        set labels {}
        foreach key $value {
            if {![dict exists $choices $key]} {
                return -code error "Invalid selection '$key'"
            }
            lappend indices [lsearch -exact $keys $key]
            lappend labels [dict get $choices $key]
        }
        set CheckDraft $value
        event generate $Frame <<PropertyNavigation>>
        $Table.input checked $indices [join $labels {, }]
    }
    method ToggleCheck {index} {
        # Toggle a filtered row using its index in the unfiltered choices.
        #  index - Original zero-based choice index.
        set editor [lindex [my Field $Key] 2]
        set key [lindex [my Choices $editor] $index]
        my SetChecks $editor [{*}[lindex $editor 2] $CheckDraft $key]
    }
    method FilterChoices {opts} {
        # Query or set the filter for the active dropdown.
        #  opts - Optional pattern or a visible flag requesting the matching public keys.
        if {($Key eq {}) || ([lindex [dict get $Rows $Key] 2] eq {text})} {
            return -code error {No choice property is being edited}
        }
        if {[dict exists $opts widget]} {
            return $Table.input
        }
        if {[dict exists $opts visible]} {
            set keys [dict get [my FieldInfo $Key] choices]
            return [lmap index [$Table.input visible] {lindex $keys $index}]
        }
        if {[dict exists $opts pattern]} {
            return [$Table.input filter [dict get $opts pattern]]
        }
        return [$Table.input filter]
    }
    method RecordingCommit {prefix} {
        # Switch the host submission route and report the potential live draft.
        #  prefix - Host submission callback, or empty to restore the widget's ordinary commit path.
        set CommitCommand $prefix
        return $Table.input
    }
    method Draft {opts} {
        # Read or replace the active editor without submitting a change.
        #  opts - Parsed arguments with an optional value.
        # Returns: Entry text or the current public choice key.
        if {$Key eq {}} {
            error {No property edit is active}
        }
        if {[dict exists $opts value]} {
            set value [dict get $opts value]
            set editor [lindex [my Field $Key] 2]
            if {[lindex $editor 0] eq {checks}} {
                my SetChecks $editor $value
            } elseif {$editor eq {text}} {
                $Table.input delete 0 end
                $Table.input insert 0 $value
                $Table.input icursor end
            } else {
                set choices [dict get [my FieldInfo $Key] choices]
                set index [lsearch -exact $choices $value]
                if {$index < 0} {
                    error "Invalid choice '$value' for property '$Key'"
                }
                $Table.input current $index
                # Selecting the displayed inherited axis explicitly still changes its policy.
                set ExplicitChoice true
            }
        }
        return [dict get [my FieldInfo $Key] draft]
    }
    method SubmitDraft {opts callback} {
        # Apply optional console input through the same path as a deferred commit.
        #  opts - Parsed arguments with an optional value.
        #  callback - Session submission prefix that propagates validation errors.
        my Draft $opts
        my Submit false $callback
    }
    method commit {{selected false}} {
        # Submit changed values only. Keep the field open when validation fails.
        #  selected - True for a deliberate list selection. Compare it with the stored setting.
        #    Return preserves any explicit draft choice, otherwise it compares with the opening value.
        if {($Key ne {}) && ($CommitCommand ne {}) && [{*}$CommitCommand $selected]} {return}
        my Submit $selected $Apply
    }
    method Submit {selected callback} {
        # Compare against the stored or displayed value and close only after acceptance.
        #  selected - True for an explicit dropdown choice.
        #  callback - Widget or console submission prefix.
        if {$Key eq {}} {
            return
        }
        set label [my InputValue]
        set value $label
        set previous [my value $Key]
        set row [my Field $Key]
        if {[lindex $row 2 0] eq {checks}} {
            set value $CheckDraft
        } elseif {($selected) || ($ExplicitChoice) || (([llength $ChoiceKeys]) && ($label ne $Cells([dict get $Index $Key],1)))} {
            set previous $Initial
            if {[llength $ChoiceKeys]} {
                set index [$Table.input current]
                if {$index < 0} {
                    return
                }
                set value [lindex $ChoiceKeys $index]
            }
        } elseif {[llength $ChoiceKeys]} {
            set value $previous
        }
        if {$value ne $previous} {
            if {![{*}$callback $Key $value]} {
                return
            }
            set Cells([dict get $Index $Key],1) $label
            if {[llength $row] == 5} {
                lset row 1 $value
                lset row 4 $label
                if {[lindex $row 2 0] eq {mapped}} {
                    lset row 2 2 $value
                    lset row 2 3 $value
                }
            } else {
                lset row 1 $label
            }
            dict set Rows $Key $row
            my MeasureTable
        }
        my cancel
        focus $Table
    }
    method RecordingState {} {
        # Return the active field, current draft, column widths and scroll positions for replay comparison.
        set state [dict create active [my ActiveField] key $Key widths $ManualWidths]
        foreach axis {x y} {
            dict set state $axis [lindex [my SheetView $axis {}] 0]
        }
        if {$Key ne {} && [winfo exists $Table.input]} {
            if {[lindex [my Field $Key] 2] ne {text}} {
                dict set state propertyfilter [my FilterChoices {}]
            }
            dict set state propertydraft [my Draft {}]
        }
        return $state
    }
    method cancel {} {
        # Removing the embedded window also destroys the temporary ttk editor.
        if {$Key ne {}} {
            event generate $Frame <<PropertyEditChanged>>
            set previous $Key
            set cell [dict get $Index $Key],1
            set ChoiceKeys {}
            set Key {}
            if {[winfo exists $Table]} {
                $Table window delete $cell
                my Swatch $previous
                event generate $Frame <<PropertyEditChanged>>
            }
        }
    }
}
