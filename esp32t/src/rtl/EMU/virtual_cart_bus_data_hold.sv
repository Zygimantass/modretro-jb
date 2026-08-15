// Preserve the cartridge open-bus value expected by the MiSTer Game Boy core.
// A virtual MBC0 has no RAM at A000-BFFF; those reads must see the last valid
// ROM byte, not the cache RAM output aliased by the low address bits.
module virtual_cart_bus_data_hold(
    input  wire       hclk,
    input  wire       reset_n,
    input  wire       core_reset,
    input  wire [7:0] data_in,
    input  wire       data_valid,
    output wire [7:0] cart_data
);
    reg [7:0] held_data;

    always @(posedge hclk or negedge reset_n) begin
        if (!reset_n)
            held_data <= 8'hff;
        else if (core_reset)
            held_data <= 8'hff;
        else if (data_valid)
            held_data <= data_in;
    end

    // Use the live cache value on the first valid read cycle; the register is
    // retained for later absent-RAM/open-bus cycles.
    assign cart_data = data_valid ? data_in : held_data;
endmodule
