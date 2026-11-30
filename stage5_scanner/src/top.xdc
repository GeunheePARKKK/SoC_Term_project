set_property IOSTANDARD "LVCMOS33" [get_ports "clk"]
set_property PACKAGE_PIN "M19" [get_ports "clk"]


set_property IOSTANDARD "LVCMOS33" [get_ports "TFTLCD_TCLK"]
set_property PACKAGE_PIN "L17" [get_ports "TFTLCD_TCLK"]

set_property IOSTANDARD "LVCMOS33" [get_ports "TFTLCD_Hsync"]
set_property PACKAGE_PIN "N17" [get_ports "TFTLCD_Hsync"]

set_property IOSTANDARD "LVCMOS33" [get_ports "TFTLCD_Vsync"]
set_property PACKAGE_PIN "M17" [get_ports "TFTLCD_Vsync"]

set_property IOSTANDARD "LVCMOS33" [get_ports "TFTLCD_DE_out"]
set_property PACKAGE_PIN "U22" [get_ports "TFTLCD_DE_out"]

set_property IOSTANDARD "LVCMOS33" [get_ports "TFTLCD_D[*]"]
set_property PACKAGE_PIN "T22" [get_ports "TFTLCD_D[15]"]
set_property PACKAGE_PIN "U21" [get_ports "TFTLCD_D[14]"]
set_property PACKAGE_PIN "T21" [get_ports "TFTLCD_D[13]"]
set_property PACKAGE_PIN "K20" [get_ports "TFTLCD_D[12]"]
set_property PACKAGE_PIN "K19" [get_ports "TFTLCD_D[11]"]
set_property PACKAGE_PIN "L22" [get_ports "TFTLCD_D[10]"]
set_property PACKAGE_PIN "L21" [get_ports "TFTLCD_D[9]"]
set_property PACKAGE_PIN "K21" [get_ports "TFTLCD_D[8]"]
set_property PACKAGE_PIN "J20" [get_ports "TFTLCD_D[7]"]
set_property PACKAGE_PIN "J22" [get_ports "TFTLCD_D[6]"]
set_property PACKAGE_PIN "J21" [get_ports "TFTLCD_D[5]"]
set_property PACKAGE_PIN "K18" [get_ports "TFTLCD_D[4]"]
set_property PACKAGE_PIN "J18" [get_ports "TFTLCD_D[3]"]
set_property PACKAGE_PIN "M16" [get_ports "TFTLCD_D[2]"]
set_property PACKAGE_PIN "M15" [get_ports "TFTLCD_D[1]"]
set_property PACKAGE_PIN "N18" [get_ports "TFTLCD_D[0]"]

set_property IOSTANDARD "LVCMOS33" [get_ports "TFTLCD_Tpower"]
set_property PACKAGE_PIN "W22" [get_ports "TFTLCD_Tpower"]

set_property IOSTANDARD "LVCMOS33" [get_ports "camera_PWDN"]
set_property PACKAGE_PIN "V5" [get_ports "camera_PWDN"]

set_property IOSTANDARD "LVCMOS33" [get_ports "camera_RESETn"]
set_property PACKAGE_PIN "V4" [get_ports "camera_RESETn"]

set_property IOSTANDARD "LVCMOS33" [get_ports "camera_SCL"]
set_property PACKAGE_PIN "F16" [get_ports "camera_SCL"]

set_property IOSTANDARD "LVCMOS33" [get_ports "camera_SDA"]
set_property PACKAGE_PIN "E16" [get_ports "camera_SDA"]

set_property IOSTANDARD "LVCMOS33" [get_ports "camera_HSYNC"]
set_property PACKAGE_PIN "W17" [get_ports "camera_HSYNC"]

set_property IOSTANDARD "LVCMOS33" [get_ports "camera_VSYNC"]
set_property PACKAGE_PIN "W18" [get_ports "camera_VSYNC"]

set_property IOSTANDARD "LVCMOS33" [get_ports "camera_PCLK"]
set_property PACKAGE_PIN "W16" [get_ports "camera_PCLK"]

set_property IOSTANDARD "LVCMOS33" [get_ports "camera_MCLK"]
set_property PACKAGE_PIN "Y16" [get_ports "camera_MCLK"]

