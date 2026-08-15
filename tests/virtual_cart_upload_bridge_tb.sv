`timescale 1ns/1ps

module virtual_cart_upload_bridge_tb;
    localparam [22:0] SLOT0 = 23'h020000;
    localparam [22:0] SLOT1 = 23'h028000;
    localparam integer ROM_SIZE = 32768;

    reg usb_clk = 1'b0;
    reg xclk = 1'b0;
    always #5 usb_clk = ~usb_clk;
    always #3 xclk = ~xclk;

    reg usb_reset = 1'b1;
    reg xreset = 1'b1;
    reg begin_gate_usb = 1'b0;
    reg begin_valid_usb = 1'b0;
    reg [31:0] begin_size_usb = ROM_SIZE;
    reg [31:0] begin_crc32_usb = 32'd0;
    wire begin_ready_usb;
    reg write_valid_usb = 1'b0;
    reg [31:0] write_addr_usb = 32'd0;
    reg [7:0] write_data_usb = 8'd0;
    wire write_ready_usb;
    reg commit_valid_usb = 1'b0;
    wire commit_ready_usb;
    wire [7:0] commit_status_usb;
    reg abort_pulse_usb = 1'b0;
    reg run_pulse_usb = 1'b0;
    reg ps_available = 1'b1;

    wire [22:0] active_base_x;
    wire upload_busy_x;
    wire ps_req;
    wire ps_rnw;
    wire [22:0] ps_addr;
    wire [15:0] ps_din;
    wire [10:0] ps_burst_len;
    reg ps_write_next = 1'b0;
    reg ps_done = 1'b0;

    virtual_cart_upload_bridge dut(
        .usb_clk(usb_clk), .usb_reset(usb_reset),
        .begin_gate_usb(begin_gate_usb),
        .begin_valid_usb(begin_valid_usb),
        .begin_size_usb(begin_size_usb),
        .begin_crc32_usb(begin_crc32_usb),
        .begin_ready_usb(begin_ready_usb),
        .write_valid_usb(write_valid_usb),
        .write_addr_usb(write_addr_usb),
        .write_data_usb(write_data_usb),
        .write_ready_usb(write_ready_usb),
        .commit_valid_usb(commit_valid_usb),
        .commit_ready_usb(commit_ready_usb),
        .commit_status_usb(commit_status_usb),
        .abort_pulse_usb(abort_pulse_usb),
        .run_pulse_usb(run_pulse_usb),
        .xclk(xclk), .xreset(xreset), .ps_available(ps_available),
        .active_base_x(active_base_x), .upload_busy_x(upload_busy_x),
        .ps_req(ps_req), .ps_rnw(ps_rnw), .ps_addr(ps_addr),
        .ps_din(ps_din), .ps_burst_len(ps_burst_len),
        .ps_write_next(ps_write_next), .ps_done(ps_done)
    );

    reg [7:0] rom [0:ROM_SIZE-1];
    reg [7:0] psram [0:196607];
    reg ps_active = 1'b0;
    integer ps_delay = 0;
    integer ps_base = 0;
    integer write_bursts = 0;

    // Non-preemptive PSRAM write model with the same current-word/advance
    // convention as MultiPortRamCtrl and PSRAMController.
    always @(negedge xclk) begin
        ps_write_next = 1'b0;
        ps_done = 1'b0;
        if (!ps_active && ps_req) begin
            if (ps_rnw !== 1'b0 || ps_burst_len !== 11'd2)
                $fatal(1, "bad upload PSRAM request");
            ps_active = 1'b1;
            ps_delay = 0;
            ps_base = ps_addr;
            write_bursts = write_bursts + 1;
        end else if (ps_active) begin
            if (ps_delay == 15) begin
                psram[ps_base] = ps_din[7:0];
                psram[ps_base + 1] = ps_din[15:8];
                ps_done = 1'b1;
                ps_active = 1'b0;
            end else begin
                ps_delay = ps_delay + 1;
            end
        end
    end

    function automatic [7:0] logo_byte;
        input integer index;
        begin
            case (index)
                0: logo_byte=8'hce; 1: logo_byte=8'hed;
                2: logo_byte=8'h66; 3: logo_byte=8'h66;
                4: logo_byte=8'hcc; 5: logo_byte=8'h0d;
                6: logo_byte=8'h00; 7: logo_byte=8'h0b;
                8: logo_byte=8'h03; 9: logo_byte=8'h73;
                10: logo_byte=8'h00; 11: logo_byte=8'h83;
                12: logo_byte=8'h00; 13: logo_byte=8'h0c;
                14: logo_byte=8'h00; 15: logo_byte=8'h0d;
                16: logo_byte=8'h00; 17: logo_byte=8'h08;
                18: logo_byte=8'h11; 19: logo_byte=8'h1f;
                20: logo_byte=8'h88; 21: logo_byte=8'h89;
                22: logo_byte=8'h00; 23: logo_byte=8'h0e;
                24: logo_byte=8'hdc; 25: logo_byte=8'hcc;
                26: logo_byte=8'h6e; 27: logo_byte=8'he6;
                28: logo_byte=8'hdd; 29: logo_byte=8'hdd;
                30: logo_byte=8'hd9; 31: logo_byte=8'h99;
                32: logo_byte=8'hbb; 33: logo_byte=8'hbb;
                34: logo_byte=8'h67; 35: logo_byte=8'h63;
                36: logo_byte=8'h6e; 37: logo_byte=8'h0e;
                38: logo_byte=8'hec; 39: logo_byte=8'hcc;
                40: logo_byte=8'hdd; 41: logo_byte=8'hdc;
                42: logo_byte=8'h99; 43: logo_byte=8'h9f;
                44: logo_byte=8'hbb; 45: logo_byte=8'hb9;
                46: logo_byte=8'h33; 47: logo_byte=8'h3e;
                default: logo_byte=8'h00;
            endcase
        end
    endfunction

    function automatic [31:0] crc32_byte;
        input [31:0] crc_in;
        input [7:0] byte_in;
        integer bit_index;
        reg [31:0] value;
        begin
            value = crc_in ^ byte_in;
            for (bit_index = 0; bit_index < 8; bit_index = bit_index + 1)
                value = value[0] ? ((value >> 1) ^ 32'hedb88320) :
                                   (value >> 1);
            crc32_byte = value;
        end
    endfunction

    task automatic make_rom_and_crc;
        output [31:0] result;
        integer i;
        integer checksum;
        reg [31:0] value;
        begin
            for (i = 0; i < ROM_SIZE; i = i + 1)
                rom[i] = i[7:0] ^ i[15:8] ^ 8'ha6;
            for (i = 0; i < 48; i = i + 1)
                rom[16'h104 + i] = logo_byte(i);
            rom[16'h147] = 8'h00;
            rom[16'h148] = 8'h00;
            rom[16'h149] = 8'h00;
            checksum = 0;
            for (i = 16'h134; i <= 16'h14c; i = i + 1)
                checksum = (checksum - rom[i] - 1) & 8'hff;
            rom[16'h14d] = checksum[7:0];
            value = 32'hffffffff;
            for (i = 0; i < ROM_SIZE; i = i + 1)
                value = crc32_byte(value, rom[i]);
            result = value ^ 32'hffffffff;
        end
    endtask

    task automatic send_byte;
        input integer offset;
        begin
            @(negedge usb_clk);
            while (!write_ready_usb)
                @(negedge usb_clk);
            write_addr_usb = offset;
            write_data_usb = rom[offset];
            write_valid_usb = 1'b1;
            @(negedge usb_clk);
            write_valid_usb = 1'b0;
        end
    endtask

    task automatic begin_upload;
        begin
            @(negedge usb_clk);
            begin_valid_usb = 1'b1;
            wait (begin_ready_usb);
            @(negedge usb_clk);
            begin_valid_usb = 1'b0;
            wait (upload_busy_x);
        end
    endtask

    integer i;
    reg [31:0] good_crc;
    reg saw_loader_done;
    always @(posedge xclk)
        if (dut.loader_done_x)
            saw_loader_done <= 1'b1;

    initial begin
        saw_loader_done = 1'b0;
        make_rom_and_crc(good_crc);
        begin_crc32_usb = good_crc;
        repeat (8) @(posedge usb_clk);
        usb_reset = 1'b0;
        xreset = 1'b0;

        // A held BEGIN must not be acknowledged until the external owner gate
        // says the Game Boy is stopped and the cache is idle.
        @(negedge usb_clk);
        begin_valid_usb = 1'b1;
        repeat (8) @(posedge usb_clk);
        if (begin_ready_usb || upload_busy_x)
            $fatal(1, "BEGIN bypassed its ownership gate");
        begin_gate_usb = 1'b1;
        wait (begin_ready_usb);
        @(negedge usb_clk);
        begin_valid_usb = 1'b0;
        wait (upload_busy_x);

        for (i = 0; i < ROM_SIZE; i = i + 1)
            send_byte(i);

        @(negedge usb_clk);
        commit_valid_usb = 1'b1;
        wait (commit_ready_usb);
        #1;
        if (commit_status_usb != 8'h00)
            $fatal(1, "valid bridge upload failed COMMIT: %02x",
                   commit_status_usb);
        if (active_base_x != SLOT0)
            $fatal(1, "COMMIT switched the active slot before RUN");
        @(negedge usb_clk);
        commit_valid_usb = 1'b0;

        if (write_bursts != ROM_SIZE/2)
            $fatal(1, "bridge emitted %0d writes, expected %0d",
                   write_bursts, ROM_SIZE/2);
        for (i = 0; i < ROM_SIZE; i = i + 1)
            if (psram[SLOT1 + i] !== rom[i])
                $fatal(1, "bridge reordered/dropped byte %0d", i);

        @(negedge usb_clk);
        run_pulse_usb = 1'b1;
        @(negedge usb_clk);
        run_pulse_usb = 1'b0;
        wait (active_base_x == SLOT1);

        // Re-upload ABORT during a live burst drains ownership and preserves
        // the slot selected by the prior RUN.
        begin_upload();
        for (i = 0; i < 64; i = i + 1)
            send_byte(i);
        wait (ps_active);
        @(negedge usb_clk);
        abort_pulse_usb = 1'b1;
        @(negedge usb_clk);
        abort_pulse_usb = 1'b0;
        wait (dut.loader_abort_x);
        @(posedge xclk);
        #1;
        if (!upload_busy_x || !ps_active)
            $fatal(1, "bridge released an aborted PSRAM burst early");
        wait (!ps_active);
        wait (!upload_busy_x);
        if (active_base_x != SLOT1)
            $fatal(1, "ABORT changed the running slot");

        // One more BEGIN makes BEGIN/COMMIT/RUN/ABORT request parity odd in
        // every channel.  A disconnect must realign all phases without
        // reverting the running slot or manufacturing an event/ack.
        begin_upload();
        @(negedge usb_clk);
        usb_reset = 1'b1;
        repeat (12) @(posedge xclk);
        wait (!upload_busy_x);
        repeat (6) @(posedge usb_clk);
        if (active_base_x != SLOT1)
            $fatal(1, "USB reset cleared the active virtual slot");
        usb_reset = 1'b0;
        repeat (8) @(posedge usb_clk);
        if (begin_ready_usb || commit_ready_usb)
            $fatal(1, "USB reset replayed a stale acknowledgement");

        // Block backend acceptance so a stale odd BEGIN ack is observable.
        ps_available = 1'b0;
        @(negedge usb_clk);
        begin_valid_usb = 1'b1;
        repeat (12) begin
            @(posedge usb_clk);
            if (begin_ready_usb)
                $fatal(1, "first reconnect BEGIN used stale ack parity");
        end
        ps_available = 1'b1;
        wait (begin_ready_usb);
        @(negedge usb_clk);
        begin_valid_usb = 1'b0;
        wait (upload_busy_x);

        // The prior successful COMMIT also left odd parity.  An empty commit
        // is intentionally invalid, but its ack must follow the new loader
        // result rather than the stale pre-reset status.
        saw_loader_done = 1'b0;
        @(negedge usb_clk);
        commit_valid_usb = 1'b1;
        wait (commit_ready_usb);
        #1;
        if (!saw_loader_done || commit_status_usb != 8'h83)
            $fatal(1, "first reconnect COMMIT used stale ack/status: done=%b status=%02x",
                   saw_loader_done, commit_status_usb);
        @(negedge usb_clk);
        commit_valid_usb = 1'b0;
        wait (!upload_busy_x);
        if (active_base_x != SLOT1)
            $fatal(1, "reconnect error path changed the running slot");

        // A cartridge event resets the x-domain backend and, through the
        // top-level ROM reset synchronizer, the USB half at the same epoch.
        // This used to leave odd USB toggles live against zeroed x toggles,
        // manufacturing a request or hanging the first new BEGIN.
        @(negedge usb_clk);
        usb_reset = 1'b1;
        xreset = 1'b1;
        repeat (6) @(posedge xclk);
        xreset = 1'b0;
        repeat (3) @(posedge usb_clk);
        usb_reset = 1'b0;
        repeat (8) @(posedge usb_clk);
        if (active_base_x != SLOT0 || upload_busy_x || begin_ready_usb ||
            commit_ready_usb)
            $fatal(1, "common cart reset left stale backend/session state");

        ps_available = 1'b0;
        @(negedge usb_clk);
        begin_valid_usb = 1'b1;
        repeat (10) begin
            @(posedge usb_clk);
            if (begin_ready_usb)
                $fatal(1, "post-cart-reset BEGIN used stale ack parity");
        end
        // Timeout/ABORT while BEGIN is still held behind ps_available must
        // consume that pending phase.  Making PSRAM ready later must not start
        // a loader whose USB upload has already been closed.
        @(negedge usb_clk);
        abort_pulse_usb = 1'b1;
        @(negedge usb_clk);
        abort_pulse_usb = 1'b0;
        begin_valid_usb = 1'b0;
        repeat (8) @(posedge xclk);
        ps_available = 1'b1;
        repeat (12) @(posedge usb_clk);
        if (upload_busy_x || begin_ready_usb)
            $fatal(1, "aborted gated BEGIN replayed after PSRAM became ready");

        begin_upload();
        wait (upload_busy_x);
        @(negedge usb_clk);
        abort_pulse_usb = 1'b1;
        @(negedge usb_clk);
        abort_pulse_usb = 1'b0;
        wait (!upload_busy_x);

        $display("PASS: upload bridge mailbox ordering, USB/cart reset epochs, COMMIT/RUN, and abort drain");
        $finish;
    end
endmodule
