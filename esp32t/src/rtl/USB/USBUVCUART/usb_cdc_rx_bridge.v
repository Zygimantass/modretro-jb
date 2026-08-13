module usb_cdc_rx_bridge
(
    input        reset,
    input        usb_clk,
    input        gb_clk,

    input        bridge_enable,
    output       bridge_active_usb,

    input  [7:0] cdc_rx_data,
    input        cdc_rx_valid,
    output       cdc_rx_ready,

    output [7:0] uart_rx_data,
    output       uart_rx_valid,
    input        uart_tx_busy,

    output reg [7:0] gb_rx_data,
    output reg       gb_rx_valid,
    input            gb_rx_ready
);

    (* ASYNC_REG = "TRUE" *) reg [1:0] bridge_enable_sync;
    always @(posedge usb_clk or posedge reset) begin
        if (reset)
            bridge_enable_sync <= 2'b00;
        else
            bridge_enable_sync <= {bridge_enable_sync[0], bridge_enable};
    end

    assign bridge_active_usb = bridge_enable_sync[1];
    assign uart_rx_data = cdc_rx_data;
    assign uart_rx_valid = cdc_rx_valid & ~bridge_active_usb;

    wire [7:0] bridge_fifo_data;
    wire bridge_fifo_empty;
    wire bridge_fifo_almost_full;
    wire bridge_fifo_full;
    reg bridge_fifo_read;
    wire bridge_fifo_write_reset = reset | ~bridge_active_usb;
    wire bridge_fifo_read_reset = reset | ~bridge_enable;

    assign cdc_rx_ready = bridge_active_usb ? ~bridge_fifo_almost_full : ~uart_tx_busy;

    clk_cross_fifo #(
        .DSIZE(8),
        .ASIZE(6),
        .AEMPT(1),
        .AFULL(32)
    ) bridge_fifo (
        .Q(bridge_fifo_data),
        .Full(bridge_fifo_full),
        .Empty(bridge_fifo_empty),
        .AlmostEmpty(),
        .AlmostFull(bridge_fifo_almost_full),
        .Data(cdc_rx_data),
        .WrEn(cdc_rx_valid & bridge_active_usb & cdc_rx_ready &
              ~bridge_fifo_full),
        .WrClock(usb_clk),
        .Reset(bridge_fifo_write_reset),
        .RdEn(bridge_fifo_read),
        .RdClock(gb_clk),
        .RPReset(bridge_fifo_read_reset)
    );

    localparam READ_IDLE = 2'd0;
    localparam READ_WAIT = 2'd1;
    localparam READ_CAPTURE = 2'd2;
    reg [1:0] read_state;

    always @(posedge gb_clk or posedge reset) begin
        if (reset || !bridge_enable) begin
            bridge_fifo_read <= 1'b0;
            gb_rx_data <= 8'd0;
            gb_rx_valid <= 1'b0;
            read_state <= READ_IDLE;
        end else begin
            bridge_fifo_read <= 1'b0;

            if (gb_rx_valid & gb_rx_ready)
                gb_rx_valid <= 1'b0;

            case (read_state)
                READ_IDLE: begin
                    if (~gb_rx_valid & ~bridge_fifo_empty) begin
                        bridge_fifo_read <= 1'b1;
                        read_state <= READ_WAIT;
                    end
                end
                READ_WAIT: begin
                    read_state <= READ_CAPTURE;
                end
                READ_CAPTURE: begin
                    gb_rx_data <= bridge_fifo_data;
                    gb_rx_valid <= 1'b1;
                    read_state <= READ_IDLE;
                end
                default: read_state <= READ_IDLE;
            endcase
        end
    end

endmodule
