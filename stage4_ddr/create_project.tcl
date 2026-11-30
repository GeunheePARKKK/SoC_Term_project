# Recreate the stage4_ddr Vivado project (stage 3 + DDR3): vivado/stage4ddr.xpr
#   C:\Xilinx\Vivado\2019.1\bin\vivado.bat -mode batch -source create_project.tcl
# (run package_ip.tcl first if ip_repo/capture_1.0/component.xml is missing)
set here [file normalize [file dirname [info script]]]
set src  $here/src
create_project stage4ddr $here/vivado -part xc7z020clg484-1 -force
set_property ip_repo_paths [list $here/ip_repo] [current_project]
update_ip_catalog

add_files [list \
    $src/term_top.vhd $src/camera_top.vhd \
    $src/camera_i2c.vhd $src/camera_i2c_command.vhd $src/camera_i2c_rom.vhd \
    $src/camera_to_RAM.vhd $src/RAM_to_TFTLCD.vhd $src/clk_generator.vhd ]
add_files $src/ip/RAM_camera/RAM_camera.xci
add_files -fileset constrs_1 $src/top.xdc

source $src/system_bd.tcl
# print the DDR settings Vivado actually applied (compare with lecture PDF p.174)
foreach k {PCW_EN_DDR PCW_UIPARAM_DDR_MEMORY_TYPE PCW_UIPARAM_DDR_PARTNO PCW_UIPARAM_DDR_BUS_WIDTH
           PCW_UIPARAM_DDR_FREQ_MHZ PCW_UIPARAM_DDR_USE_INTERNAL_VREF
           PCW_UIPARAM_DDR_TRAIN_WRITE_LEVEL PCW_UIPARAM_DDR_TRAIN_READ_GATE PCW_UIPARAM_DDR_TRAIN_DATA_EYE
           PCW_UIPARAM_DDR_DQS_TO_CLK_DELAY_0 PCW_UIPARAM_DDR_DQS_TO_CLK_DELAY_1
           PCW_UIPARAM_DDR_DQS_TO_CLK_DELAY_2 PCW_UIPARAM_DDR_DQS_TO_CLK_DELAY_3
           PCW_UIPARAM_DDR_BOARD_DELAY0 PCW_UIPARAM_DDR_BOARD_DELAY1
           PCW_UIPARAM_DDR_BOARD_DELAY2 PCW_UIPARAM_DDR_BOARD_DELAY3} {
    puts "DDRCFG $k = [get_property CONFIG.$k [get_bd_cells processing_system7_0]]"
}
regenerate_bd_layout
validate_bd_design
save_bd_design
generate_target all [get_files system.bd]
make_wrapper -files [get_files system.bd] -top
add_files -norecurse $here/vivado/stage4ddr.srcs/sources_1/bd/system/hdl/system_wrapper.v

set_property top term_top [current_fileset]
update_compile_order -fileset sources_1
puts "PROJECT CREATED: $here/vivado/stage4ddr.xpr"
