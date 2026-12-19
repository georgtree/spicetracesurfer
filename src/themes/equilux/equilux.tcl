# Copyright (C) 2018 RedFantom
# Derived from https://github.com/ddnexus/equilux-theme (GNU GPLv2)
# Based on /ttkthemes/ttkthemes/themes/arc/arc.tcl (GNU GPLv3)
# Available under the GNU GPLv3, or at your option any later version

# Theme Equilux
namespace eval ::ttk::theme::equilux {
    
    # Widget colors
    variable colors
    array set colors {
        -fg             "#d4d4d4"
        -bg             "#464646"
        -disabledbg     "#2e2e2e"
        -disabledfg     "#929292"
        -selectbg       "#356893"
        -selectfg       "#ffffff"
        -window         "#373737"
        -focuscolor     "#63a4e8"
        -checklight     "#e6e6e6"
    }
    
    # Function to load images from subdirectory
    variable directory
    # Subdirectory /equilux
    set directory [file join [file dirname [info script]] equilux]
    variable images
    # Load the images
    foreach file [glob -directory $directory *.png] {
        set img [file tail [file rootname $file]]
        set images($img) [image create photo -file $file -format png]
    }

    # Match Arc's element sizes without changing the application font or padding.
    # Trim transparent margins from the arrows and scale handles.
    foreach suffix {{} -prelight -insens} {
        set images(arrow-down-small$suffix) [image create photo]
        $images(arrow-down-small$suffix) copy $images(arrow-down$suffix) -from 3 5 13 11
        $images(arrow-up-small$suffix) copy $images(arrow-up-small$suffix) -from 0 1 10 7 -shrink
    }
    foreach name {slider slider-insensitive slider-prelight} {
        $images($name) copy $images($name) -from 4 4 20 20 -shrink
    }

    # The 24px PNG indicators would clip at Arc's 16px size.
    foreach {name shape} {
        checkbox-unchecked {<rect x="2" y="2" width="12" height="12" rx="1" fill="none"
                                  stroke="#bebebe" stroke-width="2"/>}
        checkbox-checked   {<path fill="#bebebe" fill-rule="evenodd"
                                  d="M1 1H15V15H1Z M3 8L5 6L7 8L11 4L13 6L7 12Z"/>}
        radio-unchecked    {<circle cx="8" cy="8" r="7" fill="none" stroke="#bebebe"/>}
        radio-checked      {<circle cx="8" cy="8" r="7" fill="none" stroke="#bebebe"/>
                            <circle cx="8" cy="8" r="4" fill="#bebebe"/>}
    } {
        foreach suffix {{} -insensitive} opacity {1 0.5} {
            set svg [format {
                <svg xmlns="http://www.w3.org/2000/svg" width="16" height="16">
                    <g opacity="%s">%s</g>
                </svg>
            } $opacity $shape]
            $images($name$suffix) configure -file {} -data $svg -format svg
        }
    }
    
