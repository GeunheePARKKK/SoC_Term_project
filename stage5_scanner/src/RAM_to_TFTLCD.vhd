library ieee;
use ieee.std_logic_1164.all;
use ieee.std_logic_unsigned.all;
use work.label_font_pkg.all;

entity RAM_to_TFTLCD is
port(
    clk                                             :   in      std_logic;

    RAM_read_address                                :   out     std_logic_vector(16 downto 0);
    RAM_read_data                                   :   in      std_logic_vector(15 downto 0);

    TFTLCD_Hsync                                    :   out     std_logic;
    TFTLCD_Vsync                                    :   out     std_logic;
    TFTLCD_R                                        :   out     std_logic_vector(7 downto 3);
    TFTLCD_G                                        :   out     std_logic_vector(7 downto 2);
    TFTLCD_B                                        :   out     std_logic_vector(7 downto 3);
    -- stage 5: bounding box overlay (from objdet IP, camera pclk domain, quasi-static)
    box_en                                          :   in      std_logic;
    box_x0                                          :   in      std_logic_vector(8 downto 0);
    box_x1                                          :   in      std_logic_vector(8 downto 0);
    box_y0                                          :   in      std_logic_vector(8 downto 0);
    box_y1                                          :   in      std_logic_vector(8 downto 0);
    box_color                                       :   in      std_logic_vector(15 downto 0);
    box_tog                                         :   in      std_logic;
    box_label                                       :   in      std_logic_vector(127 downto 0)   -- 16 ASCII, byte 0 first, 0 = end
);
end entity;

architecture ar_RAM_to_TFTLCD of RAM_to_TFTLCD is

    signal  sig_h_count                             :            std_logic_vector(15 downto 0) := (others => '0');
    signal  sig_h_sync                              :            std_logic := '0';
    signal  sig_h_sync_delay_1                      :            std_logic := '0';
    signal  sig_h_sync_delay_2                      :            std_logic := '0';

    signal  sig_v_count                             :            std_logic_vector(15 downto 0) := (others => '0');
    signal  sig_v_sync                              :            std_logic := '0';
    signal  sig_v_sync_delay_1                      :            std_logic := '0';
    signal  sig_v_sync_delay_2                      :            std_logic := '0';

    signal  sig_RAM_read_address                    :            std_logic_vector(16 downto 0) := (others => '0');
    signal  sig_RAM_read_data                       :            std_logic_vector(15 downto 0) := (others => '0');

    signal  sig_TFTLCD_R                            :           std_logic_vector(7 downto 3) := (others => '0');
    signal  sig_TFTLCD_G                            :           std_logic_vector(7 downto 2) := (others => '0');
    signal  sig_TFTLCD_B                            :           std_logic_vector(7 downto 3) := (others => '0');
    -- stage 5: box overlay
    --   target box  = latest box from objdet
    --   shown box   = moves a quarter of the way to the target every TFT frame (smooth motion)  [label v5]
    --   label band  = box colour band visually above the box (panel is rotated 180 deg), text 2x (16 x 16 px per char), 8x8 font from ch14
    signal  sig_tog_sync                            :           std_logic_vector(2 downto 0) := (others => '0');
    signal  sig_tg_en                               :           std_logic := '0';
    signal  sig_tg_x0, sig_tg_x1                    :           integer range 0 to 511 := 0;
    signal  sig_tg_y0, sig_tg_y1                    :           integer range 0 to 511 := 0;
    signal  sig_bx_en                               :           std_logic := '0';
    signal  sig_bx_x0, sig_bx_x1                    :           integer range 0 to 511 := 0;
    signal  sig_bx_y0, sig_bx_y1                    :           integer range 0 to 511 := 0;
    signal  sig_bx_color                            :           std_logic_vector(15 downto 0) := (others => '0');
    signal  sig_lb_text                             :           std_logic_vector(127 downto 0) := (others => '0');
    signal  sig_lb_n                                :           integer range 0 to 16 := 0;
    signal  sig_lb_x0, sig_lb_y0                    :           integer range 0 to 511 := 0;
    signal  sig_lb_w                                :           integer range 0 to 511 := 0;
    signal  sig_px, sig_py                          :           integer range 0 to 65535;
    signal  sig_on_box, sig_on_label, sig_lb_fg     :           std_logic;

    constant LB_H                                   :           integer := 20;     -- band height (2 + 16 + 2)

    -- one smoothing step: a quarter of the distance, at least 1 pixel
    function step(cur : integer; tgt : integer) return integer is
        variable d : integer;
    begin
        d := tgt - cur;
        if    d >  3 then return cur + d / 4;
        elsif d < -3 then return cur - (-d) / 4;
        elsif d >  0 then return cur + 1;
        elsif d <  0 then return cur - 1;
        else               return cur;
        end if;
    end function;

