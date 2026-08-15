// USB ROM upload backend for the volatile virtual cartridge.
//
// The protocol parser is intentionally outside this module.  A caller supplies
// one start pulse, a ready/valid byte stream, and one finish pulse.  This block
// packs bytes into 16-bit PSRAM writes, validates a 32 KiB MBC0 image, and only
// then publishes the inactive slot as committed.  Single-word writes trade a
// little PSRAM command overhead for hundreds of scarce CLS that a 64-byte
// staging register file consumed in the already 94%-full design.
module virtual_cart_rom_loader #(
    parameter [22:0] ROM_SLOT0_BASE = 23'h020000,
    parameter [22:0] ROM_SLOT1_BASE = 23'h028000,
    parameter [31:0] MBC0_ROM_SIZE  = 32'd32768
)(
    input  wire        xclk,
    input  wire        xreset,

    input  wire        start,
    input  wire [31:0] start_size,
    input  wire [31:0] start_crc32,
    input  wire [22:0] active_base,

    input  wire [7:0]  data,
    input  wire        data_valid,
    output wire        data_ready,
    input  wire        finish,
    input  wire        abort,

    output reg         busy,
    output reg         done,
    output reg         commit_ok,
    output reg         error,
    output reg  [3:0]  error_code,
    output reg  [22:0] committed_base,
    output wire [31:0] running_crc32,
    output wire [31:0] next_offset,

    // One future MultiPortRamCtrl write port.  Requests are pulses; the
    // arbiter latches them.  Each request writes one packed 16-bit word.
    output reg         ps_req,
    output wire        ps_rnw,
    output reg  [22:0] ps_addr,
    output wire [15:0] ps_din,
    output wire [10:0] ps_burst_len,
    input  wire        ps_write_next,
    input  wire        ps_done
);

    localparam [2:0] ST_IDLE      = 3'd0;
    localparam [2:0] ST_RECEIVE   = 3'd1;
    localparam [2:0] ST_WRITE_REQ = 3'd2;
    localparam [2:0] ST_WRITE     = 3'd3;
    localparam [2:0] ST_FINALIZE  = 3'd4;
    localparam [2:0] ST_ABORT_DRAIN = 3'd5;

    localparam [3:0] ERR_NONE            = 4'd0;
    localparam [3:0] ERR_START_SIZE      = 4'd1;
    localparam [3:0] ERR_ABORTED         = 4'd2;
    localparam [3:0] ERR_TRANSFER_SIZE   = 4'd3;
    localparam [3:0] ERR_CRC32           = 4'd4;
    localparam [3:0] ERR_NINTENDO_LOGO   = 4'd5;
    localparam [3:0] ERR_CARTRIDGE_TYPE  = 4'd6;
    localparam [3:0] ERR_ROM_SIZE        = 4'd7;
    localparam [3:0] ERR_HEADER_CHECKSUM = 4'd8;
    localparam [3:0] ERR_RAM_SIZE        = 4'd9;

    reg [2:0] state;
    reg [22:0] staging_base;
    reg [31:0] expected_crc32;
    reg [31:0] crc_state;
    reg [3:0]  crc_bits_left;
    reg        crc_busy;
    reg        finish_pending;

    // Byte zero is the low byte at an even PSRAM address.
    reg [15:0] staging_word;
    reg        staging_low_valid;
    reg [15:0] ps_din_reg;
    reg [15:0] next_offset_count;

    reg        logo_ok;
    reg [7:0]  cart_type;
    reg [7:0]  header_rom_size;
    reg [7:0]  header_ram_size;
    reg [7:0]  header_checksum;
    reg [7:0]  expected_header_checksum;

    wire accept_byte = data_valid && data_ready;

    assign data_ready = busy && state == ST_RECEIVE && !finish_pending &&
                        !crc_busy &&
                        next_offset_count < 16'h8000;
    assign running_crc32 = crc_state ^ 32'hffffffff;
    assign next_offset = {16'd0, next_offset_count};
    assign ps_rnw = 1'b0;
    assign ps_din = ps_din_reg;
    assign ps_burst_len = 11'd2;

    // One reflected CRC-32 bit per xclk.  USB is far slower than eight xclk
    // cycles per payload byte, and the serial form avoids an eight-deep XOR
    // network in an already logic-constrained device.
    function automatic [31:0] crc32_bit;
        input [31:0] value;
        begin
            crc32_bit = value[0] ? ((value >> 1) ^ 32'hedb88320) :
                                   (value >> 1);
        end
    endfunction

    function automatic [7:0] nintendo_logo_byte;
        input [5:0] index;
        begin
            case (index)
                6'd0:  nintendo_logo_byte = 8'hce;
                6'd1:  nintendo_logo_byte = 8'hed;
                6'd2:  nintendo_logo_byte = 8'h66;
                6'd3:  nintendo_logo_byte = 8'h66;
                6'd4:  nintendo_logo_byte = 8'hcc;
                6'd5:  nintendo_logo_byte = 8'h0d;
                6'd6:  nintendo_logo_byte = 8'h00;
                6'd7:  nintendo_logo_byte = 8'h0b;
                6'd8:  nintendo_logo_byte = 8'h03;
                6'd9:  nintendo_logo_byte = 8'h73;
                6'd10: nintendo_logo_byte = 8'h00;
                6'd11: nintendo_logo_byte = 8'h83;
                6'd12: nintendo_logo_byte = 8'h00;
                6'd13: nintendo_logo_byte = 8'h0c;
                6'd14: nintendo_logo_byte = 8'h00;
                6'd15: nintendo_logo_byte = 8'h0d;
                6'd16: nintendo_logo_byte = 8'h00;
                6'd17: nintendo_logo_byte = 8'h08;
                6'd18: nintendo_logo_byte = 8'h11;
                6'd19: nintendo_logo_byte = 8'h1f;
                6'd20: nintendo_logo_byte = 8'h88;
                6'd21: nintendo_logo_byte = 8'h89;
                6'd22: nintendo_logo_byte = 8'h00;
                6'd23: nintendo_logo_byte = 8'h0e;
                6'd24: nintendo_logo_byte = 8'hdc;
                6'd25: nintendo_logo_byte = 8'hcc;
                6'd26: nintendo_logo_byte = 8'h6e;
                6'd27: nintendo_logo_byte = 8'he6;
                6'd28: nintendo_logo_byte = 8'hdd;
                6'd29: nintendo_logo_byte = 8'hdd;
                6'd30: nintendo_logo_byte = 8'hd9;
                6'd31: nintendo_logo_byte = 8'h99;
                6'd32: nintendo_logo_byte = 8'hbb;
                6'd33: nintendo_logo_byte = 8'hbb;
                6'd34: nintendo_logo_byte = 8'h67;
                6'd35: nintendo_logo_byte = 8'h63;
                6'd36: nintendo_logo_byte = 8'h6e;
                6'd37: nintendo_logo_byte = 8'h0e;
                6'd38: nintendo_logo_byte = 8'hec;
                6'd39: nintendo_logo_byte = 8'hcc;
                6'd40: nintendo_logo_byte = 8'hdd;
                6'd41: nintendo_logo_byte = 8'hdc;
                6'd42: nintendo_logo_byte = 8'h99;
                6'd43: nintendo_logo_byte = 8'h9f;
                6'd44: nintendo_logo_byte = 8'hbb;
                6'd45: nintendo_logo_byte = 8'hb9;
                6'd46: nintendo_logo_byte = 8'h33;
                6'd47: nintendo_logo_byte = 8'h3e;
                default: nintendo_logo_byte = 8'h00;
            endcase
        end
    endfunction

    always @(posedge xclk) begin
        if (xreset) begin
            state <= ST_IDLE;
            busy <= 1'b0;
            done <= 1'b0;
            commit_ok <= 1'b0;
            error <= 1'b0;
            error_code <= ERR_NONE;
            committed_base <= ROM_SLOT0_BASE;
            staging_base <= ROM_SLOT1_BASE;
            expected_crc32 <= 32'd0;
            crc_state <= 32'hffffffff;
            crc_bits_left <= 4'd0;
            crc_busy <= 1'b0;
            finish_pending <= 1'b0;
            staging_word <= 16'd0;
            staging_low_valid <= 1'b0;
            ps_din_reg <= 16'd0;
            next_offset_count <= 16'd0;
            logo_ok <= 1'b1;
            cart_type <= 8'hff;
            header_rom_size <= 8'hff;
            header_ram_size <= 8'hff;
            header_checksum <= 8'd0;
            expected_header_checksum <= 8'hff;
            ps_req <= 1'b0;
            ps_addr <= 23'd0;
        end else begin
            done <= 1'b0;
            commit_ok <= 1'b0;
            error <= 1'b0;
            ps_req <= 1'b0;

            if (crc_busy) begin
                crc_state <= crc32_bit(crc_state);
                if (crc_bits_left == 4'd1) begin
                    crc_bits_left <= 4'd0;
                    crc_busy <= 1'b0;
                end else begin
                    crc_bits_left <= crc_bits_left - 1'b1;
                end
            end

            if (abort && busy && state != ST_ABORT_DRAIN) begin
                finish_pending <= 1'b0;
                crc_bits_left <= 4'd0;
                crc_busy <= 1'b0;
                // MultiPortRamCtrl transactions are non-preemptive.  Keep
                // ownership (and valid ps_din words) until an already-issued
                // burst completes; otherwise its done pulse could be mistaken
                // for a cache refill after ABORT releases the Game Boy.
                if (state == ST_WRITE && !ps_done) begin
                    state <= ST_ABORT_DRAIN;
                    error_code <= ERR_ABORTED;
                end else begin
                    state <= ST_IDLE;
                    busy <= 1'b0;
                    done <= 1'b1;
                    error <= 1'b1;
                    error_code <= ERR_ABORTED;
                    staging_low_valid <= 1'b0;
                end
            end else begin
                case (state)
                    ST_IDLE: begin
                        if (start) begin
                            if (start_size != MBC0_ROM_SIZE) begin
                                done <= 1'b1;
                                error <= 1'b1;
                                error_code <= ERR_START_SIZE;
                            end else begin
                                state <= ST_RECEIVE;
                                busy <= 1'b1;
                                error_code <= ERR_NONE;
                                expected_crc32 <= start_crc32;
                                staging_base <= (active_base == ROM_SLOT0_BASE) ?
                                                ROM_SLOT1_BASE : ROM_SLOT0_BASE;
                                crc_state <= 32'hffffffff;
                                crc_bits_left <= 4'd0;
                                crc_busy <= 1'b0;
                                finish_pending <= 1'b0;
                                staging_word <= 16'd0;
                                staging_low_valid <= 1'b0;
                                next_offset_count <= 16'd0;
                                logo_ok <= 1'b1;
                                cart_type <= 8'hff;
                                header_rom_size <= 8'hff;
                                header_ram_size <= 8'hff;
                                header_checksum <= 8'd0;
                                expected_header_checksum <= 8'hff;
                            end
                        end
                    end

                    ST_RECEIVE: begin
                        if (accept_byte) begin
                            if (!staging_low_valid) begin
                                staging_word[7:0] <= data;
                                staging_low_valid <= 1'b1;
                            end else begin
                                staging_word[15:8] <= data;
                                state <= ST_WRITE_REQ;
                            end

                            crc_state <= crc_state ^ {24'd0, data};
                            crc_bits_left <= 4'd8;
                            crc_busy <= 1'b1;
                            next_offset_count <= next_offset_count + 1'b1;

                            if (next_offset_count >= 16'h0104 &&
                                next_offset_count <= 16'h0133 &&
                                data != nintendo_logo_byte(next_offset_count[5:0] - 6'd4))
                                logo_ok <= 1'b0;
                            if (next_offset_count >= 16'h0134 &&
                                next_offset_count <= 16'h014c)
                                header_checksum <= header_checksum - data - 1'b1;
                            if (next_offset_count == 16'h0147)
                                cart_type <= data;
                            if (next_offset_count == 16'h0148)
                                header_rom_size <= data;
                            if (next_offset_count == 16'h0149)
                                header_ram_size <= data;
                            if (next_offset_count == 16'h014d)
                                expected_header_checksum <= data;
                        end

                        if (finish) begin
                            finish_pending <= 1'b1;
                            // Finishing on the byte that fills the final word is
                            // legal.  Any other partial burst is a size error.
                            if (accept_byte && staging_low_valid) begin
                                // ST_WRITE_REQ was selected above.
                            end else if (!accept_byte && !staging_low_valid &&
                                         next_offset_count == 16'h8000) begin
                                state <= ST_FINALIZE;
                            end else begin
                                state <= ST_IDLE;
                                busy <= 1'b0;
                                done <= 1'b1;
                                error <= 1'b1;
                                error_code <= ERR_TRANSFER_SIZE;
                                finish_pending <= 1'b0;
                                staging_low_valid <= 1'b0;
                            end
                        end
                    end

                    ST_WRITE_REQ: begin
                        ps_addr <= staging_base +
                                   {7'd0, next_offset_count} - 23'd2;
                        ps_req <= 1'b1;
                        ps_din_reg <= staging_word;
                        state <= ST_WRITE;
                        if (finish)
                            finish_pending <= 1'b1;
                    end

                    ST_WRITE: begin
                        if (finish)
                            finish_pending <= 1'b1;
                        if (ps_done) begin
                            staging_low_valid <= 1'b0;
                            if (finish_pending || finish) begin
                                finish_pending <= 1'b0;
                                if (next_offset_count == 16'h8000)
                                    state <= ST_FINALIZE;
                                else begin
                                    state <= ST_IDLE;
                                    busy <= 1'b0;
                                    done <= 1'b1;
                                    error <= 1'b1;
                                    error_code <= ERR_TRANSFER_SIZE;
                                end
                            end else begin
                                state <= ST_RECEIVE;
                            end
                        end
                    end

                    ST_FINALIZE: begin
                        // Normally the final PSRAM write gives the serial CRC
                        // ample time to drain.  Waiting here also makes FINISH
                        // safe if a zero-latency memory model is used.
                        if (!crc_busy) begin
                            state <= ST_IDLE;
                            busy <= 1'b0;
                            done <= 1'b1;
                            finish_pending <= 1'b0;
                            if (next_offset_count != 16'h8000) begin
                                error <= 1'b1;
                                error_code <= ERR_TRANSFER_SIZE;
                            end else if ((crc_state ^ 32'hffffffff) != expected_crc32) begin
                                error <= 1'b1;
                                error_code <= ERR_CRC32;
                            end else if (!logo_ok) begin
                                error <= 1'b1;
                                error_code <= ERR_NINTENDO_LOGO;
                            end else if (cart_type != 8'h00) begin
                                error <= 1'b1;
                                error_code <= ERR_CARTRIDGE_TYPE;
                            end else if (header_rom_size != 8'h00) begin
                                error <= 1'b1;
                                error_code <= ERR_ROM_SIZE;
                            end else if (header_ram_size != 8'h00) begin
                                error <= 1'b1;
                                error_code <= ERR_RAM_SIZE;
                            end else if (header_checksum != expected_header_checksum) begin
                                error <= 1'b1;
                                error_code <= ERR_HEADER_CHECKSUM;
                            end else begin
                                commit_ok <= 1'b1;
                                committed_base <= staging_base;
                                error_code <= ERR_NONE;
                            end
                        end
                    end

                    ST_ABORT_DRAIN: begin
                        if (ps_done) begin
                            state <= ST_IDLE;
                            busy <= 1'b0;
                            done <= 1'b1;
                            error <= 1'b1;
                            error_code <= ERR_ABORTED;
                            staging_low_valid <= 1'b0;
                        end
                    end

                    default: begin
                        state <= ST_IDLE;
                        busy <= 1'b0;
                    end
                endcase
            end
        end
    end

endmodule
