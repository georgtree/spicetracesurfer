# Keep the default separate interpreters so Tk, TkCon and class definitions stay isolated.
# Run from the configured build directory:
#   make test
#   make test TESTFLAGS="-file dataModel.test"
#   make test TESTFLAGS="-file plotsPanel.test"
#   make test TESTFLAGS="-file sessionIntegration.test"
#   make test TESTFLAGS="-match evaluator-*"
#
# dataModel.test covers the display-independent data and evaluator classes.
# Each widget has its own test file. session.test isolates the startup bindings.
# sessionIntegration.test runs complete application workflows with a display.
package require tcltest
namespace import ::tcltest::*
package require spicetracesurfer
set currentDir [file normalize [file dirname [info script]]]
configure {*}$argv -testdir $currentDir
runAllTests
