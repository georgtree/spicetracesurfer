oo::class create ::spicetracesurfer::gui::ColorPicker {
    classmethod _ruffClassHook {} {
        # Describe the colour form for Ruff.
        return {preamble {
            A themed colour editor hosted by ModalDialog. The colour plane, RGB controls and
            literal Tk colour entry share one draft. The caller supplies the non-colour policies
            supported by the target field and remains responsible for committing the draft.
        }}
    }
    variable Frame Width Height Hue Saturation Brightness RGB Draft Busy Policies Plane White Black
    constructor {frame initial policies} {
        # Create the controls and the two reusable transparency gradients.
        #  frame - Child path in the dialog.
        #  initial - Current property value.
        #  policies - Dictionary of special values and their button captions.
        set Frame [ttk::frame $frame]
        set Policies $policies
        set Busy false
        set Hue 0.0
        set Saturation 0.0
        set Brightness 1.0
        set f $Frame
        set unit [font metrics TkDefaultFont -linespace]
        set Width [expr {max(230, 15 * $unit)}]
        set Height [expr {max(166, 11 * $unit)}]
        set bar [expr {max(20, $unit)}]
        set Plane [image create photo -width $Width -height $Height]
        set White [image create photo -width $Width -height $Height]
        set Black [image create photo -width $Width -height $Height]
        canvas $f.plane -width $Width -height $Height -highlightthickness 0 -cursor crosshair
        canvas $f.hue -width $bar -height $Height -highlightthickness 0 -cursor crosshair
        grid $f.plane -row 0 -column 0
        grid $f.hue -row 0 -column 1 -padx 10
        $f.plane create image 0 0 -anchor nw -image $Plane
        set white [list]
        set black [list]
        for {set x 0} {$x < $Width} {incr x} {
            lappend white [format {#ffffff%02x} [expr {255 - 255 * $x / ($Width - 1)}]]
        }
        for {set y 0} {$y < $Height} {incr y} {
            lappend black [list [format {#000000%02x} [expr {255 * $y / ($Height - 1)}]]]
            set color [my Hex [my Channels [expr {6.0 * $y / ($Height - 1)}] 1 1]]
            $f.hue create line 0 $y $bar $y -fill $color
        }
        $White put [list $white] -to 0 0 $Width $Height
        $Black put $black -to 0 0 $Width $Height
        foreach {radius color} {6 black 5 white} {
            $f.plane create oval -$radius -$radius $radius $radius -outline $color -tags pointer
            set dy [expr {$radius - 3}]
            $f.hue create rectangle 0 -$dy [expr {$bar - 1}] $dy -outline $color -tags pointer
        }
        foreach event {<Button-1> <B1-Motion>} {
            bind $f.plane $event [namespace code {my Select plane %x %y}]
            bind $f.hue $event [namespace code {my Select hue %x %y}]
        }
        ttk::frame $f.side
        grid $f.side -row 0 -column 2 -sticky nsew
        set side $f.side
        foreach {key title col} {old Current 0 new New 1} {
            grid [ttk::label $side.$key -text $title] -row 0 -column $col -padx 4
            grid [canvas $side.${key}chip -width [expr {4 * $unit}] -height [expr {2 * $unit}]\
                          -highlightthickness 0] -row 1 -column $col -sticky ew -padx 2 -pady {3 9}
            grid columnconfigure $side $col -weight 1 -uniform preview
        }
        set row 2
        foreach key {Red Green Blue} {
            grid [ttk::label $side.label$key -text $key] -row $row -column 0 -sticky w
            ttk::spinbox $side.rgb$key -from 0 -to 255 -width 5 -textvariable [my varname RGB]($key)
            grid $side.rgb$key -row $row -column 1 -pady 2 -sticky ew
            grid rowconfigure $side $row -weight 1
            incr row
        }
        set palette [ttk::frame $f.palette]
        grid $palette -row 1 -columnspan 3 -sticky ew -pady 12
        set col 0
        foreach color {#15171b #6b7280 #cbd5e1 #ffffff #e85555 #f58a38 #f5ca42 #78c64b\ #20ba88 #30c6da #4388ed #6959da\
                               #ba66dd #ee6ca1} {
            set chip [canvas $palette.c$col -width $unit -height $unit -background $color -highlightthickness 1\
                              -highlightbackground [ttk::style lookup TFrame -background] -cursor hand2 -takefocus 1]
            grid $chip -row 0 -column $col -sticky ew -padx 1
            grid columnconfigure $palette $col -weight 1 -uniform chips
            foreach event {<Button-1> <space> <Return>} {
                bind $chip $event [namespace code [list my draft $color]]
            }
            incr col
        }
        set line [ttk::frame $f.line]
        grid $line -row 2 -columnspan 3 -sticky ew
        pack [ttk::label $line.label -text {Colour}] -side left -padx {0 8}
        pack [ttk::entry $line.value -textvariable [my varname Draft] -width 16] -side left -fill x -expand true
        dict for {token label} $Policies {
            pack [ttk::button $line.p[incr col] -text $label -width 8 -command [namespace code [list my draft $token]]]\
                    -side left -padx {6 0}
        }
        grid [ttk::separator $f.rule] -row 3 -columnspan 3 -sticky ew -pady {12 0}
        my Gradient
        set Draft $initial
        my Sync {255 255 255}
        my Preview $side.oldchip $initial
        trace add variable Draft write [namespace code {my FromText}]
        trace add variable RGB write [namespace code {my FromRGB}]
        my draft $initial
        $line.value selection range 0 end
    }
    destructor {
        # Release Tk photos even when the parent window is destroyed externally.
        foreach name {Plane White Black} {
            if {[info exists $name]} {
                image delete [set $name]
            }
        }
    }
    method input {} {
        # Return the initial focus target for the dialog.
        return $Frame.line.value
    }
    method inputs {} {
        # Return the entries that submit the colour on Return.
        return [list [my input] $Frame.side.rgbRed $Frame.side.rgbGreen $Frame.side.rgbBlue]
    }
    method draft {value} {
        # Replace the colour text and update all controls for valid values.
        #  value - Tk colour or supported policy.
        set Draft $value
    }
    method validate {} {
        # Reject partial channel edits and unsupported colour names on submission.
        if {[dict exists $Policies $Draft]} {
            return
        }
        if {($Draft eq {}) || ([catch {winfo rgb $Frame $Draft}])} {
            return -code error {Enter a Tk colour name or hexadecimal colour such as #3478d4}
        }
    }
    method Hex {channels} {
        # Format three 8-bit colour components.
        #  channels - Red, green and blue.
        return [format {#%02x%02x%02x} {*}$channels]
    }
    method Channels {h s v} {
        # Convert HSV to byte values, preserving red at both hue endpoints.
        #  h - Hue in sectors from zero to six.
        #  s - Saturation from zero to one.
        #  v - Brightness from zero to one.
        set c [expr {$v * $s}]
        set x [expr {$c * (1 - abs(fmod($h, 2.0) - 1))}]
        set parts [lindex [list [list $c $x 0] [list $x $c 0] [list 0 $c $x] [list 0 $x $c]\
                                   [list $x 0 $c] [list $c 0 $x]] [expr {int($h) % 6}]]
        return [lmap component $parts {expr {round(255 * ($component + $v - $c))}}]
    }
    method Gradient {} {
        # Composite saturation and brightness ramps over the pure hue in native Tk.
        $Plane put [my Hex [my Channels $Hue 1 1]] -to 0 0 $Width $Height
        $Plane copy $White -compositingrule overlay
        $Plane copy $Black -compositingrule overlay
    }
    method Preview {chip value} {
        # Draw a colour or a labelled special value.
        #  chip - Preview canvas.
        #  value - Draft or original value.
        $chip delete all
        if {[catch {winfo rgb $chip $value}]} {
            $chip configure -background [ttk::style lookup Treeview -background {} white]
            $chip create text [expr {[$chip cget -width] / 2}] [expr {[$chip cget -height] / 2}]\
                    -text [dict getdef $Policies $value ?] -font TkSmallCaptionFont\
                    -fill [ttk::style lookup TLabel -foreground {} black]
        } else {
            $chip configure -background $value
        }
    }
    method Sync {channels} {
        # Move the indicators and update the RGB values without recursive edits.
        #  channels - RGB byte list.
        set Busy true
        try {
            foreach key {Red Green Blue} value $channels {
                set RGB($key) $value
            }
            $Frame.plane moveto pointer [expr {round($Saturation * ($Width - 1)) - 7}]\
                    [expr {round((1 - $Brightness) * ($Height - 1)) - 7}]
            $Frame.hue moveto pointer {} [expr {round($Hue * ($Height - 1) / 6.0) - 4}]
            my Preview $Frame.side.newchip $Draft
        } finally {
            set Busy false
        }
    }
    method Select {control x y} {
        # Clamp a pointer press or drag to the colour plane or hue strip.
        #  control - plane or hue.
        #  x - Horizontal pointer pixel.
        #  y - Vertical pointer pixel.
        set y [expr {max(0.0, min(1.0, double($y) / ($Height - 1)))}]
        if {$control eq {hue}} {
            set Hue [expr {6 * $y}]
            my Gradient
        } else {
            set Saturation [expr {max(0.0, min(1.0, double($x) / ($Width - 1)))}]
            set Brightness [expr {1 - $y}]
        }
        set channels [my Channels $Hue $Saturation $Brightness]
        set Busy true
        try {
            set Draft [my Hex $channels]
        } finally {
            set Busy false
        }
        my Sync $channels
    }
    method FromText {args} {
        # Synchronise the HSV indicators without replacing literal Tk colour names.
        #  args - Variable trace arguments.
        if {$Busy} {
            return
        }
        if {[catch {winfo rgb $Frame $Draft} rgb]} {
            my Preview $Frame.side.newchip $Draft
            return
        }
        set channels [lmap value $rgb {expr {round($value / 257.0)}}]
        lassign $channels r g b
        set high [expr {max($r, $g, $b)}]
        set delta [expr {$high - min($r, $g, $b)}]
        set Brightness [expr {$high / 255.0}]
        set Saturation [expr {$high ? double($delta) / $high : 0.0}]
        if {$delta} {
            if {$r == $high} {
                set Hue [expr {fmod(6 + double($g - $b) / $delta, 6)}]
            } elseif {$g == $high} {
                set Hue [expr {2 + double($b - $r) / $delta}]
            } else {
                set Hue [expr {4 + double($r - $g) / $delta}]
            }
            my Gradient
        }
        my Sync $channels
    }
    method FromRGB {args} {
        # Convert completed RGB edits and mark incomplete input as invalid.
        #  args - Variable trace arguments.
        if {$Busy} {
            return
        }
        set channels {}
        foreach key {Red Green Blue} {
            set value $RGB($key)
            if {(![regexp {^[0-9]{1,3}$} $value]) || ([scan $value %d number] != 1) || ($number > 255)} {
                set Draft {?}
                return
            }
            lappend channels $number
        }
        set Draft [my Hex $channels]
    }
}
