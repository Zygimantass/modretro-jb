`timescale 1ns/1ps

module virtual_cart_reset_sync_tb;
    reg clk = 1'b0;
    always #7 clk = ~clk;

    reg async_reset = 1'b1;
    wire reset_out;

    virtual_cart_reset_sync dut(
        .clk(clk),
        .async_reset(async_reset),
        .reset_out(reset_out)
    );

    task automatic check_narrow_pulse;
        input integer phase;
        integer asserted_edges;
        begin
            wait (!reset_out);
            @(posedge clk);
            #(phase);
            async_reset = 1'b1;
            #0.5;
            if (!reset_out)
                $fatal(1, "phase %0d reset did not assert asynchronously", phase);
            async_reset = 1'b0;

            asserted_edges = 0;
            while (reset_out && asserted_edges < 4) begin
                @(posedge clk);
                #1;
                if (reset_out)
                    asserted_edges = asserted_edges + 1;
            end
            if (asserted_edges != 1 || reset_out)
                $fatal(1,
                       "phase %0d reset was not synchronously released after two edges (held=%0d)",
                       phase, asserted_edges);
        end
    endtask

    integer phase;
    initial begin
        repeat (2) @(posedge clk);
        async_reset = 1'b0;
        repeat (3) @(posedge clk);
        #1;
        if (reset_out)
            $fatal(1, "power-up reset did not release");

        // Sweep a 0.5 ns assertion through every phase of the 14 ns clock.
        // Pulses wholly between clock edges must still be caught.
        for (phase = 1; phase <= 13; phase = phase + 1)
            check_narrow_pulse(phase);

        $display("PASS: async reset catches phase-swept narrow pulses and sync releases");
        $finish;
    end
endmodule