begin

-- stage 5: take a new target box when objdet toggles box_tog (values are stable for a whole frame)
process(clk)
    variable n : integer range 0 to 16;
begin
    if(clk'event and clk = '1')then
        sig_tog_sync <= sig_tog_sync(1 downto 0) & box_tog;
        if(sig_tog_sync(2) /= sig_tog_sync(1))then
            sig_tg_en    <= box_en;
            sig_tg_x0    <= conv_integer(box_x0);
            sig_tg_x1    <= conv_integer(box_x1);
            sig_tg_y0    <= conv_integer(box_y0);
            sig_tg_y1    <= conv_integer(box_y1);
            sig_bx_color <= box_color;
            sig_lb_text  <= box_label;
            n := 16;                                   -- label length = index of the first 0 byte
            for i in 15 downto 0 loop
                if box_label(8 * i + 7 downto 8 * i) = x"00" then n := i; end if;
            end loop;
            sig_lb_n     <= n;
        end if;
    end if;
end process;

-- once per TFT frame (h=0, v=0 is in the blanking): move the shown box, place the label band
process(clk)
    variable lw, lx, ly : integer range 0 to 1023;
begin
    if(clk'event and clk = '1')then
        if(sig_h_count = 0 and sig_v_count = 0)then
            if(sig_tg_en = '1' and sig_bx_en = '0')then      -- box appears: jump straight to it
                sig_bx_x0 <= sig_tg_x0; sig_bx_x1 <= sig_tg_x1;
                sig_bx_y0 <= sig_tg_y0; sig_bx_y1 <= sig_tg_y1;
            elsif(sig_tg_en = '1')then                       -- box visible: glide towards the target
                sig_bx_x0 <= step(sig_bx_x0, sig_tg_x0); sig_bx_x1 <= step(sig_bx_x1, sig_tg_x1);
                sig_bx_y0 <= step(sig_bx_y0, sig_tg_y0); sig_bx_y1 <= step(sig_bx_y1, sig_tg_y1);
            end if;
            sig_bx_en <= sig_tg_en;

            lw := sig_lb_n * 16 + 4;
            -- the TFT panel shows the frame ROTATED 180 deg (raster (0,0) is the bottom-right of the glass):
            --   visually above the box  = raster lines after y1      (glyph rows drawn reversed)
            --   visual left edge of box = raster column x1, the band grows towards raster x = 0
            --   (glyph columns and character order drawn reversed)
            if(sig_bx_y1 + LB_H <= 271)then ly := sig_bx_y1 + 1;          -- visually above the box
            else                             ly := sig_bx_y1 + 1 - LB_H;    -- box at the visual top: inside it
            end if;
            if(sig_bx_x1 + 1 >= lw)then lx := sig_bx_x1 + 1 - lw;          -- band ends at the box's visual left
            else                         lx := 0;                           -- would leave the visual right edge
            end if;
            sig_lb_w  <= lw;
            sig_lb_x0 <= lx;
            sig_lb_y0 <= ly;
        end if;
    end if;
end process;

-- displayed pixel position: visible area is h_count 42..521, v_count 12..283 (outside: wraps to a big number)
sig_px <= conv_integer(sig_h_count - 42);
sig_py <= conv_integer(sig_v_count - 12);

-- 3-pixel thick outline, label band, and the label text pixels
process(sig_px, sig_py, sig_bx_en, sig_bx_x0, sig_bx_x1, sig_bx_y0, sig_bx_y1,
        sig_lb_n, sig_lb_x0, sig_lb_y0, sig_lb_w, sig_lb_text)
    variable tx, ty, ci, col, row, ch : integer;
begin
    sig_on_box <= '0'; sig_on_label <= '0'; sig_lb_fg <= '0';
    if(sig_bx_en = '1')then
        if( sig_px >= sig_bx_x0 and sig_px <= sig_bx_x1 and sig_py >= sig_bx_y0 and sig_py <= sig_bx_y1 and
            ( sig_px <= sig_bx_x0 + 2 or sig_px + 2 >= sig_bx_x1 or
              sig_py <= sig_bx_y0 + 2 or sig_py + 2 >= sig_bx_y1 ) )then
            sig_on_box <= '1';
        end if;
        if( sig_lb_n > 0 and sig_px >= sig_lb_x0 and sig_px < sig_lb_x0 + sig_lb_w and
            sig_py >= sig_lb_y0 and sig_py < sig_lb_y0 + LB_H )then
            sig_on_label <= '1';
            tx := (sig_lb_x0 + sig_lb_w - 1 - sig_px) - 2;  -- mirrored: reads left to right on the panel
            ty := (sig_lb_y0 + LB_H - 1 - sig_py) - 2;      -- flipped: upright on the rotated panel
            if(tx >= 0 and tx < sig_lb_n * 16 and ty >= 0 and ty < 16)then
                ci  := tx / 16;
                col := (tx / 2) mod 8;
                row := ty / 2;
                ch  := 0;
                for i in 0 to 15 loop
                    if(i = ci)then ch := conv_integer(sig_lb_text(8 * i + 7 downto 8 * i)); end if;
                end loop;
                if(ch >= 16#61# and ch <= 16#7A#)then ch := ch - 32; end if;     -- lower -> upper case
                if(ch < 16#20# or ch > 16#5F#)then ch := 16#20#; end if;         -- not in the font -> space
                sig_lb_fg <= LABEL_FONT((ch - 16#20#) * 8 + row)(7 - col);
            end if;
        end if;
    end if;
end process;

process(clk)
begin
    if(clk'event and clk = '1')then
        if(sig_h_count < 40)then
            sig_h_sync  <=  '0';
            sig_h_count <=  sig_h_count + 1;
        elsif((sig_h_count >= 40) and (sig_h_count < 522))then
            sig_h_sync  <=  '1';
            sig_h_count <=  sig_h_count + 1;
        else
            sig_h_sync  <=  '0';
            sig_h_count <=  (others => '0');

            if(sig_v_count < 10)then
                sig_v_sync  <=  '0';
                sig_v_count <=  sig_v_count + 1;
            elsif((sig_v_count >= 10) and (sig_v_count < 284))then
                sig_v_sync  <=  '1';
                sig_v_count <=  sig_v_count + 1;
            else
                sig_v_sync  <=  '0';
                sig_v_count <=  (others => '0');
            end if;
        end if;
    end if;
end process;

process(clk)
begin
    if(clk'event and clk = '1')then
        if(sig_v_sync = '0')then
            sig_RAM_read_address <= (others => '0');
        else
            if(sig_v_count >= 12 and sig_v_count < 284)then
                if((sig_h_count >= 42) and (sig_h_count < 522))then
                    sig_RAM_read_address <= sig_RAM_read_address + 1;
                end if;
            end if;
        end if;
    end if;
end process;

RAM_read_address <= sig_RAM_read_address;

process(clk)
begin
    if(clk'event and clk = '0')then
        sig_h_sync_delay_1 <= sig_h_sync;
        sig_h_sync_delay_2 <= sig_h_sync_delay_1;

        sig_v_sync_delay_1 <= sig_v_sync;
        sig_v_sync_delay_2 <= sig_v_sync_delay_1;
    end if;
end process;

TFTLCD_Hsync    <=  sig_h_sync_delay_2;
TFTLCD_Vsync    <=  sig_v_sync_delay_2;

process(clk)
begin
	if(clk'event and clk = '1')then
        if(sig_v_count = 12)then
            if(sig_h_count = 43)then
                sig_RAM_read_data <= (others => '1');
            elsif(sig_h_count = 522)then
                sig_RAM_read_data <= (others => '1');
            else
                sig_RAM_read_data <= RAM_read_data;
            end if;
        elsif(sig_v_count = 283)then
            if(sig_h_count = 43)then
                sig_RAM_read_data <= (others => '1');
            elsif(sig_h_count = 522)then
                sig_RAM_read_data <= (others => '1');
            else
                sig_RAM_read_data <= RAM_read_data;
            end if;
        else
            if(sig_on_label = '1')then                  -- stage 5: label band (text black on green, white otherwise)
                if(sig_lb_fg = '1')then
                    if(sig_bx_color(10 downto 9) = "11")then sig_RAM_read_data <= (others => '0');
                    else                                      sig_RAM_read_data <= (others => '1');
                    end if;
                else
                    sig_RAM_read_data <= sig_bx_color;
                end if;
            elsif(sig_on_box = '1')then
                sig_RAM_read_data <= sig_bx_color;      -- stage 5: box outline
            else
                sig_RAM_read_data <= RAM_read_data;
            end if;
        end if;
    end if;
end process;

process(clk)
begin
	if(clk'event and clk = '0')then
        sig_TFTLCD_R	<=	sig_RAM_read_data(4 downto 0);
        sig_TFTLCD_G	<=	sig_RAM_read_data(10 downto 5);
        sig_TFTLCD_B	<=	sig_RAM_read_data(15 downto 11);
	end if;
end process;

TFTLCD_R    <=  sig_TFTLCD_R;
TFTLCD_G    <=  sig_TFTLCD_G;
TFTLCD_B    <=  sig_TFTLCD_B;

end architecture;