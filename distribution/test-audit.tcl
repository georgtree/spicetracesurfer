# Run both formats on either build host, without executing any target code.
source [file join [file dirname [info script]] audit.tcl]

proc expect {actual expected} {
    if {$actual ne $expected} {
        return -code error "[info level 0]: expected <$expected>, got <$actual>"
    }
}

set pe "\tDLL Name: USER32.dll\r\n DLL Name: kernel32.DLL\n DLL Name: user32.dll\n"
expect [::audit::imports windows $pe] {kernel32.dll user32.dll}
expect [::audit::imports windows " DLL Name: Library Name.dll\r\n"] {{library name.dll}}
set elf {
  0x0000000000000001 (NEEDED)             Shared library: [libX11.so.6]
  0x000000000000001d (RUNPATH)            Library runpath: [/lib]
  0x0000000000000001 (NEEDED)             Shared library: [libc.so.6]
}
expect [::audit::imports unix $elf] {libX11.so.6 libc.so.6}
foreach platform {unix windows} {
    expect [catch {::audit::imports $platform {no matches}}] 1
}
foreach {platform status names} {
    windows system {KERNEL32.dll api-ms-win-crt-runtime-l1-1-0.dll ucrtbase.dll}
    windows forbidden {libcairo-2.dll libpixman-1-0.dll libwinpthread-1.dll libgcc_s_seh-1.dll
        libstdc++-6.dll tcl91.dll tcl9tk91.dll msys-2.0.dll {C:\bin\LIBCAIRO-2.DLL}}
    windows review {zlib1.dll}
    unix system {ld-linux-x86-64.so.2 libc.so.6 libX11.so.6 libfontconfig.so.1 libpthread.so.0
        libharfbuzz.so.0 libatk-1.0.so.0 libglib-2.0.so.0}
    unix forbidden {libcairo.so.2 libpixman-1.so.0 libtcl9.1.so libtcl9tk9.1.so /opt/lib/libcairo.so}
    unix review {libcustom.so.1 ld-linux-custom.so.2}
} {
    foreach name $names {
        expect [::audit::policy $platform $name] $status
    }
}

# Substitute only the tool invocation to test strict mode and error reporting.
proc ::audit::exec {args} {
    return " DLL Name: DWMAPI.dll\n DLL Name: Netapi32.dll\n DLL Name: oleacc.dll"
}
expect [::audit::inspect windows unused executable 1] {}

proc ::audit::exec {args} {
    return " DLL Name: libcustom.dll\n DLL Name: libwinpthread-1.dll"
}
expect [::audit::inspect windows unused sample 0] {{sample: forbidden import libwinpthread-1.dll}}
expect [::audit::inspect windows unused sample 1]\
        {{sample: review import libcustom.dll} {sample: forbidden import libwinpthread-1.dll}}
proc ::audit::exec {args} {
    return -code error {tool unavailable}
}
expect [catch {::audit::inspect unix unused sample 0} message] 1
expect [string match {Cannot inspect sample with *: tool unavailable} $message] 1
rename ::audit::exec {}
puts {Dependency audit tests passed}
