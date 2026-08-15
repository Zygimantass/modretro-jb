`timescale 1ns/1ps

// Minimal USB CDC virtual-ROM loader.
//
// Before the claim token, bytes are transparently routed to the existing ESP
// UART / FF72 bridge.  The matching prefix is reconstructed during mismatch
// replay, so the router does not need a 16-byte buffer.
//
// Claim token:
//   "PARADIGM-ROM" 01 C3 5A A5
//
// Claimed command stream:
//   51                         QUERY
//   41                         ABORT
//   42 size:u32 crc32:u32      BEGIN (size must be exactly 32768)
//   52                         RUN
//   58                         RELEASE
//
// A successful BEGIN response is followed by exactly 32768 raw ROM bytes.
// The parser streams those bytes through write_* and automatically requests a
// backend COMMIT after the last byte.  The backend owns whole-image CRC and
// cartridge-header validation; its COMMIT status is returned as opcode C3.
//
// Every response is four bytes, allowing the host to skip stale UART bytes:
//   50 52 opcode|80 status             ("PR", opcode, status)
//
// This deliberately omits per-packet framing, CRC, offsets, and replay.  USB
// already provides reliable ordered delivery, and removing those layers is
// required to fit beside the nearly-full Game Boy design.

module usb_rom_protocol #(
    parameter [31:0] MAX_ROM_SIZE = 32'd32768,
    parameter [31:0] REQUIRED_ROM_SIZE = 32'd32768,
    // At the default pClk this is roughly 0.25--0.5 seconds.  It is long
    // enough for backend handshakes but lets a new host recover a raw transfer.
    parameter [23:0] INACTIVITY_CYCLES = 24'hffffff
)(
    input             clk,
    input             reset,

    input      [7:0]  rx_data,
    input             rx_valid,
    output reg        rx_ready,

    output reg [7:0]  legacy_data,
    output reg        legacy_valid,
    input             legacy_ready,

    output reg [7:0]  tx_data,
    output reg        tx_valid,
    input             tx_ready,

    output reg        session_active,
    output reg        rom_valid,

    output reg        begin_valid,
    output     [31:0] begin_size,
    output reg [31:0] begin_crc32,
    input             begin_ready,

    output reg        write_valid,
    output     [31:0] write_addr,
    output reg [7:0]  write_data,
    input             write_ready,

    output reg        commit_valid,
    input             commit_ready,
    input      [7:0]  commit_status,

    output reg        run_valid,
    input             run_ready,
    input      [7:0]  run_status,
    output reg        run_pulse,
    output reg        abort_pulse,
    output reg        release_pulse
);

    localparam [7:0] OP_QUERY   = 8'h51; // Q
    localparam [7:0] OP_ABORT   = 8'h41; // A
    localparam [7:0] OP_BEGIN   = 8'h42; // B
    localparam [7:0] OP_COMMIT  = 8'h43; // C, device-generated
    localparam [7:0] OP_RUN     = 8'h52; // R
    localparam [7:0] OP_RELEASE = 8'h58; // X

    localparam [7:0] STATUS_OK         = 8'h00;
    localparam [7:0] STATUS_BAD_OPCODE = 8'h02;
    localparam [7:0] STATUS_BAD_STATE  = 8'h03;
    localparam [7:0] STATUS_BAD_SIZE   = 8'h07;

    localparam [3:0] S_LEGACY_SCAN   = 4'd0;
    localparam [3:0] S_LEGACY_REPLAY = 4'd1;
    localparam [3:0] S_LEGACY_GAP    = 4'd2;
    localparam [3:0] S_COMMAND       = 4'd3;
    localparam [3:0] S_BEGIN_META    = 4'd4;
    localparam [3:0] S_WAIT_BEGIN    = 4'd5;
    localparam [3:0] S_ROM_STREAM    = 4'd6;
    localparam [3:0] S_WAIT_LAST     = 4'd7;
    localparam [3:0] S_WAIT_COMMIT   = 4'd8;
    localparam [3:0] S_WAIT_RUN      = 4'd9;
    localparam [3:0] S_RESPONSE      = 4'd10;

    reg [3:0] state;

    reg [4:0] claim_position;
    reg [4:0] replay_index;
    reg [4:0] replay_count;
    reg [7:0] replay_mismatch_data;
    reg       replay_has_mismatch;
    reg       replay_restart_with_p;

    reg [3:0] begin_index;
    reg       begin_size_bad;
    reg [14:0] byte_count;
    reg [14:0] write_address;
    reg       run_started;

    reg [7:0] response_opcode;
    reg [7:0] response_status;
    reg [1:0] response_index;
    reg [3:0] response_next_state;
    reg       response_releases_session;

    reg [23:0] inactivity_counter;

    wire rx_fire = rx_valid && rx_ready;
    wire tx_fire = tx_valid && tx_ready;

    assign begin_size = 32'd32768;
    assign write_addr = {17'd0, write_address};

    function [7:0] claim_byte;
        input [4:0] index;
        begin
            case (index)
                5'd0:  claim_byte = 8'h50; // P
                5'd1:  claim_byte = 8'h41; // A
                5'd2:  claim_byte = 8'h52; // R
                5'd3:  claim_byte = 8'h41; // A
                5'd4:  claim_byte = 8'h44; // D
                5'd5:  claim_byte = 8'h49; // I
                5'd6:  claim_byte = 8'h47; // G
                5'd7:  claim_byte = 8'h4d; // M
                5'd8:  claim_byte = 8'h2d; // -
                5'd9:  claim_byte = 8'h52; // R
                5'd10: claim_byte = 8'h4f; // O
                5'd11: claim_byte = 8'h4d; // M
                5'd12: claim_byte = 8'h01;
                5'd13: claim_byte = 8'hc3;
                5'd14: claim_byte = 8'h5a;
                5'd15: claim_byte = 8'ha5;
                default: claim_byte = 8'h00;
            endcase
        end
    endfunction

    task start_response;
        input [7:0] opcode_value;
        input [7:0] status_value;
        input [3:0] next_state_value;
        input       release_value;
        begin
            response_opcode <= opcode_value | 8'h80;
            response_status <= status_value;
            response_index <= 2'd0;
            response_next_state <= next_state_value;
            response_releases_session <= release_value;
            state <= S_RESPONSE;
        end
    endtask

    always @* begin
        rx_ready = 1'b0;
        legacy_data = rx_data;
        legacy_valid = 1'b0;
        tx_data = 8'h00;
        tx_valid = state == S_RESPONSE;

        case (state)
            S_LEGACY_SCAN: begin
                if (claim_position == 0 &&
                    (!rx_valid || rx_data != claim_byte(5'd0))) begin
                    legacy_valid = rx_valid;
                    rx_ready = legacy_ready;
                end else begin
                    rx_ready = 1'b1;
                end
            end

            S_LEGACY_REPLAY: begin
                legacy_valid = replay_index < replay_count;
                if (replay_has_mismatch &&
                    replay_index + 5'd1 == replay_count)
                    legacy_data = replay_mismatch_data;
                else
                    legacy_data = claim_byte(replay_index);
            end

            S_COMMAND,
            S_BEGIN_META: rx_ready = 1'b1;

            S_ROM_STREAM: rx_ready = !write_valid || write_ready;

            S_RESPONSE: begin
                case (response_index)
                    2'd0: tx_data = 8'h50; // P
                    2'd1: tx_data = 8'h52; // R
                    2'd2: tx_data = response_opcode;
                    2'd3: tx_data = response_status;
                    default: tx_data = 8'h00;
                endcase
            end

            default: ;
        endcase
    end

    always @(posedge clk or posedge reset) begin
        if (reset) begin
            state <= S_LEGACY_SCAN;
            claim_position <= 5'd0;
            replay_index <= 5'd0;
            replay_count <= 5'd0;
            replay_mismatch_data <= 8'd0;
            replay_has_mismatch <= 1'b0;
            replay_restart_with_p <= 1'b0;
            begin_index <= 4'd0;
            begin_size_bad <= 1'b0;
            begin_crc32 <= 32'd0;
            byte_count <= 15'd0;
            write_address <= 15'd0;
            run_started <= 1'b0;
            response_opcode <= 8'd0;
            response_status <= 8'd0;
            response_index <= 2'd0;
            response_next_state <= S_COMMAND;
            response_releases_session <= 1'b0;
            inactivity_counter <= 24'd0;
            session_active <= 1'b0;
            rom_valid <= 1'b0;
            begin_valid <= 1'b0;
            write_valid <= 1'b0;
            write_data <= 8'd0;
            commit_valid <= 1'b0;
            run_valid <= 1'b0;
            run_pulse <= 1'b0;
            abort_pulse <= 1'b0;
            release_pulse <= 1'b0;
        end else begin
            run_pulse <= 1'b0;
            abort_pulse <= 1'b0;
            release_pulse <= 1'b0;

            if (write_valid && write_ready)
                write_valid <= 1'b0;

            if (!session_active || rx_fire || tx_fire ||
                (begin_valid && begin_ready) ||
                (commit_valid && commit_ready) ||
                (run_valid && run_ready)) begin
                inactivity_counter <= 24'd0;
            end else if (INACTIVITY_CYCLES != 0 &&
                         inactivity_counter != INACTIVITY_CYCLES) begin
                inactivity_counter <= inactivity_counter + 24'd1;
            end

            if (session_active && INACTIVITY_CYCLES != 0 &&
                inactivity_counter >= INACTIVITY_CYCLES - 1'b1) begin
                abort_pulse <= 1'b1;
                release_pulse <= 1'b1;
                session_active <= 1'b0;
                rom_valid <= 1'b0;
                begin_valid <= 1'b0;
                write_valid <= 1'b0;
                commit_valid <= 1'b0;
                run_valid <= 1'b0;
                run_started <= 1'b0;
                claim_position <= 5'd0;
                state <= S_LEGACY_SCAN;
            end else begin
                case (state)
                    S_LEGACY_SCAN: begin
                        if (rx_fire) begin
                            if (claim_position == 0) begin
                                if (rx_data == claim_byte(5'd0))
                                    claim_position <= 5'd1;
                            end else if (rx_data == claim_byte(claim_position)) begin
                                if (claim_position == 5'd15) begin
                                    claim_position <= 5'd0;
                                    session_active <= 1'b1;
                                    state <= S_COMMAND;
                                end else begin
                                    claim_position <= claim_position + 5'd1;
                                end
                            end else begin
                                replay_index <= 5'd0;
                                if (rx_data == claim_byte(5'd0)) begin
                                    replay_count <= claim_position;
                                    replay_has_mismatch <= 1'b0;
                                    replay_restart_with_p <= 1'b1;
                                end else begin
                                    replay_count <= claim_position + 5'd1;
                                    replay_mismatch_data <= rx_data;
                                    replay_has_mismatch <= 1'b1;
                                    replay_restart_with_p <= 1'b0;
                                end
                                claim_position <= 5'd0;
                                state <= S_LEGACY_REPLAY;
                            end
                        end
                    end

                    S_LEGACY_REPLAY: begin
                        if (legacy_valid && legacy_ready) begin
                            if (replay_index + 5'd1 == replay_count) begin
                                replay_index <= 5'd0;
                                replay_count <= 5'd0;
                                replay_has_mismatch <= 1'b0;
                                if (replay_restart_with_p)
                                    claim_position <= 5'd1;
                                else
                                    claim_position <= 5'd0;
                                replay_restart_with_p <= 1'b0;
                                // Let usb_rx_buf's unconsumed preview dval
                                // disappear before accepting the candidate P.
                                state <= S_LEGACY_GAP;
                            end else begin
                                replay_index <= replay_index + 5'd1;
                            end
                        end
                    end

                    S_LEGACY_GAP: state <= S_LEGACY_SCAN;

                    S_COMMAND: begin
                        if (rx_fire) begin
                            case (rx_data)
                                OP_QUERY: begin
                                    start_response(
                                        OP_QUERY,
                                        STATUS_OK,
                                        S_COMMAND,
                                        1'b0
                                    );
                                end

                                OP_ABORT: begin
                                    abort_pulse <= 1'b1;
                                    rom_valid <= 1'b0;
                                    begin_valid <= 1'b0;
                                    write_valid <= 1'b0;
                                    commit_valid <= 1'b0;
                                    run_valid <= 1'b0;
                                    run_started <= 1'b0;
                                    start_response(
                                        OP_ABORT,
                                        STATUS_OK,
                                        S_COMMAND,
                                        1'b0
                                    );
                                end

                                OP_BEGIN: begin
                                    begin_index <= 4'd0;
                                    begin_size_bad <= 1'b0;
                                    begin_crc32 <= 32'd0;
                                    rom_valid <= 1'b0;
                                    state <= S_BEGIN_META;
                                end

                                OP_RUN: begin
                                    if (!rom_valid) begin
                                        start_response(
                                            OP_RUN,
                                            STATUS_BAD_STATE,
                                            S_COMMAND,
                                            1'b0
                                        );
                                    end else begin
                                        run_valid <= 1'b1;
                                        run_started <= 1'b0;
                                        state <= S_WAIT_RUN;
                                    end
                                end

                                OP_RELEASE: begin
                                    abort_pulse <= 1'b1;
                                    rom_valid <= 1'b0;
                                    start_response(
                                        OP_RELEASE,
                                        STATUS_OK,
                                        S_LEGACY_SCAN,
                                        1'b1
                                    );
                                end

                                default: begin
                                    start_response(
                                        rx_data,
                                        STATUS_BAD_OPCODE,
                                        S_COMMAND,
                                        1'b0
                                    );
                                end
                            endcase
                        end
                    end

                    S_BEGIN_META: begin
                        if (rx_fire) begin
                            case (begin_index)
                                4'd0: if (rx_data != 8'h00)
                                    begin_size_bad <= 1'b1;
                                4'd1: if (rx_data != 8'h80)
                                    begin_size_bad <= 1'b1;
                                4'd2: if (rx_data != 8'h00)
                                    begin_size_bad <= 1'b1;
                                4'd3: if (rx_data != 8'h00)
                                    begin_size_bad <= 1'b1;
                                4'd4: begin_crc32[7:0] <= rx_data;
                                4'd5: begin_crc32[15:8] <= rx_data;
                                4'd6: begin_crc32[23:16] <= rx_data;
                                4'd7: begin_crc32[31:24] <= rx_data;
                                default: ;
                            endcase

                            if (begin_index == 4'd7) begin
                                if (begin_size_bad) begin
                                    start_response(
                                        OP_BEGIN,
                                        STATUS_BAD_SIZE,
                                        S_COMMAND,
                                        1'b0
                                    );
                                end else begin
                                    begin_valid <= 1'b1;
                                    state <= S_WAIT_BEGIN;
                                end
                            end else begin
                                begin_index <= begin_index + 4'd1;
                            end
                        end
                    end

                    S_WAIT_BEGIN: begin
                        if (begin_valid && begin_ready) begin
                            begin_valid <= 1'b0;
                            byte_count <= 15'd0;
                            start_response(
                                OP_BEGIN,
                                STATUS_OK,
                                S_ROM_STREAM,
                                1'b0
                            );
                        end
                    end

                    S_ROM_STREAM: begin
                        if (rx_fire) begin
                            write_address <= byte_count;
                            write_data <= rx_data;
                            write_valid <= 1'b1;
                            if (&byte_count) begin
                                state <= S_WAIT_LAST;
                            end else begin
                                byte_count <= byte_count + 15'd1;
                            end
                        end
                    end

                    S_WAIT_LAST: begin
                        if (write_valid && write_ready) begin
                            commit_valid <= 1'b1;
                            state <= S_WAIT_COMMIT;
                        end
                    end

                    S_WAIT_COMMIT: begin
                        if (commit_valid && commit_ready) begin
                            commit_valid <= 1'b0;
                            if (commit_status == STATUS_OK) begin
                                rom_valid <= 1'b1;
                                start_response(
                                    OP_COMMIT,
                                    STATUS_OK,
                                    S_COMMAND,
                                    1'b0
                                );
                            end else begin
                                rom_valid <= 1'b0;
                                start_response(
                                    OP_COMMIT,
                                    commit_status,
                                    S_COMMAND,
                                    1'b0
                                );
                            end
                        end
                    end

                    S_WAIT_RUN: begin
                        if (run_valid && !run_started) begin
                            run_pulse <= 1'b1;
                            run_started <= 1'b1;
                        end
                        if (run_valid && run_started && run_ready) begin
                            run_valid <= 1'b0;
                            run_started <= 1'b0;
                            // The backend consumes candidate_pending when the
                            // h-domain transition completes.  A second RUN
                            // therefore has no eligible candidate and must be
                            // rejected locally instead of waiting forever.
                            rom_valid <= 1'b0;
                            start_response(
                                OP_RUN,
                                run_status,
                                S_COMMAND,
                                1'b0
                            );
                        end
                    end

                    S_RESPONSE: begin
                        if (tx_fire) begin
                            if (response_index == 2'd3) begin
                                response_index <= 2'd0;
                                if (response_releases_session) begin
                                    session_active <= 1'b0;
                                    release_pulse <= 1'b1;
                                    claim_position <= 5'd0;
                                end
                                state <= response_next_state;
                            end else begin
                                response_index <= response_index + 2'd1;
                            end
                        end
                    end

                    default: begin
                        state <= S_LEGACY_SCAN;
                        session_active <= 1'b0;
                        rom_valid <= 1'b0;
                        begin_valid <= 1'b0;
                        write_valid <= 1'b0;
                        commit_valid <= 1'b0;
                        run_valid <= 1'b0;
                        run_started <= 1'b0;
                    end
                endcase
            end
        end
    end

endmodule

// Drop EP3 traffic around a cartridge-event reset until the host has stopped
// transmitting for a continuous quiet interval.  Resetting the endpoint FIFO
// flushes bytes that were already queued, but a two-cycle cart-reset pulse can
// occur in the middle of a USB packet; without this guard, the packet tail can
// arrive after reset and be mistaken for legacy ESP/FF72 traffic.
//
// base_reset is the normal USB/startup reset and leaves the route available.
// external_reset is the synchronized cartridge-event reset and starts the
// quarantine.  The top level forces EP3 RX ready while active, suppresses RX
// valid into the router, and suppresses EP3 TX valid.
module usb_rom_ep3_quarantine #(
    parameter [23:0] QUIET_CYCLES = 24'hffffff
)(
    input            clk,
    input            base_reset,
    input            external_reset,
    input            rx_valid,
    output reg       active
);
    reg [23:0] quiet_count;

    always @(posedge clk) begin
        if (base_reset) begin
            active <= 1'b0;
            quiet_count <= 24'd0;
        end else if (external_reset) begin
            active <= 1'b1;
            quiet_count <= 24'd0;
        end else if (active) begin
            if (rx_valid) begin
                quiet_count <= 24'd0;
            end else if (QUIET_CYCLES == 0 ||
                         quiet_count >= QUIET_CYCLES - 1'b1) begin
                active <= 1'b0;
                quiet_count <= 24'd0;
            end else begin
                quiet_count <= quiet_count + 24'd1;
            end
        end else begin
            quiet_count <= 24'd0;
        end
    end
endmodule
