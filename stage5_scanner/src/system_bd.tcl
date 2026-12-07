# Block design "system": Zynq PS + capture IP + objdet IP
#   PS        : UART1 (MIO 48..49, 1.8V), DDR3 1 GB ON (lecture PDF p.174 values, see stage4_cnn/ddr_check), M_AXI_GP0 on, FCLK_CLK0 100 MHz
#   textlcd_0 : AXI4-Lite @ 0x43C3_0000 (4 KB), 10/19 lab IP; lcdclk = 25 MHz board clock, resetn = PUSH_G0
#   capture_0 : AXI4-Lite @ 0x43C0_0000 (128 KB)
#   objdet_0  : AXI4-Lite @ 0x43C2_0000 (4 KB)
#   both get the camera pixel stream (cap_*) from term_top; objdet returns box_* to term_top
create_bd_design system

create_bd_cell -type ip -vlnv xilinx.com:ip:processing_system7:5.5 processing_system7_0
set_property -dict [list \
    CONFIG.PCW_UART1_PERIPHERAL_ENABLE {1} \
    CONFIG.PCW_UART1_UART1_IO {MIO 48 .. 49} \
    CONFIG.PCW_PRESET_BANK1_VOLTAGE {LVCMOS 1.8V} \
    CONFIG.PCW_EN_DDR {1} \
    CONFIG.PCW_UIPARAM_DDR_ENABLE {1} \
    CONFIG.PCW_UIPARAM_DDR_MEMORY_TYPE {DDR 3} \
    CONFIG.PCW_UIPARAM_DDR_PARTNO {MT41J256M16 RE-125} \
    CONFIG.PCW_UIPARAM_DDR_BUS_WIDTH {32 Bit} \
    CONFIG.PCW_UIPARAM_DDR_USE_INTERNAL_VREF {1} \
    CONFIG.PCW_UIPARAM_DDR_TRAIN_WRITE_LEVEL {1} \
    CONFIG.PCW_UIPARAM_DDR_TRAIN_READ_GATE {1} \
    CONFIG.PCW_UIPARAM_DDR_TRAIN_DATA_EYE {1} \
    CONFIG.PCW_UIPARAM_DDR_DQS_TO_CLK_DELAY_0 {0.171} \
    CONFIG.PCW_UIPARAM_DDR_DQS_TO_CLK_DELAY_1 {0.172} \
    CONFIG.PCW_UIPARAM_DDR_DQS_TO_CLK_DELAY_2 {0.168} \
    CONFIG.PCW_UIPARAM_DDR_DQS_TO_CLK_DELAY_3 {0.118} \
    CONFIG.PCW_UIPARAM_DDR_BOARD_DELAY0 {0.333} \
    CONFIG.PCW_UIPARAM_DDR_BOARD_DELAY1 {0.334} \
    CONFIG.PCW_UIPARAM_DDR_BOARD_DELAY2 {0.346} \
    CONFIG.PCW_UIPARAM_DDR_BOARD_DELAY3 {0.358} \
    CONFIG.PCW_USE_M_AXI_GP0 {1} \
    CONFIG.PCW_FPGA0_PERIPHERAL_FREQMHZ {100} \
] [get_bd_cells processing_system7_0]
apply_bd_automation -rule xilinx.com:bd_rule:processing_system7 \
    -config {make_external "FIXED_IO, DDR" Master "Disable" Slave "Disable"} [get_bd_cells processing_system7_0]

create_bd_cell -type ip -vlnv user.org:user:capture:1.0 capture_0
create_bd_cell -type ip -vlnv user.org:user:objdet:1.0  objdet_0
apply_bd_automation -rule xilinx.com:bd_rule:axi4 \
    -config {Master "/processing_system7_0/M_AXI_GP0" Clk "Auto"} [get_bd_intf_pins capture_0/s00_axi]
apply_bd_automation -rule xilinx.com:bd_rule:axi4 \
    -config {Master "/processing_system7_0/M_AXI_GP0" Clk "Auto"} [get_bd_intf_pins objdet_0/s00_axi]

# camera pixel stream in
create_bd_port -dir I cap_pclk
create_bd_port -dir I cap_we
create_bd_port -dir I -from 16 -to 0 cap_addr
create_bd_port -dir I -from 15 -to 0 cap_data
connect_bd_net [get_bd_ports cap_pclk] [get_bd_pins capture_0/pclk]     [get_bd_pins objdet_0/pclk]
connect_bd_net [get_bd_ports cap_we]   [get_bd_pins capture_0/pix_we]   [get_bd_pins objdet_0/pix_we]
connect_bd_net [get_bd_ports cap_addr] [get_bd_pins capture_0/pix_addr] [get_bd_pins objdet_0/pix_addr]
connect_bd_net [get_bd_ports cap_data] [get_bd_pins capture_0/pix_data] [get_bd_pins objdet_0/pix_data]

# bounding box out (to the TFT overlay in camera_top)
create_bd_port -dir O box_en
create_bd_port -dir O -from 8 -to 0 box_x0
create_bd_port -dir O -from 8 -to 0 box_x1
create_bd_port -dir O -from 8 -to 0 box_y0
create_bd_port -dir O -from 8 -to 0 box_y1
create_bd_port -dir O -from 15 -to 0 box_color
create_bd_port -dir O box_tog
create_bd_port -dir O -from 127 -to 0 box_label
foreach p {box_en box_x0 box_x1 box_y0 box_y1 box_color box_tog box_label} {
    connect_bd_net [get_bd_ports $p] [get_bd_pins objdet_0/$p]
}

# Text LCD (16x2) - IP from the 10/19 lab
create_bd_cell -type ip -vlnv xilinx.com:user:textlcd:1.0 textlcd_0
apply_bd_automation -rule xilinx.com:bd_rule:axi4 \
    -config {Master "/processing_system7_0/M_AXI_GP0" Clk "Auto"} [get_bd_intf_pins textlcd_0/s00_axi]
create_bd_port -dir I lcdclk
create_bd_port -dir I lcd_resetn
create_bd_port -dir O lcd_rs
create_bd_port -dir O lcd_rw
create_bd_port -dir O lcd_en
create_bd_port -dir O -from 7 -to 0 lcd_data
connect_bd_net [get_bd_ports lcdclk]     [get_bd_pins textlcd_0/lcdclk]
connect_bd_net [get_bd_ports lcd_resetn] [get_bd_pins textlcd_0/resetn]
foreach p {lcd_rs lcd_rw lcd_en lcd_data} {
    connect_bd_net [get_bd_ports $p] [get_bd_pins textlcd_0/$p]
}

assign_bd_address
set seg [get_bd_addr_segs -of_objects [get_bd_addr_spaces processing_system7_0/Data] -filter {NAME =~ "*capture_0*"}]
set_property offset 0x43C00000 $seg
set_property range  128K       $seg
set seg [get_bd_addr_segs -of_objects [get_bd_addr_spaces processing_system7_0/Data] -filter {NAME =~ "*objdet_0*"}]
set_property offset 0x43C20000 $seg
set_property range  4K         $seg
set seg [get_bd_addr_segs -of_objects [get_bd_addr_spaces processing_system7_0/Data] -filter {NAME =~ "*textlcd_0*"}]
set_property offset 0x43C30000 $seg
set_property range  4K         $seg
