# Build the stage 5 ARM app (scanner_app: CNN -> Text LCD) against bitstream/term_top.hdf (DDR3 on)
#   C:\Xilinx\SDK\2019.1\bin\xsct.bat build_sw.tcl                          (CNN = 128x128 3-class model, stage4_cnn/train_128/out/128_five_conv)
#   C:\Xilinx\SDK\2019.1\bin\xsct.bat build_sw.tcl ../stage4_cnn            (CNN = our 3-class model)
# Sources: sdk_src/main.c + <model>/sdk/cnn.c, cnn.h + cnn_weights.h (<model>/sdk/ or <model>/out/)
# Output : bitstream/scanner_app.elf (linked into DDR), bitstream/ps7_init.tcl
set here  [file normalize [file dirname [info script]]]
set ws    $here/vivado/sw
set stage $here/vivado/src_stage
set model [file normalize [expr {$argc > 0 ? [file join $here [lindex $argv 0]] : "$here/../stage4_cnn/train_128/out/128_five_conv"}]]
set wh $model/sdk/cnn_weights.h
if {![file exists $wh]} { set wh $model/out/cnn_weights.h }
puts "MODEL: $model  (weights: $wh)"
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
puts "SW BUILD DONE: $here/bitstream/scanner_app.elf"