set_property IOSTANDARD "LVCMOS33" [get_ports "camera_data[*]"]
set_property PACKAGE_PIN "U15" [get_ports "camera_data[0]"]
set_property PACKAGE_PIN "U16" [get_ports "camera_data[1]"]
set_property PACKAGE_PIN "U17" [get_ports "camera_data[2]"]
set_property PACKAGE_PIN "V17" [get_ports "camera_data[3]"]
set_property PACKAGE_PIN "AA17" [get_ports "camera_data[4]"]
set_property PACKAGE_PIN "AB17" [get_ports "camera_data[5]"]
set_property PACKAGE_PIN "AA16" [get_ports "camera_data[6]"]
set_property PACKAGE_PIN "AB16" [get_ports "camera_data[7]"]

set_property IOSTANDARD "LVCMOS33" [get_ports "SW_1"]
set_property PACKAGE_PIN Y20 [get_ports SW_1]
set_property IOSTANDARD "LVCMOS33" [get_ports "LED[*]"]
set_property PACKAGE_PIN "T16" [get_ports "LED[0]"]
set_property PACKAGE_PIN "T17" [get_ports "LED[1]"]
set_property PACKAGE_PIN "R19" [get_ports "LED[2]"]
set_property PACKAGE_PIN "T19" [get_ports "LED[3]"]
set_property PACKAGE_PIN "R18" [get_ports "LED[4]"]
set_property PACKAGE_PIN "T18" [get_ports "LED[5]"]
set_property PACKAGE_PIN "P16" [get_ports "LED[6]"]
set_property PACKAGE_PIN "R16" [get_ports "LED[7]"]

# ---- Text LCD 16x2 + LCD reset button (same pins as the 10/19 lab)
set_property IOSTANDARD "LVCMOS33" [get_ports "PUSH_0"]
set_property PACKAGE_PIN "Y18" [get_ports "PUSH_0"]
set_property IOSTANDARD "LVCMOS33" [get_ports "lcd_rs"]
set_property PACKAGE_PIN "F19" [get_ports "lcd_rs"]
set_property IOSTANDARD "LVCMOS33" [get_ports "lcd_rw"]
set_property PACKAGE_PIN "H20" [get_ports "lcd_rw"]
set_property IOSTANDARD "LVCMOS33" [get_ports "lcd_en"]
set_property PACKAGE_PIN "G19" [get_ports "lcd_en"]
set_property IOSTANDARD "LVCMOS33" [get_ports "lcd_data[*]"]
set_property PACKAGE_PIN "A22" [get_ports "lcd_data[7]"]
set_property PACKAGE_PIN "D22" [get_ports "lcd_data[6]"]
set_property PACKAGE_PIN "C22" [get_ports "lcd_data[5]"]
set_property PACKAGE_PIN "E21" [get_ports "lcd_data[4]"]
set_property PACKAGE_PIN "D21" [get_ports "lcd_data[3]"]
set_property PACKAGE_PIN "B21" [get_ports "lcd_data[2]"]
set_property PACKAGE_PIN "B22" [get_ports "lcd_data[1]"]
set_property PACKAGE_PIN "H19" [get_ports "lcd_data[0]"]

# ---- clocks (added 2026-11-30): before this, camera_PCLK and the 25 MHz board clock had NO timing constraint,
#      so ~9,700 flip-flops on the camera side (capture/objdet IP, camera_to_RAM) were never timing-checked.
#      In the bigger stage 5 design this showed up as striped columns 112..127 in the 128x128 capture.
#      PCLK is constrained at 50 MHz (20 ns) on purpose, faster than the camera really runs, to leave margin.
create_clock -name cam_pclk -period 20.000 [get_ports camera_PCLK]
create_clock -name brd_clk  -period 40.000 [get_ports clk]
# all clock-domain crossings (pclk <-> AXI 100 MHz <-> 25 MHz) use toggle / 2-3 flop synchronizers or dual-clock BRAM
set_clock_groups -asynchronous -group [get_clocks cam_pclk] -group [get_clocks brd_clk] -group [get_clocks clk_fpga_0]
