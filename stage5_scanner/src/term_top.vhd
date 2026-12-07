--------------------------------------------------------------------------------
-- term_top : Term project stage 5 top level
--   - system_wrapper : block design "system"
--                        Zynq PS (UART1, no DDR, M_AXI_GP0 on)
--                        + capture_0 (AXI4-Lite capture IP, 0x43C0_0000)
--                        + objdet_0  (AXI4-Lite object detector, 0x43C2_0000)
--   - camera_top     : camera path (OV5640 -> BRAM -> TFT-LCD)
--   The frame BRAM write port of camera_top (cap_*) is copied into the
--   capture IP and the objdet IP. objdet returns a bounding box that
--   camera_top draws on the TFT.
--------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;

entity term_top is
port(
    -- Zynq PS fixed I/O (from block design)
    DDR_addr            :   inout   std_logic_vector(14 downto 0);
    DDR_ba              :   inout   std_logic_vector(2 downto 0);
    DDR_cas_n           :   inout   std_logic;
    DDR_ck_n            :   inout   std_logic;
    DDR_ck_p            :   inout   std_logic;
    DDR_cke             :   inout   std_logic;
    DDR_cs_n            :   inout   std_logic;
    DDR_dm              :   inout   std_logic_vector(3 downto 0);
    DDR_dq              :   inout   std_logic_vector(31 downto 0);
    DDR_dqs_n           :   inout   std_logic_vector(3 downto 0);
    DDR_dqs_p           :   inout   std_logic_vector(3 downto 0);
    DDR_odt             :   inout   std_logic;
    DDR_ras_n           :   inout   std_logic;
    DDR_reset_n         :   inout   std_logic;
    DDR_we_n            :   inout   std_logic;
    FIXED_IO_ddr_vrn    :   inout   std_logic;
    FIXED_IO_ddr_vrp    :   inout   std_logic;
    FIXED_IO_mio        :   inout   std_logic_vector(53 downto 0);
    FIXED_IO_ps_clk     :   inout   std_logic;
    FIXED_IO_ps_porb    :   inout   std_logic;
    FIXED_IO_ps_srstb   :   inout   std_logic;

    -- PL
    clk                 :   in      std_logic;                      -- 25 MHz (M19)
    SW_1                :   in      std_logic;                      -- DIP SW1-1 : '1' = OV5640

    camera_SCL          :   inout   std_logic;
    camera_SDA          :   inout   std_logic;
    camera_MCLK         :   out     std_logic;
    camera_RESETn       :   out     std_logic;
    camera_PWDN         :   out     std_logic;
    camera_PCLK         :   in      std_logic;
    camera_VSYNC        :   in      std_logic;
    camera_HSYNC        :   in      std_logic;
    camera_data         :   in      std_logic_vector(7 downto 0);

    TFTLCD_TCLK         :   out     std_logic;
    TFTLCD_Hsync        :   out     std_logic;
    TFTLCD_Vsync        :   out     std_logic;
    TFTLCD_DE_out       :   out     std_logic;
    TFTLCD_D            :   out     std_logic_vector(15 downto 0);
    TFTLCD_Tpower       :   out     std_logic;

    LED                 :   out     std_logic_vector(7 downto 0);

    -- Text LCD 16x2 (pins as in the 10/19 lab)
    PUSH_0              :   in      std_logic;                      -- PUSH_G0 (Y18), low = pressed -> LCD reset
    lcd_rs              :   out     std_logic;
    lcd_rw              :   out     std_logic;
    lcd_en              :   out     std_logic;
    lcd_data            :   out     std_logic_vector(7 downto 0)
);
end entity;

architecture rtl of term_top is

