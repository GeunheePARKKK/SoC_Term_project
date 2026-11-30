# Init PS (incl. DDR3 controller) and run one ARM app on core 0
#   C:\Xilinx\SDK\2019.1\bin\xsct.bat run_app.tcl ddr_test     (DDR3 test, result over UART 460800)
#   C:\Xilinx\SDK\2019.1\bin\xsct.bat run_app.tcl cnn_ddr      (CNN app running from DDR)
# The FPGA is programmed only if it is still empty (program once per power-on).
# The PL logic is the same as stage 3, so an already-loaded stage 3 bitstream also works:
# the DDR controller is in the PS and is set up by ps7_init below, not by the bitstream.
set here [file normalize [file dirname [info script]]]
set app  [expr {$argc > 0 ? [lindex $argv 0] : "ddr_test"}]
connect
puts [jtag targets]
targets -set -nocase -filter {name =~ "xc7z020*"}
if {![string match "*is configured*" [fpga -state]]} {
    fpga -f $here/bitstream/term_top.bit
}
puts "FPGA: [fpga -state]"
source $here/bitstream/ps7_init.tcl
targets -set -nocase -filter {name =~ "APU*"}
stop
ps7_init
ps7_post_config
targets -set -nocase -filter {name =~ "ARM*#0"}
rst -processor
dow $here/bitstream/$app.elf
con
puts "$app running - UART 460800"
