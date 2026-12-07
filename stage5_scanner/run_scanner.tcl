# Program PL (only if not configured yet), init PS, run scanner_app.elf on ARM core 0
#   C:\Xilinx\SDK\2019.1\bin\xsct.bat run_scanner.tcl
# Then on the PC (optional, from the repo root):  py -3 stage4_cnn\board\tools\cnn_board.py --port COMxx live --alarm
set here [file normalize [file dirname [info script]]]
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
dow $here/bitstream/scanner_app.elf
con
puts "scanner_app running - UART 460800: py -3 stage4_cnn/board/tools/cnn_board.py --port COMxx live --alarm"
