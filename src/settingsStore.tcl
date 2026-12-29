# Global preferences are data outside the package, including when running from a mounted ZIP.
oo::class create ::spicetracesurfer::gui::SettingsStore {
    classmethod _ruffClassHook {} {
        # Supply the class overview for Ruff.
        #
        # Returns: Class documentation dictionary.
        return {
            preamble {
                Resolve the user preferences file from platform settings or a session override. The class
                reads and writes preference dictionaries as data. The session validates their values and
                decides when to save them, including when running from a standalone executable.
            }
        }
    }
    self method directory {os environment home} {
        # Resolve a per-user directory without touching the filesystem.
        #  os - Tcl platform OS name.
        #  environment - Environment dictionary.
        #  home - User home directory.
        switch -glob -- $os {
            Windows* {
                set root [dict getdef $environment APPDATA {}]
                if {[file pathtype $root] ne {absolute}} {
                    set root [file join $home AppData Roaming]
                }
                return [file join $root SpiceTraceSurfer]
            }
            Darwin {
                return [file join $home Library {Application Support} SpiceTraceSurfer]
            }
            default {
                set root [dict getdef $environment XDG_CONFIG_HOME {}]
                if {[file pathtype $root] ne {absolute}} {
                    set root [file join $home .config]
                }
                return [file join $root spicetracesurfer]
            }
        }
    }
    self method path {options} {
        # Resolve the default file once, before console commands can change the working directory.
        #  options - Parsed session startup options.
        if {[dict exists $options noconfig]} {
            if {[dict exists $options configdir]} {
                return -code error {Choose either -configdir or -noconfig}
            }
            return
        }
        if {[dict exists $options configdir]} {
            set dir [dict get $options configdir]
            if {$dir eq {}} {
                return -code error {Expected a non-empty configuration directory}
            }
        } else {
            set dir [my directory $::tcl_platform(os) [array get ::env] [file home]]
        }
        return [file normalize [file join $dir preferences.dict]]
    }
    self method read {path} {
        # Read a UTF-8 Tcl dictionary. Never evaluate file contents.
        #  path - Preferences file.
        set channel [open $path r]
        try {
            chan configure $channel -encoding utf-8 -translation auto
            set data [read $channel]
        } finally {
            close $channel
        }
        if {([dict getdef $data version {}] ne {1}) || ![dict exists $data preferences]} {
            return -code error "Invalid or unsupported preferences file '$path'"
        }
        set values [dict get $data preferences]
        dict size $values
        return $values
    }
    self method write {path values} {
        # Close a private temporary file before replacing the destination in the same directory.
        #  path - Preferences file.
        #  values - Committed deviations from factory defaults.
        set dir [file dirname $path]
        file mkdir $dir
        if {[file isdirectory $path]} {
            return -code error "Expected a preferences file, got directory '$path'"
        }
        set channel [file tempfile temporary [file join $dir .preferences.tmp]]
        try {
            try {
                chan configure $channel -encoding utf-8 -translation lf
                puts $channel [dict create version 1 preferences $values]
            } finally {
                close $channel
            }
            file rename -force -- $temporary $path
        } finally {
            if {[file exists $temporary]} {
                file delete -- $temporary
            }
        }
        return $path
    }
}
