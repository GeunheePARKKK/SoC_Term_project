# objdet (TFT box) live test over JTAG - the scanner app keeps running, nothing is reprogrammed.
#   C:\Xilinx\SDK\2019.1\bin\xsct.bat od_test.tcl                (threshold 200, min blocks 10, 30 s)
#   C:\Xilinx\SDK\2019.1\bin\xsct.bat od_test.tcl 150 10 40      (threshold, min blocks, seconds)
# Prints one line every 0.5 s: time, object present, changed blocks, box (TFT pixels 0..479 x 0..271).
# The box is drawn on the TFT while an object is present.
set thresh  [expr {$argc > 0 ? [lindex $argv 0] : 200}]
set minblk  [expr {$argc > 1 ? [lindex $argv 1] : 10}]
set seconds [expr {$argc > 2 ? [lindex $argv 2] : 30}]

proc say {msg} { puts $msg; flush stdout }
proc rd {a} { return [lindex [mrd -force -value $a 1] 0] }

say ">>> connecting to the board..."
connect
targets -set -nocase -filter {name =~ "APU*"}
mwr -force 0x43C20008 $thresh
mwr -force 0x43C2000C $minblk
mwr -force 0x43C2001C 0x07E0
say ">>> threshold $thresh, min blocks $minblk, box color green"
say ">>> LEARNING the empty tray now - keep the tray EMPTY and do not move"
mwr -force 0x43C20000 0x7
after 1000
say ">>> START: measuring for $seconds s.  Put an object on at ~5 s, take it off at ~15 s."
set t0 [clock milliseconds]
set marks {5 "<<< put the object on now" 15 "<<< take the object off now"}
while {[set el [expr {([clock milliseconds] - $t0) / 1000.0}]] < $seconds} {
    set st [rd 0x43C20004]; set bx [rd 0x43C20010]; set by [rd 0x43C20014]; set c [rd 0x43C20018]
    set note ""
    foreach {sec text} $marks { if {$el >= $sec && $el < $sec + 0.5} { set note $text } }
    say [format "t=%4.1fs  object=%s  changed=%4d  box x %3d..%3d  y %3d..%3d  %s" $el \
        [expr {($st & 1) ? "YES" : "no "}] $c \
        [expr {$bx & 0xFFFF}] [expr {$bx >> 16}] [expr {$by & 0xFFFF}] [expr {$by >> 16}] $note]
    after 500
}
say ">>> DONE"
