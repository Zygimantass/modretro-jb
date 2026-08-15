// Clock-domain bridge between the USB ROM protocol (60 MHz) and the PSRAM
// upload backend (xclk).  Control requests and payload bytes use toggle/ack
// handshakes.  A one-byte mailbox sustains more than full-speed USB throughput
// while avoiding the hundreds of CLS consumed by a register-based async FIFO.
module virtual_cart_upload_bridge #(
    parameter [22:0] ROM_SLOT0_BASE = 23'h020000
)(
    input  wire        usb_clk,
    input  wire        usb_reset,
    input  wire        begin_gate_usb,
    input  wire        begin_valid_usb,
    input  wire [31:0] begin_size_usb,
    input  wire [31:0] begin_crc32_usb,
    output reg         begin_ready_usb,
    input  wire        write_valid_usb,
    input  wire [31:0] write_addr_usb,
    input  wire [7:0]  write_data_usb,
    output wire        write_ready_usb,
    input  wire        commit_valid_usb,
    output reg         commit_ready_usb,
    output reg  [7:0]  commit_status_usb,
    input  wire        abort_pulse_usb,
    input  wire        run_pulse_usb,

    input  wire        xclk,
    input  wire        xreset,
    input  wire        ps_available,
    output wire [22:0] active_base_x,
    output wire        upload_busy_x,

    output wire        ps_req,
    output wire        ps_rnw,
    output wire [22:0] ps_addr,
    output wire [15:0] ps_din,
    output wire [10:0] ps_burst_len,
    input  wire        ps_write_next,
    input  wire        ps_done
);

    // USB-domain control capture.  Multi-bit fields stay fixed until the
    // acknowledgement returns; xclk samples them only after two settling
    // cycles behind the request toggle.
    reg [31:0] begin_size_hold_usb;
    reg [31:0] begin_crc_hold_usb;
    reg begin_request_toggle_usb;
    reg begin_request_pending_usb;
    reg begin_seen_usb;
    reg upload_open_usb;

    reg commit_request_toggle_usb;
    reg commit_request_pending_usb;
    reg commit_seen_usb;

    reg abort_toggle_usb;
    reg run_toggle_usb;
    reg [7:0] payload_data_hold_usb;
    reg payload_request_toggle_usb;
    reg payload_request_pending_usb;

    (* ASYNC_REG = "TRUE" *) reg begin_ack_sync1_usb;
    (* ASYNC_REG = "TRUE" *) reg begin_ack_sync2_usb;
    (* ASYNC_REG = "TRUE" *) reg commit_ack_sync1_usb;
    (* ASYNC_REG = "TRUE" *) reg commit_ack_sync2_usb;
    (* ASYNC_REG = "TRUE" *) reg payload_ack_sync1_usb;
    (* ASYNC_REG = "TRUE" *) reg payload_ack_sync2_usb;

    // X-domain handshake/status declarations are placed before their first
    // USB-domain reference so both Verilog-2001 and SystemVerilog front ends
    // bind them as the intended registers rather than implicit nets.
    reg begin_ack_toggle_x;
    reg commit_ack_toggle_x;
    reg [7:0] commit_status_x;
    reg payload_ack_toggle_x;
    reg loader_start_x;
    reg loader_abort_x;
    (* ASYNC_REG = "TRUE" *) reg usb_reset_sync2_x;

    wire begin_issue_usb = begin_valid_usb && begin_gate_usb &&
                           !begin_seen_usb && !begin_request_pending_usb;

    always @(posedge usb_clk or posedge usb_reset) begin
        if (usb_reset) begin
            begin_size_hold_usb <= 32'd0;
            begin_crc_hold_usb <= 32'd0;
            begin_request_toggle_usb <= 1'b0;
            begin_request_pending_usb <= 1'b0;
            begin_seen_usb <= 1'b0;
            begin_ready_usb <= 1'b0;
            upload_open_usb <= 1'b0;
            commit_request_toggle_usb <= 1'b0;
            commit_request_pending_usb <= 1'b0;
            commit_seen_usb <= 1'b0;
            commit_ready_usb <= 1'b0;
            commit_status_usb <= 8'd0;
            abort_toggle_usb <= 1'b0;
            run_toggle_usb <= 1'b0;
            payload_data_hold_usb <= 8'd0;
            payload_request_toggle_usb <= 1'b0;
            payload_request_pending_usb <= 1'b0;
            begin_ack_sync1_usb <= 1'b0;
            begin_ack_sync2_usb <= 1'b0;
            commit_ack_sync1_usb <= 1'b0;
            commit_ack_sync2_usb <= 1'b0;
            payload_ack_sync1_usb <= 1'b0;
            payload_ack_sync2_usb <= 1'b0;
        end else begin
            begin_ready_usb <= 1'b0;
            commit_ready_usb <= 1'b0;
            begin_ack_sync1_usb <= begin_ack_toggle_x;
            begin_ack_sync2_usb <= begin_ack_sync1_usb;
            commit_ack_sync1_usb <= commit_ack_toggle_x;
            commit_ack_sync2_usb <= commit_ack_sync1_usb;
            payload_ack_sync1_usb <= payload_ack_toggle_x;
            payload_ack_sync2_usb <= payload_ack_sync1_usb;

            if (payload_request_pending_usb &&
                payload_ack_sync2_usb == payload_request_toggle_usb)
                payload_request_pending_usb <= 1'b0;

            if (write_valid_usb && write_ready_usb) begin
                payload_data_hold_usb <= write_data_usb;
                payload_request_toggle_usb <= ~payload_request_toggle_usb;
                payload_request_pending_usb <= 1'b1;
            end

            if (!begin_valid_usb)
                begin_seen_usb <= 1'b0;
            if (begin_issue_usb) begin
                begin_size_hold_usb <= begin_size_usb;
                begin_crc_hold_usb <= begin_crc32_usb;
                begin_request_toggle_usb <= ~begin_request_toggle_usb;
                begin_request_pending_usb <= 1'b1;
                begin_seen_usb <= 1'b1;
                upload_open_usb <= 1'b0;
            end
            if (begin_request_pending_usb &&
                begin_ack_sync2_usb == begin_request_toggle_usb) begin
                begin_request_pending_usb <= 1'b0;
                begin_ready_usb <= 1'b1;
                upload_open_usb <= 1'b1;
            end

            if (!commit_valid_usb)
                commit_seen_usb <= 1'b0;
            if (commit_valid_usb && upload_open_usb && !commit_seen_usb &&
                !commit_request_pending_usb) begin
                commit_request_toggle_usb <= ~commit_request_toggle_usb;
                commit_request_pending_usb <= 1'b1;
                commit_seen_usb <= 1'b1;
            end
            if (commit_request_pending_usb &&
                commit_ack_sync2_usb == commit_request_toggle_usb) begin
                commit_request_pending_usb <= 1'b0;
                // Status is registered before the ack toggle and remains
                // stable until the next request, so this is a bundled-data
                // multi-cycle crossing rather than an independently sampled
                // asynchronous bus.
                commit_status_usb <= commit_status_x;
                commit_ready_usb <= 1'b1;
                upload_open_usb <= 1'b0;
            end

            if (abort_pulse_usb) begin
                abort_toggle_usb <= ~abort_toggle_usb;
                begin_request_pending_usb <= 1'b0;
                commit_request_pending_usb <= 1'b0;
                payload_request_pending_usb <= 1'b0;
                upload_open_usb <= 1'b0;
            end
            if (run_pulse_usb)
                run_toggle_usb <= ~run_toggle_usb;
        end
    end

    // The protocol already rejects gaps/reordering.  The backend independently
    // counts 32768 accepted bytes and checks the whole-image CRC, so the 32-bit
    // address need not be duplicated in the CDC mailbox.
    assign write_ready_usb = upload_open_usb &&
                             !payload_request_pending_usb;

    // Synchronize request toggles and stable BEGIN fields into xclk.
    reg [31:0] begin_size_x;
    reg [31:0] begin_crc_x;
    (* ASYNC_REG = "TRUE" *) reg begin_req_sync1_x;
    (* ASYNC_REG = "TRUE" *) reg begin_req_sync2_x;
    reg begin_req_seen_x;
    (* ASYNC_REG = "TRUE" *) reg commit_req_sync1_x;
    (* ASYNC_REG = "TRUE" *) reg commit_req_sync2_x;
    reg commit_req_seen_x;
    (* ASYNC_REG = "TRUE" *) reg abort_sync1_x;
    (* ASYNC_REG = "TRUE" *) reg abort_sync2_x;
    reg abort_seen_x;
    (* ASYNC_REG = "TRUE" *) reg run_sync1_x;
    (* ASYNC_REG = "TRUE" *) reg run_sync2_x;
    reg run_seen_x;
    (* ASYNC_REG = "TRUE" *) reg usb_reset_sync1_x;
    reg usb_reset_seen_x;

    reg loader_finish_x;
    reg commit_wait_x;
    reg commit_ack_pending_x;
    reg candidate_valid_x;
    reg [22:0] active_base_reg_x;

    wire abort_arrived_x = abort_sync2_x != abort_seen_x;
    wire run_arrived_x = run_sync2_x != run_seen_x;
    assign active_base_x = active_base_reg_x;

    // One-entry bundled-data mailbox.  The source byte remains stable until
    // ack.  The extra settle state means data has a full destination cycle
    // after the synchronized request is observed before it is captured.
    (* ASYNC_REG = "TRUE" *) reg [7:0] payload_data_sync1_x;
    (* ASYNC_REG = "TRUE" *) reg [7:0] payload_data_sync2_x;
    (* ASYNC_REG = "TRUE" *) reg payload_req_sync1_x;
    (* ASYNC_REG = "TRUE" *) reg payload_req_sync2_x;
    reg payload_req_seen_x;
    localparam [1:0] PAYLOAD_IDLE    = 2'd0;
    localparam [1:0] PAYLOAD_SETTLE = 2'd1;
    localparam [1:0] PAYLOAD_PRESENT = 2'd2;
    reg [1:0] payload_state_x;
    reg [7:0] loader_data_x;
    reg loader_data_valid_x;
    wire loader_data_ready_x;

    always @(posedge xclk) begin
        if (xreset) begin
            payload_data_sync1_x <= 8'd0;
            payload_data_sync2_x <= 8'd0;
            payload_req_sync1_x <= 1'b0;
            payload_req_sync2_x <= 1'b0;
            payload_req_seen_x <= 1'b0;
            payload_ack_toggle_x <= 1'b0;
            payload_state_x <= PAYLOAD_IDLE;
            loader_data_x <= 8'd0;
            loader_data_valid_x <= 1'b0;
        end else begin
            payload_data_sync1_x <= payload_data_hold_usb;
            payload_data_sync2_x <= payload_data_sync1_x;
            payload_req_sync1_x <= payload_request_toggle_usb;
            payload_req_sync2_x <= payload_req_sync1_x;

            if (usb_reset_sync2_x || loader_start_x || loader_abort_x) begin
                payload_req_seen_x <= payload_req_sync2_x;
                payload_ack_toggle_x <= payload_req_sync2_x;
                payload_state_x <= PAYLOAD_IDLE;
                loader_data_valid_x <= 1'b0;
            end else begin
                case (payload_state_x)
                PAYLOAD_IDLE: begin
                    if (payload_req_sync2_x != payload_req_seen_x)
                        payload_state_x <= PAYLOAD_SETTLE;
                end
                PAYLOAD_SETTLE: begin
                    loader_data_x <= payload_data_sync2_x;
                    loader_data_valid_x <= 1'b1;
                    payload_state_x <= PAYLOAD_PRESENT;
                end
                PAYLOAD_PRESENT: begin
                    if (loader_data_valid_x && loader_data_ready_x) begin
                        loader_data_valid_x <= 1'b0;
                        payload_req_seen_x <= payload_req_sync2_x;
                        payload_ack_toggle_x <= payload_req_sync2_x;
                        payload_state_x <= PAYLOAD_IDLE;
                    end
                end
                default: payload_state_x <= PAYLOAD_IDLE;
                endcase
            end
        end
    end

    wire loader_done_x;
    wire loader_commit_ok_x;
    wire loader_error_x;
    wire [3:0] loader_error_code_x;
    wire [22:0] loader_committed_base_x;
    wire [31:0] loader_running_crc_x;
    wire [31:0] loader_next_offset_x;

    virtual_cart_rom_loader loader (
        .xclk(xclk),
        .xreset(xreset),
        .start(loader_start_x),
        .start_size(begin_size_x),
        .start_crc32(begin_crc_x),
        .active_base(active_base_reg_x),
        .data(loader_data_x),
        .data_valid(loader_data_valid_x),
        .data_ready(loader_data_ready_x),
        .finish(loader_finish_x),
        .abort(loader_abort_x),
        .busy(upload_busy_x),
        .done(loader_done_x),
        .commit_ok(loader_commit_ok_x),
        .error(loader_error_x),
        .error_code(loader_error_code_x),
        .committed_base(loader_committed_base_x),
        .running_crc32(loader_running_crc_x),
        .next_offset(loader_next_offset_x),
        .ps_req(ps_req),
        .ps_rnw(ps_rnw),
        .ps_addr(ps_addr),
        .ps_din(ps_din),
        .ps_burst_len(ps_burst_len),
        .ps_write_next(ps_write_next),
        .ps_done(ps_done)
    );

    always @(posedge xclk) begin
        if (xreset) begin
            begin_size_x <= 32'd0;
            begin_crc_x <= 32'd0;
            begin_req_sync1_x <= 1'b0;
            begin_req_sync2_x <= 1'b0;
            begin_req_seen_x <= 1'b0;
            begin_ack_toggle_x <= 1'b0;
            commit_req_sync1_x <= 1'b0;
            commit_req_sync2_x <= 1'b0;
            commit_req_seen_x <= 1'b0;
            commit_ack_toggle_x <= 1'b0;
            abort_sync1_x <= 1'b0;
            abort_sync2_x <= 1'b0;
            abort_seen_x <= 1'b0;
            run_sync1_x <= 1'b0;
            run_sync2_x <= 1'b0;
            run_seen_x <= 1'b0;
            usb_reset_sync1_x <= 1'b0;
            usb_reset_sync2_x <= 1'b0;
            usb_reset_seen_x <= 1'b0;
            loader_start_x <= 1'b0;
            loader_finish_x <= 1'b0;
            loader_abort_x <= 1'b0;
            commit_status_x <= 8'd0;
            commit_wait_x <= 1'b0;
            commit_ack_pending_x <= 1'b0;
            candidate_valid_x <= 1'b0;
            active_base_reg_x <= ROM_SLOT0_BASE;
        end else begin
            begin_req_sync1_x <= begin_request_toggle_usb;
            begin_req_sync2_x <= begin_req_sync1_x;
            commit_req_sync1_x <= commit_request_toggle_usb;
            commit_req_sync2_x <= commit_req_sync1_x;
            abort_sync1_x <= abort_toggle_usb;
            abort_sync2_x <= abort_sync1_x;
            run_sync1_x <= run_toggle_usb;
            run_sync2_x <= run_sync1_x;
            usb_reset_sync1_x <= usb_reset;
            usb_reset_sync2_x <= usb_reset_sync1_x;
            loader_start_x <= 1'b0;
            loader_finish_x <= 1'b0;
            loader_abort_x <= 1'b0;

            if (usb_reset_sync2_x) begin
                // usb_reset independently returns every USB-domain request
                // toggle to zero.  Treat the reset interval as a new epoch:
                // continuously align destination seen/ack phases while USB is
                // held reset, so the falling old phase is never an event and
                // the first reconnect request cannot match a stale ack.
                begin_req_seen_x <= begin_req_sync2_x;
                begin_ack_toggle_x <= begin_req_sync2_x;
                commit_req_seen_x <= commit_req_sync2_x;
                commit_ack_toggle_x <= commit_req_sync2_x;
                abort_seen_x <= abort_sync2_x;
                run_seen_x <= run_sync2_x;
                commit_status_x <= 8'd0;
                commit_wait_x <= 1'b0;
                commit_ack_pending_x <= 1'b0;
                candidate_valid_x <= 1'b0;
                if (!usb_reset_seen_x)
                    loader_abort_x <= 1'b1;
                usb_reset_seen_x <= 1'b1;
            end else begin
                usb_reset_seen_x <= 1'b0;

                if (begin_req_sync2_x != begin_req_seen_x && ps_available &&
                    !upload_busy_x && !commit_wait_x && !abort_arrived_x) begin
                    begin_req_seen_x <= begin_req_sync2_x;
                    // BEGIN fields are held from before the request toggle
                    // until this ack returns.  Capturing after the two-flop
                    // request synchronizer gives them multiple xclk settling
                    // cycles; the loader consumes them on the following edge.
                    begin_size_x <= begin_size_hold_usb;
                    begin_crc_x <= begin_crc_hold_usb;
                    loader_start_x <= 1'b1;
                    begin_ack_toggle_x <= begin_req_sync2_x;
                    candidate_valid_x <= 1'b0;
                end

                if (commit_req_sync2_x != commit_req_seen_x && !commit_wait_x) begin
                    commit_req_seen_x <= commit_req_sync2_x;
                    commit_wait_x <= 1'b1;
                end
                if (commit_wait_x && payload_state_x == PAYLOAD_IDLE &&
                    payload_req_sync2_x == payload_req_seen_x &&
                    !loader_data_valid_x &&
                    upload_busy_x) begin
                    loader_finish_x <= 1'b1;
                    commit_wait_x <= 1'b0;
                end

                if (loader_done_x) begin
                    if (loader_commit_ok_x) begin
                        commit_status_x <= 8'h00;
                        candidate_valid_x <= 1'b1;
                    end else if (loader_error_x) begin
                        commit_status_x <= 8'h80 | {4'd0, loader_error_code_x};
                        candidate_valid_x <= 1'b0;
                    end else begin
                        commit_status_x <= 8'h8f;
                        candidate_valid_x <= 1'b0;
                    end
                    commit_ack_pending_x <= 1'b1;
                end
                // Delay the toggle one xclk after the status bus is registered.
                if (commit_ack_pending_x) begin
                    commit_ack_pending_x <= 1'b0;
                    commit_ack_toggle_x <= commit_req_seen_x;
                end

                if (abort_arrived_x) begin
                    abort_seen_x <= abort_sync2_x;
                    // ABORT cancels every control phase that may still be
                    // propagating.  Without consuming a BEGIN held behind
                    // ps_available, that stale edge could start a headless
                    // upload after the USB side had already closed it.
                    begin_req_seen_x <= begin_req_sync2_x;
                    begin_ack_toggle_x <= begin_req_sync2_x;
                    commit_req_seen_x <= commit_req_sync2_x;
                    commit_ack_toggle_x <= commit_req_sync2_x;
                    loader_abort_x <= 1'b1;
                    commit_wait_x <= 1'b0;
                    commit_ack_pending_x <= 1'b0;
                    candidate_valid_x <= 1'b0;
                end
                if (run_arrived_x) begin
                    run_seen_x <= run_sync2_x;
                    if (candidate_valid_x) begin
                        active_base_reg_x <= loader_committed_base_x;
                        candidate_valid_x <= 1'b0;
                    end
                end
            end
        end
    end

endmodule
