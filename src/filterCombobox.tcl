oo::class create ::spicetracesurfer::gui::FilterCombobox {
    classmethod _ruffClassHook {} {
        # Describe the embedded editor contract.
        return {
            preamble {
                This inline choice editor combines a ttk field with a [FilteredList] popup.  Supply `-values` at
                construction or refresh the choices with `configure -values`.  Refreshing clears the filter and
                preserves the draft even when its label is absent.  `current` returns the original list index, or -1
                for a value outside the list.

                The optional `-textvariable` names a global or namespace-qualified variable, including an array
                element. External writes update the draft. Selecting a row or calling `set` or `current index` updates
                the variable. `get` reads the field during a search, while `draft` reads the last accepted
                label. Typing, filtering and dismissing the popup never publish the pattern.

                Only the focused field selects its draft for replacement. Moving focus away clears the text selection
                without changing the draft or filter.

                Return accepts a highlighted match after typing or navigating. Escape and Tab dismiss the popup and
                restore any previous grab. A user selection emits `<<ComboboxSelected>>`. The host decides when to
                commit it.

                ```tcl
                set ::family default
                ::spicetracesurfer::gui::FilterCombobox .family -textvariable ::family
                .family configure -values [::spicetracesurfer::gui::Session fontFamilies]
                pack .family -fill x
                ```
            }
        }
    }
    variable Input Popup List Tree Posted PreviousGrab GrabStatus Toggle CheckImages Checked Text Updating Draft Index\
            Searching Navigated Variable
    self method postedIn {window} {
        # Identify the choice popup holding a dialog's grab, if any.
        #  window - Dialog pathname.
        set popup [grab current $window]
        if {$popup ne {}} {
            set input [winfo parent $popup]
            if {($input ne {}) && [info object isa typeof ::$input [self]] && [$input posted]} {
                return $input
            }
        }
        return
    }
    self method unknown {w args} {
        # Construct a choice editor at a widget path.
        #  w - Widget pathname or class method.
        #  args - Constructor arguments.
        if {[string match .* $w]} {
            [self] new $w {*}$args
            return $w
        }
        next $w {*}$args
    }
    constructor {w args} {
        # Keep a stable draft while filtering from the inline field.
        #  w - Widget pathname.
        #  args - Ordered labels, optional draft variable and entry width.
        argparse {
            {-values= -default {}}
            {-textvariable= -default {}}
            {-width= -type integer -default 20}
        }
        set Variable {}
        set Toggle {}
        set CheckImages {}
        set Posted false
        set Updating false
        set Searching false
        set Navigated false
        set Text {}
        set Draft {}
        set Index -1
        set Input [ttk::combobox $w -textvariable [my varname Text] -exportselection false -values $values -height 10\
                           -width $width]
        # Use the entry editing bindings without posting Tk's native dropdown.
        set tags [bindtags $w]
        lset tags [lsearch -exact $tags TCombobox] TEntry
        bindtags $w $tags
        set Popup [toplevel $w.popdown -borderwidth 1 -background [ttk::style lookup TFrame -background]]
        wm withdraw $Popup
        wm overrideredirect $Popup true
        wm transient $Popup [winfo toplevel $w]
        ::spicetracesurfer::gui::WindowReveal prepare $Popup
        set List [::spicetracesurfer::gui::FilteredList $Popup.list -choices [my Choices $values] -filter false]
        set Tree $List.choices
        pack $List -fill both -expand true
        foreach event {<ButtonPress-1> <F4>} {
            bind $w $event [namespace code {
                my post
                break
            }]
        }
        bind $w <FocusIn> [namespace code {my SelectDraft}]
        bind $w <FocusOut> [list $w selection clear]
        bind $w <Down> [namespace code {
            my Step 1
            break
        }]
        bind $w <Up> [namespace code {
            my Step -1
            break
        }]
        bind $w <Tab> [namespace code {my unpost}]
        bind $w <Escape> [namespace code {
            if {$Posted} {
                my unpost
                break
            }
        }]
        trace add variable [my varname Text] write [namespace code {my Search}]
        bind $w <Unmap> [namespace code {my unpost}]
        bind $Tree <ButtonRelease-1> [namespace code {
            my Pick %x %y
            break
        }]
        foreach event {<Return> <KP_Enter>} {
            bind $Tree $event [namespace code {
                my Pick
                break
            }]
            bind $w $event [namespace code {
                if {[my hasCandidate]} {
                    my accept
                    break
                }
                my unpost
            }]
        }
        bind $Popup <Escape> [namespace code {
            my unpost
            break
        }]
        bind $Popup <Tab> [namespace code {
            my unpost
            break
        }]
        bind $Popup <ButtonPress-1> [namespace code {my Outside %X %Y}]
        rename ::$w ::$w.combo
        rename [self] ::$w
        bind $w <Destroy> [list [self] destroy]
        my Link $textvariable
    }
    destructor {
        # Release the variable trace and grab when the owner removes its editor.
        if {[info exists CheckImages] && [llength $CheckImages]} {
            image delete {*}$CheckImages
        }
        if {[info exists Variable]} {
            my Unlink
        }
        if {[info exists Input] && [winfo exists $Input]} {
            my unpost
            bind $Input <Destroy> {}
            destroy $Input
        }
    }
    method checklist {toggle apply cancel} {
        # Keep the popup open for multiple choices and let the host submit one edit.
        #  toggle - Callback accepting an original zero-based index.
        #  apply - Commit the draft.
        #  cancel - Discard the entire edit.
        set Toggle $toggle
        set Checked {}
        set color [ttk::style lookup Treeview -foreground {} black]
        lassign [winfo rgb $Tree $color] r g b
        set ink [format {#%02x%02x%02x} [expr {$r >> 8}] [expr {$g >> 8}] [expr {$b >> 8}]]
        foreach mark {{} {M4 8L7 11L12 5}} {
            if {[ttk::style theme use] in {plan9 plan9-dark}} {
                set state [expr {$mark eq {} ? {off} : {on}}]
                lappend CheckImages [::ttk::theme::plan9::indicator Checkbutton $state $ink 16\
                                             [ttk::style lookup Treeview -background]]
                continue
            }
            set svg [format {<svg width="16" height="16"><path stroke="%s" stroke-width="1.5"
                fill="none" d="M1 1H15V15H1Z%s"/></svg>} $ink $mark]
            lappend CheckImages [image create photo -format svg -data $svg]
        }
        $Tree configure -show tree
        $Tree column #0 -width 42 -minwidth 42 -stretch false
        set buttons [ttk::frame $Popup.buttons]
        ttk::button $buttons.apply -text Apply -command $apply
        ttk::button $buttons.cancel -text Cancel -command $cancel
        pack $buttons.cancel $buttons.apply -side right -padx 3 -pady 3
        pack $buttons -side bottom -fill x -before $List
        foreach widget [list $Tree $Input] {
            bind $widget <space> [namespace code {
                if {$Posted} {
                    my Pick
                    break
                }
            }]
        }
    }
    method checked {indices caption} {
        # Refresh checkmarks without moving the highlight or discarding the active search.
        #  indices - Checked indices in the unfiltered list.
        #  caption - Combined display label for the inline field.
        set Checked $indices
        dict for {row index} [$List rows] {
            $Tree item $row -image [lindex $CheckImages [expr {$index in $Checked}]]
        }
        set Draft $caption
        set Index -1
        if {!$Searching} {
            set Updating true
            try {
                $Input.combo set $caption
                my SelectDraft
            } finally {
                set Updating false
            }
        }
    }
    method Choices {values} {
        # Index the original list so duplicate labels remain distinct.
        #  values - Display labels.
        set choices [dict create]
        foreach label $values {
            dict set choices [dict size $choices] $label
        }
        return $choices
    }
    method Unlink {} {
        # Remove the exact trace installed in the global variable scope.
        if {$Variable ne {}} {
            uplevel #0 [list ::trace remove variable $Variable write [namespace code {my ReadVariable}]]
            set Variable {}
        }
    }
    method Link {name} {
        # Link only accepted values to the caller's variable.
        #  name - Global or namespace-qualified variable, or empty to disconnect.
        my Unlink
        set Variable $name
        if {$Variable eq {}} {
            return
        }
        upvar #0 $Variable value
        if {[info exists value]} {
            my Stage set $value
        } else {
            set value $Draft
        }
        ::trace add variable value write [namespace code {my ReadVariable}]
    }
    method ReadVariable {args} {
        # Reflect external writes without publishing a second write.
        #  args - Tcl variable trace arguments.
        if {!$Updating} {
            upvar #0 $Variable value
            my unpost
            my Stage set $value
        }
    }
    method cget {option} {
        # Return the public variable name or the native ttk option.
        #  option - Widget switch.
        if {$option eq {-textvariable}} {
            return $Variable
        }
        return [$Input.combo cget $option]
    }
    method configure {args} {
        # Update dynamic choices and bindings while retaining unavailable labels.
        #  args - Widget switches or a single option query.
        if {[llength $args] <= 1} {
            set result [$Input.combo configure {*}$args]
            if {[llength $args]} {
                if {[lindex $result 0] eq {-textvariable}} {
                    lset result end $Variable
                }
            } else {
                set i [lsearch -index 0 -exact $result -textvariable]
                if {$i >= 0} {
                    lset result $i end $Variable
                }
            }
            return $result
        }
        set options [dict create {*}$args]
        if {[dict exists $options -values] || [dict exists $options -textvariable]} {
            my unpost
        }
        set native [dict remove $options -textvariable]
        if {[dict size $native]} {
            $Input.combo configure {*}$native
        }
        if {[dict exists $options -values]} {
            $List replace [my Choices [$Input.combo cget -values]]
            my Stage set $Draft
        }
        if {[dict exists $options -textvariable]} {
            my Link [dict get $options -textvariable]
        }
    }
    method unknown {method args} {
        # Forward ordinary ttk operations to the inline field.
        #  method - Widget operation such as current, get or configure.
        #  args - Arguments to the operation.
        return [$Input.combo $method {*}$args]
    }
    method current {{index {}}} {
        # Get or stage an original choice index, independent of any typed label.
        #  index - Optional zero-based index into the original values.
        if {$index eq {}} {
            return $Index
        }
        my Stage current $index true
    }
    method set {value} {
        # Stage the initial display label, which may be outside the list.
        #  value - Property display text.
        my Stage set $value true
    }
    method SelectDraft {} {
        # Select the displayed draft for typing only in the active field.
        if {!$Searching && ([focus -displayof $Input] eq $Input)} {
            $Input selection range 0 end
        }
    }
    method Stage {operation value {publish false}} {
        # Update the actual draft without treating widget writes as search input.
        #  operation - Native set or current command.
        #  value - Display text or original index.
        #  publish - Write the new selection to the external draft variable.
        if {[$List filter] ne {}} {
            event generate $Input <<FilterClearing>>
        }
        set Updating true
        try {
            $Input.combo $operation $value
            set Draft [$Input.combo get]
            set Index [$Input.combo current]
            if {$Index eq {}} {
                set Index -1
            }
            if {$publish && ($Variable ne {})} {
                upvar #0 $Variable linked
                set linked $Draft
            }
            set Searching false
            set Navigated false
            if {[$List filter] ne {}} {
                $List filter {}
            }
            my SelectDraft
            $Input icursor end
        } finally {
            set Updating false
        }
    }
    method draft {} {
        # Return the staged label even while the field displays a pattern.
        return $Draft
    }
    method Search {args} {
        # Filter live edits including paste and deletion.
        #  args - Text variable trace arguments.
        if {$Updating} {
            return
        }
        set Searching true
        $List filter $Text
        event generate $Input <<FilterChanged>>
        if {!$Posted} {
            my post
        }
        my Highlight
    }
    method Highlight {} {
        # Highlight a visible match without selecting a new property value.
        set row [$Tree focus]
        if {($row eq {}) || [$Tree item $row -hidden]} {
            $Tree selection set {}
            return
        }
        $Tree selection set $row
        $Tree see $row
    }
    method Step {direction} {
        # Navigate visible matches with keyboard focus in the input.
        #  direction - One for Down or negative one for Up.
        if {!$Posted} {
            my post
            return
        }
        set visible [$List visible]
        if {![llength $visible]} {
            return
        }
        set Navigated true
        set index [dict getdef [$List rows] [$Tree focus] -1]
        set pos [expr {max(0, min([llength $visible] - 1, [lsearch -exact $visible $index] + $direction))}]
        $Tree focus [lindex [dict keys [$List rows]] [lindex $visible $pos]]
        my Highlight
    }
    method posted {} {
        # Return whether the live choice list is open.
        return $Posted
    }
    method candidate {} {
        # Return the highlighted original index and label without committing a choice.
        set row [$Tree focus]
        if {!$Posted || ($row eq {}) || [$Tree item $row -hidden]} {
            return
        }
        set index [dict get [$List rows] $row]
        set result [dict create index $index label [lindex [$Input cget -values] $index]]
        if {$Toggle ne {}} {
            dict set result checked [expr {$index in $Checked}]
        }
        return $result
    }
    method hasCandidate {} {
        # Opening the list alone must not pin an inherited property on Return.
        return [expr {($Toggle eq {}) && ($Posted) && (($Searching) || ($Navigated))}]
    }
    method accept {} {
        # Accept the highlighted match, if any.
        my Pick
    }
    method filter {args} {
        # Read or change the filter independently of the current index.
        #  args - Optional pattern.
        set pattern [$List filter {*}$args]
        if {[llength $args]} {
            set Updating true
            try {
                set Searching [expr {$pattern ne {}}]
                if {$Searching} {
                    set Text $pattern
                } else {
                    set Text $Draft
                    my SelectDraft
                }
                $Input icursor end
                my Highlight
            } finally {
                set Updating false
            }
        }
        if {[llength $args]} {
            event generate $Input <<FilterChanged>>
        }
        return $pattern
    }
    method visible {} {
        # Return matching original indices.
        return [$List visible]
    }
    method matches {} {
        # Return the matching values in their original order, including duplicates.
        set values [my cget -values]
        return [lmap index [my visible] {lindex $values $index}]
    }
    method post {} {
        # Fit the widest label inside the work area, opening above when needed.
        if {$Posted || [$Input instate disabled] || ![winfo ismapped $Input]} {
            return
        }
        set x [winfo rootx $Input]
        set y [winfo rooty $Input]
        set left [winfo vrootx $Input]
        set top [winfo vrooty $Input]
        set width [winfo vrootwidth $Input]
        set height [winfo vrootheight $Input]
        if {[llength [info commands ::ttkmenu::private::WorkArea]]} {
            lassign [::ttkmenu::private::WorkArea $Input $x $y {}] left top width height
        }
        set count [llength [$Input cget -values]]
        $Tree configure -height [expr {max(1, min($count, [$Input cget -height]))}]
        update idletasks
        if {![winfo exists $Input] || ![winfo ismapped $Input]} {
            return
        }
        set extra [expr {$Toggle eq {} ? 0 : [$Tree column #0 -width]}]
        set w [expr {min($width, max([winfo width $Input], $extra + [$Tree column label -minwidth] +\
                                             [winfo reqwidth $List.vertical] + 10))}]
        set below [expr {$y + [winfo height $Input]}]
        set space [expr {$top + $height - $below}]
        set h [expr {min([winfo reqheight $Popup], max($space, $y - $top))}]
        set x [expr {max($left, min($x, $left + $width - $w))}]
        set y [expr {$space >= $h ? $below : $y - $h}]
        wm geometry $Popup [format "%dx%d+%d+%d" $w $h $x $y]
        set index [$Input current]
        if {$index ni [$List visible]} {
            set index [lindex [$List visible] 0]
        }
        if {$index ne {}} {
            set row [lindex [dict keys [$List rows]] $index]
            $Tree selection set $row
            $Tree focus $row
            $Tree see $row
        }
        set PreviousGrab [grab current $Input]
        if {$PreviousGrab ne {}} {
            set GrabStatus [grab status $PreviousGrab]
        }
        wm deiconify $Popup
        raise $Popup
        set Posted true
        set Navigated false
        grab set $Popup
        focus $Input
        if {!$Searching} {
            my SelectDraft
            $Input icursor end
        }
    }
    method unpost {} {
        # Dismiss the popup without changing the draft.
        if {!$Posted} {
            return
        }
        set Posted false
        if {$Searching && [winfo exists $Tree]} {
            if {$Index < 0} {
                my Stage set $Draft
            } else {
                my Stage current $Index
            }
        }
        if {[winfo exists $Popup] && ([grab current $Input] eq $Popup)} {
            grab release $Popup
            if {($PreviousGrab ne {}) && [winfo exists $PreviousGrab]} {
                if {$GrabStatus eq {global}} {
                    grab set -global $PreviousGrab
                } else {
                    grab set $PreviousGrab
                }
            }
        }
        if {[winfo exists $Popup]} {
            wm withdraw $Popup
        }
        if {[winfo ismapped $Input]} {
            focus $Input
        }
    }
    method Outside {x y} {
        # Close on a press outside the popup.
        #  x - Screen X.
        #  y - Screen Y.
        if {($x < [winfo rootx $Popup]) || ($x >= [winfo rootx $Popup] + [winfo width $Popup]) ||\
                    ($y < [winfo rooty $Popup]) || ($y >= [winfo rooty $Popup] + [winfo height $Popup])} {
            my unpost
        }
    }
    method Pick {{x {}} {y {}}} {
        # Accept a visible item using its original index.
        #  x - Optional pointer X.
        #  y - Optional pointer Y.
        set row [$Tree focus]
        if {$x ne {}} {
            set row [$Tree identify row $x $y]
        }
        if {($row eq {}) || [$Tree item $row -hidden]} {
            return
        }
        if {$Toggle ne {}} {
            $Tree focus $row
            my Highlight
            {*}$Toggle [dict get [$List rows] $row]
            focus $Input
            return
        }
        $Input current [dict get [$List rows] $row]
        my unpost
        event generate $Input <<ComboboxSelected>>
    }
}
