# Build the stage4_ddr ARM apps against bitstream/term_top.hdf (DDR3 enabled)
#   C:\Xilinx\SDK\2019.1\bin\xsct.bat build_sw.tcl                 (CNN = our 3-class model)
#   C:\Xilinx\SDK\2019.1\bin\xsct.bat build_sw.tcl ../stage4_cnn/teammate_v2
# Output:
#   bitstream/ddr_test.elf  : DDR3 test, linked into OCM (tests the whole 1 GB)
#   bitstream/cnn_ddr.elf   : stage 4 CNN app (stage4_cnn/board/sdk_src/main.c), linked into DDR
#   bitstream/ps7_init.tcl  : PS init including the DDR3 controller
set here  [file normalize [file dirname [info script]]]
set ws    $here/vivado/sw
set stage $here/vivado/src_stage
set model [file normalize [expr {$argc > 0 ? [file join $here [lindex $argv 0]] : "$here/../stage4_cnn"}]]
set wh $model/sdk/cnn_weights.h
if {![file exists $wh]} { set wh $model/out/cnn_weights.h }
puts "MODEL: $model  (weights: $wh)"

file delete -force $ws $stage
file mkdir $ws $stage
foreach f [list $here/../stage4_cnn/board/sdk_src/main.c $model/sdk/cnn.c $model/sdk/cnn.h $wh] {
    file copy -force $f $stage/
}
setws $ws
createhw -name hw_platform -hwspec $here/bitstream/term_top.hdf

# ---- DDR test: move every section from DDR to OCM (ps7_ram_0) so a bad DDR cannot crash the tester
createapp -name ddr_test -hwproject hw_platform -proc ps7_cortexa9_0 -os standalone -lang C -app {Empty Application}
importsources -name ddr_test -path $here/sdk_src_ddrtest
set ld $ws/ddr_test/src/lscript.ld
set fh [open $ld r]; set txt [read $fh]; close $fh
set txt [string map {"> ps7_ddr_0" "> ps7_ram_0"} $txt]
set fh [open $ld w]; puts -nonewline $fh $txt; close $fh
configapp -app ddr_test -set compiler-optimization {Optimize more (-O2)}

# ---- CNN app: default linker script = DDR
createapp -name cnn_ddr -hwproject hw_platform -proc ps7_cortexa9_0 -os standalone -lang C -app {Empty Application}
importsources -name cnn_ddr -path $stage
configapp -app cnn_ddr -set compiler-optimization {Optimize more (-O2)}

projects -build
file copy -force $ws/ddr_test/Debug/ddr_test.elf $here/bitstream/ddr_test.elf
file copy -force $ws/cnn_ddr/Debug/cnn_ddr.elf   $here/bitstream/cnn_ddr.elf
file copy -force $ws/hw_platform/ps7_init.tcl    $here/bitstream/ps7_init.tcl
puts "SW BUILD DONE"
