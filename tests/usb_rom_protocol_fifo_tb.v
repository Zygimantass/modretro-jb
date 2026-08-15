`timescale 1ns/1ps

// Actual vendor usb_rx_buf scheduling into the slim protocol.  The PPX case
// covers the registered preview/replay corner; BEGIN plus raw bytes in a single
// USB packet proves that ready stalls do not consume, duplicate, or drop Q.
module usb_rom_protocol_fifo_tb;
    reg clk = 1'b0;
    reg reset = 1'b1;

    reg [3:0] usb_endpt = 4'd3;
    reg usb_rxact = 1'b0;
    reg usb_rxpktval = 1'b0;
    reg usb_rxval = 1'b0;
    reg [7:0] usb_rxdat = 8'd0;
    wire usb_rxrdy;
    wire fifo_valid;
    wire [7:0] fifo_data;
    wire protocol_ready;

    wire [7:0] legacy_data;
    wire legacy_valid;
    reg legacy_ready = 1'b1;
    wire [7:0] tx_data;
    wire tx_valid;
    reg tx_ready = 1'b1;
    wire session_active;
    wire begin_valid;
    wire [31:0] begin_size;
    wire [31:0] begin_crc32;
    wire write_valid;
    wire [31:0] write_addr;
    wire [7:0] write_data;
    reg write_ready = 1'b1;

    reg [7:0] packet [0:63];
    reg [7:0] accepted [0:127];
    reg [7:0] legacy_seen [0:7];
    reg [7:0] response [0:3];
    integer accepted_count = 0;
    integer legacy_count = 0;
    integer response_count = 0;
    integer write_count = 0;
    integer index;

    always #5 clk = ~clk;

    usb_rx_buf #(
        .P_ENDPOINT(3),
        .P_AFULL(400),
        .P_DSIZE(8),
        .P_ASIZE(9)
    ) rx_path (
        .i_clk(clk),
        .i_reset(reset),
        .i_usb_endpt(usb_endpt),
        .i_usb_rxact(usb_rxact),
        .i_usb_rxpktval(usb_rxpktval),
        .i_usb_rxval(usb_rxval),
        .i_usb_rxdat(usb_rxdat),
        .o_usb_rxrdy(usb_rxrdy),
        .i_ep_clk(clk),
        .i_ep_rx_rdy(protocol_ready),
        .o_ep_rx_dval(fifo_valid),
        .o_ep_rx_data(fifo_data)
    );

    usb_rom_protocol #(
        .INACTIVITY_CYCLES(24'd0)
    ) protocol (
        .clk(clk),
        .reset(reset),
        .rx_data(fifo_data),
        .rx_valid(fifo_valid),
        .rx_ready(protocol_ready),
        .legacy_data(legacy_data),
        .legacy_valid(legacy_valid),
        .legacy_ready(legacy_ready),
        .tx_data(tx_data),
        .tx_valid(tx_valid),
        .tx_ready(tx_ready),
        .session_active(session_active),
        .rom_valid(),
        .begin_valid(begin_valid),
        .begin_size(begin_size),
        .begin_crc32(begin_crc32),
        .begin_ready(1'b1),
        .write_valid(write_valid),
        .write_addr(write_addr),
        .write_data(write_data),
        .write_ready(write_ready),
        .commit_valid(),
        .commit_ready(1'b0),
        .commit_status(8'h00),
        .run_valid(),
        .run_ready(1'b0),
        .run_status(8'h00),
        .run_pulse(),
        .abort_pulse(),
        .release_pulse()
    );

    always @(posedge clk) begin
        if (fifo_valid && protocol_ready) begin
            accepted[accepted_count] <= fifo_data;
            accepted_count <= accepted_count + 1;
        end
        if (legacy_valid && legacy_ready) begin
            legacy_seen[legacy_count] <= legacy_data;
            legacy_count <= legacy_count + 1;
        end
        if (tx_valid && tx_ready && response_count < 4) begin
            response[response_count] <= tx_data;
            response_count <= response_count + 1;
        end
        if (write_valid && write_ready) begin
            if (write_addr !== write_count)
                $fatal(1, "raw write address %0d, expected %0d",
                       write_addr, write_count);
            if (write_data !== (8'h80 ^ write_count[7:0]))
                $fatal(1, "raw write data mismatch at %0d", write_count);
            write_count <= write_count + 1;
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

    task send_usb_packet;
        input integer length;
        integer position;
        begin
            @(negedge clk);
            usb_rxact = 1'b1;
            repeat (3) @(negedge clk);
            for (position = 0; position < length; position = position + 1) begin
                usb_rxval = 1'b1;
                usb_rxdat = packet[position];
                @(negedge clk);
            end
            usb_rxval = 1'b0;
            usb_rxpktval = 1'b1;
            @(negedge clk);
            usb_rxpktval = 1'b0;
            usb_rxact = 1'b0;
        end
    endtask

    task wait_response;
        input [7:0] opcode;
        integer guard;
        begin
            guard = 0;
            while (response_count < 4) begin
                @(posedge clk);
                guard = guard + 1;
                if (guard > 10000)
                    $fatal(1, "timeout waiting for endpoint response");
            end
            if (response[0] !== 8'h50 || response[1] !== 8'h52 ||
                response[2] !== (opcode | 8'h80) || response[3] !== 8'h00)
                $fatal(1, "bad compact endpoint response");
            @(negedge clk);
            response_count = 0;
        end
    endtask

    initial begin
        repeat (6) @(posedge clk);
        reset = 1'b0;

        packet[0] = 8'h50;
        packet[1] = 8'h50;
        packet[2] = 8'h58;
        send_usb_packet(3);
        while (legacy_count < 3)
            @(posedge clk);
        if (legacy_seen[0] !== 8'h50 || legacy_seen[1] !== 8'h50 ||
            legacy_seen[2] !== 8'h58)
            $fatal(1, "PPX claim mismatch replay failed");

        // Claim and QUERY in one USB packet.
        for (index = 0; index < 16; index = index + 1)
            packet[index] = claim_byte(index);
        packet[16] = 8'h51;
        send_usb_packet(17);
        wait_response(8'h51);
        if (!session_active)
            $fatal(1, "claim was lost through usb_rx_buf");

        // BEGIN metadata and 39 raw bytes are already queued while the parser
        // waits for/sends BEGIN ACK.  Every byte must later reach the mailbox.
        packet[0] = 8'h42;
        packet[1] = 8'h00;
        packet[2] = 8'h80;
        packet[3] = 8'h00;
        packet[4] = 8'h00;
        packet[5] = 8'h78;
        packet[6] = 8'h56;
        packet[7] = 8'h34;
        packet[8] = 8'h12;
        for (index = 0; index < 39; index = index + 1)
            packet[index + 9] = 8'h80 ^ index[7:0];
        send_usb_packet(48);
        wait_response(8'h42);
        while (write_count < 39)
            @(posedge clk);
        repeat (3) @(posedge clk);

        if (!begin_valid &&
            (begin_size !== 32'd32768 || begin_crc32 !== 32'h12345678))
            $fatal(1, "BEGIN metadata changed through endpoint path");
        if (accepted_count != 68)
            $fatal(1, "endpoint/parser accepted %0d bytes, expected 68",
                   accepted_count);

        // A cart-event reset applies to both the protocol and EP3 FIFOs.
        // Queue raw bytes behind a stalled mailbox, reset mid-session, and
        // prove none of that stale payload is replayed into the legacy route.
        @(negedge clk);
        write_ready = 1'b0;
        packet[0] = 8'he1;
        packet[1] = 8'he2;
        packet[2] = 8'he3;
        packet[3] = 8'he4;
        send_usb_packet(4);
        repeat (20) @(posedge clk);
        @(negedge clk);
        reset = 1'b1;
        repeat (3) @(posedge clk);
        @(negedge clk);
        reset = 1'b0;
        write_ready = 1'b1;
        repeat (40) @(posedge clk);
        if (legacy_count != 3)
            $fatal(1, "stale raw bytes leaked to legacy after FIFO reset");

        packet[0] = 8'h59;
        send_usb_packet(1);
        while (legacy_count < 4)
            @(posedge clk);
        if (legacy_seen[3] !== 8'h59)
            $fatal(1, "fresh legacy byte lost after FIFO reset");

        $display("PASS: usb_rx_buf preserves routing and flushes stale reset bytes");
        $finish;
    end

    initial begin
        repeat (200000) @(posedge clk);
        $fatal(1, "usb_rom_protocol_fifo_tb timeout");
    end
endmodule
