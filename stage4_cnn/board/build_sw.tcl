# Build the stage 4 ARM app (CNN inference) against the STAGE 3 hardware (no new bitstream needed)
#   C:\Xilinx\SDK\2019.1\bin\xsct.bat build_sw.tcl                 (our 3-class model: stage4_cnn/sdk + stage4_cnn/out)
#   C:\Xilinx\SDK\2019.1\bin\xsct.bat build_sw.tcl ../teammate_v2   (another model folder)
# Sources: board/sdk_src/main.c + <model>/sdk/cnn.c, cnn.h + cnn_weights.h (<model>/sdk/ or <model>/out/)
# Output : board/bitstream/cnn_app.elf, board/bitstream/ps7_init.tcl
set here  [file normalize [file dirname [info script]]]
set hwdir [file normalize $here/../../stage3_capture/bitstream]
set ws    $here/vivado/sw
set stage $here/vivado/src_stage
file delete -force $ws $stage
file mkdir $ws $stage $here/bitstream
set model [file normalize [expr {$argc > 0 ? [file join $here [lindex $argv 0]] : "$here/.."}]]
set wh $model/sdk/cnn_weights.h
if {![file exists $wh]} { set wh $model/out/cnn_weights.h }
puts "MODEL: $model  (weights: $wh)"
foreach f [list $here/sdk_src/main.c $model/sdk/cnn.c $model/sdk/cnn.h $wh] {
    file copy -force $f $stage/
}
setws $ws
createhw  -name hw_platform -hwspec $hwdir/term_top.hdf
createapp -name cnn_app -hwproject hw_platform -proc ps7_cortexa9_0 -os standalone -lang C -app {Empty Application}
importsources -name cnn_app -path $stage
configapp -app cnn_app -set compiler-optimization {Optimize more (-O2)}
projects -build
file copy -force $ws/cnn_app/Debug/cnn_app.elf $here/bitstream/cnn_app.elf
file copy -force $ws/hw_platform/ps7_init.tcl  $here/bitstream/ps7_init.tcl
puts "SW BUILD DONE: $here/bitstream/cnn_app.elf"
