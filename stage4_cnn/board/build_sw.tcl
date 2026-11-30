# Build the stage 4 ARM app (CNN inference) against the STAGE 3 hardware (no new bitstream needed)
#   C:\Xilinx\SDK\2019.1\bin\xsct.bat build_sw.tcl
# Sources: board/sdk_src/main.c + ../sdk/cnn.c, cnn.h + ../out/cnn_weights.h  (copied into a staging folder)
# Output : board/bitstream/cnn_app.elf, board/bitstream/ps7_init.tcl
set here  [file normalize [file dirname [info script]]]
set hwdir [file normalize $here/../../stage3_capture/bitstream]
set ws    $here/vivado/sw
set stage $here/vivado/src_stage
file delete -force $ws $stage
file mkdir $ws $stage $here/bitstream
foreach f [list $here/sdk_src/main.c $here/../sdk/cnn.c $here/../sdk/cnn.h $here/../out/cnn_weights.h] {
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
