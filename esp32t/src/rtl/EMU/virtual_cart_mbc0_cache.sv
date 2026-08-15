// A compact one-BSRAM, direct-mapped cache for a 32 KiB MBC0 cartridge.
//
// The Game Boy side is synchronous to hclk.  A miss crosses to xclk, performs
// one 256-byte PSRAM burst, and crosses a completion toggle back.  `core_stall`
// must gate both ce and ce_2x for the entire Game Boy core; T80 WAIT alone is
// insufficient because OAM DMA and CGB HDMA also read the cartridge bus.
module virtual_cart_mbc0_cache(
    input  wire        hclk,
    input  wire        hreset,
    input  wire        enable,
    input  wire        core_hold,
    input  wire        invalidate,
    input  wire [14:0] cart_addr,
    input  wire        cart_rd,
    output wire [7:0]  cart_data,
    output wire        cart_data_valid,
    output wire        core_stall,
    output wire        idle,

    input  wire        xclk,
    input  wire        xreset,
    input  wire [22:0] rom_base,
    output reg         ps_req,
    output wire        ps_rnw,
    output reg  [22:0] ps_addr,
    output wire [15:0] ps_din,
    output wire [10:0] ps_burst_len,
    input  wire [15:0] ps_dout,
    input  wire        ps_dout_valid,
    input  wire        ps_done
);

    // Four 256-byte lines = 1 KiB = 512 16-bit words.  Wider refills reduce
    // sequential miss frequency while the four-entry tag store saves over a
    // hundred registers versus the original 32x64-byte organization.
    // Keep tags as explicit registers.  Gowin's full-design inference pass
    // crashes on the tiny resettable, dynamically indexed unpacked tag array.
    reg [4:0] line_tag0;
    reg [4:0] line_tag1;
    reg [4:0] line_tag2;
    reg [4:0] line_tag3;
    reg [3:0] line_valid;
    reg        miss_pending;
    reg        discard_pending;
    reg [14:0] miss_addr_h;
    reg        request_toggle_h;
    reg        response_toggle_x;

    wire [1:0] current_index = cart_addr[9:8];
    wire [4:0] current_tag = cart_addr[14:10];
    wire [4:0] current_line_tag = current_index == 2'd0 ? line_tag0 :
                                  current_index == 2'd1 ? line_tag1 :
                                  current_index == 2'd2 ? line_tag2 :
                                                          line_tag3;
    wire       current_hit = line_valid[current_index] &&
                             current_line_tag == current_tag;

    wire [31:0] data_ram_q;
    wire [15:0] data_q = data_ram_q[15:0];
    reg [13:0] data_q_word_addr;
    always @(posedge hclk) begin
        if (hreset) begin
            data_q_word_addr <= 14'h3fff;
        end else begin
            data_q_word_addr <= cart_addr[14:1];
        end
    end

    wire hit_data_ready = current_hit && data_q_word_addr == cart_addr[14:1];
    assign cart_data = cart_addr[0] ? data_q[15:8] : data_q[7:0];
    assign cart_data_valid = enable && cart_rd && hit_data_ready &&
                             !miss_pending;
    assign core_stall = enable && !core_hold && cart_rd &&
                        (!hit_data_ready || miss_pending);
    assign idle = !miss_pending;

    (* ASYNC_REG = "TRUE" *) reg response_sync1_h;
    (* ASYNC_REG = "TRUE" *) reg response_sync2_h;
    reg response_seen_h;
    wire response_arrived_h = response_sync2_h != response_seen_h;

    always @(posedge hclk) begin
        if (hreset) begin
            line_valid <= 4'd0;
            miss_pending <= 1'b0;
            discard_pending <= 1'b0;
            miss_addr_h <= 15'd0;
            request_toggle_h <= 1'b0;
            response_sync1_h <= 1'b0;
            response_sync2_h <= 1'b0;
            response_seen_h <= 1'b0;
            line_tag0 <= 5'd0;
            line_tag1 <= 5'd0;
            line_tag2 <= 5'd0;
            line_tag3 <= 5'd0;
        end else begin
            response_sync1_h <= response_toggle_x;
            response_sync2_h <= response_sync1_h;

            if (invalidate) begin
                line_valid <= 4'd0;
                if (miss_pending)
                    discard_pending <= 1'b1;
            end

            if (response_arrived_h) begin
                response_seen_h <= response_sync2_h;
                if (miss_pending) begin
                    miss_pending <= 1'b0;
                    if (!discard_pending && !invalidate) begin
                        line_valid[miss_addr_h[9:8]] <= 1'b1;
                        case (miss_addr_h[9:8])
                            2'd0: line_tag0 <= miss_addr_h[14:10];
                            2'd1: line_tag1 <= miss_addr_h[14:10];
                            2'd2: line_tag2 <= miss_addr_h[14:10];
                            2'd3: line_tag3 <= miss_addr_h[14:10];
                        endcase
                    end
                    discard_pending <= 1'b0;
                end
            end

            if (enable && !core_hold && !invalidate && cart_rd &&
                !current_hit && !miss_pending) begin
                miss_addr_h <= cart_addr;
                miss_pending <= 1'b1;
                discard_pending <= 1'b0;
                request_toggle_h <= ~request_toggle_h;
            end
        end
    end

    // The multi-bit address remains fixed from request until response.  The
    // two sampling registers settle before the synchronized toggle is acted on.
    (* ASYNC_REG = "TRUE" *) reg [14:0] miss_addr_sync1_x;
    (* ASYNC_REG = "TRUE" *) reg [14:0] miss_addr_sync2_x;
    (* ASYNC_REG = "TRUE" *) reg request_sync1_x;
    (* ASYNC_REG = "TRUE" *) reg request_sync2_x;
    reg request_seen_x;
    localparam X_IDLE = 1'b0;
    localparam X_REFILL = 1'b1;
    reg xstate;
    reg [14:0] refill_addr_x;
    reg [6:0] refill_word_count;

    // Gowin's inferred dual-clock RAM pass crashes when this cache is added to
    // the otherwise near-full design.  Instantiate the native simple dual-port
    // BSRAM explicitly: port A writes refill words in xclk, while port B reads
    // cached words synchronously in hclk.  At 16-bit width ADA[1:0] are byte
    // enables, so both must be asserted for each full-word refill write.
    wire [8:0] cache_read_word = {current_index, cart_addr[7:1]};
    wire [8:0] cache_write_word = {refill_addr_x[9:8], refill_word_count};
    wire cache_write_enable = !xreset && xstate == X_REFILL &&
                              ps_dout_valid;

    SDPB #(
        .READ_MODE(1'b0),
        .BIT_WIDTH_0(16),
        .BIT_WIDTH_1(16),
        .BLK_SEL_0(3'b000),
        .BLK_SEL_1(3'b000),
        .RESET_MODE("SYNC")
    ) u_cache_data_ram (
        .DO(data_ram_q),
        .DI({16'd0, ps_dout}),
        .BLKSELA(3'b000),
        .BLKSELB(3'b000),
        .ADA({1'b0, cache_write_word, 2'b00, 2'b11}),
        .ADB({1'b0, cache_read_word, 4'b0000}),
        .CLKA(xclk),
        .CLKB(hclk),
        .CEA(cache_write_enable),
        .CEB(1'b1),
        .OCE(1'b1),
        // Valid/tag state is reset separately, so the memory output register
        // does not need a high-fanout reset network.
        .RESET(1'b0)
    );

    assign ps_rnw = 1'b1;
    assign ps_din = 16'd0;
    assign ps_burst_len = 11'd256;

    always @(posedge xclk) begin
        if (xreset) begin
            miss_addr_sync1_x <= 15'd0;
            miss_addr_sync2_x <= 15'd0;
            request_sync1_x <= 1'b0;
            request_sync2_x <= 1'b0;
            request_seen_x <= 1'b0;
            response_toggle_x <= 1'b0;
            xstate <= X_IDLE;
            refill_addr_x <= 15'd0;
            refill_word_count <= 7'd0;
            ps_req <= 1'b0;
            ps_addr <= 23'd0;
        end else begin
            miss_addr_sync1_x <= miss_addr_h;
            miss_addr_sync2_x <= miss_addr_sync1_x;
            request_sync1_x <= request_toggle_h;
            request_sync2_x <= request_sync1_x;
            ps_req <= 1'b0;

            case (xstate)
                X_IDLE: begin
                    if (request_sync2_x != request_seen_x) begin
                        request_seen_x <= request_sync2_x;
                        refill_addr_x <= miss_addr_sync2_x;
                        refill_word_count <= 7'd0;
                        ps_addr <= rom_base +
                                   {8'd0, miss_addr_sync2_x[14:8], 8'd0};
                        ps_req <= 1'b1;
                        xstate <= X_REFILL;
                    end
                end

                X_REFILL: begin
                    if (ps_dout_valid) begin
                        refill_word_count <= refill_word_count + 1'b1;
                    end
                    if (ps_done) begin
                        response_toggle_x <= ~response_toggle_x;
                        xstate <= X_IDLE;
                    end
                end
            endcase
        end
    end

endmodule
