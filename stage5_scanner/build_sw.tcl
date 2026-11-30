# Build the stage 5 ARM app (scanner_app: CNN -> Text LCD) against bitstream/term_top.hdf (DDR3 on)
#   C:\Xilinx\SDK\2019.1\bin\xsct.bat build_sw.tcl                 (CNN = FINAL board model, stage4_cnn/train_128/final)
#   C:\Xilinx\SDK\2019.1\bin\xsct.bat build_sw.tcl <model folder>  (any folder with sdk/cnn.c, cnn.h, cnn_weights.h)
# The final model is made with:  py -3 stage4_cnn\train_128\train_128.py --final ...
# If it does not exist the build STOPS (so an old model is never built by accident).
# Sources: sdk_src/main.c + <model>/sdk/cnn.c, cnn.h + cnn_weights.h (<model>/sdk/ or <model>/out/)
# Output : bitstream/scanner_app.elf (linked into DDR), bitstream/ps7_init.tcl, bitstream/MODEL_INFO.txt
set here  [file normalize [file dirname [info script]]]
set ws    $here/vivado/sw
set stage $here/vivado/src_stage
set model [file normalize [expr {$argc > 0 ? [file join $here [lindex $argv 0]] : "$here/../stage4_cnn/train_128/final"}]]
set wh $model/sdk/cnn_weights.h
if {![file exists $wh]} { set wh $model/out/cnn_weights.h }
if {![file exists $wh] || ![file exists $model/sdk/cnn.c]} {
    puts "ERROR: no board model in $model"
    puts "       make it first:  py -3 stage4_cnn\\train_128\\train_128.py --final --folders phone scissors wallet empty --geo --bright 0.3 --epochs 40"
    exit 1
}
puts "MODEL: $model  (weights: $wh)"
if {[file exists $model/MODEL_INFO.txt]} {
    set fh [open $model/MODEL_INFO.txt r]; set info [read $fh]; close $fh
    puts "------------------------------------------------------------"
    puts -nonewline $info
    puts "------------------------------------------------------------"
} else {
    puts "NOTE: $model has no MODEL_INFO.txt (not made with --final)"
}
file delete -force $ws $stage
file mkdir $ws $stage
foreach f [list $here/sdk_src/main.c $model/sdk/cnn.c $model/sdk/cnn.h $wh] {
    file copy -force $f $stage/
}
setws $ws
createhw  -name hw_platform -hwspec $here/bitstream/term_top.hdf
createapp -name scanner_app -hwproject hw_platform -proc ps7_cortexa9_0 -os standalone -lang C -app {Empty Application}
importsources -name scanner_app -path $stage
configapp -app scanner_app -set compiler-optimization {Optimize more (-O2)}
projects -build
file copy -force $ws/scanner_app/Debug/scanner_app.elf $here/bitstream/scanner_app.elf
file copy -force $ws/hw_platform/ps7_init.tcl          $here/bitstream/ps7_init.tcl
# record which model is inside scanner_app.elf
set fh [open $here/bitstream/MODEL_INFO.txt w]
puts $fh "scanner_app.elf built [clock format [clock seconds] -format {%Y-%m-%d %H:%M}] from $model"
if {[info exists info]} { puts -nonewline $fh $info }
close $fh
puts "SW BUILD DONE: $here/bitstream/scanner_app.elf"
