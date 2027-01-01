# Acme-inspired ttk theme. All artwork is generated locally when the theme loads.
# Application-specific styles live in Session and PlotWindow.
source [file join [file dirname [info script]] artwork.tcl]
namespace eval ::ttk::theme::plan9-dark {
    variable colors
    array set colors {
        -bg         #20383b
        -window     #202120
        -fg         #ffffde
        -edge       #91aaa4
        -secondary  #c6c69a
        -disabledfg #a1aca1
        -selectbg   #625c2d
        -selectfg   #ffffde
        -focuscolor #aaaadd
        -active     #27595b
        -track      #858558
    }
}
namespace eval ::ttk::theme::plan9 {
    variable colors
    array set colors {
        -bg         #eaffff
        -window     #ffffea
        -fg         #000000
        -edge       black
        -secondary  #555533
        -disabledfg #656557
        -selectbg   #eeee9e
        -selectfg   #000000
        -focuscolor #8888cc
        -active     #aaffff
        -track      #99994c
    }

    # Use a stretchable centre and a one-pixel outline, independent of native relief.
    proc tile {fill edge {size 5}} {
        set photo [image create photo -width $size -height $size]
        $photo put $edge -to 0 0 $size $size
        $photo put $fill -to 1 1 [expr {$size-1}] [expr {$size-1}]
        return $photo
    }

