`timescale 1ns / 1ps
// Testbench: objdet v3 (block map + ARM box override + texture)
//  1. learn a white background (with small paper noise)
//  2. frame with
//       dark rectangle        x=100..179, y=60..139   -> strong blocks
//       thin 2 px line        x=140..141, y=140..219  -> weak (texture rises, mean barely changes)  [scissor blade]
//       smooth shadow         x=180..259, y=60..139   -> nothing (darkens slowly, no texture)        [shadow]
//     THRESH 200, THRESH_LO 1023 (= weak only from texture), TEX 100
//  3. ARM override box -> box outputs follow OVR_X / OVR_Y
module tb_objdet;
    reg pclk = 0, aclk = 0, aresetn = 0;
    always #20.8 pclk = ~pclk;
    always #5    aclk = ~aclk;

    reg         pix_we = 0;
    reg  [16:0] pix_addr = 0;
    reg  [15:0] pix_data = 0;

    reg  [11:0] awaddr = 0, araddr = 0;
    reg         awvalid = 0, wvalid = 0, bready = 1, arvalid = 0, rready = 1;
    reg  [31:0] wdata = 0;
    wire        awready, wready, bvalid, arready, rvalid, present;
    wire [31:0] rdata;
    wire [1:0]  bresp, rresp;
    wire        box_en, box_tog;
    wire [8:0]  box_x0, box_x1, box_y0, box_y1;
    wire [15:0] box_color;

    objdet_v1_0 dut(
        .pclk(pclk), .pix_we(pix_we), .pix_addr(pix_addr), .pix_data(pix_data),
        .box_en(box_en), .box_x0(box_x0), .box_x1(box_x1), .box_y0(box_y0), .box_y1(box_y1),
        .box_color(box_color), .box_tog(box_tog), .obj_present(present),
        .s00_axi_aclk(aclk), .s00_axi_aresetn(aresetn),
        .s00_axi_awaddr(awaddr), .s00_axi_awprot(3'b0), .s00_axi_awvalid(awvalid), .s00_axi_awready(awready),
        .s00_axi_wdata(wdata), .s00_axi_wstrb(4'hF), .s00_axi_wvalid(wvalid), .s00_axi_wready(wready),
        .s00_axi_bresp(bresp), .s00_axi_bvalid(bvalid), .s00_axi_bready(bready),
        .s00_axi_araddr(araddr), .s00_axi_arprot(3'b0), .s00_axi_arvalid(arvalid), .s00_axi_arready(arready),
        .s00_axi_rdata(rdata), .s00_axi_rresp(rresp), .s00_axi_rvalid(rvalid), .s00_axi_rready(rready));

    task axi_write(input [11:0] a, input [31:0] d);
    begin
        @(posedge aclk); awaddr <= a; wdata <= d; awvalid <= 1; wvalid <= 1;
        @(posedge aclk); while (!awready) @(posedge aclk);
        awvalid <= 0; wvalid <= 0;
        while (!bvalid) @(posedge aclk);
        @(posedge aclk);
    end endtask
    reg [31:0] rd;
    task axi_read(input [11:0] a);
    begin
        @(posedge aclk); araddr <= a; arvalid <= 1;
        @(posedge aclk); while (!arready) @(posedge aclk);
        arvalid <= 0;
        while (!rvalid) @(posedge aclk);
        rd = rdata; @(posedge aclk);
    end endtask

    // obj: object + thin line + smooth shadow ; shadow_bg: dark patch where the learn-time shadow was
    task send_frame(input obj, input shadow_bg);
        integer xx, yy, a, sh; reg [4:0] r, b; reg [5:0] g;
    begin
        a = 0;
        for (yy = 0; yy < 272; yy = yy + 1) begin
            for (xx = 0; xx < 480; xx = xx + 1) begin
                r = 31 - ((xx + yy) % 2); g = 63 - (xx % 3); b = 30;                        // paper + noise
                if (obj && xx >= 100 && xx <= 179 && yy >= 60 && yy <= 139) begin r = 4; g = 8; b = 4; end
                if (obj && xx >= 140 && xx <= 141 && yy >= 140 && yy <= 219) begin r = 20; g = 40; b = 20; end
                if (shadow_bg && xx >= 300 && xx <= 419 && yy >= 150 && yy <= 239) begin r = r - 9; g = g - 18; b = b - 9; end
                if (obj && xx >= 180 && xx <= 259 && yy >= 60 && yy <= 139) begin
                    sh = 14 - ((xx - 180) * 14) / 80;                                        // 14 .. 0, smooth
                    r = r - sh / 2; g = g - sh; b = b - sh / 2;
                end
                @(posedge pclk); pix_we <= 1; pix_addr <= a; pix_data <= {b, g, r};
                @(posedge pclk); pix_we <= 0; pix_addr <= 0;
                a = a + 1;
            end
            repeat (200) @(posedge pclk);
        end
        repeat (2000) @(posedge pclk);
    end endtask

    integer w, k, blk, bx, by, bank, s_rect, s_other, w_line, w_shadow, w_other;
    reg [1:0] lv;
    task check_map;
    begin
        axi_read(12'h030); bank = rd[0];
        s_rect = 0; s_other = 0; w_line = 0; w_shadow = 0; w_other = 0;
        for (w = 0; w < 128; w = w + 1) begin
            axi_read(12'h400 + 4 * (bank * 128 + w));
            for (k = 0; k < 16; k = k + 1) begin
                blk = w * 16 + k;
                if (blk < 2040) begin
                    lv = rd[2 * k +: 2]; bx = blk % 60; by = blk / 60;
                    if (lv == 2) begin
                        if (bx >= 12 && bx <= 22 && by >= 7 && by <= 17) s_rect = s_rect + 1; else s_other = s_other + 1;
                    end else if (lv == 1) begin
                        if (bx == 17 && by >= 17 && by <= 27) w_line = w_line + 1;
                        else if (bx >= 22 && bx <= 32 && by >= 7 && by <= 17) w_shadow = w_shadow + 1;
                        else w_other = w_other + 1;
                        if (!(bx == 17 && by >= 17 && by <= 27)) $display("     weak block bx %0d by %0d", bx, by);
                    end
                end
            end
        end
        $display("map: strong in rect %0d, strong elsewhere %0d (expect 0)", s_rect, s_other);
        $display("     weak on the thin line %0d (expect ~10), weak on the shadow %0d (expect 0), weak elsewhere %0d",
                 w_line, w_shadow, w_other);
    end endtask

    initial begin
        repeat (20) @(posedge aclk); aresetn = 1;
        repeat (20) @(posedge pclk);
        axi_read(12'h020); $display("ID = %h (expect 0bde0004)", rd);
        axi_read(12'h034); $display("TEX reset = %0d (expect 100)", rd);

        axi_write(12'h008, 32'd200);              // THRESH (strong)
        axi_write(12'h024, 32'd1023);             // THRESH_LO off -> weak only from texture
        axi_write(12'h034, 32'd100);              // TEX
        axi_write(12'h00C, 32'd3);
        axi_write(12'h000, 32'h7);                // learn + enable + auto
        send_frame(0, 1);                        // learned WITH a shadow patch on the tray
        send_frame(0, 1);
        axi_read(12'h018); $display("COUNT empty = %0d (expect 0)", rd);
        check_map;

        send_frame(0, 0);                        // shadow gone: that area is now BRIGHTER than the background
        axi_read(12'h018); $display("COUNT shadow gone = %0d (expect 0: brighter is not an object)", rd);
        send_frame(1, 0);
        axi_read(12'h018); $display("COUNT object = %0d strong blocks", rd);
        axi_read(12'h010); $display("HW BOX_X = %0d .. %0d (expect 96 .. 183)", rd[15:0], rd[31:16]);
        axi_read(12'h014); $display("HW BOX_Y = %0d .. %0d (expect 56 .. 143)", rd[15:0], rd[31:16]);
        check_map;

        axi_write(12'h028, {16'd183, 16'd96});
        axi_write(12'h02C, {16'd223, 16'd56});
        axi_write(12'h000, 32'h1E);               // enable + auto + override + visible
        send_frame(1, 0);
        $display("override box: en=%b x %0d..%0d y %0d..%0d (expect 1, 96..183, 56..223)",
                 box_en, box_x0, box_x1, box_y0, box_y1);
        $finish;
    end
endmodule
