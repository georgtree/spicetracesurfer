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
} on error {message options} {
    puts stderr [dict get $options -errorinfo]
    exit 1
}
exit 0
