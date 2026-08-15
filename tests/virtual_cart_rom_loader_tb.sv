`timescale 1ns/1ps

module virtual_cart_rom_loader_tb;
    localparam [22:0] SLOT0 = 23'h020000;
    localparam [22:0] SLOT1 = 23'h028000;
    localparam integer ROM_SIZE = 32768;

    reg xclk = 1'b0;
    reg xreset = 1'b1;
    always #5 xclk = ~xclk;

    reg start = 1'b0;
    reg [31:0] start_size = ROM_SIZE;
    reg [31:0] start_crc32 = 0;
    reg [22:0] active_base = SLOT0;
    reg [7:0] data = 0;
    reg data_valid = 1'b0;
    wire data_ready;
    reg finish = 1'b0;
    reg abort = 1'b0;

    wire busy;
    wire done;
    wire commit_ok;
    wire error;
    wire [3:0] error_code;
    wire [22:0] committed_base;
    wire [31:0] running_crc32;
    wire [31:0] next_offset;

    wire ps_req;
    wire ps_rnw;
    wire [22:0] ps_addr;
    wire [15:0] ps_din;
    wire [10:0] ps_burst_len;
    reg ps_write_next = 1'b0;
    reg ps_done = 1'b0;

    reg [7:0] rom [0:ROM_SIZE-1];
    reg [7:0] psram [0:196607];
    integer write_bursts = 0;

    virtual_cart_rom_loader dut(
        .xclk(xclk),
        .xreset(xreset),
        .start(start),
        .start_size(start_size),
        .start_crc32(start_crc32),
        .active_base(active_base),
        .data(data),
        .data_valid(data_valid),
        .data_ready(data_ready),
        .finish(finish),
        .abort(abort),
        .busy(busy),
        .done(done),
        .commit_ok(commit_ok),
        .error(error),
        .error_code(error_code),
        .committed_base(committed_base),
        .running_crc32(running_crc32),
        .next_offset(next_offset),
        .ps_req(ps_req),
        .ps_rnw(ps_rnw),
        .ps_addr(ps_addr),
        .ps_din(ps_din),
        .ps_burst_len(ps_burst_len),
        .ps_write_next(ps_write_next),
        .ps_done(ps_done)
    );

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

    task automatic make_rom;
        input [7:0] cartridge_type;
        integer i;
        integer checksum;
        begin
            for (i = 0; i < ROM_SIZE; i = i + 1)
                rom[i] = (i[7:0] ^ i[15:8] ^ 8'h5a);
            for (i = 0; i < 48; i = i + 1)
                rom[16'h104 + i] = logo_byte(i);
            rom[16'h147] = cartridge_type;
            rom[16'h148] = 8'h00;
            rom[16'h149] = 8'h00;
            checksum = 0;
            for (i = 16'h134; i <= 16'h14c; i = i + 1)
                checksum = (checksum - rom[i] - 1) & 8'hff;
            rom[16'h14d] = checksum[7:0];
        end
    endtask

    task automatic calculate_crc;
        output [31:0] result;
        integer i;
        reg [31:0] value;
        begin
            value = 32'hffffffff;
            for (i = 0; i < ROM_SIZE; i = i + 1)
                value = crc32_byte(value, rom[i]);
            result = value ^ 32'hffffffff;
        end
    endtask

    task automatic pulse_start;
        begin
            @(negedge xclk);
            start = 1'b1;
            @(negedge xclk);
            start = 1'b0;
        end
    endtask

    task automatic send_byte;
        input [7:0] value;
        begin
            while (!data_ready)
                @(posedge xclk);
            @(negedge xclk);
            data = value;
            data_valid = 1'b1;
            @(negedge xclk);
            data_valid = 1'b0;
        end
    endtask

    task automatic send_rom;
        integer i;
        begin
            for (i = 0; i < ROM_SIZE; i = i + 1)
                send_byte(rom[i]);
        end
    endtask

    task automatic pulse_finish;
        begin
            @(negedge xclk);
            finish = 1'b1;
            @(negedge xclk);
            finish = 1'b0;
        end
    endtask

    // A two-byte request keeps ps_din stable until the one word completes.
    // Add latency so ABORT can be exercised during a live transaction.
    integer burst_base;
    reg ps_model_active = 1'b0;
    initial begin
        forever begin
            @(posedge ps_req);
            if (ps_rnw !== 1'b0 || ps_burst_len !== 11'd2)
                $fatal(1, "bad write request direction/length");
            burst_base = ps_addr;
            write_bursts = write_bursts + 1;
            ps_model_active = 1'b1;
            repeat (3) @(negedge xclk);
            psram[burst_base] = ps_din[7:0];
            psram[burst_base + 1] = ps_din[15:8];
            ps_done = 1'b1;
            @(negedge xclk);
            ps_done = 1'b0;
            ps_model_active = 1'b0;
        end
    end

    integer i;
    reg [31:0] good_crc;
    reg saw_commit;
    reg saw_error;
    reg [3:0] terminal_error;
    always @(posedge xclk) begin
        if (commit_ok)
            saw_commit <= 1'b1;
        if (error) begin
            saw_error <= 1'b1;
            terminal_error <= error_code;
        end
    end

    initial begin
        saw_commit = 1'b0;
        saw_error = 1'b0;
        terminal_error = 0;
        repeat (5) @(posedge xclk);
        xreset = 1'b0;

        // A valid MBC0 image is written to the inactive slot and atomically
        // committed only after its final PSRAM burst completes.
        make_rom(8'h00);
        calculate_crc(good_crc);
        start_crc32 = good_crc;
        active_base = SLOT0;
        pulse_start();
        send_rom();
        pulse_finish();
        wait (done);
        #1;
        if (!commit_ok || error || committed_base != SLOT1)
            $fatal(1, "valid upload did not commit slot 1: commit=%b error=%b code=%0d base=%06x crc=%08x expected=%08x",
                   commit_ok, error, error_code, committed_base,
                   running_crc32, good_crc);
        if (next_offset != ROM_SIZE || running_crc32 != good_crc)
            $fatal(1, "valid upload status counters are wrong");
        if (write_bursts != ROM_SIZE/2)
            $fatal(1, "expected %0d writes, got %0d", ROM_SIZE/2, write_bursts);
        for (i = 0; i < ROM_SIZE; i = i + 1)
            if (psram[SLOT1 + i] !== rom[i])
                $fatal(1, "PSRAM mismatch at byte %0d", i);

        // A complete image with the wrong announced CRC is rejected and must
        // not replace the previously committed slot.
        saw_commit = 1'b0;
        saw_error = 1'b0;
        active_base = SLOT1;
        start_crc32 = good_crc ^ 32'h1;
        pulse_start();
        send_rom();
        pulse_finish();
        wait (done);
        #1;
        if (!error || error_code != 4'd4 || committed_base != SLOT1)
            $fatal(1, "bad CRC was not rejected atomically");

        // Header validation is independent of CRC validation.
        make_rom(8'h01);
        calculate_crc(good_crc);
        saw_error = 1'b0;
        start_crc32 = good_crc;
        pulse_start();
        send_rom();
        pulse_finish();
        wait (done);
        #1;
        if (!error || error_code != 4'd6 || committed_base != SLOT1)
            $fatal(1, "non-MBC0 header was not rejected");

        // MBC0 v1 has no external cartridge RAM.  Reject a nonzero header
        // RAM-size byte with its own diagnostic even when CRC/checksum match.
        make_rom(8'h00);
        rom[16'h149] = 8'h01;
        rom[16'h14d] = 8'h00;
        terminal_error = 0;
        for (i = 16'h134; i <= 16'h14c; i = i + 1)
            rom[16'h14d] = rom[16'h14d] - rom[i] - 1'b1;
        calculate_crc(good_crc);
        start_crc32 = good_crc;
        pulse_start();
        send_rom();
        pulse_finish();
        wait (done);
        #1;
        if (!error || error_code != 4'd9 || committed_base != SLOT1)
            $fatal(1, "MBC0 RAM-size header was not rejected distinctly");

        // Abort terminates a partial transfer without publishing its slot.
        make_rom(8'h00);
        calculate_crc(good_crc);
        saw_error = 1'b0;
        start_crc32 = good_crc;
        pulse_start();
        for (i = 0; i < 10; i = i + 1)
            send_byte(rom[i]);
        @(negedge xclk);
        abort = 1'b1;
        @(negedge xclk);
        abort = 1'b0;
        wait (done);
        #1;
        if (!error || error_code != 4'd2 || committed_base != SLOT1)
            $fatal(1, "abort changed the committed image");

        // If ABORT lands after a PSRAM request was issued, busy must remain
        // asserted until the non-preemptive burst drains.  This prevents its
        // terminal done pulse from being routed to a later cache request.
        pulse_start();
        for (i = 0; i < 64; i = i + 1)
            send_byte(rom[i]);
        wait (ps_model_active);
        @(negedge xclk);
        abort = 1'b1;
        @(negedge xclk);
        abort = 1'b0;
        #1;
        if (!busy || done)
            $fatal(1, "mid-burst abort released PSRAM ownership early");
        wait (done);
        #1;
        if (!error || error_code != 4'd2 || busy || committed_base != SLOT1)
            $fatal(1, "mid-burst abort did not drain and terminate safely");

        // Unsupported sizes fail at START and never accept payload data.
        start_size = ROM_SIZE - 1;
        saw_error = 1'b0;
        pulse_start();
        #1;
        if (!error || error_code != 4'd1 || busy || data_ready)
            $fatal(1, "bad start size was accepted");

        $display("PASS: virtual cart loader packing, CRC/header validation, and atomic slots");
        $finish;
    end
endmodule
