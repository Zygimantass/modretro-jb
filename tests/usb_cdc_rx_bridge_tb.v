`timescale 1ns/1ps

module usb_cdc_rx_bridge_tb;
    reg reset = 1'b1;
    reg usb_clk = 1'b0;
    reg gb_clk = 1'b0;
    reg bridge_enable = 1'b0;
    reg [7:0] cdc_rx_data = 8'd0;
    reg cdc_rx_valid = 1'b0;
    reg uart_tx_busy = 1'b0;
    reg gb_rx_ready = 1'b0;

    wire bridge_active_usb;
    wire cdc_rx_ready;
    wire [7:0] uart_rx_data;
    wire uart_rx_valid;
    wire [7:0] gb_rx_data;
    wire gb_rx_valid;
    reg uart_seen_while_bridging = 1'b0;

    always #5 usb_clk = ~usb_clk;
    always #7 gb_clk = ~gb_clk;

    always @(posedge usb_clk) begin
        if (bridge_active_usb && uart_rx_valid)
            uart_seen_while_bridging <= 1'b1;
    end

    usb_cdc_rx_bridge dut(
        .reset(reset),
        .usb_clk(usb_clk),
        .gb_clk(gb_clk),
        .bridge_enable(bridge_enable),
        .bridge_active_usb(bridge_active_usb),
        .cdc_rx_data(cdc_rx_data),
        .cdc_rx_valid(cdc_rx_valid),
        .cdc_rx_ready(cdc_rx_ready),
        .uart_rx_data(uart_rx_data),
        .uart_rx_valid(uart_rx_valid),
        .uart_tx_busy(uart_tx_busy),
        .gb_rx_data(gb_rx_data),
        .gb_rx_valid(gb_rx_valid),
        .gb_rx_ready(gb_rx_ready)
    );

    task send_cdc_byte;
        input [7:0] value;
        begin
            while (!cdc_rx_ready)
                @(posedge usb_clk);
            @(negedge usb_clk);
            cdc_rx_data = value;
            cdc_rx_valid = 1'b1;
            @(negedge usb_clk);
            cdc_rx_valid = 1'b0;
        end
    endtask

    task consume_gb_byte;
        input [7:0] expected;
        begin
            while (!gb_rx_valid)
                @(posedge gb_clk);
            if (gb_rx_data !== expected)
                $fatal(1, "expected GB byte %02x, got %02x", expected, gb_rx_data);
            gb_rx_ready = 1'b1;
            @(posedge gb_clk);
            #1 gb_rx_ready = 1'b0;
        end
    endtask

    initial begin
        repeat (4) @(posedge usb_clk);
        reset = 1'b0;

        fork
            begin
                @(posedge uart_rx_valid);
                if (uart_rx_data !== 8'h11)
                    $fatal(1, "stock UART route changed data");
            end
            send_cdc_byte(8'h11);
        join

        @(negedge gb_clk);
        bridge_enable = 1'b1;
        while (!bridge_active_usb)
            @(posedge usb_clk);

        send_cdc_byte(8'h42);
        send_cdc_byte(8'ha5);
        consume_gb_byte(8'h42);
        consume_gb_byte(8'ha5);

        // A disabled bridge starts a new session. Bytes queued before disable
        // must not leak into the next session.
        send_cdc_byte(8'hde);
        while (!gb_rx_valid)
            @(posedge gb_clk);

        if (uart_seen_while_bridging)
            $fatal(1, "custom bridge byte leaked to ESP32 UART");

        @(negedge gb_clk);
        bridge_enable = 1'b0;
        while (bridge_active_usb)
            @(posedge usb_clk);

        @(negedge gb_clk);
        bridge_enable = 1'b1;
        while (!bridge_active_usb)
            @(posedge usb_clk);
        repeat (8) @(posedge gb_clk);
        if (gb_rx_valid)
            $fatal(1, "disabled bridge replayed a stale byte");
        send_cdc_byte(8'h7e);
        consume_gb_byte(8'h7e);

        @(negedge gb_clk);
        bridge_enable = 1'b0;
        while (bridge_active_usb)
            @(posedge usb_clk);

        fork
            begin
                @(posedge uart_rx_valid);
                if (uart_rx_data !== 8'h33)
                    $fatal(1, "UART route did not recover after disabling bridge");
            end
            send_cdc_byte(8'h33);
        join

        $display("PASS: USB CDC routing and clock-domain bridge");
        $finish;
    end
endmodule
