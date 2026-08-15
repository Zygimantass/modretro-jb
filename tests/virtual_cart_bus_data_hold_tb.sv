`timescale 1ns/1ps

module virtual_cart_bus_data_hold_tb;
    reg hclk = 1'b0;
    always #5 hclk = ~hclk;

    reg reset_n = 1'b0;
    reg core_reset = 1'b0;
    reg [7:0] data_in = 8'd0;
    reg data_valid = 1'b0;
    wire [7:0] cart_data;

    virtual_cart_bus_data_hold dut(
        .hclk(hclk),
        .reset_n(reset_n),
        .core_reset(core_reset),
        .data_in(data_in),
        .data_valid(data_valid),
        .cart_data(cart_data)
    );

    initial begin
        repeat (2) @(posedge hclk);
        reset_n = 1'b1;
        #1;
        if (cart_data !== 8'hff)
            $fatal(1, "open bus did not initialize to ff");

        // A valid ROM read must be visible immediately and then retained.
        @(negedge hclk);
        data_in = 8'h42;
        data_valid = 1'b1;
        #1;
        if (cart_data !== 8'h42)
            $fatal(1, "live valid ROM data was not selected");
        @(posedge hclk);
        @(negedge hclk);
        data_valid = 1'b0;
        data_in = 8'ha5; // Model the cache RAM alias while reading A000.
        #1;
        if (cart_data !== 8'h42)
            $fatal(1, "absent cart RAM leaked aliased cache data");

        core_reset = 1'b1;
        @(posedge hclk);
        #1;
        core_reset = 1'b0;
        if (cart_data !== 8'hff)
            $fatal(1, "RUN reset did not clear held open-bus data");

        $display("PASS: virtual cart holds last valid ROM byte for absent RAM");
        $finish;
    end
endmodule
