namespace eval ::spicetracesurfer::gui {}

oo::abstract create ::spicetracesurfer::gui::Icons {
    classmethod _ruffClassHook {} {
        # Describe shared icon ownership for Ruff.
        #
        # Returns: Class documentation dictionary.
        return {
            preamble {
                Shared SVG templates for application widgets. Each caller owns its Tk photo and can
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
                }] clickselect [format $tool {
                    <path d="M2 12H5L8 4L12 16 M15 9L17 5L20 12H22"/>
                    <path d="M13 12L21 16L18 17L20 21L18 22L16 18L13 20Z" fill="currentColor" stroke-width="1"/>
                }]]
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
