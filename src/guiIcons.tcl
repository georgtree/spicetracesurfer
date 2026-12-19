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
        const Templates [dict create collapseAll [format $panes {}] expandAll [format $panes {M9.5 7.5V11.5}]]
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