    # Draw whole pixels only. Keep the transparent margins inside each hit target.
    proc stamp {photo rows ink} {
        set y [expr {([image height $photo]-[llength $rows])/2}]
        set x [expr {([image width $photo]-[string length [lindex $rows 0]])/2}]
        foreach row $rows {
            foreach run [regexp -all -inline -indices {#+} $row] {
                lassign $run a b
                $photo put $ink -to [expr {$x+$a}] $y [expr {$x+$b+1}] [expr {$y+1}]
            }
            incr y
        }
    }

    proc arrow {direction ink {width 13} {height 9}} {
        set photo [image create photo -width $width -height $height]
        set rows {######### .#######. ..#####.. ...###... ....#....}
        switch $direction {
            up {set rows [lreverse $rows]}
            right {set rows {#.... ##... ###.. ####. ##### ####. ###.. ##... #....}}
            left {set rows {....# ...## ..### .#### ##### .#### ..### ...## ....#}}
        }
        stamp $photo $rows $ink
        return $photo
    }

    proc indicator {type state ink size paper} {
        # A square for multiple selection and a diamond for exclusive selection.
        set photo [image create photo -width $size -height $size]
        set mid [expr {($size-1)/2}]
        if {$type eq {Checkbutton}} {
            $photo put $ink -to 0 0 $size $size
            $photo put $paper -to 1 1 [expr {$size-1}] [expr {$size-1}]
        } else {
            for {set y 0} {$y <= 2*$mid} {incr y} {
                set dx [expr {abs($y-$mid)}]
                set end [expr {2*$mid-$dx+1}]
                $photo put $ink -to $dx $y $end [expr {$y+1}]
                if {$dx < $mid} {
                    $photo put $paper -to [expr {$dx+1}] $y [expr {$end-1}] [expr {$y+1}]
                }
            }
        }
        if {$state eq {mixed}} {
            stamp $photo {####### #######} $ink
        } elseif {$state eq {on}} {
            if {$type eq {Checkbutton}} {
                stamp $photo {.......## ......##. .....##.. ##..##... .####.... ..##.....} $ink
            } else {
                stamp $photo {..#.. .###. ##### .###. ..#..} $ink
            }
        }
        return $photo
    }

    proc controls {theme} {
        upvar #0 ::ttk::theme::${theme}::colors colors
        foreach {element direction height} {
            Combobox.downarrow down 11 Menubutton.indicator down 11
            Spinbox.uparrow up 8 Spinbox.downarrow down 8
        } {
            ttk::style element create $element image [list [arrow $direction $colors(-fg) 15 $height] \
                    disabled [arrow $direction $colors(-disabledfg) 15 $height]] -sticky {}
        }
        # Tk 9.1 exposes open and leaf states. Older Tk keeps its native disclosure indicator.
        if {[package vcompare [package provide Tk] 9.1a0] >= 0} {
            ttk::style element create Treeitem.indicator image [list [arrow right $colors(-fg) 15 13] \
                    leaf [image create photo -width 15 -height 13] open [arrow down $colors(-fg) 15 13]] -sticky w
        }
        foreach kind {check radio arrow} {
            set images {}
            foreach ink [list $colors(-fg) $colors(-disabledfg)] {
                switch $kind {
                    check {set photo [indicator Checkbutton on $ink 13 $colors(-window)]}
                    radio {set photo [indicator Radiobutton on $ink 13 $colors(-window)]}
                    arrow {set photo [arrow right $ink 13 13]}
                }
                lappend images $photo
            }
            ttk::style configure TPopupMenu -${kind}image [lindex $images 0]
            ttk::style map TPopupMenu -${kind}image [list disabled [lindex $images 1]]
        }
    }

    proc families {ui fixed} {
        # Choose installed families for the two default roles. Never rely on Tk silently substituting a font.
        set available [font families]
        foreach {role candidates} {
            ui    {{Lucida Sans Unicode} {Lucida Sans} {Lucida Grande} {Liberation Sans} Arial {DejaVu Sans}}
            fixed {{Lucida Console} {Lucida Sans Typewriter} {DejaVu Sans Mono} {Liberation Mono} Consolas}
        } {
            foreach family $candidates {
                set index [lsearch -exact -nocase $available $family]
                if {$index >= 0} {
                    set $role [lindex $available $index]
                    break
                }
            }
        }
        return [list $ui $fixed]
    }

    proc bars {theme} {
        # The rule is one pixel wide. Its margins belong to the sash, including for hit testing.
        upvar #0 ::ttk::theme::${theme}::colors colors
        set span [expr {max(5, [winfo pixels . 3.5p]) | 1}]
        set mid [expr {$span / 2}]
        set thickness [expr {max(10, [winfo pixels . 8p])}]
        ttk::style configure SplitlayoutGrip.TFrame -background $colors(-focuscolor) -width $thickness
        set width [expr {$thickness-2}]
        set length [expr {max(6, [winfo pixels . 5p])}]
        set track [tile $colors(-track) $colors(-track)]
        set thumb [tile $colors(-window) $colors(-window)]
        set hover [tile $colors(-active) $colors(-active)]
        set pressed [tile $colors(-focuscolor) $colors(-focuscolor)]
        foreach {axis short} {Vertical v Horizontal h} {
            set vertical [expr {$axis eq {Vertical}}]
            set sash [image create photo -width $span -height $span]
            $sash put $colors(-bg) -to 0 0 $span $span
            if {$vertical} {
                $sash put $colors(-edge) -to $mid 0 [expr {$mid+1}] $span
            } else {
                $sash put $colors(-edge) -to 0 $mid $span [expr {$mid+1}]
            }
            ttk::style element create Sash.${short}sash image $sash -border 1
            ttk::style layout $axis.Sash [list Sash.${short}sash -sticky nswe]

            # Size the scroll axis independently of the cross axis. Keep the native thumb bindings.
            set prefix $axis.Scrollbar
            set w [expr {$vertical ? $width : $length}]
            set h [expr {$vertical ? $length : $width}]
            set inset [expr {$vertical ? {1 0} : {0 1}}]
            ttk::style element create $prefix.thumb image [list $thumb pressed $pressed active $hover] \
                    -width $w -height $h -border 1
            ttk::style element create $prefix.trough image $track -border 1 -padding $inset
            ttk::style layout $axis.TScrollbar [list $prefix.trough -sticky nswe -children \
                    [list $prefix.thumb -expand true -sticky nswe]]
        }
    }

    proc settings {theme} {
        upvar #0 ::ttk::theme::${theme}::colors colors
        ttk::style configure . -background $colors(-bg) -foreground $colors(-fg) -font TkDefaultFont \
                -fieldbackground $colors(-window) -selectbackground $colors(-selectbg) \
                -selectforeground $colors(-selectfg) -troughcolor $colors(-window) \
                -borderwidth 1 -relief flat -focuscolor $colors(-fg) -insertcolor $colors(-fg)
        ttk::style map . -foreground [list disabled $colors(-disabledfg)] \
                -background [list active $colors(-active)]
        set normal [tile $colors(-bg) $colors(-edge)]
        set hot [tile $colors(-active) $colors(-edge)]
        set selected [tile $colors(-selectbg) $colors(-edge)]
        set disabled [tile $colors(-bg) $colors(-disabledfg)]
        set paper [tile $colors(-window) $colors(-edge)]
        set focus [tile $colors(-window) $colors(-focuscolor)]
        foreach element {Button.border Menubutton.border Heading.border Notebook.tab} {
            ttk::style element create $element image \
                    [list $normal disabled $disabled pressed $selected selected $selected active $hot] -border 1
        }
        foreach element {Treeview.field Entry.field Combobox.field Spinbox.field} {
            ttk::style element create $element image [list $paper disabled $disabled focus $focus] -border 1
        }
        foreach style {TButton TMenubutton Toolbutton TEntry TCombobox TSpinbox Treeview.Heading} {
            ttk::style configure $style -padding {5 3} -relief flat -shiftrelief 0 -arrowcolor $colors(-fg)
        }
        ttk::style layout TButton {
            Button.border -sticky nswe -children {
                Button.focus -sticky nswe -children {
                    Button.padding -sticky nswe -children {Button.label -sticky nswe}
                }
            }
        }
        ttk::style configure TButton -anchor center
        ttk::style configure Toolbutton -padding 2 -borderwidth 0
        ttk::style map Toolbutton -background [list pressed $colors(-selectbg) selected $colors(-selectbg) \
                active $colors(-active)] -relief {{} flat}
        ttk::style configure TNotebook.Tab -padding {6 3} -expand 0
        ttk::style map TNotebook.Tab -expand {{} 0}
        ttk::style configure Treeview -background $colors(-window) -fieldbackground $colors(-window)
        ttk::style map Treeview -background [list selected $colors(-selectbg)] \
                -foreground [list selected $colors(-selectfg)]
        ttk::style configure Treeview.Heading -font TkHeadingFont -padding {4 1}
        ttk::style configure Treeview -indent [expr {max(14, [winfo pixels . 10p])}]
        ttk::style configure TMenubar -xpadding 4p -ypadding 1p
        ttk::style configure TPopupMenu -xpadding 4p -ypadding 1p -secondaryforeground $colors(-secondary)
        ttk::style configure TSeparator -background $colors(-edge)
        ttk::style configure StatusDivider.TFrame -background $colors(-edge)
        ttk::style configure TLabelframe -relief solid
        controls $theme
        set size [expr {max(13, [winfo pixels . 10p]) | 1}]
        foreach type {Checkbutton Radiobutton} {
            ttk::style configure T$type -padding 2
            set images [list [indicator $type off $colors(-fg) $size $colors(-window)]]
            foreach {states mark ink} {
                {disabled selected} on -disabledfg
                {disabled alternate} mixed -disabledfg
                disabled off -disabledfg
                selected on -fg
                alternate mixed -fg
            } {
                lappend images $states [indicator $type $mark $colors($ink) $size $colors(-window)]
            }
            ttk::style element create $type.indicator image $images -width [expr {$size+4}] -sticky w
        }

        bars $theme
    }

    foreach theme {plan9 plan9-dark} {
        ttk::style theme create $theme -parent default -settings [list [namespace current]::settings $theme]
    }
}