    # Create a new ttk::style
    ttk::style theme create equilux -parent default -settings {
        # Configure basic style settings
        ttk::style configure . \
            -background $colors(-bg) \
            -foreground $colors(-fg) \
            -insertcolor $colors(-selectfg) \
            -troughcolor $colors(-bg) \
            -selectbackground $colors(-selectbg) \
            -selectforeground $colors(-selectfg) \
            -fieldbackground $colors(-window) \
            -font TkDefaultFont \
            -borderwidth 1 \
            -focuscolor $colors(-focuscolor)
        
        # Map disabled colors to disabledfg
        ttk::style map . -foreground [list disabled $colors(-disabledfg)]
        
        # WIDGET LAYOUTS
        
        ttk::style layout TButton {
            Button.button -children {
                Button.focus -children {
                    Button.padding -children {
                        Button.label -side left -expand true
                    }
                }
            }
        }

        ttk::style layout Toolbutton {
            Toolbutton.button -children {
                Toolbutton.focus -children {
                    Toolbutton.padding -children {
                        Toolbutton.label -side left -expand true
                    }
                }
            }
        }

        ttk::style layout Vertical.TScrollbar {
            Vertical.Scrollbar.trough -sticky ns -children {
                Vertical.Scrollbar.thumb -expand true
            }
        }

        ttk::style layout Horizontal.TScrollbar {
            Horizontal.Scrollbar.trough -sticky ew -children {
                Horizontal.Scrollbar.thumb -expand true
            }
        }

        ttk::style layout TMenubutton {
            Menubutton.button -children {
                Menubutton.focus -children {
                    Menubutton.padding -children {
                        Menubutton.indicator -side right
                        Menubutton.label -side right -expand true
                    }
                }
            }
        }

        ttk::style layout TCombobox {
            Combobox.field -sticky nswe -children {
                Combobox.downarrow -side right -sticky ns -children {
                    Combobox.arrow -side right
                }
                Combobox.padding -expand true -sticky nswe -children {
                    Combobox.textarea -sticky nswe
                }
            }
        }

        ttk::style layout TSpinbox {
            Spinbox.field -side top -sticky we -children {
                Spinbox.buttons -side right -children {
                    null -side right -sticky {} -children {
                        Spinbox.uparrow -side top -sticky nse -children {
                            Spinbox.symuparrow -side right -sticky e
                        }
                        Spinbox.downarrow -side bottom -sticky nse -children {
                            Spinbox.symdownarrow -side right -sticky e
                        }
                    }
                }
                Spinbox.padding -sticky nswe -children {
                    Spinbox.textarea -sticky nswe
                }
            }
        }

        # Style elements
        
        # Button
        ttk::style element create Button.button image [list $images(button) \
                pressed     $images(button-active) \
                active      $images(button-hover) \
                disabled    $images(button-insensitive) \
            ] -width 26 -height 24 -border 3 -padding {3 2} -sticky ewns

        # Toolbutton
        ttk::style element create Toolbutton.button image [list $images(button-empty) \
                selected            $images(button-active) \
                pressed             $images(button-active) \
                {active !disabled}  $images(button-hover) \
            ] -border 3 -padding {3 2} -sticky news
        # Checkbutton
        ttk::style element create Checkbutton.indicator image [list $images(checkbox-unchecked) \
                disabled            $images(checkbox-unchecked-insensitive) \
                {active selected}   $images(checkbox-checked) \
                {pressed selected}  $images(checkbox-checked) \
                active              $images(checkbox-unchecked) \
                selected            $images(checkbox-checked) \
                {disabled selected} $images(checkbox-checked-insensitive) \
            ] -width 22 -sticky w
        # Radiobutton
        ttk::style element create Radiobutton.indicator image [list $images(radio-unchecked) \
                disabled            $images(radio-unchecked-insensitive) \
                {active selected}   $images(radio-checked) \
                {pressed selected}  $images(radio-checked) \
                active              $images(radio-unchecked) \
                selected            $images(radio-checked) \
                {disabled selected} $images(radio-checked-insensitive) \
            ] -width 22 -sticky w

        ttk::style element create Horizontal.Scrollbar.trough image $images(trough-scrollbar-horiz) -width 15 -height 15
        ttk::style element create Horizontal.Scrollbar.thumb \
            image [list $images(slider-horiz) \
                        {pressed !disabled} $images(slider-horiz-active) \
                        {active !disabled}  $images(slider-horiz-prelight) \
                        disabled            $images(slider-horiz-insens) \
            ] -width 28 -height 13 -border {6 4} -sticky ew

        ttk::style element create Vertical.Scrollbar.trough image $images(trough-scrollbar-vert) -width 15 -height 15
        ttk::style element create Vertical.Scrollbar.thumb \
            image [list $images(slider-vert) \
                        {pressed !disabled} $images(slider-vert-active) \
                        {active !disabled}  $images(slider-vert-prelight) \
                        disabled            $images(slider-vert-insens) \
            ] -width 13 -height 28 -border {4 6} -sticky ns

        ttk::style element create Horizontal.Scale.trough \
            image [list $images(trough-horizontal-active) disabled $images(trough-horizontal)] \
            -width 34 -height 15 -border {8 5 8 5} -padding 0
        ttk::style element create Horizontal.Scale.slider \
            image [list $images(slider) disabled $images(slider-insensitive) active $images(slider-prelight)] \
            -width 15 -height 15 -sticky {}

        ttk::style element create Vertical.Scale.trough \
            image [list $images(trough-vertical-active) disabled $images(trough-vertical)] \
            -width 15 -height 34 -border {5 8 5 8} -padding 0
        ttk::style element create Vertical.Scale.slider \
            image [list $images(slider) disabled $images(slider-insensitive) active $images(slider-prelight)] \
            -width 15 -height 15 -sticky {}

        ttk::style element create Entry.field \
            image [list $images(entry-border-bg) \
                        focus $images(entry-active) \
                        disabled $images(entry-border-disabled)] \
            -width 26 -height 24 -border 4 -padding {6 4} -sticky news

        ttk::style element create Labelframe.border image $images(labelframe) \
            -width 15 -height 19 -border 4 -padding 4 -sticky news

        ttk::style element create Menubutton.button \
            image [list $images(button) \
                        pressed  $images(button-active) \
                        active   $images(button-hover) \
                        disabled $images(button-insensitive) \
            ] -width 26 -height 24 -sticky news -border 3 -padding {3 2}
        ttk::style element create Menubutton.indicator \
            image [list $images(arrow-down-small) \
                        active   $images(arrow-down-small-prelight) \
                        pressed  $images(arrow-down-small-prelight) \
                        disabled $images(arrow-down-small-insens) \
            ] -sticky e -width 20

        ttk::style element create Combobox.field \
            image [list $images(combo-entry) \
                {readonly disabled}  $images(button-insensitive) \
                {readonly pressed}   $images(button-active) \
                {readonly hover}     $images(button-hover) \
                readonly             $images(button) \
                {disabled} $images(combo-entry-insensitive) \
                {hover}    $images(combo-entry) \
            ] -width 21 -height 24 -border 4 -padding {6 0 0 0}
        ttk::style element create Combobox.downarrow \
            image [list $images(combo-entry-button) \
                        pressed   $images(combo-entry-button-active) \
                        active    $images(combo-entry-button-hover) \
                        disabled  $images(combo-entry-button-insensitive) \
          ] -width 21 -height 24 -border 4 -padding {0 10 6 10}
        ttk::style element create Combobox.arrow \
            image [list $images(arrow-down-small) \
                        active    $images(arrow-down-small-prelight) \
                        pressed   $images(arrow-down-small-prelight) \
                        disabled  $images(arrow-down-small-insens) \
          ]  -sticky e -width 15

        ttk::style element create Spinbox.field \
            image [list $images(combo-entry) focus $images(combo-entry-active)] \
            -width 21 -height 24 -border 4 -padding {6 0 0 0} -sticky news
        ttk::style element create Spinbox.uparrow \
            image [list $images(up-background) \
                        pressed   $images(up-background-active) \
                        active    $images(up-background-hover) \
                        disabled  $images(up-background-disable) \
            ] -width 20 -border {0 2 3 0} -padding {0 5 6 2}
        ttk::style element create Spinbox.symuparrow \
            image [list $images(arrow-up-small) \
                        active    $images(arrow-up-small-prelight) \
                        pressed   $images(arrow-up-small-prelight) \
                        disabled  $images(arrow-up-small-insens) \
            ]
        ttk::style element create Spinbox.downarrow \
            image [list $images(down-background) \
                        pressed   $images(down-background-active) \
                        active    $images(down-background-hover) \
                        disabled  $images(down-background-disable) \
            ] -width 20 -border {0 0 3 2} -padding {0 2 6 5}
        ttk::style element create Spinbox.symdownarrow \
                image [list $images(arrow-down-small) \
                               active    $images(arrow-down-small-prelight) \
                               pressed   $images(arrow-down-small-prelight) \
                               disabled  $images(arrow-down-small-insens) \
                              ]

        ttk::style element create Notebook.client \
            image $images(notebook) -width 30 -height 30 -border 1
        ttk::style element create Notebook.tab \
            image [list $images(tab-top) \
                        selected    $images(tab-top-active) \
                        active      $images(tab-top-hover) \
            ] -width 12 -height 22 -padding {0 2 0 0} -border 3

        ttk::style element create Horizontal.Progressbar.trough \
            image $images(progressbar-horiz-bg) -width 32 -height 10 -border {2 2 2 2} -padding 1
        ttk::style element create Horizontal.Progressbar.pbar \
            image $images(progressbar-horiz) -width 30 -height 8 -border {4 0 4 0}

        ttk::style element create Vertical.Progressbar.trough \
            image $images(progressbar-vert-bg) -width 10 -height 32 -border {2 2 2 2} -padding 1
        ttk::style element create Vertical.Progressbar.pbar \
            image $images(progressbar-vert) -width 8 -height 30 -border {0 4 0 4}

        $images(treeview) configure -width 3 -height 3
        $images(treeview) put #292929 -to 0 0 3 3
        $images(treeview) put $colors(-window) -to 1 1 2 2
        ttk::style element create Treeview.field \
            image $images(treeview) -width 30 -height 30 -border 1
        ttk::style element create Treeheading.cell \
            image [list $images(tree-heading) pressed $images(tree-heading-active)] \
            -border 1 -padding 4 -sticky ewns

        # Treeview expand/collapse indicators
        foreach name {plus minus} path {{M4 2 L7.5 5.5 L4 9} {M2 4 L5.5 7.5 L9 4}} {
            set svg [format {
                <svg xmlns="http://www.w3.org/2000/svg"
                     width="11" height="11" viewBox="0 0 11 11">
                    <path d="%s" fill="none" stroke="%s" stroke-width="1.4"
                          stroke-linecap="round" stroke-linejoin="round"/>
                </svg>
            } $path $colors(-fg)]
            $images($name) configure -file {} -data $svg -format svg
        }
        ttk::style element create Treeitem.indicator \
                image [list $images(plus) leaf $images(empty) open $images(minus)] \
                -width 15 -sticky w

        # Settings
        ttk::style configure TButton -padding {8 4 8 4} -width -10 -anchor center
        ttk::style configure TMenubutton -padding {8 4 4 4}
        ttk::style configure Toolbutton -anchor center
        ttk::style configure TCheckbutton -padding 3
        # Radiobutton and Checkbutton hover highlighting: disabled by default
        # ttk::style map TRadiobutton -background [list active $colors(-checklight)]
        # ttk::style map TCheckbutton -background [list active $colors(-checklight)]
        ttk::style configure TRadiobutton -padding 3
        ttk::style configure TNotebook -tabmargins {0 2 0 0}
        ttk::style configure TNotebook.Tab -padding {6 2 6 2} -expand {0 0 2}
        ttk::style map TNotebook.Tab -expand [list selected {1 2 4 2}]
        ttk::style configure TSeparator -background $colors(-bg)

        # Treeview
        ttk::style configure Treeview -background $colors(-window)
        ttk::style configure Treeview.Item -padding {2 0 0 0}
        ttk::style map Treeview \
            -background [list selected $colors(-selectbg)] \
            -foreground [list selected $colors(-selectfg)]
    }
}

variable version 1.1
package provide ttk::theme::equilux $version