component system_wrapper is
port(
    DDR_addr            :   inout   std_logic_vector(14 downto 0);
    DDR_ba              :   inout   std_logic_vector(2 downto 0);
    DDR_cas_n           :   inout   std_logic;
    DDR_ck_n            :   inout   std_logic;
    DDR_ck_p            :   inout   std_logic;
    DDR_cke             :   inout   std_logic;
    DDR_cs_n            :   inout   std_logic;
    DDR_dm              :   inout   std_logic_vector(3 downto 0);
    DDR_dq              :   inout   std_logic_vector(31 downto 0);
    DDR_dqs_n           :   inout   std_logic_vector(3 downto 0);
    DDR_dqs_p           :   inout   std_logic_vector(3 downto 0);
    DDR_odt             :   inout   std_logic;
    DDR_ras_n           :   inout   std_logic;
    DDR_reset_n         :   inout   std_logic;
    DDR_we_n            :   inout   std_logic;
    FIXED_IO_ddr_vrn    :   inout   std_logic;
    FIXED_IO_ddr_vrp    :   inout   std_logic;
    FIXED_IO_mio        :   inout   std_logic_vector(53 downto 0);
    FIXED_IO_ps_clk     :   inout   std_logic;
    FIXED_IO_ps_porb    :   inout   std_logic;
    FIXED_IO_ps_srstb   :   inout   std_logic;
    cap_pclk            :   in      std_logic;
    cap_we              :   in      std_logic;
    cap_addr            :   in      std_logic_vector(16 downto 0);
    cap_data            :   in      std_logic_vector(15 downto 0);
    box_en              :   out     std_logic;
    box_x0              :   out     std_logic_vector(8 downto 0);
    box_x1              :   out     std_logic_vector(8 downto 0);
    box_y0              :   out     std_logic_vector(8 downto 0);
    box_y1              :   out     std_logic_vector(8 downto 0);
    box_color           :   out     std_logic_vector(15 downto 0);
    box_tog             :   out     std_logic;
    box_label           :   out     std_logic_vector(127 downto 0);
    lcdclk              :   in      std_logic;
    lcd_resetn          :   in      std_logic;
    lcd_rs              :   out     std_logic;
    lcd_rw              :   out     std_logic;
    lcd_en              :   out     std_logic;
    lcd_data            :   out     std_logic_vector(7 downto 0)
);
end component;

component camera_top is
port(
    clk                 :   in      std_logic;
    SW_1                :   in      std_logic;
    camera_SCL          :   inout   std_logic;
    camera_SDA          :   inout   std_logic;
    camera_MCLK         :   out     std_logic;
    camera_RESETn       :   out     std_logic;
    camera_PWDN         :   out     std_logic;
    camera_PCLK         :   in      std_logic;
    camera_VSYNC        :   in      std_logic;
    camera_HSYNC        :   in      std_logic;
    camera_data         :   in      std_logic_vector(7 downto 0);
    TFTLCD_TCLK         :   out     std_logic;
    TFTLCD_Hsync        :   out     std_logic;
    TFTLCD_Vsync        :   out     std_logic;
    TFTLCD_DE_out       :   out     std_logic;
    TFTLCD_D            :   out     std_logic_vector(15 downto 0);
    TFTLCD_Tpower       :   out     std_logic;
    LED                 :   out     std_logic_vector(7 downto 0);
    cap_we              :   out     std_logic;
    cap_addr            :   out     std_logic_vector(16 downto 0);
    cap_data            :   out     std_logic_vector(15 downto 0);
    box_en              :   in      std_logic;
    box_x0              :   in      std_logic_vector(8 downto 0);
    box_x1              :   in      std_logic_vector(8 downto 0);
    box_y0              :   in      std_logic_vector(8 downto 0);
    box_y1              :   in      std_logic_vector(8 downto 0);
    box_color           :   in      std_logic_vector(15 downto 0);
    box_tog             :   in      std_logic;
    box_label           :   in      std_logic_vector(127 downto 0)
);
end component;

