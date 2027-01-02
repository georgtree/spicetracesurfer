oo::configurable create ::spicetracesurfer::gui::ModalDialog {
    classmethod _ruffClassHook {} {
        # Supply the dialog specification and callback contract to Ruff.
        #
        # Returns: Class documentation dictionary.
        return {
            preamble {
                Construct a one-shot dialog with a widget pathname, `-spec` dictionary and `-applycommand` command
                prefix. Call `show` to open it. The first callback argument is the entry text, a single choice value or
                a list of selected IDs in display order. Return normally to accept. Raise a Tcl error to display its
                message and keep the draft open. Cancel, Escape and the window close button discard the draft without
                calling the prefix. Closing destroys the dialog.

                All forms require `type` and `title`. Optional keys are `label`, `initial`, `oktext` and
                `canceltext`. For `entry`, the initial value is literal text.

                For `color`, supply an initial Tk colour and an optional `policies` dictionary mapping
                special values to button captions. [ColorPicker] edits the draft until acceptance.

                For `script`, supply `targets` and an `initial` dictionary containing `name`, `target`, `context`,
                `enabled` and `script`. Optional `mode` and `arguments` select a script body or a command
                prefix with an ordered argument list. The editor preserves newlines and returns the same dictionary
                shape to the apply callback. The host owns script validation and execution.

                For `confirmation`, use `oktext` for the affirmative action and optional `notext` for a
                second action such as Discard. The callback receives yes or no. Cancel has initial focus.
                Set `remember true` to add **Don't ask again** and pass its boolean as a second callback
                argument. Use the class method `confirm` for a synchronous decision.

                For `choice`, supply a nonempty list of `values` for [FilterCombobox]. The optional `caption` labels
                the field. The initial value defaults to the first item. Set `remember true` to show an unchecked
                checkbox and pass its boolean value as a second callback argument. The caller decides how to store the
                choice.

                For `selection`, supply `choices` as an ordered dictionary of IDs to labels and `initial` as a list of
                IDs.  Labels may repeat. By default a click toggles a row. Set `multiple` to false for single selection
                without bulk actions. An empty selection is valid unless the callback rejects it.  Use `describe` to
                inspect the form and `value` to read its draft. The `draft` method replaces the input without
                submitting it. Use `choose` for selection gestures. `filter` defaults to true for selection
                forms. Optional `representation` on a single-selection form takes a dictionary with `values`, `enabled`
                (eligible IDs) and optional `initial`. This adds a second callback argument, the current option or an
                empty string for an ineligible ID. A new eligible ID selects the first value.
            }
        }
    }
    self method unknown {w args} {
        # Construct a dialog at a dot-prefixed widget pathname.
        #  w - Widget pathname or other class subcommand.
        #  args - Constructor options or arguments to the delegated subcommand.
        #
        # Returns: The widget pathname or delegated result.
        if {[string match .* $w]} {
            [self] new $w {*}$args
            return $w
        }
        next $w {*}$args
    }
    self method confirm {parent title message action {alternative {}} {rememberVar {}}} {
        # Wait for a themed decision while the invoking operation is suspended.
        #  parent - Owner widget.
        #  title - Dialog title.
        #  message - Question and consequences.
        #  action - Affirmative button caption.
        #  alternative - Optional negative button caption.
        #  rememberVar - Optional caller variable receiving the checkbox on acceptance.
        # Returns: yes, no or cancel. Closing the window always cancels.
        if {$rememberVar ne {}} {
            upvar 1 $rememberVar remember
            set remember false
        }
        set owner [winfo toplevel $parent]
        set w [string trimright $owner .].confirmation
        if {[winfo exists $w]} {
            raise $w
            return cancel
        }
        set spec [dict create type confirmation title $title label $message oktext $action notext $alternative]
        set result [self namespace]::answer($w)
        dict set spec remember [expr {$rememberVar ne {}}]
        set $result {cancel false}
        try {
            [self] $w -spec $spec -applycommand [list apply {{var response {checked false}} {
                set $var [list $response $checked]
            }} $result]
            $w show
            tkwait window $w
            lassign [set $result] response remember
            return $response
        } finally {
            unset -nocomplain $result
            if {[winfo exists $w]} {
                $w destroy
            }
        }
    }
    variable Picker ActionCommand
    variable Confirmation ScriptForm ScriptEnabled ScriptDefaults ScriptLabel
    variable Window Input ApplyCommand RowIds PreviousFocus PreviousGrab GrabStatus
    variable Representation Enabled LastChoice Choice Remember
    constructor {args} {
        # Build a withdrawn dialog and prepare the initial draft.
        #  args - Window pathname followed by required -spec and -applycommand options.
        set arguments [argparse -inline -pfirst {
            path
            {-spec= -required}
            {-applycommand= -required}
        }]
        set spec [dict get $arguments spec]
        set ApplyCommand [dict get $arguments applycommand]
        if {![llength $ApplyCommand]} {
            return -code error {Expected a nonempty -applycommand prefix}
        }
        set type [dict get $spec type]
        set keys {type title label initial oktext canceltext}
        if {$type eq {confirmation}} {
            if {![dict exists $spec label]} {
                return -code error {A confirmation requires a question label}
            }
            lappend keys notext remember
        } elseif {$type eq {selection}} {
            lappend keys choices multiple filter representation
        } elseif {$type eq {choice}} {
            lappend keys values caption remember
        } elseif {$type eq {script}} {
            lappend keys targets
        } elseif {$type eq {color}} {
            lappend keys policies
        } elseif {$type ne {entry}} {
            return -code error {Expected dialog type entry, choice, selection, script, color or confirmation}
        }
        foreach key [dict keys $spec] {
            if {$key ni $keys} {
                return -code error "Unknown $type dialog option '$key'"
            }
        }
        set Window [toplevel [dict get $arguments path]]
        wm withdraw $Window
        $Window configure -background [ttk::style lookup TFrame -background]
        ::spicetracesurfer::gui::WindowReveal prepare $Window
        wm transient $Window [winfo toplevel [winfo parent $Window]]
        wm title $Window [dict get $spec title]
        set f [ttk::frame $Window.form -padding 12]
        pack $f -fill both -expand true
        if {[dict exists $spec label]} {
            ttk::label $f.label -text [dict get $spec label]
            grid $f.label -row 0 -columnspan 3 -pady {0 4}
            if {$type eq {entry}} {
                grid configure $f.label -sticky w
            }
        }
        set initial [dict getdef $spec initial {}]
        if {$type eq {confirmation}} {
            wm resizable $Window false false
            set Confirmation yes
            $f.label configure -wraplength 440 -justify left -anchor w
            grid configure $f.label -sticky ew -pady {4 12}
            set Input $f.cancel
        } elseif {$type eq {script}} {
            set ScriptLabel [dict getdef $spec label {}]
            my CreateScript $f [dict get $spec targets] $initial
        } elseif {$type eq {color}} {
            wm resizable $Window false false
            set Picker [::spicetracesurfer::gui::ColorPicker new $f.picker $initial [dict getdef $spec policies {}]]
            grid $f.picker -row 1 -columnspan 3 -sticky ew
            set Input [$Picker input]
        } elseif {$type eq {entry}} {
            wm resizable $Window false false
            set Input [ttk::entry $f.name -width 40]
            $Input insert 0 $initial
            $Input selection range 0 end
            grid $Input -row 1 -columnspan 3 -sticky ew
        } elseif {$type eq {choice}} {
            wm resizable $Window false false
            set values [dict get $spec values]
            set initial [dict getdef $spec initial [lindex $values 0]]
            if {$initial ni $values} {
                return -code error {Invalid initial choice}
            }
            set Choice [::spicetracesurfer::gui::FilterCombobox $f.choice -values $values]
            set Input $Choice
            $Input set $initial
            ttk::label $f.caption -text [dict getdef $spec caption Choice]
            grid $f.caption -row 1 -column 0 -sticky w -padx {0 12}
            grid $Input -row 1 -column 1 -columnspan 2 -sticky ew
        } else {
            my CreateSelection $f [dict get $spec choices] $initial [dict getdef $spec multiple true]\
                    [dict getdef $spec filter true]
            if {[dict exists $spec representation]} {
                my CreateRepresentation $f.list [dict get $spec representation]
            }
        }
        if {[dict getdef $spec remember false]} {
            set Remember 0
            set caption [expr {$type eq {confirmation} ? {Don't ask again} : {Remember this choice}}]
            ttk::checkbutton $f.remember -text $caption -variable [my varname Remember]
            grid $f.remember -row 2 -columnspan 3 -sticky w -pady {6 0}
        }
        ttk::label $f.message -style DialogError.TLabel -wraplength 320
        if {$type ne {confirmation}} {
            grid $f.message -row 3 -columnspan 3 -sticky ew -pady 4
        }
        ttk::button $f.ok -text [dict getdef $spec oktext OK] -command [namespace code {my accept}]
        ttk::button $f.cancel -text [dict getdef $spec canceltext Cancel] -command [namespace code {my Dismiss}]
        if {$type eq {confirmation}} {
            ttk::separator $f.separator -orient horizontal
            grid $f.separator -row 4 -columnspan 3 -sticky ew -pady 12
            grid $f.ok -row 5 -column 0 -sticky e -padx 3
            if {[dict getdef $spec notext {}] ne {}} {
                ttk::button $f.no -text [dict get $spec notext] -command [namespace code {my answer no}]
                grid $f.no -row 5 -column 1 -padx 3
            }
            grid $f.cancel -row 5 -column 2 -padx 3
            $f.cancel configure -default active
        } else {
            grid x $f.ok $f.cancel -row 4 -padx 3
        }
        grid columnconfigure $f 0 -weight 1
        rename ::$Window ::$Window.top
        rename [self] ::$Window
        foreach event {<Return> <KP_Enter>} {
            if {$type eq {confirmation}} {
                foreach button [winfo children $f] {
                    if {[winfo class $button] eq {TButton}} {
                        bind $button $event "[list $button invoke]\nbreak"
                    }
                }
            } else {
                set inputs [list $Input]
                if {[info exists Picker]} {
                    set inputs [$Picker inputs]
                }
                foreach input $inputs {
                    bind $input $event +[namespace code {
                        my accept
                        break
                    }]
                }
            }
        }
        bind $Window <Escape> [namespace code {my Dismiss}]
        wm protocol $Window WM_DELETE_WINDOW [namespace code {my Dismiss}]
        bind $Window <Destroy> [namespace code {my WindowDestroyed %W}]
    }
    destructor {
        # Restore the previous focus and grab and release the window, including on construction failure.
        if {[info exists Window] && [winfo exists $Window]} {
            bind $Window <Destroy> {}
            destroy $Window
        }
        if {[info exists Picker]} {
            $Picker destroy
        }
        if {[info exists PreviousGrab] && [winfo exists $PreviousGrab] && [winfo ismapped $PreviousGrab]} {
            if {$GrabStatus eq {global}} {
                grab set -global $PreviousGrab
            } else {
                grab set $PreviousGrab
            }
        }
        if {[info exists PreviousFocus] && [winfo exists $PreviousFocus]} {
            focus $PreviousFocus
        }
    }
    method show {} {
        # Centre the window over its owner and take a local grab without waiting for a result.
        if {![info exists PreviousFocus]} {
            set PreviousFocus [focus]
            set PreviousGrab [grab current $Window]
            if {$PreviousGrab ne {}} {
                set GrabStatus [grab status $PreviousGrab]
            }
            ::tk::PlaceWindow $Window widget [wm transient $Window]
            grab set $Window
            focus $Input
        }
        raise $Window
    }
    method CreateScript {f targets initial} {
        # Build the multiline editor, leaving Return available for new lines.
        #  f - Dialog content frame.
        #  targets - Permitted measurement selectors.
        #  initial - Complete script definition.
        set ScriptForm [ttk::frame $f.script]
        set s $ScriptForm
        grid $s -row 1 -columnspan 3 -sticky nsew
        grid rowconfigure $f 1 -weight 1
        grid columnconfigure $s 1 -weight 1
        grid rowconfigure $s 3 -weight 1
        ttk::label $s.caption -text Name
        set Input [ttk::entry $s.name]
        ttk::checkbutton $s.enabled -text Enabled -variable [my varname ScriptEnabled]
        grid $s.caption $s.name - $s.enabled -sticky ew -padx 4 -pady 4
        ttk::label $s.targetLabel -text Target
        ttk::combobox $s.target -state readonly -values $targets -width 16
        ttk::label $s.contextLabel -text Context
        ttk::combobox $s.context -state readonly -values {app evaluator} -width 12
        grid $s.targetLabel $s.target $s.contextLabel $s.context -sticky ew -padx 4 -pady 4
        ttk::label $s.modeLabel -text Mode
        ttk::combobox $s.mode -state readonly -values {script prefix} -width 10
        ttk::label $s.argumentsLabel -text Arguments
        ttk::entry $s.arguments -width 42
        grid $s.modeLabel $s.mode $s.argumentsLabel $s.arguments -sticky ew -padx 4 -pady 4
        bind $s.mode <<ComboboxSelected>> [namespace code {my ScriptMode}]
        set ScriptDefaults [dict create mode script arguments [dict getdef $initial arguments {}]]
        set fg [ttk::style lookup TEntry -foreground]
        set bg [ttk::style lookup TEntry -fieldbackground]
        text $s.body -width 66 -height 10 -wrap word -undo true -font TkFixedFont -padx 6 -pady 6\
                -yscrollcommand [list $s.scroll set]
        if {($fg ne {}) && ($bg ne {})} {
            $s.body configure -foreground $fg -insertbackground $fg -background $bg
        }
        ttk::scrollbar $s.scroll -command [list $s.body yview]
        grid [ttk::frame $s.editor] -row 3 -columnspan 4 -sticky nsew -pady 6
        grid columnconfigure $s.editor 1 -weight 1
        grid rowconfigure $s.editor 0 -weight 1
        grid $s.body $s.scroll -in $s.editor -column 1 -sticky nsew
        raise $s.body
        raise $s.scroll
        ::spicetracesurfer::gui::GridScrollbar $s.scroll
        my ScriptDraft $initial
    }
    method ScriptMode {} {
        # Keep the chosen argument order when temporarily switching back to a body.
        set s $ScriptForm
        if {[$s.mode get] eq {prefix}} {
            $s.arguments configure -state normal
            set label {Enter a Tcl command list below. Arguments are field names without dollar signs.}
        } else {
            $s.arguments configure -state disabled
            set label $ScriptLabel
        }
        if {[winfo exists $Window.form.label]} {
            $Window.form.label configure -text $label
        }
    }
    method ScriptDraft {draft} {
        # Validate the complete dictionary before replacing any controls.
        #  draft - Script caption, target, context, enabled flag and Tcl body.
        set s $ScriptForm
        set draft [dict merge $ScriptDefaults $draft]
        if {[lsort [dict keys $draft]] ne {arguments context enabled mode name script target}} {
            return -code error {Expected name, target, context, enabled and script}
        }
        foreach field {context target mode} {
            if {[dict get $draft $field] ni [$s.$field cget -values]} {
                return -code error "Unknown script $field"
            }
        }
        if {![string is boolean -strict [dict get $draft enabled]]} {
            return -code error {Expected a boolean enabled flag}
        }
        set ScriptEnabled [expr {!![dict get $draft enabled]}]
        $s.name delete 0 end
        $s.name insert 0 [dict get $draft name]
        $s.target set [dict get $draft target]
        $s.context set [dict get $draft context]
        $s.mode set [dict get $draft mode]
        $s.arguments configure -state normal
        $s.arguments delete 0 end
        $s.arguments insert 0 [dict get $draft arguments]
        my ScriptMode
        $s.body delete 1.0 end
        $s.body insert 1.0 [dict get $draft script]
        $s.body edit reset
    }
    method value {} {
        # Read the current draft without applying it.
        #
        # Returns: Entry text, one choice value, a script dictionary or selected IDs in tree order.
        if {[info exists ScriptForm]} {
            set s $ScriptForm
            return [dict create name [$s.name get] target [$s.target get] context [$s.context get]\
                            mode [$s.mode get] arguments [$s.arguments get] enabled $ScriptEnabled\
                            script [$s.body get 1.0 end-1c]]
        }
        if {[info exists Confirmation]} {
            return $Confirmation
        }
        if {[info exists Choice]} {
            return [$Choice draft]
        }
        if {![info exists RowIds]} {
            return [$Input get]
        }
        return [lmap row [$Input selection] {
            dict get $RowIds $row
        }]
    }
    method RecordingState {} {
        # Keep public choice keys and scroll origins, without materializing the full choice list.
        set state [dict create]
        if {[info exists RowIds] || [info exists Choice]} {
            dict set state filter [my filter]
        }
        dict set state draft [my value]
        if {[info exists Remember]} {
            dict set state remember $Remember
        }
        if {[info exists Representation] && ([my representation] ne {})} {
            dict set state representationfilter [my representationfilter]
            dict set state representation [my representation]
        }
        if {[info exists RowIds]} {
            dict set state activate [my NavigateList active]
            foreach axis {x y} {
                dict set state [list view $axis] [lindex [$Input ${axis}view] 0]
            }
        }
        return $state
    }
    method describe {} {
        # Return public form metadata and the current draft without changing focus.
        # Returns: A dictionary of captions, draft, feedback and selection settings.
        set label {}
        if {[winfo exists $Window.form.label]} {
            set label [$Window.form.label cget -text]
        }
        set result [dict create title [wm title $Window] label $label draft [my value]\
                            message [$Window.form.message cget -text] oktext [$Window.form.ok cget -text]\
                            canceltext [$Window.form.cancel cget -text]]
        if {[info exists Remember]} {
            dict set result remember $Remember
        }
        if {[info exists ScriptForm]} {
            dict set result type script
            dict set result targets [$ScriptForm.target cget -values]
        } elseif {[info exists Confirmation]} {
            dict set result type confirmation
            if {[winfo exists $Window.form.no]} {
                dict set result notext [$Window.form.no cget -text]
            }
        } elseif {[info exists Choice]} {
            dict set result type choice
            dict set result choices [my choices]
            dict set result filter [my filter]
            dict set result visible [my visible]
        } elseif {[info exists RowIds]} {
            dict set result type selection
            dict set result multiple [expr {[$Input cget -selectmode] eq {multiple}}]
            dict set result choices [my choices]
            dict set result filter [my filter]
            dict set result visible [my visible]
            if {[info exists Representation]} {
                dict set result representations [$Representation cget -values]
                dict set result representation [my representation]
            }
        } else {
            dict set result type [expr {[info exists Picker] ? {color} : {entry}}]
        }
        return $result
    }
    method choices {} {
        # Read the selection keys and their visible labels in display order.
        # Returns: A dictionary. Entry dialogs have no choices.
        if {[info exists Choice]} {
            return [my ChoiceLabels [$Choice cget -values]]
        }
        if {![info exists RowIds]} {
            return -code error {The active dialog is not a selection form}
        }
        set choices [dict create]
        dict for {row id} $RowIds {
            dict set choices $id [$Input set $row label]
        }
        return $choices
    }
    method Dropdown {target} {
        # Resolve a standalone choice or the representation editor on a selection form.
        #  target - dialog or representation.
        if {($target eq {dialog}) && [info exists Choice]} {
            return $Choice
        }
        if {$target eq {representation} && [info exists Representation]} {
            return $Representation
        }
        return -code error "No $target dropdown is available"
    }
    method NavigateList {operation args} {
        # Move within visible choices without changing the selected keys.
        #  operation - active, activate, see or view.
        #  args - Public key or validated viewport arguments.
        if {![info exists RowIds]} {
            return -code error {Expected a selection dialog}
        }
        switch -- $operation {
            view {
                lassign $args axis
                $Input ${axis}view {*}[lrange $args 1 end]
                return [$Input ${axis}view]
            }
            active {
                return [dict getdef $RowIds [$Input focus] {}]
            }
            activate - see {
                set key [lindex $args 0]
                if {![dict exists [my visible] $key]} {
                    return -code error "No visible choice '$key'"
                }
                set row [lindex [dict keys $RowIds] [lsearch -exact [dict values $RowIds] $key]]
                $Input see $row
                if {$operation eq {activate}} {
                    $Input focus $row
                }
                return
            }
        }
    }
    method ChoiceLabels {values} {
        # Map each combobox value to its own display label.
        #  values - All or filtered values.
        set labels [dict create]
        foreach value $values {
            dict set labels $value $value
        }
        return $labels
    }
    method remember {args} {
        # Inspect or toggle the optional checkbox independently of the selected value.
        #  args - Optional boolean.
        if {![info exists Remember]} {
            return -code error {This dialog has no remember checkbox}
        }
        if {[llength $args]} {
            set Remember [expr {!![lindex $args 0]}]
        }
        return $Remember
    }
    method filter {args} {
        # Read or change a selection filter without changing the draft.
        #  args - Optional pattern.
        if {[info exists Choice]} {
            return [$Choice filter {*}$args]
        }
        if {![info exists RowIds]} {
            return -code error {The active dialog is not a selection form}
        }
        return [$Window.form.list filter {*}$args]
    }
    method visible {} {
        # Return matching IDs and labels in display order.
        if {[info exists Choice]} {
            return [my ChoiceLabels [$Choice matches]]
        }
        set choices [my choices]
        set result [dict create]
        foreach id [$Window.form.list visible] {
            dict set result $id [dict get $choices $id]
        }
        return $result
    }
    method CreateRepresentation {pane spec} {
        # Attach a secondary choice to eligible IDs on single-selection forms.
        #  pane - Filtered list pathname.
        #  spec - Values, enabled IDs and optional initial value.
        if {[$Input cget -selectmode] eq {multiple}} {
            return -code error {Representation requires single selection}
        }
        set values [dict get $spec values]
        set Enabled [dict get $spec enabled]
        set choices [my choices]
        foreach id $Enabled {
            if {![dict exists $choices $id]} {
                return -code error "Unknown representation choice '$id'"
            }
        }
        set initial [dict getdef $spec initial [lindex $values 0]]
        if {![llength $values] || ($initial ni $values)} {
            return -code error {Invalid initial representation}
        }
        # Keep the caption out of the list grid so it cannot reserve a blank left column.
        set bar [ttk::frame $pane.options]
        grid $bar -row 3 -column 1 -columnspan 2 -sticky e -pady {6 0}
        set Representation [::spicetracesurfer::gui::FilterCombobox $pane.representation -values $values -width 12]
        ttk::label $pane.caption -text Representation
        pack $pane.caption -in $bar -side left -padx {0 8}
        pack $Representation -in $bar -side left
        bind $Input <<TreeviewSelect>> [namespace code {my SyncRepresentation}]
        my SyncRepresentation
        if {![$Representation instate disabled]} {
            $Representation set $initial
        }
    }
    method SyncRepresentation {} {
        # Preserve a staged choice across queued selection events for the same ID.
        if {![info exists Representation]} {
            return
        }
        set choice [my value]
        if {[info exists LastChoice] && $choice eq $LastChoice} {
            return
        }
        $Representation unpost
        set LastChoice $choice
        if {[llength $choice] && ([lindex $choice 0] in $Enabled)} {
            $Representation state !disabled
            $Representation current 0
        } else {
            $Representation set {}
            $Representation state disabled
        }
    }
    method representation {args} {
        # Read or set the secondary draft. An ineligible choice reads as empty.
        #  args - Optional value from the supplied list.
        if {![info exists Representation]} {
            return -code error {This dialog has no representation selector}
        }
        my SyncRepresentation
        if {[llength $args]} {
            set value [lindex $args 0]
            if {([llength $args] != 1) || [$Representation instate disabled] ||\
                        ($value ni [$Representation cget -values])} {
                return -code error {Invalid or unavailable representation}
            }
            $Representation set $value
        }
        return [$Representation draft]
    }
    method RepresentationInput {} {
        # Resolve the enabled selector after synchronising any pending row change.
        my representation
        if {[$Representation instate disabled]} {
            return -code error {The representation selector is disabled}
        }
        return $Representation
    }
    method representationfilter {args} {
        # Read or change the search independently of the primary list and both drafts.
        #  args - Optional search pattern. An empty pattern clears the search.
        return [[my RepresentationInput] filter {*}$args]
    }
    method representationchoices {} {
        # Return matching representation values in display order.
        return [[my RepresentationInput] matches]
    }
    method draft {value} {
        # Replace the live draft without invoking the application callback.
        #  value - Literal text, one choice value or a list of selection keys.
        # Returns: The new text or selected keys in display order.
        if {[info exists Confirmation]} {
            return -code error {Use dialog answer to respond to a confirmation}
        }
        if {[info exists ScriptForm]} {
            my ScriptDraft $value
        } elseif {[info exists Picker]} {
            $Picker draft $value
        } elseif {[info exists Choice]} {
            if {$value ni [$Choice cget -values]} {
                return -code error "Unknown dialog choice '$value'"
            }
            $Choice set $value
        } elseif {![info exists RowIds]} {
            $Input delete 0 end
            $Input insert 0 $value
            $Input icursor end
        } else {
            set rows [dict create]
            dict for {row key} $RowIds {
                dict set rows $key $row
            }
            set selected [dict create]
            foreach key $value {
                if {![dict exists $rows $key]} {
                    return -code error "Unknown dialog choice '$key'"
                }
                dict set selected [dict get $rows $key] 1
            }
            if {([$Input cget -selectmode] ne {multiple}) && ([dict size $selected] > 1)} {
                return -code error {Single selection accepts at most one choice}
            }
            $Input selection set [dict keys $selected]
            foreach first [dict keys $selected] {
                if {![$Input item $first -hidden]} {
                    $Input focus $first
                    $Input see $first
                    break
                }
            }
            my SyncRepresentation
        }
        $Window.form.message configure -text {}
        return [my value]
    }
    method choose {operation {key {}}} {
        # Apply a selection gesture using the same keys as the callback.
        #  operation - select, toggle, selectall or clear.
        #  key - Literal choice key for select and toggle.
        # Returns: Selected keys in display order.
        if {[info exists Choice] && ($operation eq {select})} {
            return [my draft $key]
        }
        if {![info exists RowIds]} {
            return -code error {The active dialog is not a selection form}
        }
        switch -- $operation {
            select {
                return [my draft [list $key]]
            }
            toggle {
                set selected [my value]
                set index [lsearch -exact $selected $key]
                if {$index >= 0} {
                    return [my draft [lreplace $selected $index $index]]
                }
                if {[$Input cget -selectmode] eq {multiple}} {
                    return [my draft [linsert $selected end $key]]
                }
                return [my draft [list $key]]
            }
            selectall {
                if {[$Input cget -selectmode] ne {multiple}} {
                    return -code error {Select all requires a multiple-selection dialog}
                }
                return [my draft [concat [my value] [$Window.form.list visible]]]
            }
            clear {
                if {[$Input cget -selectmode] ne {multiple}} {
                    return [my draft {}]
                }
                set visible [my visible]
                return [my draft [lmap id [my value] {
                    if {[dict exists $visible $id]} {
                        continue
                    }
                    set id
                }]]
            }
            default {
                return -code error "Unknown selection operation '$operation'"
            }
        }
    }
    method answer {response} {
        # Resolve a confirmation through the same callback as its buttons.
        #  response - yes, no or cancel.
        if {![info exists Confirmation]} {
            return -code error {The active dialog is not a confirmation}
        }
        if {($response eq {cancel}) || (($response eq {no}) && (![winfo exists $Window.form.no]))} {
            my destroy
            return
        }
        if {$response ni {yes no}} {
            return -code error {Expected yes, no or cancel}
        }
        set Confirmation $response
        my Submit false
        return
    }
    method ActionCommand {prefix {observe {}} {dirty {}} {watch {}} {binder {}}} {
        # Route native form buttons through the same session commands as a scripted submission.
        #  prefix - Host command prefix for form actions, or empty to resume local handling.
        #  observe - Callback for discrete changes that require immediate sampling.
        #  dirty - Callback to flag pending edits.
        #  watch - Callback to trace an editable input.
        #  binder - Callback for registering removable event bindings.
        if {$prefix eq {}} {
            unset -nocomplain ActionCommand
            return
        }
        if {![info exists ActionCommand]} {
            foreach event {<KeyRelease> <ButtonRelease-1> <MouseWheel> <<Paste>> <<Cut>>} {
                {*}$binder $Window $event $dirty
            }
            if {[info exists RowIds]} {
                {*}$binder $Input <<TreeviewSelect>> $observe
                {*}$binder $Window.form.list <<ListChanged>> $dirty
            } else {
                {*}$watch $Input
            }
            foreach key {Choice Representation} {
                if {[info exists $key]} {
                    set w [set $key]
                    {*}$binder $w <<FilterClearing>> $observe
                    {*}$binder $w <<FilterChanged>> $dirty
                    {*}$binder $w <<ComboboxSelected>> $dirty
                }
            }
        }
        set ActionCommand $prefix
    }
    method Dismiss {} {
        # Cancel through the host when it owns the form, otherwise destroy the dialog.
        if {[info exists ActionCommand]} {
            uplevel #0 [list {*}$ActionCommand cancel]
        } else {
            my destroy
        }
    }
    method accept {} {
        # Apply the draft, preserving it and displaying an inline message on error.
        #
        # Returns: True if accepted or false if the callback rejected the draft.
        if {[info exists ActionCommand]} {
            try {
                uplevel #0 [list {*}$ActionCommand accept]
            } on error {message} {
                event generate $Window <<ValidationFailed>> -data $message
                puts stderr $message
                return false
            }
            return true
        }
        return [my Submit true]
    }
    method Submit {report} {
        # Run the form callback once and close only after successful validation.
        #  report - Print a GUI error or propagate it to a command caller.
        try {
            if {[info exists Picker]} {
                $Picker validate
            }
            set command [list {*}$ApplyCommand [my value]]
            if {[info exists Representation]} {
                lappend command [my representation]
            }
            if {[info exists Remember]} {
                lappend command $Remember
            }
            uplevel #0 $command
        } on error {message options} {
            if {[info exists Confirmation]} {
                grid $Window.form.message -row 3 -columnspan 3 -sticky ew -pady 4
            }
            $Window.form.message configure -text $message
            if {$report} {
                event generate $Window <<ValidationFailed>> -data $message
                puts stderr $message
            }
            focus $Input
            if {(![info exists RowIds]) && (![info exists Confirmation])} {
                $Input selection range 0 end
            }
            if {!$report} {
                return -options $options $message
            }
            return false
        }
        my destroy
        return true
    }
    method CreateSelection {f choices initial multiple filter} {
        # Build a scrollable list with private row IDs and optional bulk actions.
        #  f - Dialog form.
        #  choices - Dictionary mapping caller IDs to display labels.
        #  initial - List of initially selected IDs.
        #  multiple - Allow independent toggling of several choices.
        #  filter - Show the search entry above the choices.
        if {!$multiple && ([llength $initial] > 1)} {
            return -code error {Single selection accepts at most one initial ID}
        }
        set selected [dict create]
        foreach id $initial {
            if {![dict exists $choices $id]} {
                return -code error "Unknown initial choice '$id'"
            }
            dict set selected $id 1
        }
        set pane [::spicetracesurfer::gui::FilteredList $f.list -choices $choices -multiple $multiple -filter $filter]
        grid $pane -row 1 -columnspan 3 -sticky nsew
        grid rowconfigure $f 1 -weight 1
        set Input $pane.choices
        if {$multiple} {
            set buttons [ttk::frame $pane.buttons]
            grid $buttons -row 1 -column 0 -sticky n -padx {0 12}
            ttk::button $buttons.all -text {Select all} -command [namespace code {my choose selectall}]
            ttk::button $buttons.none -text {Deselect all} -command [namespace code {my choose clear}]
            pack $buttons.all $buttons.none -fill x -pady 4
        }
        set RowIds [$pane rows]
        set rows [list]
        dict for {row id} $RowIds {
            if {[dict exists $selected $id]} {
                lappend rows $row
            }
        }
        if {[llength $rows]} {
            $Input selection set $rows
        }
        if {[dict size $RowIds]} {
            set row [lindex $rows 0]
            if {$row eq {}} {
                set row [lindex [dict keys $RowIds] 0]
            }
            $Input focus $row
            $Input see $row
        }
    }
    method WindowDestroyed {w} {
        # Release the dialog object if the window was destroyed externally.
        #  w - Widget receiving the destruction event.
        if {$w eq $Window} {
            my destroy
        }
    }
}
