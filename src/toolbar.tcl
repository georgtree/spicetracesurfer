oo::class create ::spicetracesurfer::gui::Toolbar {
    classmethod _ruffClassHook {} {
        # Describe the main toolbar for Ruff.
        return {preamble {Provides themed navigation controls and a shared waveform selection toggle.\
                                  The session resolves plot focus and dispatches actions.}}
    }
    variable Path ToolbarIcons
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
        #  viewCommand - Callback prefix receiving the navigation operation.
        set Path [ttk::frame $path -padding {4 2}]
        foreach {key label} {
            reset       {Reset zoom}
            previous    {Previous zoom}
            autoscaleX  {Autoscale X}
            autoscaleY  {Autoscale Y across all tracks}
            autoscale   {Autoscale all axes}
            clickselect {Select waveforms with one click}
        } {
            if {$key eq {autoscaleX}} {
                pack [ttk::separator $Path.scaleDivider -orient vertical] -side left -fill y -padx 5 -pady 3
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
    method target {type} {
        # Update navigation controls for the focused plot.
        #  type - Plot type or empty when no plot has focus.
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