signal  s_box_en        :   std_logic;
signal  s_box_x0        :   std_logic_vector(8 downto 0);
signal  s_box_x1        :   std_logic_vector(8 downto 0);
signal  s_box_y0        :   std_logic_vector(8 downto 0);
signal  s_box_y1        :   std_logic_vector(8 downto 0);
signal  s_box_color     :   std_logic_vector(15 downto 0);
signal  s_box_tog       :   std_logic;
signal  s_box_label     :   std_logic_vector(127 downto 0);
signal  s_cap_we        :   std_logic;
signal  s_cap_addr      :   std_logic_vector(16 downto 0);
signal  s_cap_data      :   std_logic_vector(15 downto 0);

begin

u_ps : system_wrapper
port map(
    DDR_addr            =>  DDR_addr,
    DDR_ba              =>  DDR_ba,
    DDR_cas_n           =>  DDR_cas_n,
    DDR_ck_n            =>  DDR_ck_n,
    DDR_ck_p            =>  DDR_ck_p,
    DDR_cke             =>  DDR_cke,
    DDR_cs_n            =>  DDR_cs_n,
    DDR_dm              =>  DDR_dm,
    DDR_dq              =>  DDR_dq,
    DDR_dqs_n           =>  DDR_dqs_n,
    DDR_dqs_p           =>  DDR_dqs_p,
    DDR_odt             =>  DDR_odt,
    DDR_ras_n           =>  DDR_ras_n,
    DDR_reset_n         =>  DDR_reset_n,
    DDR_we_n            =>  DDR_we_n,
    FIXED_IO_ddr_vrn    =>  FIXED_IO_ddr_vrn,
    FIXED_IO_ddr_vrp    =>  FIXED_IO_ddr_vrp,
    FIXED_IO_mio        =>  FIXED_IO_mio,
    FIXED_IO_ps_clk     =>  FIXED_IO_ps_clk,
    FIXED_IO_ps_porb    =>  FIXED_IO_ps_porb,
    FIXED_IO_ps_srstb   =>  FIXED_IO_ps_srstb,
    cap_pclk            =>  camera_PCLK,
    cap_we              =>  s_cap_we,
    cap_addr            =>  s_cap_addr,
    cap_data            =>  s_cap_data,
    box_en              =>  s_box_en,
    box_x0              =>  s_box_x0,
    box_x1              =>  s_box_x1,
    box_y0              =>  s_box_y0,
    box_y1              =>  s_box_y1,
    box_color           =>  s_box_color,
    box_tog             =>  s_box_tog,
    box_label           =>  s_box_label,
    lcdclk              =>  clk,
    lcd_resetn          =>  PUSH_0,
    lcd_rs              =>  lcd_rs,
    lcd_rw              =>  lcd_rw,
    lcd_en              =>  lcd_en,
    lcd_data            =>  lcd_data
);

u_camera : camera_top
port map(
    clk                 =>  clk,
    SW_1                =>  SW_1,
    camera_SCL          =>  camera_SCL,
    camera_SDA          =>  camera_SDA,
    camera_MCLK         =>  camera_MCLK,
    camera_RESETn       =>  camera_RESETn,
    camera_PWDN         =>  camera_PWDN,
    camera_PCLK         =>  camera_PCLK,
    camera_VSYNC        =>  camera_VSYNC,
    camera_HSYNC        =>  camera_HSYNC,
    camera_data         =>  camera_data,
    TFTLCD_TCLK         =>  TFTLCD_TCLK,
    TFTLCD_Hsync        =>  TFTLCD_Hsync,
    TFTLCD_Vsync        =>  TFTLCD_Vsync,
    TFTLCD_DE_out       =>  TFTLCD_DE_out,
    TFTLCD_D            =>  TFTLCD_D,
    TFTLCD_Tpower       =>  TFTLCD_Tpower,
    LED                 =>  LED,
    cap_we              =>  s_cap_we,
    cap_addr            =>  s_cap_addr,
    cap_data            =>  s_cap_data,
    box_en              =>  s_box_en,
    box_x0              =>  s_box_x0,
    box_x1              =>  s_box_x1,
    box_y0              =>  s_box_y0,
    box_y1              =>  s_box_y1,
    box_color           =>  s_box_color,
    box_tog             =>  s_box_tog,
    box_label           =>  s_box_label
);

end architecture;
