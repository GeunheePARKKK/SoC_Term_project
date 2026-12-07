-- Testbench for the TFT overlay in RAM_to_TFTLCD (stage 5, label + smooth box).
-- Renders whole TFT frames to text files (x y rgb565) -> sim/render_tft.py makes PNGs.
--   frame A : red box 100..250 x 80..200, label "SCISSORS DANGER"
--   then the target jumps to a green box 200..330 x 120..230 "PHONE SAFE": x0 of the shown box is
--   printed every frame (it must glide 100 -> 200, not jump), frame B is dumped after it settled
--   frame C : box at the top-right corner (label goes inside the box and is pushed left on screen)
-- xsim (VHDL-2008 for the external names):
--   xvhdl -2008 ../src/label_font_pkg.vhd ../src/RAM_to_TFTLCD.vhd tb_tft_label.vhd
--   xelab tb_tft_label -s tbtft ; xsim tbtft -R
library ieee;
use ieee.std_logic_1164.all;
use ieee.std_logic_unsigned.all;
use ieee.std_logic_arith.all;
use std.textio.all;

entity tb_tft_label is
end entity;

architecture sim of tb_tft_label is
    signal clk      : std_logic := '0';
    signal addr     : std_logic_vector(16 downto 0);
    signal hs, vs   : std_logic;
    signal r, b     : std_logic_vector(7 downto 3);
    signal g        : std_logic_vector(7 downto 2);
    signal en, tog  : std_logic := '0';
    signal x0, x1, y0, y1 : std_logic_vector(8 downto 0) := (others => '0');
    signal color    : std_logic_vector(15 downto 0) := x"001F";
    signal lab      : std_logic_vector(127 downto 0) := (others => '0');

    function to_label(s : string) return std_logic_vector is
        variable v : std_logic_vector(127 downto 0) := (others => '0');
    begin
        for i in 1 to s'length loop
            v(8 * (i - 1) + 7 downto 8 * (i - 1)) := conv_std_logic_vector(character'pos(s(i)), 8);
        end loop;
        return v;
    end function;
begin
    clk <= not clk after 50 ns;

    dut : entity work.RAM_to_TFTLCD port map(
        clk => clk, RAM_read_address => addr, RAM_read_data => x"8410",   -- plain grey picture
        TFTLCD_Hsync => hs, TFTLCD_Vsync => vs, TFTLCD_R => r, TFTLCD_G => g, TFTLCD_B => b,
        box_en => en, box_x0 => x0, box_x1 => x1, box_y0 => y0, box_y1 => y1,
        box_color => color, box_tog => tog, box_label => lab);

    process
        alias hc  is << signal .tb_tft_label.dut.sig_h_count       : std_logic_vector(15 downto 0) >>;
        alias vc  is << signal .tb_tft_label.dut.sig_v_count       : std_logic_vector(15 downto 0) >>;
        alias pix is << signal .tb_tft_label.dut.sig_RAM_read_data : std_logic_vector(15 downto 0) >>;
        alias sx0 is << signal .tb_tft_label.dut.sig_bx_x0         : integer >>;

        procedure wait_frame is
        begin
            wait until rising_edge(clk) and hc = 0 and vc = 0;
            wait until rising_edge(clk);
        end procedure;

        procedure dump(name : string) is
            file f : text open write_mode is name;
            variable l : line;
            variable n : integer := 0;
        begin
            wait until rising_edge(clk) and hc = 0 and vc = 12;
            while n < 480 * 272 loop
                wait until falling_edge(clk);
                -- sig_RAM_read_data was registered at the last rising edge for h_count - 1
                if conv_integer(vc) >= 12 and conv_integer(vc) < 284 and
                   conv_integer(hc) >= 43 and conv_integer(hc) < 523 then
                    write(l, conv_integer(hc) - 43); write(l, string'(" "));
                    write(l, conv_integer(vc) - 12); write(l, string'(" "));
                    write(l, conv_integer(pix));
                    writeline(f, l);
                    n := n + 1;
                end if;
            end loop;
            report "dumped " & name;
        end procedure;

        procedure set_box(a, bb, c, d : integer; col : std_logic_vector(15 downto 0); s : string) is
        begin
            x0 <= conv_std_logic_vector(a, 9);  x1 <= conv_std_logic_vector(bb, 9);
            y0 <= conv_std_logic_vector(c, 9);  y1 <= conv_std_logic_vector(d, 9);
            color <= col; lab <= to_label(s); en <= '1';
            wait for 1 us;
            tog <= not tog;
        end procedure;
    begin
        set_box(100, 250, 80, 200, x"001F", "SCISSORS DANGER");
        wait_frame; wait_frame;
        dump("frame_a.txt");

        set_box(200, 330, 120, 230, x"07E0", "PHONE SAFE");
        for k in 1 to 14 loop
            wait_frame;
            report "frame " & integer'image(k) & " shown x0 = " & integer'image(sx0);
        end loop;
        dump("frame_b.txt");

        en <= '0'; tog <= not tog;                    -- hide, then a new box appears at the corner (no glide)
        wait_frame; wait_frame;
        set_box(10, 100, 180, 268, x"001F", "SCISSORS DANGER");   -- visual top-right (raster bottom-left)
        wait_frame; wait_frame;
        report "corner box shown x0 = " & integer'image(sx0) & " (expect 10: appears without gliding)";
        dump("frame_c.txt");
        report "TB DONE";
        std.env.stop;
        wait;
    end process;
end architecture;
