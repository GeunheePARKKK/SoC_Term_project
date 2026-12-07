`timescale 1ns / 1ps
// Testbench: objdet v2 (block map + ARM box override)
//  1. learn a white background
//  2. frame with: dark rectangle x=100..179, y=60..139 (strong), faint strip touching it on the right
//     x=180..219, y=100..119 (weak), and a faint patch far away x=352..399, y=200..239 (weak, not connected)
//     -> hardware box from strong blocks only: x 96..183, y 56..143 (THRESH 200)
//     -> block map: strong blocks = dark rectangle, weak blocks = both faint areas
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

    // white ~ R31 G63 B30 ; dark object R4 G8 B4 ; faint gray R24 G48 B24 (weak only)
    task send_frame(input obj);
        integer xx, yy, a; reg [4:0] r, b; reg [5:0] g;
    begin
        a = 0;
        for (yy = 0; yy < 272; yy = yy + 1) begin
            for (xx = 0; xx < 480; xx = xx + 1) begin
                r = 31 - ((xx + yy) % 2); g = 63 - (xx % 3); b = 30;
                if (obj && xx >= 100 && xx <= 179 && yy >= 60 && yy <= 139) begin r = 4; g = 8; b = 4; end
                if (obj && xx >= 180 && xx <= 219 && yy >= 100 && yy <= 119) begin r = 24; g = 48; b = 24; end
                if (obj && xx >= 352 && xx <= 399 && yy >= 200 && yy <= 239) begin r = 24; g = 48; b = 24; end
                @(posedge pclk); pix_we <= 1; pix_addr <= a; pix_data <= {b, g, r};
                @(posedge pclk); pix_we <= 0; pix_addr <= 0;
                a = a + 1;
            end
            repeat (200) @(posedge pclk);
        end
        repeat (2000) @(posedge pclk);
    end endtask

    // read the published block map and check it against the drawn areas
    integer w, k, blk, bx, by, nstrong, nweak, bad, bank;
    reg [1:0] lv, want;
    task check_map;
    begin
        axi_read(12'h030); bank = rd[0];
        $display("MAPINFO = %h (bank %0d, frame %0d)", rd, bank, rd[31:16]);
        nstrong = 0; nweak = 0; bad = 0;
        for (w = 0; w < 128; w = w + 1) begin
            axi_read(12'h400 + 4 * (bank * 128 + w));
            for (k = 0; k < 16; k = k + 1) begin
                blk = w * 16 + k;
                if (blk < 2040) begin
                    lv = rd[2 * k +: 2];
                    bx = blk % 60; by = blk / 60;
                    // expected: dark rect blocks 12..22 x 7..17 strong (partial edge blocks are weaker),
                    // faint strip blocks 22..27 x 12..14 weak, far patch blocks 44..49 x 25..29 weak
                    want = 2'd0;
                    if (bx >= 13 && bx <= 21 && by >= 8 && by <= 16) want = 2'd2;
                    else if (bx >= 23 && bx <= 27 && by >= 13 && by <= 14) want = 2'd1;
                    else if (bx >= 44 && bx <= 49 && by >= 25 && by <= 29) want = 2'd1;
                    if (lv == 2) nstrong = nstrong + 1;
                    if (lv == 1) nweak = nweak + 1;
                    // inner blocks must match exactly; edge blocks of each area may be either level
                    if (want != 0 && lv != want) bad = bad + 1;
                    if (lv != 0 && !(bx >= 12 && bx <= 27 && by >= 7 && by <= 17) && !(bx >= 44 && bx <= 49 && by >= 25 && by <= 29))
                        bad = bad + 1;
                end
            end
        end
        $display("block map: strong %0d, weak %0d, mismatches %0d (expect 0)", nstrong, nweak, bad);
    end endtask

    initial begin
        repeat (20) @(posedge aclk); aresetn = 1;
        repeat (20) @(posedge pclk);
        axi_read(12'h020); $display("ID      = %h (expect 0bde0002)", rd);

        axi_write(12'h008, 32'd200);              // THRESH (strong)
        axi_write(12'h024, 32'd60);               // THRESH_LO (weak)
        axi_write(12'h00C, 32'd3);                // MINBLK
        axi_write(12'h000, 32'h7);                // learn + enable + auto
        send_frame(0);
        send_frame(0);
        axi_read(12'h018); $display("COUNT  empty  = %0d (expect 0)", rd);

        send_frame(1);
        axi_read(12'h004); $display("STATUS object = %h (present=1)", rd);
        axi_read(12'h018); $display("COUNT  object = %0d strong blocks", rd);
        axi_read(12'h010); $display("HW BOX_X = %0d .. %0d (expect 96 .. 183)", rd[15:0], rd[31:16]);
        axi_read(12'h014); $display("HW BOX_Y = %0d .. %0d (expect 56 .. 143)", rd[15:0], rd[31:16]);
        check_map;

        // ARM override box
        axi_write(12'h028, {16'd219, 16'd96});    // x 96..219
        axi_write(12'h02C, {16'd143, 16'd56});    // y 56..143
        axi_write(12'h000, 32'h1E);               // enable + auto + override + visible
        send_frame(1);
        $display("override box outputs: en=%b x %0d..%0d y %0d..%0d (expect 1, 96..219, 56..143)",
                 box_en, box_x0, box_x1, box_y0, box_y1);
        axi_write(12'h000, 32'h0E);               // override, not visible
        send_frame(1);
        $display("override hidden: en=%b (expect 0)", box_en);
        $finish;
    end
endmodule
