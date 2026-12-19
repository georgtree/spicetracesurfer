# Exercise the real presenter and its close callback without waiting for a human.
# On Windows the default -wait auto would block event generate until dismissal.
# Limit the override to this synchronous event, including any nested menu builders.
proc ::testPopup {widget event args} {
    rename ::ttkmenu::popup ::ttkmenu::testOriginalPopup
    try {
        proc ::ttkmenu::popup {args} {
            tailcall ::ttkmenu::testOriginalPopup {*}$args -wait false
        }
        event generate $widget $event {*}$args
        set menu [::ttkmenu::posted]
        if {$menu eq {}} {
            error "No popup posted by $event on $widget"
        }
        return $menu
    } finally {
        rename ::ttkmenu::popup {}
        rename ::ttkmenu::testOriginalPopup ::ttkmenu::popup
        ::ttkmenu::unpost
    }
}
