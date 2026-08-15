// Catch even a sub-cycle asynchronous reset assertion and release it only
// after two clean edges of the destination clock.  CART_DET's memrst pulse is
// generated in xclk and can otherwise fall entirely between hclk/pClk edges.
module virtual_cart_reset_sync(
    input  wire clk,
    input  wire async_reset,
    output wire reset_out
);
    (* ASYNC_REG = "TRUE" *) reg [1:0] reset_pipe = 2'b11;

    always @(posedge clk or posedge async_reset) begin
        if (async_reset)
            reset_pipe <= 2'b11;
        else
            reset_pipe <= {reset_pipe[0], 1'b0};
    end

    assign reset_out = reset_pipe[1];
endmodule

// Cross-clock hold/commit/run sequencing for dynamic virtual cartridges.
//
// BEGIN stops the complete Game Boy core but leaves the currently active
// physical/virtual cartridge untouched.  ABORT releases that same cartridge.
// COMMIT_OK only marks a validated candidate.  RUN emits one activation pulse,
// clocks the core while reset is asserted, then releases it on the new image.
module virtual_cart_run_control #(
    parameter integer RESET_CYCLES = 32
)(
    input  wire usb_clk,
    input  wire usb_reset,
    input  wire upload_begin_usb,
    input  wire upload_abort_usb,
    input  wire upload_commit_ok_usb,
    input  wire run_pulse_usb,
    output wire hold_usb,
    output wire upload_ready_usb,
    output wire run_ready_usb,

    input  wire hclk,
    input  wire hreset,
    output reg  core_hold_hclk,
    output reg  core_reset_hclk,
    output reg  virtual_enable_hclk,
    output reg  activate_pulse_hclk
);

    reg hold_request_usb;
    reg candidate_pending_usb;
    reg run_inflight_usb;
    reg run_request_toggle_usb;
    reg run_complete_usb;

    (* ASYNC_REG = "TRUE" *) reg hold_ack_sync1_usb;
    (* ASYNC_REG = "TRUE" *) reg hold_ack_sync2_usb;
    (* ASYNC_REG = "TRUE" *) reg run_ack_sync1_usb;
    (* ASYNC_REG = "TRUE" *) reg run_ack_sync2_usb;
    reg run_ack_seen_usb;
    reg run_ack_toggle_hclk;

    assign hold_usb = hold_request_usb;
    assign upload_ready_usb = hold_request_usb && hold_ack_sync2_usb &&
                              !run_inflight_usb;
    // The protocol emits run_pulse_usb once, then keeps run_valid asserted
    // until this completion pulse.  It must not report success merely because
    // a candidate is eligible; success means the hclk reset sequence finished.
    assign run_ready_usb = run_complete_usb;
    wire run_eligible_usb = upload_ready_usb && candidate_pending_usb;

    always @(posedge usb_clk) begin
        if (usb_reset) begin
            hold_request_usb <= 1'b0;
            candidate_pending_usb <= 1'b0;
            run_inflight_usb <= 1'b0;
            run_request_toggle_usb <= 1'b0;
            run_complete_usb <= 1'b0;
            hold_ack_sync1_usb <= 1'b0;
            hold_ack_sync2_usb <= 1'b0;
            run_ack_sync1_usb <= 1'b0;
            run_ack_sync2_usb <= 1'b0;
            run_ack_seen_usb <= 1'b0;
        end else begin
            run_complete_usb <= 1'b0;
            hold_ack_sync1_usb <= core_hold_hclk;
            hold_ack_sync2_usb <= hold_ack_sync1_usb;
            run_ack_sync1_usb <= run_ack_toggle_hclk;
            run_ack_sync2_usb <= run_ack_sync1_usb;

            if (run_ack_sync2_usb != run_ack_seen_usb) begin
                run_ack_seen_usb <= run_ack_sync2_usb;
                if (run_inflight_usb) begin
                    run_complete_usb <= 1'b1;
                    run_inflight_usb <= 1'b0;
                    hold_request_usb <= 1'b0;
                    candidate_pending_usb <= 1'b0;
                end
            end

            if (upload_begin_usb && !hold_request_usb && !run_inflight_usb) begin
                hold_request_usb <= 1'b1;
                candidate_pending_usb <= 1'b0;
            end

            if (upload_commit_ok_usb && upload_ready_usb)
                candidate_pending_usb <= 1'b1;

            if (run_pulse_usb && run_eligible_usb && !run_inflight_usb) begin
                run_request_toggle_usb <= ~run_request_toggle_usb;
                run_inflight_usb <= 1'b1;
            end

            if (upload_abort_usb && hold_request_usb && !run_inflight_usb) begin
                hold_request_usb <= 1'b0;
                candidate_pending_usb <= 1'b0;
            end
        end
    end

    (* ASYNC_REG = "TRUE" *) reg hold_request_sync1_h;
    (* ASYNC_REG = "TRUE" *) reg hold_request_sync2_h;
    (* ASYNC_REG = "TRUE" *) reg run_request_sync1_h;
    (* ASYNC_REG = "TRUE" *) reg run_request_sync2_h;
    reg run_request_seen_h;
    (* ASYNC_REG = "TRUE" *) reg usb_reset_sync1_h;
    (* ASYNC_REG = "TRUE" *) reg usb_reset_sync2_h;
    localparam [1:0] H_NORMAL       = 2'd0;
    localparam [1:0] H_RESET_RUN    = 2'd1;
    localparam [1:0] H_RELEASE_WAIT = 2'd2;
    localparam integer RESET_COUNT_WIDTH =
        (RESET_CYCLES < 2) ? 1 : $clog2(RESET_CYCLES + 1);
    reg [1:0] hstate;
    reg [RESET_COUNT_WIDTH-1:0] reset_count_h;

    always @(posedge hclk) begin
        if (hreset) begin
            hold_request_sync1_h <= 1'b0;
            hold_request_sync2_h <= 1'b0;
            run_request_sync1_h <= 1'b0;
            run_request_sync2_h <= 1'b0;
            run_request_seen_h <= 1'b0;
            usb_reset_sync1_h <= 1'b0;
            usb_reset_sync2_h <= 1'b0;
            run_ack_toggle_hclk <= 1'b0;
            hstate <= H_NORMAL;
            reset_count_h <= {RESET_COUNT_WIDTH{1'b0}};
            core_hold_hclk <= 1'b0;
            core_reset_hclk <= 1'b0;
            virtual_enable_hclk <= 1'b0;
            activate_pulse_hclk <= 1'b0;
        end else begin
            hold_request_sync1_h <= hold_request_usb;
            hold_request_sync2_h <= hold_request_sync1_h;
            run_request_sync1_h <= run_request_toggle_usb;
            run_request_sync2_h <= run_request_sync1_h;
            usb_reset_sync1_h <= usb_reset;
            usb_reset_sync2_h <= usb_reset_sync1_h;
            activate_pulse_hclk <= 1'b0;

            case (hstate)
                H_NORMAL: begin
                    core_hold_hclk <= hold_request_sync2_h;
                    core_reset_hclk <= 1'b0;
                    if (!usb_reset_sync2_h &&
                        run_request_sync2_h != run_request_seen_h) begin
                        run_request_seen_h <= run_request_sync2_h;
                        activate_pulse_hclk <= 1'b1;
                        virtual_enable_hclk <= 1'b1;
                        core_hold_hclk <= 1'b0;
                        core_reset_hclk <= 1'b1;
                        reset_count_h <= {{(RESET_COUNT_WIDTH-1){1'b0}}, 1'b1};
                        hstate <= H_RESET_RUN;
                    end
                end

                H_RESET_RUN: begin
                    // CE must be allowed through while reset is high because
                    // gb.v samples its synchronized reset only on CE.
                    core_hold_hclk <= 1'b0;
                    core_reset_hclk <= 1'b1;
                    if (reset_count_h >= RESET_CYCLES[RESET_COUNT_WIDTH-1:0]) begin
                        core_reset_hclk <= 1'b0;
                        run_ack_toggle_hclk <= ~run_ack_toggle_hclk;
                        hstate <= H_RELEASE_WAIT;
                    end else begin
                        reset_count_h <= reset_count_h + 1'b1;
                    end
                end

                H_RELEASE_WAIT: begin
                    core_hold_hclk <= 1'b0;
                    core_reset_hclk <= 1'b0;
                    if (!hold_request_sync2_h)
                        hstate <= H_NORMAL;
                end

                default: hstate <= H_NORMAL;
            endcase

            // usb_reset starts a new request/ack epoch without resetting the
            // running virtual cartridge.  Reset and request phase traverse
            // equal two-flop paths; aligning continuously while reset is high
            // suppresses the old toggle's falling edge and stale ack parity.
            // An in-progress core reset is allowed to finish normally.
            if (usb_reset_sync2_h) begin
                run_request_seen_h <= run_request_sync2_h;
                run_ack_toggle_hclk <= run_request_sync2_h;
                activate_pulse_hclk <= 1'b0;
            end
        end
    end

endmodule
