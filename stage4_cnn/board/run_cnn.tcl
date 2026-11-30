# Program PL with the stage 3 bitstream (only if not configured yet), init PS, run cnn_app.elf on ARM core 0
#   C:\Xilinx\SDK\2019.1\bin\xsct.bat run_cnn.tcl
# Then on the PC:  py -3 tools\cnn_board.py --port COM23 live     (or: test)
set here  [file normalize [file dirname [info script]]]
set hwdir [file normalize $here/../../stage3_capture/bitstream]
connect
puts [jtag targets]
targets -set -nocase -filter {name =~ "xc7z020*"}
if {![string match "*is configured*" [fpga -state]]} {
    fpga -f $hwdir/term_top.bit
}
puts "FPGA: [fpga -state]"
source $here/bitstream/ps7_init.tcl
targets -set -nocase -filter {name =~ "APU*"}
stop
ps7_init
ps7_post_config
targets -set -nocase -filter {name =~ "ARM*#0"}
rst -processor
dow $here/bitstream/cnn_app.elf
con
puts "cnn_app running - UART 460800: py -3 tools/cnn_board.py --port COMxx live"
