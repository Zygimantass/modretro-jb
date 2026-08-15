`timescale 1ns/1ps

module usb_rom_ep3_quarantine_tb;
    reg clk = 1'b0;
    reg base_reset = 1'b1;
    reg external_reset = 1'b0;
    reg ep3_rx_valid = 1'b0;
    reg protocol_rx_ready = 1'b0;
    reg selected_tx_valid = 1'b1;
    wire quarantine_active;

    wire protocol_rx_valid = ep3_rx_valid & !quarantine_active;
    wire ep3_rx_ready = quarantine_active ? 1'b1 : protocol_rx_ready;
    wire ep3_tx_valid = selected_tx_valid & !quarantine_active;

    always #5 clk = ~clk;

    usb_rom_ep3_quarantine #(
        .QUIET_CYCLES(24'd4)
    ) dut (
        .clk(clk),
        .base_reset(base_reset),
        .external_reset(external_reset),
        .rx_valid(ep3_rx_valid),
        .active(quarantine_active)
    );

    task expect_quarantined;
        begin
            #1;
            if (!quarantine_active || protocol_rx_valid || !ep3_rx_ready ||
                ep3_tx_valid)
                $fatal(1, "EP3 traffic was not suppressed during quarantine");
        end
    endtask

    initial begin
        repeat (3) @(posedge clk);
        @(negedge clk);
        base_reset = 1'b0;
        protocol_rx_ready = 1'b1;
        ep3_rx_valid = 1'b1;
        #1;
        if (quarantine_active || !protocol_rx_valid || !ep3_rx_ready ||
            !ep3_tx_valid)
            $fatal(1, "base reset did not restore normal EP3 routing");

        // A cart event suppresses both directions and drains RX regardless of
        // protocol backpressure.
        @(negedge clk);
        protocol_rx_ready = 1'b0;
        external_reset = 1'b1;
        @(posedge clk);
        @(negedge clk);
        external_reset = 1'b0;
        expect_quarantined;

        // Packet-tail bytes reset the quiet timer.  Gaps shorter than the
        // configured interval must not reopen the legacy route.
        repeat (3) begin
            @(negedge clk);
            ep3_rx_valid = 1'b0;
            repeat (3) begin
                @(posedge clk);
                expect_quarantined;
            end
            @(negedge clk);
            ep3_rx_valid = 1'b1;
            @(posedge clk);
            expect_quarantined;
        end

        // Four consecutive quiet cycles release the gate, never three.
        @(negedge clk);
        ep3_rx_valid = 1'b0;
        repeat (3) begin
            @(posedge clk);
            expect_quarantined;
        end
        @(posedge clk);
        #1;
        if (quarantine_active)
            $fatal(1, "quarantine did not release after the quiet interval");
        if (protocol_rx_valid || ep3_rx_ready || !ep3_tx_valid)
            $fatal(1, "EP3 routing did not return to normal after quiet");

        // A new cart event re-arms the guard; a normal USB/startup reset clears
        // it immediately because that reset already owns the whole endpoint.
        @(negedge clk);
        external_reset = 1'b1;
        @(posedge clk);
        @(negedge clk);
        external_reset = 1'b0;
        expect_quarantined;
        base_reset = 1'b1;
        @(posedge clk);
        #1;
        if (quarantine_active)
            $fatal(1, "base reset did not clear quarantine");

        $display("PASS: EP3 cart-reset quarantine drains tails until quiet");
        $finish;
    end

    initial begin
        repeat (1000) @(posedge clk);
        $fatal(1, "usb_rom_ep3_quarantine_tb timeout");
    end
endmodule
