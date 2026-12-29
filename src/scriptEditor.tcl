# The editing shortcuts, find navigation and grouped undo operations draw on
# Alex Plotnikov's apave project (https://github.com/aplsimple/pave, MIT).
# See setTextBinds in apavebase.tcl, findInText in apavedialog.tcl and
# undoIn/undoOut in obbit.tcl. The editor uses Tk directly.
#
# Keep the bundled lexer private. No Tk commands run when loading the data model.
source [file join [file dirname [info script]] hl_tcl hl_tcl.tcl]

oo::class create ::spicetracesurfer::gui::ScriptEditor {
    classmethod _ruffClassHook {} {
        # Supply the class overview for Ruff.
        #
        # Returns: Class documentation dictionary.
        return {
            preamble {
                A single Tcl document with File, Edit and Evaluate menus, a search bar and a line-number gutter.
                Create the widget with `ScriptEditor .editor` and pack its frame. Supply a host command prefix
                as the second argument to route gestures through the application's command interface. Without
                a host, editing remains local and the Evaluate menu is disabled. The host selects the execution
                context and handles recording. Hiding the frame retains its buffer, undo history and selection.
                The bundled hl_tcl lexer colours the document using the current TkCon palette.
            }
        }
    }
    initialize {
        # Each section lists the label, displayed shortcut, Tk binding and public action.
        variable MenuSections
        const MenuSections {
            File {
                New Ctrl+N Control-n new
                Open... Ctrl+O Control-o open
                Save Ctrl+S Control-s save
                {Save As...} Ctrl+Shift+S Control-Shift-S saveas
            }
            Edit {
                Undo Ctrl+Z Control-z undo
                Redo Ctrl+Y Control-y redo
                - {} {} {}
                Cut Ctrl+X Control-x cut
                Copy Ctrl+C Control-c copy
                Paste Ctrl+V Control-v paste
                Delete Delete Delete delete
                {Select all} Ctrl+A Control-a selectall
                - {} {} {}
                Find... Ctrl+F Control-f {search find}
                {Find next} F3 F3 findnext
                {Find previous} Shift+F3 Shift-F3 findprevious
                Replace... Ctrl+H Control-h {search replace}
                {Go to line...} Ctrl+G Control-g {search goto}
            }
            Evaluate {
                {Evaluate script in application} F5 F5 {evaluate app}
                {Evaluate script in evaluator} Shift+F5 Shift-F5 {evaluate evaluator}
                - {} {} {}
                {Evaluate selection in application} Ctrl+Enter Control-Return {evaluate app -selection}
                {Evaluate selection in evaluator} Ctrl+Shift+Enter Control-Shift-Return {evaluate evaluator -selection}
            }
        }
    }
    variable Path T Host File Saved Eol Bom Font Options Status Pending LineJob Pattern Replacement MatchCase Regexp\
            Wrap Message SearchMode Busy LastMatch GoLine

    self method unknown {w args} {
        # Construct the editor at a Tk pathname or forward an unrecognised class operation.
        #  w - Widget pathname or class operation.
        #  args - Optional host callback or remaining class arguments.
        #
        # Returns: The editor pathname or delegated result.
        if {[string match .* $w]} {
            [self] new $w {*}$args
            return $w
        }
        next $w {*}$args
    }
    constructor {path {host {}}} {
        # Create an empty document, install the editor bindings and initialise its search and menu controls.
        #  path - Pathname of the new frame.
        #  host - Optional command prefix receiving an editor operation followed by its public arguments.
        set Path [ttk::frame $path]
        set Host $host
        set Pending {}
        set LineJob {}
        set Busy 0
        set File {}
        set Saved {}
        set Eol lf
        set Bom {}
        set Pattern {}
        set Replacement {}
        set LastMatch {}
        set MatchCase 0
        set Regexp 0
        set Wrap 1
        set Message {}
        set GoLine 1
        set SearchMode find
        set Font [font create {*}[font actual TkFixedFont]]
        set Options {editorTabWidth 4 editorIndent 1 editorHighlight 1 editorNumbers 1 editorCurrent 1 editorWrap 0}
        set T [text $path.text -width 1 -height 1 -font $Font -wrap none -undo 1 -maxundo 500 -exportselection 0\
                       -borderwidth 0 -highlightthickness 0 -padx 4 -yscrollcommand [namespace code {my Scroll}]\
                       -xscrollcommand [list $path.x set]]
        ttk::scrollbar $path.y -command [list $T yview]
        ttk::scrollbar $path.x -orient horizontal -command [list $T xview]
        canvas $path.lines -width 32 -height 1 -highlightthickness 0 -borderwidth 0
        ttk::label $path.status -textvariable [namespace which -variable Status] -anchor w -width 1
        my Menus
        my SearchBar
        grid $path.bar -row 0 -column 0 -columnspan 3 -sticky ew
        grid $path.lines -row 1 -column 0 -sticky ns
        grid $T -row 1 -column 1 -sticky nsew
        grid $path.y -row 1 -column 2 -sticky ns
        grid $path.x -row 2 -column 1 -sticky ew
        grid $path.status -row 4 -column 0 -columnspan 3 -sticky ew
        grid columnconfigure $path 1 -weight 1
        grid rowconfigure $path 1 -weight 1
        bind $T <<Modified>> [namespace code {my Changed}]
        foreach ev {<KeyRelease> <ButtonRelease-1> <Configure> <Map>} {
            bind $T $ev [namespace code {my Queue}]
        }
        bind $T <ButtonPress-3> [namespace code {my Popup %X %Y}]
        foreach {event action} {
            Return newline Tab indent Shift-Tab unindent ISO_Left_Tab unindent
            Control-a selectall Control-y redo Control-Shift-Z redo
        } {
            bind $T <$event> "[namespace code [list my Dispatch $action]]\nbreak"
        }
        set ::spicetracesurfer::gui::syntax::data(commands) {evaluate {} trace {} derive {} publish {} measure {}}
        foreach group [::spicetracesurfer::gui::commands::Groups] {
            dict set ::spicetracesurfer::gui::syntax::data(commands) $group\
                    [::spicetracesurfer::gui::commands::Operations $group]
        }
        my style $Options
        rename ::$path ::$path.fr
        rename [self] ::$path
        bind $path <Destroy> +[list [self] destroy]
    }
    destructor {
        # Cancel pending display and lexer callbacks and release the frame and its private font.
        foreach id [list $Pending $LineJob] {
            if {$id ne {}} {
                after cancel $id
            }
        }
        if {[winfo exists $Path]} {
            bind $Path <Destroy> {}
            destroy $Path
        }
        font delete $Font
    }
    method subwidget {name} {
        # Return an editor component by name.
        #  name - One of `text`, `menubar`, `search`, `lines`, `status` or `menu`.
        #
        # Returns: Tk pathname of the requested component.
        return [dict get [dict create text $T menubar $Path.bar search $Path.search lines $Path.lines\
                                  status $Path.status menu $Path.menu] $name]
    }
    method Menus {} {
        # Keyboard and menu gestures share one action path.
        classvariable MenuSections
        set model [menu $Path.menu -tearoff 0]
        dict for {section entries} $MenuSections {
            set m [menu $model.m$section -tearoff 0 -postcommand [namespace code [list my States $section]]]
            $model add cascade -label $section -menu $m -underline 0
            foreach {label accel event action} $entries {
                if {$label eq {-}} {
                    $m add separator
                    continue
                }
                set callback [namespace code [list my Dispatch {*}$action]]
                $m add command -label $label -accelerator $accel -command $callback
                bind $T <$event> "$callback\nbreak"
            }
        }
        if {$Host eq {}} {
            $model entryconfigure Evaluate -state disabled
        }
        ::ttkmenu::menubar $Path.bar -menu $model
    }
    method States {section} {
        # Update sensitivity just before posting.
        #  section - Menu heading. Selection, undo and redo availability come from the live text widget.
        set menu $Path.menu.m$section
        set state [expr {[$T tag ranges sel] eq {} ? {disabled} : {normal}}]
        switch $section {
            Evaluate {
                classvariable MenuSections
                foreach {label accel event action} [dict get $MenuSections $section] {
                    if {"-selection" in $action} {
                        $menu entryconfigure $label -state $state
                    }
                }
            }
            Edit {
                foreach label {Cut Copy} {$menu entryconfigure $label -state $state}
                foreach label {Undo Redo} {
                    $menu entryconfigure $label -state [expr {[$T edit can[string tolower $label]] ?\
                                                                      {normal} : {disabled}}]
                }
            }
        }
    }
    method Popup {x y} {
        # Show the Edit menu at the requested screen position.
        #  x - Horizontal root coordinate.
        #  y - Vertical root coordinate.
        my States Edit
        ::spicetracesurfer::gui::PresentMenu $Path.menu.mEdit $x $y
    }
    method Dispatch {op args} {
        # The application host reports errors through the console.
        #  op - Editor operation requested by a menu item or keyboard binding.
        #  args - Arguments forwarded to the host or the standalone editor.
        #
        # Returns: The operation result. A standalone editor ignores evaluation requests.
        if {$Host ne {}} {return [{*}$Host $op {*}$args]}
        if {$op eq {evaluate}} {return}
        return [my perform $op {*}$args]
    }
    method style {preferences} {
        # Apply fixed-font defaults and editor-specific overrides without editing the buffer.
        #  preferences - Session preferences including the editor font, tab width, wrapping and display flags.
        set Options $preferences
        set family [dict getdef $preferences editorFontFamily default]
        set size [dict getdef $preferences editorFontSize 0]
        if {$family eq {default}} {
            set family [font actual TkFixedFont -family]
        }
        if {!$size} {
            set size [font actual TkFixedFont -size]
        }
        font configure $Font -family $family -size $size
        $T configure -tabs [expr {[font measure $Font 0]*[dict get $Options editorTabWidth]}]\
                -wrap [expr {[dict get $Options editorWrap] ? "word" : "none"}]
        if {[dict get $Options editorNumbers]} {
            grid $Path.lines
        } else {
            grid remove $Path.lines
        }
        if {[dict get $Options editorWrap]} {
            grid remove $Path.x
        } else {
            grid $Path.x
        }
        $Path.bar refresh
        my Queue 1
    }
    method palette {values selection} {
        # Reuse TkCon foreground, background, highlight and selection roles.
        #  values - TkCon colour pairs, including the background and foreground roles.
        #  selection - Background for selected text, including when focus leaves the editor.
        array set c $values
        $T configure -background $c(bg) -foreground $c(stdin) -insertbackground $c(cursor)\
                -selectbackground $selection -inactiveselectbackground $selection -selectforeground white
        $Path.lines configure -background $c(bg)
        foreach {tag role} {tagCOM proc tagCOMTK proc tagPROC proc tagSTR prompt tagOPT stdout tagCMN disabled\
                                    tagCMN2 stderr errorLine stderr} {
            $T tag configure $tag -foreground $c($role)
        }
        $T tag configure tagVAR -background $c(var)
        $T tag configure pair -background $c(blink)
        $T tag configure current -background [ttk::style lookup TFrame -background]
        $T tag lower current
        $T tag raise sel
        my Queue
    }
    method Scroll {a b} {
        # Synchronise the vertical scrollbar and schedule a gutter refresh.
        #  a - First visible fraction reported by the text widget.
        #  b - Fraction just past the visible range.
        $Path.y set $a $b
        my Queue
    }
    method Changed {} {
        # Consume the Tk modification notification and invalidate stale search and error markers.
        #
        # The Tk flag is cleared to receive the next change. [modified] compares the buffer with the
        # saved document independently, so undoing an edit can also clear the unsaved indicator.
        if {[$T edit modified]} {
            $T edit modified 0
            $T tag remove errorLine 1.0 end
            if {[string match {Error on line *} $Message]} {
                set Message {}
            }
            set LastMatch {}
            my Queue 1
        }
    }
    method Queue {{syntax 0}} {
        # Coalesce display updates and optionally restart syntax highlighting.
        #  syntax - If true, cancel the previous lexer job and start at the first line when idle.
        if {$Pending eq {}} {
            set Pending [after idle [namespace code {my Refresh}]]
        }
        if {$syntax} {
            if {$LineJob ne {}} {
                after cancel $LineJob
            }
            set LineJob [after idle [namespace code {my Highlight 1 0}]]
        }
    }
    method Highlight {line quoted} {
        # Bound work per idle callback and carry multiline string state across chunks.
        #  line - One-based number of the next logical line.
        #  quoted - Lexer continuation state returned for the preceding line.
        set LineJob {}
        if {$line == 1} {
            ::spicetracesurfer::gui::syntax::RemoveTags $T 1.0 end
        }
        if {![dict get $Options editorHighlight]} {
            return
        }
        set last [lindex [split [$T index end-1c] .] 0]
        set stop [expr {min($last,$line+149)}]
        for {} {$line <= $stop} {incr line} {
            set quoted [::spicetracesurfer::gui::syntax::HighlightLine $T $line $quoted]
        }
        if {$line <= $last} {
            set LineJob [after 1 [namespace code [list my Highlight $line $quoted]]]
        }
    }
    method Refresh {} {
        # Use actual display line positions so wrapped lines and partial scrolling stay aligned.
        set Pending {}
        lassign [split [$T index insert] .] line col
        set name [file tail $File]
        if {$name eq {}} {set name Untitled}
        if {[my modified]} {
            append name *
        }
        set status " $name    Ln $line, Col [expr {$col+1}]    $Message"
        if {![info exists Status] || ($Status ne $status)} {
            set Status $status
        }
        $T tag remove current 1.0 end
        if {[dict get $Options editorCurrent]} {
            $T tag add current $line.0 "$line.end +1c"
        }
        my Brackets
        set gutter $Path.lines
        if {![winfo ismapped $gutter]} {
            return
        }
        $gutter delete all
        set last [lindex [split [$T index end-1c] .] 0]
        set width [expr {max(3,[string length $last])*[font measure $Font 0]+10}]
        if {[$gutter cget -width] != $width} {
            $gutter configure -width $width
        }
        set n [lindex [split [$T index @0,0] .] 0]
        set end [lindex [split [$T index @0,[winfo height $T]] .] 0]
        for {} {$n <= $end} {incr n} {
            set box [$T dlineinfo $n.0]
            if {$box ne {}} {
                $gutter create text [expr {$width-6}] [lindex $box 1] -anchor ne -font $Font -text $n\
                        -fill [$T cget -foreground]
            }
        }
    }
    method Brackets {} {
        # Mark a matching bracket pair next to the cursor, searching at most 1024 characters.
        # Nested pairs of the same kind contribute to the depth.
        $T tag remove pair 1.0 end
        set pairs {()[]{}}
        foreach at {insert-1c insert} {
            set ch [$T get $at]
            set i [string first $ch $pairs]
            if {($i < 0) || ($ch eq {})} {
                continue
            }
            set step [expr {$i%2 ? -1 : 1}]
            set mate [string index $pairs [expr {$i+$step}]]
            set pos [$T index $at]
            set depth 1
            for {set count 0} {$count < 1024} {incr count} {
                set next [$T index "$pos + $step chars"]
                if {$next eq $pos} break
                set pos $next
                set other [$T get $pos]
                if {$other eq $ch} {
                    incr depth
                }
                if {($other eq $mate) && ([incr depth -1] == 0)} {
                    $T tag add pair $at "$at +1c" $pos "$pos +1c"
                    break
                }
            }
            break
        }
    }
    method get {} {
        # Exclude the implicit Tk newline, retaining any newline in the document.
        #
        # Returns: The complete document text, including any explicit final newline.
        return [$T get 1.0 end-1c]
    }
    method modified {} {
        # Compare the current text with the most recent open or save point.
        #
        # Returns: True for unsaved changes, even while the pane is hidden.
        return [expr {[my get] ne $Saved}]
    }
    method confirm {} {
        # Used before opening, clearing and closing. Cancel leaves the document intact.
        #
        # Returns: True if the caller may proceed. Cancelling either dialog returns false.
        if {![my modified]} {
            return 1
        }
        switch [tk_messageBox -parent [winfo toplevel $Path] -icon question -type yesnocancel -default cancel\
                        -title {Script editor} -message {Save changes to the current script?}] {
            yes {
                return [expr {[my Save $File] ne {}}]
            }
            no {
                return 1
            }
            default {
                return 0
            }
        }
    }
    method Load {path} {
        # Replace the buffer and reset undo history after successfully reading a UTF-8 script.
        #  path - Source file or an empty string to start a new document.
        #
        # Returns: The normalised path, or an empty string for a new document.
        set contents {}
        set eol lf
        set bom {}
        if {$path ne {}} {
            set path [file normalize $path]
            set ch [open $path rb]
            try {
                set contents [encoding convertfrom -profile strict utf-8 [read $ch]]
            } finally {
                close $ch
            }
            if {[string index $contents 0] eq "\ufeff"} {
                set bom "\ufeff"
                set contents [string range $contents 1 end]
            }
            if {[regexp {\r\n|\r|\n} $contents ending]} {
                set eol [dict get [list "\r\n" crlf "\r" cr "\n" lf] $ending]
            }
            set contents [string map [list "\r\n" "\n" "\r" "\n"] $contents]
        }
        $T replace 1.0 end $contents
        $T mark set insert 1.0
        $T see 1.0
        $T edit reset
        $T tag remove sel 1.0 end
        set Saved $contents
        set File $path
        set Eol $eol
        set Bom $bom
        set Message {}
        set LastMatch {}
        my Queue 1
        return $File
    }
    method Save {path} {
        # Write to a temporary file in the destination directory and replace the target after closing it.
        #  path - Destination file, or an empty string to open the Save As dialog.
        #
        # Preserve the document's line endings and optional UTF-8 byte order mark. Update the save
        # point only after the rename succeeds.
        #
        # Returns: The normalised path or an empty string if the dialog was cancelled.
        if {$path eq {}} {
            set path [tk_getSaveFile -parent [winfo toplevel $Path] -defaultextension .tcl\
                              -initialfile [file tail $File] -filetypes {{{Tcl scripts} {.tcl}} {{All files} *}}]
            if {$path eq {}} {
                return
            }
        }
        set path [file normalize $path]
        if {[file exists $path] && ![file writable $path]} {
            return -code error "Cannot write script: $path"
        }
        if {[file isdirectory $path]} {
            return -code error "Cannot save a script to a directory: $path"
        }
        set contents [my get]
        set channel [file tempfile temp [file join [file dirname $path] .script-XXXXXX.tmp]]
        try {
            try {
                chan configure $channel -encoding utf-8 -translation $Eol
                puts -nonewline $channel $Bom$contents
            } finally {
                close $channel
            }
            if {($::tcl_platform(platform) eq {unix}) && [file exists $path]} {
                file attributes $temp -permissions [file attributes $path -permissions]
            }
            file rename -force $temp $path
        } finally {
            file delete -force $temp
        }
        $T edit separator
        set File $path
        set Saved $contents
        my Queue
        return $path
    }
    method SearchBar {} {
        # Build the shared find, replace and line navigation controls and leave them hidden.
        set b [ttk::frame $Path.search]
        ttk::entry $b.query -textvariable [namespace which -variable Pattern] -width 8
        ttk::entry $b.value -textvariable [namespace which -variable Replacement] -width 8
        foreach {key label op} {prev Prev findprevious next Next findnext replace Replace replace all All replaceall} {
            ttk::button $b.$key -text $label -width [expr {max(3,[string length $label]+1)}]\
                    -command [namespace code [list my Search $op]]
        }
        ttk::frame $b.flags
        foreach {key label variable} {case {Match case} MatchCase regexp Regexp Regexp wrap Wrap Wrap} {
            ttk::checkbutton $b.flags.$key -text $label -variable [namespace which -variable $variable]
            pack $b.flags.$key -side left
        }
        ttk::button $b.close -text × -width 3 -command [namespace code {my Dispatch search close}]
        grid $b.query $b.prev $b.next $b.close -sticky ew
        grid $b.value $b.replace $b.all -sticky ew
        grid $b.flags -columnspan 4 -sticky ew
        grid columnconfigure $b 0 -weight 1
        foreach entry [list $b.query $b.value] {
            bind $entry <Escape> [namespace code {my Dispatch search close}]
            bind $entry <Return> [namespace code {my Search findnext}]
            bind $entry <Shift-Return> [namespace code {my Search findprevious}]
        }
        bind $b.value <Return> [namespace code {my Search replace}]
        grid $b -row 3 -column 0 -columnspan 3 -sticky ew
        grid remove $b
    }
    method ShowSearch {mode} {
        # Select the controls for the requested search mode and transfer keyboard focus.
        #  mode - `find`, `replace`, `goto` or `close`. Closing returns focus to the text widget.
        set b $Path.search
        set Message {}
        if {$mode eq {close}} {
            grid remove $b
            focus $T
            my Queue
            return
        }
        set SearchMode $mode
        foreach child {value replace all} {
            if {$mode eq {replace}} {
                grid $b.$child
            } else {
                grid remove $b.$child
            }
        }
        foreach child {prev flags} {
            if {$mode eq {goto}} {
                grid remove $b.$child
            } else {
                grid $b.$child
            }
        }
        if {$mode eq {goto}} {
            set GoLine [lindex [split [$T index insert] .] 0]
            set Message {Go to line}
        } elseif {[$T tag ranges sel] ne {}} {
            set Pattern [$T get sel.first sel.last]
        }
        if {$mode eq {goto}} {
            $b.query configure -textvariable [namespace which -variable GoLine]
            $b.next configure -text Go
        } else {
            $b.query configure -textvariable [namespace which -variable Pattern]
            $b.next configure -text Next
        }
        grid $b
        $b.query selection range 0 end
        focus $b.query
        my Queue
    }
    method Search {op} {
        # Submit the current search bar values or navigate to the requested line.
        #  op - `findnext`, `findprevious`, `replace` or `replaceall`.
        if {$SearchMode eq {goto}} {
            my Dispatch goto $GoLine
            return
        }
        if {$Host eq {}} {
            if {$Pattern ne {}} {
                my Find $op
            }
            return
        }
        set args [list $Pattern]
        set backwards [expr {$op eq {findprevious}}]
        if {$op in {replace replaceall}} {
            lappend args $Replacement
        } else {
            set op find
        }
        lappend args -regexp $Regexp -case $MatchCase -wrap $Wrap
        if {$backwards} {
            lappend args -backwards
        }
        my Dispatch $op {*}$args
    }
    method Matches {} {
        # Collect matches using the current pattern, case and regular expression settings.
        #
        # Returns: Ordered pairs of start and exclusive end indices. An empty pattern produces no ranges.
        if {$Pattern eq {}} {
            return
        }
        set options {-all -count lengths}
        if {$Regexp} {
            lappend options -regexp
        }
        if {!$MatchCase} {
            lappend options -nocase
        }
        set starts [$T search {*}$options -- $Pattern 1.0 end-1c]
        set ranges [list]
        if {$starts ne {}} {
            foreach pos $starts length $lengths {
                lappend ranges [list $pos [$T index "$pos +$length chars"]]
            }
        }
        return $ranges
    }
    method Find {op} {
        # Navigate between matches or apply a literal replacement.
        #  op - `find`, `findnext`, `findprevious`, `replace` or `replaceall`.
        #
        # Replace All works from the last match towards the first and groups the changes for undo.
        #
        # Returns: The affected index, an empty string when no match was found, or the count for Replace All.
        set ranges [my Matches]
        set Message {}
        my Queue
        if {$op eq {replaceall}} {
            $T edit separator
            $T configure -autoseparators 0
            try {
                foreach pair [lreverse $ranges] {
                    $T replace {*}$pair $Replacement
                }
            } finally {
                $T configure -autoseparators 1
                $T edit separator
            }
            set Message "[llength $ranges] replaced"
            return [llength $ranges]
        }
        set back [expr {$op eq {findprevious}}]
        if {$back} {set ranges [lreverse $ranges]}
        set found {}
        set selected [$T tag ranges sel]
        if {($op eq {replace}) && ($selected in $ranges)} {
            set found $selected
        } else {
            set from [$T index insert]
            if {$selected ne {}} {
                set from [lindex $selected [expr {!$back}]]
            }
            foreach pair $ranges {
                lassign $pair first last
                if {($first eq $last) && ($first eq $LastMatch)} {
                    continue
                }
                if {$back ? [$T compare $last <= $from] : [$T compare $first >= $from]} {
                    set found $pair
                    break
                }
            }
            if {($found eq {}) && $Wrap} {
                set found [lindex $ranges 0]
            }
        }
        if {$found eq {}} {
            set Message {No match}
            return
        }
        lassign $found first last
        set LastMatch $first
        $T tag remove sel 1.0 end
        if {$op eq {replace}} {
            $T replace $first $last $Replacement
            $T mark set insert "$first +[string length $Replacement] chars"
        } else {
            $T tag add sel $first $last
            $T mark set insert $first
        }
        $T see $first
        return $first
    }
    method Indent {op} {
        # Insert a newline or adjust indentation using the configured tab width.
        #  op - `newline` copies leading whitespace when enabled. `indent` and `unindent` adjust
        #         selected lines as one undoable change.
        set width [dict get $Options editorTabWidth]
        set pad [string repeat { } $width]
        if {$op eq {newline}} {
            set prefix {}
            if {[dict get $Options editorIndent]} {
                set line [$T get {insert linestart} insert]
                regexp {^[ \t]*} $line prefix
                if {[string index [string trimright $line] end] eq "\{"} {
                    append prefix $pad
                }
            }
            tk::TextInsert $T "\n$prefix"
            return
        }
        set selection [$T tag ranges sel]
        if {($selection eq {}) && ($op eq {indent})} {
            set column [lindex [split [$T index insert] .] 1]
            tk::TextInsert $T [string range $pad [expr {$column%$width}] end]
            return
        }
        set first [set last [lindex [split [$T index insert] .] 0]]
        if {$selection ne {}} {
            set first [lindex [split [$T index sel.first] .] 0]
            set last [lindex [split [$T index sel.last-1c] .] 0]
        }
        $T edit separator
        $T configure -autoseparators 0
        try {
            for {set n $first} {$n <= $last} {incr n} {
                if {$op eq {indent}} {
                    $T insert $n.0 $pad
                } elseif {[regexp "^(\t| {1,$width})" [$T get $n.0 $n.end] spaces]} {
                    $T delete $n.0 "$n.0 +[string length $spaces] chars"
                }
            }
        } finally {
            $T configure -autoseparators 1
            $T edit separator
        }
        if {$selection ne {}} {
            my perform select $first.0 $last.end
        }
    }
    method run {prefix target selection} {
        # Evaluate the live buffer through a host-supplied execution prefix.
        #  prefix - Command prefix accepting the target and script text.
        #  target - `app` or `evaluator`.
        #  selection - Run only the selection when true. An empty selection then raises an error.
        #
        # Reject nested execution and mark a reported script line relative to the evaluated range.
        #
        # Returns: The script result. Tcl errors propagate with their original return options.
        if {$Busy} {
            return -code error {Cannot nest editor evaluations}
        }
        set first 1.0
        set script [my get]
        if {$selection} {
            if {[$T tag ranges sel] eq {}} {
                return -code error {Select some script text first}
            }
            set first [$T index sel.first]
            set script [$T get sel.first sel.last]
        }
        # Drain the pending change flag before marking a new runtime error.
        my Changed
        $T tag remove errorLine 1.0 end
        set Busy 1
        set Message {}
        my Queue
        try {
            return [{*}$prefix $target $script]
        } on error {message opts} {
            # namespace eval adds the script-relative location to the Tcl stack.
            set locations [regexp -all -inline {\(in namespace eval "[^"]+" script line ([0-9]+)\)}\
                    [dict get $opts -errorinfo]]
            if {[llength $locations]} {
                set offset [lindex $locations end]
                set n [expr {[lindex [split $first .] 0]+$offset-1}]
                $T tag add errorLine $n.0 $n.end
                $T tag raise errorLine
                $T tag raise sel
                $T see $n.0
                set Message "Error on line $n"
                my Queue
            }
            return -options $opts $message
        } finally {
            set Busy 0
        }
    }
    method perform {op args} {
        # Apply an editor operation. Public commands validate arguments before dispatch.
        #  op - Local document, clipboard, navigation, search or editing operation.
        #  args - Parsed arguments for the requested operation. Use [run] for evaluation.
        #
        # Returns: The requested value or the result of the edit.
        my Queue
        switch -- $op {
            new -
            open {
                set path [lindex $args 0]
                if {($op eq {open}) && ($path eq {})} {
                    set path [tk_getOpenFile -parent [winfo toplevel $Path]\
                                      -filetypes {{{Tcl scripts} {.tcl}} {{All files} *}}]
                    if {$path eq {}} {
                        return
                    }
                }
                if {![my confirm]} {
                    return
                }
                return [my Load $path]
            }
            save {
                return [my Save $File]
            }
            saveas {
                return [my Save [lindex $args 0]]
            }
            modified {
                return [my modified]
            }
            filename {
                return $File
            }
            get {
                return [my get]
            }
            set {
                $T edit separator
                $T replace 1.0 end [lindex $args 0]
                $T edit separator
                $T mark set insert 1.0
                $T tag remove sel 1.0 end
                $T see insert
            }
            insert {
                $T insert {*}$args
            }
            delete {
                if {[llength $args]} {
                    $T delete {*}$args
                } elseif {[$T tag ranges sel] ne {}} {
                    $T delete sel.first sel.last
                } else {
                    $T delete insert
                }
            }
            cut -
            copy -
            paste {
                event generate $T <<[string totitle $op]>>
            }
            undo -
            redo {
                if {[$T edit can$op]} {
                    $T edit $op
                }
                $T see insert
            }
            selectall {
                my perform select 1.0 end-1c
            }
            select {
                lassign $args start end
                set start [$T index $start]
                set end [$T index $end]
                $T tag remove sel 1.0 end
                $T tag add sel $start $end
                $T mark set insert $end
                $T see $start
            }
            selection {
                if {[$T tag ranges sel] ne {}} {
                    return [$T get sel.first sel.last]
                }
            }
            cursor {
                if {[llength $args]} {
                    $T mark set insert [lindex $args 0]
                    $T tag remove sel 1.0 end
                    $T see insert
                }
                return [$T index insert]
            }
            see {
                $T see [lindex $args 0]
            }
            goto {
                set line [lindex $args 0]
                if {($line < 1) || [$T compare $line.0 > end-1c]} {
                    return -code error {Line outside document}
                }
                my ShowSearch close
                return [my perform cursor $line.0]
            }
            search {
                my ShowSearch [lindex $args 0]
            }
            findnext -
            findprevious {
                if {$Pattern eq {}} {
                    my ShowSearch find
                    return
                }
                return [my Find $op]
            }
            find -
            replace -
            replaceall {
                lassign $args pattern value options
                if {$pattern eq {}} {
                    return -code error {Enter a search pattern}
                }
                set Pattern $pattern
                if {$op ne {find}} {
                    set Replacement $value
                }
                set MatchCase [dict getdef $options case 0]
                set Regexp [dict getdef $options regexp 0]
                set Wrap [dict getdef $options wrap 1]
                if {[dict exists $options backwards]} {
                    set op findprevious
                }
                return [my Find $op]
            }
            indent -
            unindent -
            newline {
                my Indent $op
            }
            default {
                return -code error "Unknown editor action '$op'"
            }
        }
        return
    }
}
