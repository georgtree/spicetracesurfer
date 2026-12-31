namespace eval ::spicetracesurfer::gui {}

oo::abstract create ::spicetracesurfer::gui::Icons {
    classmethod _ruffClassHook {} {
        # Describe shared icon ownership for Ruff.
        #
        # Returns: Class documentation dictionary.
        return {
            preamble {
                Shared SVG templates and Plan 9 pixel artwork for application widgets. Each caller owns its Tk photo and can
                recolour it on `<<ThemeChanged>>` without affecting other users of the same template.
                Loading this file does not require Tk or create any images.
            }
        }
    }
    initialize {
        variable Templates
        set panes {
            <svg xmlns="http://www.w3.org/2000/svg" width="16" height="16" viewBox="0 0 16 16">
                <path d="M2 10V2H10 M5 5H14V14H5Z M7.5 9.5H11.5 %s" fill="none"
                      stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"/>
            </svg>
        }
        set tool {
            <svg xmlns="http://www.w3.org/2000/svg" width="20" height="20" viewBox="0 0 24 24">
                <g fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round">
                    %s
                </g>
            </svg>
        }
        const Templates [dict create collapseAll [format $panes {}] expandAll [format $panes {M9.5 7.5V11.5}]\
                reset [format $tool {
                    <path d="M8 3H3V8 M16 3H21V8 M21 16V21H16 M8 21H3V16"/>
                    <path d="M3 13H7L10 7L14 17L17 11H21"/>
                }] previous [format $tool {
                    <circle cx="10" cy="10" r="7.5"/>
                    <path d="M15.5 15.5L21 21 M13.5 10H6.5L9.5 7 M6.5 10L9.5 13"/>
                }] autoscaleX [format $tool {
                    <path d="M3 5V19 M21 5V19 M3 12H21 M7 8L3 12L7 16 M17 8L21 12L17 16"/>
                }] autoscaleY [format $tool {
                    <path d="M5 3H19 M5 21H19 M12 3V21 M8 7L12 3L16 7 M8 17L12 21L16 17"/>
                }] autoscale [format $tool {
                    <path d="M3 9V3H9 M15 3H21V9 M21 15V21H15 M9 21H3V15"/>
                    <path d="M3 3L10 10 M14 14L21 21 M3 21L10 14 M14 10L21 3"/>
                }] cursorVisibility [format $tool {
                    <path d="M2 12Q12 -2 22 12Q12 26 2 12Z"/>
                    <circle cx="12" cy="12" r="3"/>
                }] hideCursors [format $tool {
                    <path d="M3 3L21 21 M6 8Q4 9 2 12Q9 22 16 18 M9 5.5Q16 3 22 12L19 15.5"/>
                    <path d="M9 10A3 3 0 0 0 14 15"/>
                }] cursorLock [format $tool {
                    <rect x="5" y="10" width="14" height="11" rx="2"/>
                    <path d="M8 10V7A4 4 0 0 1 16 7V10 M12 14V17"/>
                }] unlockCursors [format $tool {
                    <rect x="5" y="10" width="14" height="11" rx="2"/>
                    <path d="M8 10V7A4 4 0 0 1 16 7 M12 14V17"/>
                }] summonCursors [format $tool {
                    <path d="M10 3V21 M14 3V21 M1 12H7L4 9 M7 12L4 15 M23 12H17L20 9 M17 12L20 15"/>
                }] clickselect [format $tool {
                    <path d="M2 12H5L8 4L12 16 M15 9L17 5L20 12H22"/>
                    <path d="M13 12L21 16L18 17L20 21L18 22L16 18L13 20Z" fill="currentColor" stroke-width="1"/>
                }]]
    }
    classmethod render {photo name color} {
        # Update a caller-owned photo in place when the active theme changes.
        #  photo - Tk photo image to refresh.
        #  name - Toolbar or Data panel icon key.
        #  color - Normal or disabled foreground colour.
        if {[ttk::style theme use] ne {plan9}} {
            $photo configure -width 0 -height 0 -format svg -data [my svg $name $color]
            return
        }
        set size [expr {$name in {collapseAll expandAll} ? 16 : 20}]
        $photo configure -data {} -format {} -width $size -height $size
        $photo blank
        set rows [dict get $::ttk::theme::plan9::tools $name]
        ::ttk::theme::plan9::stamp $photo $rows $color
    }

    classmethod layoutIcons {manager} {
        # Only replace built-in icons. Leave application overrides alone on entry and exit.
        #  manager - Splitlayout widget to update.
        my variable PixelButtons
        set plan9 [expr {[ttk::style theme use] eq {plan9}}]
        if {![info exists PixelButtons]} {
            if {!$plan9} {return}
            set PixelButtons {}
            dict for {name rows} $::ttk::theme::plan9::buttons {
                if {$name eq {add}} {
                    set photo [image create photo -width 15 -height 7]
                } else {
                    set photo [image create photo -width 12 -height 12]
                }
                ::ttk::theme::plan9::stamp $photo $rows black
                dict set PixelButtons $name $photo
                if {$name eq {delete}} {
                    set dim [image create photo -width 12 -height 12]
                    ::ttk::theme::plan9::stamp $dim $rows [ttk::style lookup TLabel -foreground disabled]
                    dict set PixelButtons tabclosedisabled $dim
                }
            }
            dict set PixelButtons tabadd [dict get $PixelButtons add]
            dict set PixelButtons tabclose [dict get $PixelButtons delete]
            foreach direction {left right up down} {
                dict set PixelButtons tabscroll$direction [::ttk::theme::plan9::arrow $direction black 12 12]
            }
        }
        set current [$manager configure -buttonimages]
        set changes {}
        dict for {name photo} $PixelButtons {
            set installed [dict get $current $name]
            if {$plan9 && $installed eq {}} {
                dict set changes $name $photo
            } elseif {!$plan9 && $installed eq $photo} {
                dict set changes $name {}
            }
        }
        if {[dict size $changes]} {
            $manager configure -buttonimages $changes
        }
    }
    classmethod svg {name color} {
        # Resolve a named icon using a Tk colour, including system colour names.
        #  name - Icon key in the template dictionary.
        #  color - Foreground colour to substitute for currentColor.
        #
        # Returns: SVG data suitable for a Tk photo image.
        my variable Templates
        set template [dict get $Templates $name]
        set rgb [lmap component [winfo rgb . $color] {
            expr {$component / 257}
        }]
        return [string map [list currentColor [format "#%02x%02x%02x" {*}$rgb]] $template]
    }
}
