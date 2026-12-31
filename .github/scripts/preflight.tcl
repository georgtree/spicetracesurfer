# Fail early when a rolling dependency lacks the API used by the GUI tests.
try {
    package require spicetracesurfer
    set installed [file normalize ../installed/lib]
    if {[file dirname $::spicetracesurfer::packageDir] ne $installed} {
        error "Expected package under $installed, loaded $::spicetracesurfer::packageDir"
    }
    package require Tk
    wm withdraw .
    foreach package {logger Tktable tooltip splitlayout ttkmenu rbc::graphtoolbar} {
        puts "$package [package require $package]"
    }
    if {{postcontext} ni [info class methods ::rbc::graphtoolbar::graphtoolbar -all]} {
        error "RBC lacks postcontext. Refresh the rbc-tk9 static-cairo rolling release."
    }
    ::rbc::polar .trajectory
    .trajectory element create sample -data {0 0 1 1} -param {1 3} -paraminterpolation linear
    if {([catch {.trajectory element evaluate sample -param 2 -complexformat list} hit]) ||
            ([dict get $hit complex] ne {0.5 0.5})} {
        error {RBC lacks trajectory evaluation. Refresh the rbc-tk9 static-cairo rolling release.}
    }
    if {[catch {.trajectory element hits 0 0 -halo 6 -interpolate yes}]} {
        error {RBC lacks element hits. Refresh the rbc-tk9 static-cairo rolling release.}
    }
    destroy .trajectory
} on error {message options} {
    puts stderr [dict get $options -errorinfo]
    exit 1
}
exit 0
