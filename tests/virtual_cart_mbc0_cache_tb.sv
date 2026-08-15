`timescale 1ns/1ps

// Focused functional model of the GW5A SDPB configuration used by the cache.
// In particular, it models ADA[1:0] as the byte write enables at 16-bit width,
// so this test catches an incorrect primitive address/enable mapping.
module SDPB #(
    parameter READ_MODE = 1'b0,
    parameter BIT_WIDTH_0 = 32,
    parameter BIT_WIDTH_1 = 32,
    parameter [2:0] BLK_SEL_0 = 3'b000,
    parameter [2:0] BLK_SEL_1 = 3'b000,
    parameter RESET_MODE = "SYNC"
)(
    output reg  [31:0] DO,
    input  wire [31:0] DI,
    input  wire [2:0]  BLKSELA,
    input  wire [2:0]  BLKSELB,
    input  wire [13:0] ADA,
    input  wire [13:0] ADB,
    input  wire        CLKA,
    input  wire        CLKB,
    input  wire        CEA,
    input  wire        CEB,
    input  wire        OCE,
    input  wire        RESET
);
    reg [15:0] memory [0:1023];

    initial begin
        DO = 32'd0;
        if (BIT_WIDTH_0 != 16 || BIT_WIDTH_1 != 16)
            $fatal(1, "test SDPB model only supports 16-bit ports");
    end

    always @(posedge CLKA) begin
        if (CEA && BLKSELA == BLK_SEL_0) begin
            if (ADA[0])
                memory[ADA[13:4]][7:0] <= DI[7:0];
            if (ADA[1])
                memory[ADA[13:4]][15:8] <= DI[15:8];
        end
    end

    always @(posedge CLKB) begin
        if (RESET)
            DO <= 32'd0;
        else if (CEB && BLKSELB == BLK_SEL_1) begin
            DO[15:0] <= memory[ADB[13:4]];
            DO[31:16] <= 16'd0;
        end
    end
endmodule

module virtual_cart_mbc0_cache_tb;
    reg hclk = 1'b0;
    reg xclk = 1'b0;
    always #7 hclk = ~hclk;
    always #5 xclk = ~xclk;

    reg hreset = 1'b1;
    reg xreset = 1'b1;
    reg enable = 1'b0;
    reg core_hold = 1'b0;
    reg invalidate = 1'b0;
    reg [14:0] cart_addr = 0;
    reg cart_rd = 1'b0;
    wire [7:0] cart_data;
    wire cart_data_valid;
    wire core_stall;
    wire idle;

    reg [22:0] rom_base = 23'h020000;
    wire ps_req;
    wire ps_rnw;
    wire [22:0] ps_addr;
    wire [15:0] ps_din;
    wire [10:0] ps_burst_len;
    reg [15:0] ps_dout = 0;
    reg ps_dout_valid = 1'b0;
    reg ps_done = 1'b0;
    integer request_count = 0;

    virtual_cart_mbc0_cache dut(
        .hclk(hclk), .hreset(hreset), .enable(enable),
        .core_hold(core_hold), .invalidate(invalidate),
        .cart_addr(cart_addr), .cart_rd(cart_rd),
        .cart_data(cart_data), .cart_data_valid(cart_data_valid),
        .core_stall(core_stall), .idle(idle),
        .xclk(xclk), .xreset(xreset), .rom_base(rom_base),
        .ps_req(ps_req), .ps_rnw(ps_rnw), .ps_addr(ps_addr),
        .ps_din(ps_din), .ps_burst_len(ps_burst_len),
        .ps_dout(ps_dout), .ps_dout_valid(ps_dout_valid),
        .ps_done(ps_done)
    );

    function automatic [7:0] memory_byte;
        input [22:0] address;
        begin
            memory_byte = address[7:0] ^ address[15:8] ^ 8'h5a;
        end
    endfunction

    integer word_index;
    reg [22:0] request_base;
    initial begin
        forever begin
            @(posedge ps_req);
            request_count = request_count + 1;
            request_base = ps_addr;
            if (ps_rnw !== 1'b1 || ps_burst_len !== 11'd256 || ps_addr[7:0] != 0)
                $fatal(1, "bad cache refill request");
            repeat (3) @(posedge xclk);
            for (word_index = 0; word_index < 128; word_index = word_index + 1) begin
                @(negedge xclk);
                ps_dout = {
                    memory_byte(request_base + word_index*2 + 1),
                    memory_byte(request_base + word_index*2)
                };
                ps_dout_valid = 1'b1;
                ps_done = word_index == 127;
            end
            @(negedge xclk);
            ps_dout_valid = 1'b0;
            ps_done = 1'b0;
        end
    end

    task automatic read_and_check;
        input [14:0] address;
        integer timeout;
        reg [7:0] expected;
        begin
            expected = memory_byte(rom_base + address);
            @(negedge hclk);
            cart_addr = address;
            cart_rd = 1'b1;
            timeout = 0;
            while (!cart_data_valid && timeout < 300) begin
                @(posedge hclk);
                #1;
                timeout = timeout + 1;
            end
            if (!cart_data_valid)
                $fatal(1, "cache read timed out at %04x", address);
            if (cart_data !== expected)
                $fatal(1, "cache read %04x expected %02x got %02x",
                       address, expected, cart_data);
            @(negedge hclk);
            cart_rd = 1'b0;
        end
    endtask

    integer saved_requests;
    initial begin
        repeat (6) @(posedge hclk);
        hreset = 1'b0;
        xreset = 1'b0;
        enable = 1'b1;

        @(negedge hclk);
        cart_addr = 15'h0123;
        cart_rd = 1'b1;
        #1;
        if (!core_stall)
            $fatal(1, "cold miss did not immediately stall the core");
        cart_rd = 1'b0;
        read_and_check(15'h0123);
        if (request_count != 1)
            $fatal(1, "cold miss did not issue exactly one refill");

        // Other bytes in the same 256-byte line are hits.  A new synchronous
        // word may briefly stall until the BSRAM output register catches up,
        // but it must not issue another PSRAM request.
        saved_requests = request_count;
        read_and_check(15'h0100);
        read_and_check(15'h013f);
        if (request_count != saved_requests)
            $fatal(1, "same-line hit caused a refill");

        // 0x0900 has the same cache index as 0x0100 but a different tag.
        read_and_check(15'h0900);
        if (request_count != saved_requests + 1)
            $fatal(1, "tag conflict did not refill");

        // RUN invalidates while the core is held.  The old data must not be
        // reused after release.
        @(negedge hclk);
        core_hold = 1'b1;
        invalidate = 1'b1;
        @(negedge hclk);
        invalidate = 1'b0;
        core_hold = 1'b0;
        saved_requests = request_count;
        read_and_check(15'h0900);
        if (request_count != saved_requests + 1)
            $fatal(1, "invalidate did not force a refill");

        if (!idle)
            $fatal(1, "cache did not return idle");
        $display("PASS: MBC0 cache misses, hits, conflicts, stalls, and invalidation");
        $finish;
    end
endmodule
