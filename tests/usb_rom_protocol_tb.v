`timescale 1ns/1ps

module usb_rom_protocol_tb;
    reg clk = 1'b0;
    reg reset = 1'b1;

    reg [7:0] rx_data = 8'd0;
    reg rx_valid = 1'b0;
    wire rx_ready;
    wire [7:0] legacy_data;
    wire legacy_valid;
    reg legacy_ready = 1'b1;
    wire [7:0] tx_data;
    wire tx_valid;
    reg tx_ready = 1'b1;

    wire session_active;
    wire rom_valid;
    wire begin_valid;
    wire [31:0] begin_size;
    wire [31:0] begin_crc32;
    reg begin_ready = 1'b1;
    wire write_valid;
    wire [31:0] write_addr;
    wire [7:0] write_data;
    reg write_ready = 1'b1;
    wire commit_valid;
    reg commit_ready = 1'b1;
    reg [7:0] commit_status = 8'd0;
    wire run_valid;
    reg run_ready = 1'b0;
    reg [7:0] run_status = 8'd0;
    wire run_pulse;
    wire abort_pulse;
    wire release_pulse;

    reg [7:0] legacy_seen [0:15];
    reg [7:0] response [0:3];
    integer legacy_count = 0;
    integer write_count = 0;
    integer begin_count = 0;
    integer commit_count = 0;
    integer run_count = 0;
    integer abort_count = 0;
    integer release_count = 0;
    integer index;

    reg write_was_stalled = 1'b0;
    reg [31:0] stalled_write_addr = 32'd0;
    reg [7:0] stalled_write_data = 8'd0;

    always #5 clk = ~clk;

    usb_rom_protocol #(
        .INACTIVITY_CYCLES(24'd1000)
    ) dut (
        .clk(clk),
        .reset(reset),
        .rx_data(rx_data),
        .rx_valid(rx_valid),
        .rx_ready(rx_ready),
        .legacy_data(legacy_data),
        .legacy_valid(legacy_valid),
        .legacy_ready(legacy_ready),
        .tx_data(tx_data),
        .tx_valid(tx_valid),
        .tx_ready(tx_ready),
        .session_active(session_active),
        .rom_valid(rom_valid),
        .begin_valid(begin_valid),
        .begin_size(begin_size),
        .begin_crc32(begin_crc32),
        .begin_ready(begin_ready),
        .write_valid(write_valid),
        .write_addr(write_addr),
        .write_data(write_data),
        .write_ready(write_ready),
        .commit_valid(commit_valid),
        .commit_ready(commit_ready),
        .commit_status(commit_status),
        .run_valid(run_valid),
        .run_ready(run_ready),
        .run_status(run_status),
        .run_pulse(run_pulse),
        .abort_pulse(abort_pulse),
        .release_pulse(release_pulse)
    );

    function [7:0] rom_byte;
        input integer address;
        begin
            rom_byte = address[7:0] ^ address[14:7] ^ 8'ha5;
        end
    endfunction

    always @(posedge clk) begin
        if (legacy_valid && legacy_ready) begin
            legacy_seen[legacy_count] <= legacy_data;
            legacy_count <= legacy_count + 1;
        end
        if (begin_valid && begin_ready)
            begin_count <= begin_count + 1;
        if (write_valid && write_ready) begin
            if (write_addr !== write_count)
                $fatal(1, "write address %0d, expected %0d",
                       write_addr, write_count);
            if (write_data !== rom_byte(write_count))
                $fatal(1, "write data %02x at %0d, expected %02x",
                       write_data, write_count, rom_byte(write_count));
            write_count <= write_count + 1;
        end
        if (commit_valid && commit_ready)
            commit_count <= commit_count + 1;
        if (run_pulse)
            run_count <= run_count + 1;
        if (abort_pulse)
            abort_count <= abort_count + 1;
        if (release_pulse)
            release_count <= release_count + 1;

        if (write_valid && !write_ready) begin
            if (write_was_stalled &&
                (write_addr !== stalled_write_addr ||
                 write_data !== stalled_write_data))
                $fatal(1, "write mailbox changed while stalled");
            write_was_stalled <= 1'b1;
            stalled_write_addr <= write_addr;
            stalled_write_data <= write_data;
        end else begin
            write_was_stalled <= 1'b0;
        end
    end

    function [7:0] claim_byte;
        input integer position;
        begin
            case (position)
                0: claim_byte = 8'h50;
                1: claim_byte = 8'h41;
                2: claim_byte = 8'h52;
                3: claim_byte = 8'h41;
                4: claim_byte = 8'h44;
                5: claim_byte = 8'h49;
                6: claim_byte = 8'h47;
                7: claim_byte = 8'h4d;
                8: claim_byte = 8'h2d;
                9: claim_byte = 8'h52;
                10: claim_byte = 8'h4f;
                11: claim_byte = 8'h4d;
                12: claim_byte = 8'h01;
                13: claim_byte = 8'hc3;
                14: claim_byte = 8'h5a;
                15: claim_byte = 8'ha5;
                default: claim_byte = 8'h00;
            endcase
        end
    endfunction

    task send_rx_byte;
        input [7:0] value;
        integer guard;
        begin
            @(negedge clk);
            rx_data = value;
            rx_valid = 1'b1;
            guard = 0;
            @(posedge clk);
            while (!rx_ready) begin
                @(posedge clk);
                guard = guard + 1;
                if (guard > 5000)
                    $fatal(1, "timeout sending %02x in state %0d",
                           value, dut.state);
            end
            @(negedge clk);
            rx_valid = 1'b0;
        end
    endtask

    task send_claim;
        integer position;
        begin
            for (position = 0; position < 16; position = position + 1)
                send_rx_byte(claim_byte(position));
            while (!session_active)
                @(posedge clk);
        end
    endtask

    task send_u32;
        input [31:0] value;
        begin
            send_rx_byte(value[7:0]);
            send_rx_byte(value[15:8]);
            send_rx_byte(value[23:16]);
            send_rx_byte(value[31:24]);
        end
    endtask

    task send_begin;
        input [31:0] size_value;
        input [31:0] crc_value;
        begin
            send_rx_byte(8'h42);
            send_u32(size_value);
            send_u32(crc_value);
        end
    endtask

    task receive_response;
        input [7:0] expected_opcode;
        input [7:0] expected_status;
        integer count;
        integer guard;
        begin
            count = 0;
            guard = 0;
            while (count < 4) begin
                @(posedge clk);
                if (tx_valid && tx_ready) begin
                    response[count] = tx_data;
                    count = count + 1;
                end
                guard = guard + 1;
                if (guard > 5000)
                    $fatal(1, "timeout receiving compact response");
            end
            if (response[0] !== 8'h50 || response[1] !== 8'h52 ||
                response[2] !== (expected_opcode | 8'h80) ||
                response[3] !== expected_status)
                $fatal(1, "bad response %02x %02x %02x %02x",
                       response[0], response[1], response[2], response[3]);
        end
    endtask

    initial begin
        repeat (5) @(posedge clk);
        reset = 1'b0;

        // Transparent legacy routing and the overlapping-P replay corner.
        send_rx_byte(8'h11);
        send_rx_byte(8'h50);
        send_rx_byte(8'h50);
        send_rx_byte(8'h58);
        while (legacy_count < 4)
            @(posedge clk);
        if (legacy_seen[0] !== 8'h11 || legacy_seen[1] !== 8'h50 ||
            legacy_seen[2] !== 8'h50 || legacy_seen[3] !== 8'h58)
            $fatal(1, "legacy replay was not byte-exact");

        send_claim;

        // Compact responses remain stable under EP3 IN backpressure.
        tx_ready = 1'b0;
        send_rx_byte(8'h51);
        while (!tx_valid)
            @(posedge clk);
        repeat (6) @(posedge clk);
        @(negedge clk);
        tx_ready = 1'b1;
        receive_response(8'h51, 8'h00);

        send_rx_byte(8'h7e);
        receive_response(8'h7e, 8'h02);

        // BEGIN is fixed to 32 KiB and does not reach the backend otherwise.
        send_begin(32'd32767, 32'h12345678);
        receive_response(8'h42, 8'h07);
        if (begin_count != 0)
            $fatal(1, "bad-sized BEGIN reached backend");

        begin_ready = 1'b0;
        send_begin(32'd32768, 32'h89abcdef);
        while (!begin_valid)
            @(posedge clk);
        if (begin_size !== 32'd32768 || begin_crc32 !== 32'h89abcdef)
            $fatal(1, "BEGIN metadata mismatch");
        repeat (8) @(posedge clk);
        if (tx_valid)
            $fatal(1, "BEGIN ACK preceded backend readiness");
        @(negedge clk);
        begin_ready = 1'b1;
        receive_response(8'h42, 8'h00);
        if (begin_count != 1)
            $fatal(1, "BEGIN backend handshake count is wrong");

        // The complete ROM is a raw ordered stream.  Exercise the one-byte
        // mailbox under backpressure without any packet CRC/staging RAM.
        commit_ready = 1'b0;
        for (index = 0; index < 32768; index = index + 1) begin
            if (index == 100) begin
                write_ready = 1'b0;
                fork
                    begin
                        repeat (12) @(posedge clk);
                        @(negedge clk);
                        write_ready = 1'b1;
                    end
                    begin
                        send_rx_byte(rom_byte(index));
                    end
                join
            end else begin
                send_rx_byte(rom_byte(index));
            end
        end
        while (!commit_valid)
            @(posedge clk);
        if (write_count != 32768)
            $fatal(1, "backend received %0d ROM bytes", write_count);
        repeat (8) @(posedge clk);
        if (tx_valid)
            $fatal(1, "COMMIT ACK preceded backend validation");
        @(negedge clk);
        commit_ready = 1'b1;
        receive_response(8'h43, 8'h00);
        if (!rom_valid || commit_count != 1)
            $fatal(1, "successful COMMIT did not make candidate valid");

        // RUN starts once and ACKs only after the synchronized h-domain reset
        // completion pulse represented by run_ready.
        send_rx_byte(8'h52);
        while (!run_valid || run_count != 1)
            @(posedge clk);
        repeat (10) @(posedge clk);
        if (tx_valid || run_count != 1)
            $fatal(1, "RUN completed early or started more than once");
        @(negedge clk);
        run_ready = 1'b1;
        @(negedge clk);
        run_ready = 1'b0;
        receive_response(8'h52, 8'h00);
        if (run_valid)
            $fatal(1, "RUN request remained active after completion");

        // The committed candidate was consumed by RUN.  Repeating RUN must
        // fail immediately rather than waiting on an ineligible backend.
        send_rx_byte(8'h52);
        receive_response(8'h52, 8'h03);
        if (run_count != 1 || run_valid)
            $fatal(1, "second RUN reached backend or remained active");

        // Cart-event reset must abandon the claimed session and allow a fresh
        // claim plus BEGIN after a completed RUN.
        @(negedge clk);
        reset = 1'b1;
        repeat (3) @(posedge clk);
        @(negedge clk);
        reset = 1'b0;
        if (session_active || rom_valid || begin_valid || commit_valid ||
            run_valid || write_valid)
            $fatal(1, "mid-session reset left protocol state active");

        send_claim;
        send_rx_byte(8'h51);
        receive_response(8'h51, 8'h00);
        send_begin(32'd32768, 32'h76543210);
        receive_response(8'h42, 8'h00);
        if (begin_count != 2)
            $fatal(1, "fresh BEGIN was not accepted after reset");

        // Reset out of the incomplete raw stream, then verify RELEASE and
        // timeout both unconditionally free the backend hold.
        @(negedge clk);
        reset = 1'b1;
        repeat (2) @(posedge clk);
        @(negedge clk);
        reset = 1'b0;
        send_claim;
        send_rx_byte(8'h58);
        receive_response(8'h58, 8'h00);
        while (session_active)
            @(posedge clk);

        send_claim;
        while (session_active)
            @(posedge clk);
        repeat (2) @(posedge clk);
        if (abort_count < 2 || release_count < 2)
            $fatal(1, "release/timeout did not free backend hold");

        $display("PASS: slim raw USB ROM protocol and reset recovery");
        $finish;
    end

    initial begin
        repeat (1000000) @(posedge clk);
        $fatal(1, "usb_rom_protocol_tb timeout");
    end
endmodule
