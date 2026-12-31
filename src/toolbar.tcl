oo::class create ::spicetracesurfer::gui::Toolbar {
    classmethod _ruffClassHook {} {
        # Describe the main toolbar for Ruff.
        return {preamble {Provides themed navigation and cursor controls and a shared waveform selection toggle.\
                                  The session resolves plot focus and dispatches actions.}}
    }
    variable Path ToolbarIcons CursorActions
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
    constructor {path selection selectCommand viewCommand} {
        # Build the toolbar without taking keyboard focus from the active plot.
        #  path - Toolbar frame pathname.
        #  selection - Fully qualified variable shared by all plots.
        #  selectCommand - Callback for the selection toggle.
        #  viewCommand - Callback prefix receiving a plot operation.
        set Path [ttk::frame $path -padding {4 2}]
        set CursorActions(cursorVisibility) show
        set CursorActions(cursorLock) lock
        foreach icon {hideCursors unlockCursors} {
            set ToolbarIcons($icon) [image create photo]
            set ToolbarIcons($icon,disabled) [image create photo]
        }
        foreach {key label} {
            reset            {Reset zoom}
            previous         {Previous zoom}
            autoscaleX       {Autoscale X}
            autoscaleY       {Autoscale Y across all tracks}
            autoscale        {Autoscale all axes}
            cursorVisibility {Show all cursors}
            cursorLock       {Lock all cursors}
            summonCursors    {Summon all unlocked cursors}
            clickselect      {Select waveforms with one click}
        } {
            if {$key eq {autoscaleX}} {
                pack [ttk::separator $Path.scaleDivider -orient vertical] -side left -fill y -padx 5 -pady 3
            } elseif {$key eq {cursorVisibility}} {
                pack [ttk::separator $Path.cursorDivider -orient vertical] -side left -fill y -padx 5 -pady 3
            }
            set ToolbarIcons($key) [image create photo]
            if {$key eq {clickselect}} {
                pack [ttk::separator $Path.divider -orient vertical] -side left -fill y -padx 5 -pady 3
                ttk::checkbutton $Path.$key -style Toolbutton -image $ToolbarIcons($key) -variable $selection\
                        -command $selectCommand
            } else {
                set ToolbarIcons($key,disabled) [image create photo]
                ttk::button $Path.$key -style Toolbutton -state disabled\
                        -image [list $ToolbarIcons($key) disabled $ToolbarIcons($key,disabled)]\
                        -command [list {*}$viewCommand $key]
            }
            $Path.$key configure -takefocus 0 -padding 4
            ::tooltip::tooltip $Path.$key $label
            pack $Path.$key -side left -padx 1
        }
        bind $Path <<ThemeChanged>> [namespace code {my RefreshToolbarIcons}]
        my RefreshToolbarIcons
        rename ::$path ::$path.fr
        rename [self] ::$path
        bind $path <Destroy> +[list [self] destroy]
    }
    destructor {
        # Release all normal and disabled images.
        foreach key [array names ToolbarIcons] {
            image delete $ToolbarIcons($key)
        }
        if {[winfo exists $Path]} {
            bind $Path <Destroy> {}
            destroy $Path
        }
    }
    method CursorButton {key action initial alternate} {
        # Display the next operation, using the initial icon when no cursor is available.
        #  key - Toolbar button name.
        #  action - Operation or empty to disable the button.
        #  initial - Operation represented by the default icon.
        #  alternate - Icon for the opposite operation.
        $Path.$key state [expr {$action eq {} ? {disabled} : {!disabled}}]
        if {$action eq {}} {
            set action $initial
        }
        if {$action ne $CursorActions($key)} {
            set CursorActions($key) $action
            set icon [expr {$action eq $initial ? $key : $alternate}]
            $Path.$key configure -image [list $ToolbarIcons($icon) disabled $ToolbarIcons($icon,disabled)]
            ::tooltip::tooltip $Path.$key "[string totitle $action] all cursors"
        }
    }
    method target {type {visibility {}} {locking {}}} {
        # Update navigation and cursor controls for the focused plot.
        #  type - Plot type or empty when no plot has focus.
        #  visibility - Next visibility action, hide or show, or empty without cursors.
        #  locking - Next movement action, lock or unlock, or empty without cursors.
        my CursorButton cursorVisibility $visibility show hideCursors
        my CursorButton cursorLock $locking lock unlockCursors
        $Path.summonCursors state [expr {$locking eq {lock} ? {!disabled} : {disabled}}]
        foreach key {reset previous autoscale} {
            $Path.$key state [expr {$type eq {} ? {disabled} : {!disabled}}]
        }
        foreach key {autoscaleX autoscaleY} {
            $Path.$key state [expr {$type eq {graph} ? {!disabled} : {disabled}}]
        }
    }
    method RefreshToolbarIcons {} {
        # Recolour the original vector artwork for the current theme.
        set fg [ttk::style lookup Toolbutton -foreground {} [ttk::style lookup TLabel -foreground]]
        set dim [ttk::style lookup TLabel -foreground disabled $fg]
        foreach key [array names ToolbarIcons] {
            lassign [split $key ,] name state
            set color [expr {$state eq {disabled} ? $dim : $fg}]
            $ToolbarIcons($key) configure -format svg -data [::spicetracesurfer::gui::Icons svg $name $color]
        }
    }
}
