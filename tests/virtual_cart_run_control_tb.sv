`timescale 1ns/1ps

module virtual_cart_run_control_tb;
    reg usb_clk = 1'b0;
    reg hclk = 1'b0;
    always #5 usb_clk = ~usb_clk;
    always #7 hclk = ~hclk;

    reg usb_reset = 1'b1;
    reg hreset = 1'b1;
    reg upload_begin_usb = 1'b0;
    reg upload_abort_usb = 1'b0;
    reg upload_commit_ok_usb = 1'b0;
    reg run_pulse_usb = 1'b0;
    wire hold_usb;
    wire upload_ready_usb;
    wire run_ready_usb;
    wire core_hold_hclk;
    wire core_reset_hclk;
    wire virtual_enable_hclk;
    wire activate_pulse_hclk;

    virtual_cart_run_control #(.RESET_CYCLES(8)) dut(
        .usb_clk(usb_clk), .usb_reset(usb_reset),
        .upload_begin_usb(upload_begin_usb),
        .upload_abort_usb(upload_abort_usb),
        .upload_commit_ok_usb(upload_commit_ok_usb),
        .run_pulse_usb(run_pulse_usb),
        .hold_usb(hold_usb), .upload_ready_usb(upload_ready_usb),
        .run_ready_usb(run_ready_usb),
        .hclk(hclk), .hreset(hreset),
        .core_hold_hclk(core_hold_hclk),
        .core_reset_hclk(core_reset_hclk),
        .virtual_enable_hclk(virtual_enable_hclk),
        .activate_pulse_hclk(activate_pulse_hclk)
    );

    task automatic usb_pulse_begin;
        begin
            @(negedge usb_clk); upload_begin_usb = 1'b1;
            @(negedge usb_clk); upload_begin_usb = 1'b0;
        end
    endtask
    task automatic usb_pulse_commit;
        begin
            @(negedge usb_clk); upload_commit_ok_usb = 1'b1;
            @(negedge usb_clk); upload_commit_ok_usb = 1'b0;
        end
    endtask
    task automatic usb_pulse_run;
        begin
            @(negedge usb_clk); run_pulse_usb = 1'b1;
            @(negedge usb_clk); run_pulse_usb = 1'b0;
        end
    endtask
    task automatic usb_pulse_abort;
        begin
            @(negedge usb_clk); upload_abort_usb = 1'b1;
            @(negedge usb_clk); upload_abort_usb = 1'b0;
        end
    endtask

    integer reset_cycles_seen;
    reg saw_activate;
    integer activate_count;
    always @(posedge hclk) begin
        if (activate_pulse_hclk) begin
            saw_activate <= 1'b1;
            activate_count <= activate_count + 1;
        end
        if (core_reset_hclk)
            reset_cycles_seen <= reset_cycles_seen + 1;
    end

    initial begin
        reset_cycles_seen = 0;
        saw_activate = 1'b0;
        activate_count = 0;
        repeat (5) @(posedge usb_clk);
        usb_reset = 1'b0;
        hreset = 1'b0;

        usb_pulse_begin();
        wait (upload_ready_usb);
        if (!core_hold_hclk || virtual_enable_hclk)
            $fatal(1, "BEGIN did not safely hold the physical-cart session");

        usb_pulse_commit();
        if (virtual_enable_hclk)
            $fatal(1, "COMMIT switched cartridges before RUN");

        usb_pulse_run();
        wait (core_reset_hclk);
        if (run_ready_usb)
            $fatal(1, "RUN completed before the hclk reset sequence");
        if (core_hold_hclk)
            $fatal(1, "core clock remained held while reset needed CE pulses");
        wait (run_ready_usb);
        if (core_reset_hclk)
            $fatal(1, "RUN completion preceded reset deassertion");
        wait (!hold_usb);
        repeat (4) @(posedge hclk);
        if (!saw_activate || !virtual_enable_hclk || core_reset_hclk ||
            core_hold_hclk || reset_cycles_seen < 8)
            $fatal(1, "RUN did not atomically activate/reset/release");

        // Re-upload abort preserves the already-running virtual image.
        usb_pulse_begin();
        wait (upload_ready_usb);
        if (!virtual_enable_hclk || !core_hold_hclk)
            $fatal(1, "re-upload did not preserve the active virtual cart");
        usb_pulse_abort();
        wait (!hold_usb);
        repeat (4) @(posedge hclk);
        if (!virtual_enable_hclk || core_hold_hclk || core_reset_hclk)
            $fatal(1, "ABORT did not restore the prior virtual cart");

        // The first RUN leaves request/ack toggles odd.  USB disconnect starts
        // a new epoch, must preserve the running cart, and must not replay the
        // old RUN edge as another activation/reset.
        @(negedge usb_clk);
        usb_reset = 1'b1;
        repeat (10) @(posedge hclk);
        if (!virtual_enable_hclk || activate_count != 1 || core_reset_hclk)
            $fatal(1, "USB reset changed/restarted the running virtual cart");
        @(negedge usb_clk);
        usb_reset = 1'b0;
        repeat (8) @(posedge usb_clk);
        if (hold_usb || upload_ready_usb || run_ready_usb || activate_count != 1)
            $fatal(1, "USB reconnect exposed stale hold/run acknowledgement");

        // First post-reset BEGIN/COMMIT/RUN must complete exactly once.
        usb_pulse_begin();
        wait (upload_ready_usb);
        usb_pulse_commit();
        usb_pulse_run();
        wait (activate_count == 2);
        wait (run_ready_usb);
        wait (!hold_usb);
        repeat (4) @(posedge hclk);
        if (!virtual_enable_hclk || activate_count != 2 ||
            core_hold_hclk || core_reset_hclk)
            $fatal(1, "first reconnect RUN did not complete exactly once");

        // A cartridge event resets both halves of the virtual-cart control
        // epoch.  It intentionally returns to the physical cart, then a fresh
        // BEGIN/COMMIT/RUN must not see stale request or acknowledgement phase.
        @(negedge usb_clk);
        usb_reset = 1'b1;
        hreset = 1'b1;
        repeat (5) @(posedge hclk);
        hreset = 1'b0;
        repeat (3) @(posedge usb_clk);
        usb_reset = 1'b0;
        repeat (8) @(posedge usb_clk);
        if (virtual_enable_hclk || hold_usb || upload_ready_usb ||
            run_ready_usb || core_reset_hclk)
            $fatal(1, "common cart reset left stale run-control state");

        usb_pulse_begin();
        wait (upload_ready_usb);
        usb_pulse_commit();
        usb_pulse_run();
        wait (activate_count == 3);
        wait (run_ready_usb);
        wait (!hold_usb);
        repeat (4) @(posedge hclk);
        if (!virtual_enable_hclk || activate_count != 3 ||
            core_hold_hclk || core_reset_hclk)
            $fatal(1, "post-cart-reset RUN did not complete exactly once");

        $display("PASS: virtual cart BEGIN/COMMIT/RUN/ABORT and USB/cart reset-epoch sequencing");
        $finish;
    end
endmodule
