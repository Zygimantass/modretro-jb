// top.v

module top #(parameter ISSIMU=0)
(
    output              ADC_SEL,
    output              AUD_BCLK,
    output              AUD_DIN,
    output              AUD_MCLK,
    output              AUD_RESET,
    output              AUD_WCLK,

    input               BTN_A,
    input               BTN_B,
    input               BTN_DPAD_DOWN,
    input               BTN_DPAD_LEFT,
    input               BTN_DPAD_RIGHT,
    input               BTN_DPAD_UP,
    input               BTN_MENU,
    input               BTN_SEL,
    input               BTN_START,

    output  [15:0]      CART_A,
    output              CART_CLK,
    output              CART_CS,
    inout   [7:0]       CART_D,
    output              CART_RD,
    inout               CART_RST,
    output              CART_WR,
    output              CART_DATA_DIR_E,

    input               CART_DET,
    input               CART_AUDIN,

    input               CLK_FPGA,       // 33.55432MHz
    input               CLK_27MHz,
    input               CLK_24MHz,

    output reg          ESP32_EN,

    output              SDIO_LS,
    input               POWER_ON_FPGA,
    output              POWER_DOWN_IO,
    input               VBUS_DET,

    output reg          ESP32_IO0,

    output              I2S_BCLK,       // D16 IO33
    input               I2S_WS,         // D15 IO25 CC
    input               I2S_DIN,        // D14 IO26
    input               I2S_DOUT,       // D13 IO27
    input               ESP32_MCU_D12,  // D12 IO9
    output              ESP32_MCU_D11,  // D11 IO10 CC
    input               QSPI_CS,        // CS D10 IO5 CC
    input               QSPI_CLK,       // CLK D9 IO18 CC
    input               QSPI_MOSI,      // D D8 IO23
    input               QSPI_MISO,      // Q D7 IO19
    input               QSPI_WP,        // WP D6 IO22
    input               QSPI_HD,        // HD D5 IO21 CC
    output  reg         ESP32_MCU_D4,   // RXD
    input               ESP32_MCU_D3,   // TXD

    output              FPGA_LED_EN,
    output  reg         FPGA_LED_R,
    output  reg         FPGA_LED_G,
    output  reg         FPGA_LED_B,

    output  [2:0]       HDMI_D_P,
    output  [2:0]       HDMI_D_N,
    output              HDMI_CLK_P,
    output              HDMI_CLK_N,
    input               HDMI_SBU1_HPD,
    output              HDMI_SBU2_CEC,

    input               IR_RX,
    output              IR_LED,

    output              LCD_PWM,

    output [5:0]        LCD_DB,
    output              LCD_DOTCLK,
    output              LCD_ENABLE,
    output              LCD_HSYNC,
    output              LCD_RESET,
    output              LCD_SPI_CSX,
    output              LCD_SPI_SCLK,
    output              LCD_SPI_SDA,
    input               LCD_TE,
    output              LCD_VSYNC,

    inout               LINK_CLK,
    input               LINK_IN,
    output              LINK_OUT,
    output              LINK_SD,

    output              PS_CE_N,
    output              PS_CLK,
    inout   [7:0]       PS_DQ,
    inout               PS_DQS,

    inout               SCL,
    inout               SDA,

    input               USBC_FLIP,
    inout               usb_dxp_io,
    inout               usb_dxn_io,
    input               usb_rxdp_i,
    input               usb_rxdn_i,
    output              usb_pullup_en_o,
    inout               usb_term_dp_io,
    inout               usb_term_dn_io,

    input               VBAT_ADC_P,
    input               VBAT_ADC_N
);

    assign POWER_DOWN_IO = 1'bZ;
    assign SDIO_LS = 1'd1;

    wire    BIST_failed;
    wire    BIST_finished;
    wire    PHY_CLKOUT;
    wire    usblocked;

    // Dynamic MBC0 virtual cartridge.  Uploads use the existing USB CDC
    // endpoint, stage into PSRAM, and only become visible after validation and
    // an explicit RUN command.
    wire        usb_rom_reset;
    wire        usb_rom_session_active;
    wire        usb_rom_valid;
    wire        usb_rom_begin_valid;
    wire [31:0] usb_rom_begin_size;
    wire [31:0] usb_rom_begin_crc32;
    wire        usb_rom_begin_ready;
    wire        usb_rom_write_valid;
    wire [31:0] usb_rom_write_addr;
    wire [7:0]  usb_rom_write_data;
    wire        usb_rom_write_ready;
    wire        usb_rom_commit_valid;
    wire        usb_rom_commit_ready;
    wire [7:0]  usb_rom_commit_status;
    wire        usb_rom_run_valid;
    wire        usb_rom_run_ready;
    wire [7:0]  usb_rom_run_status = 8'h00;
    wire        usb_rom_run_pulse;
    wire        usb_rom_abort_pulse;

    wire        vcart_ps_request;
    wire        vcart_ps_rnw;
    wire [22:0] vcart_ps_addr;
    wire [15:0] vcart_ps_din;
    wire [10:0] vcart_ps_burst_length;
    wire        vcart_ps_ready;
    wire        vcart_ps_write_next;
    wire        vcart_ps_done;
    wire        vcart_ps_dout_valid;
    wire [15:0] vcart_ps_dout;

    wire        upload_ps_request;
    wire        upload_ps_rnw;
    wire [22:0] upload_ps_addr;
    wire [15:0] upload_ps_din;
    wire [10:0] upload_ps_burst_length;
    wire        upload_busy_x;
    wire [22:0] vcart_active_base_x;

    wire        cache_ps_request;
    wire        cache_ps_rnw;
    wire [22:0] cache_ps_addr;
    wire [15:0] cache_ps_din;
    wire [10:0] cache_ps_burst_length;
    wire [14:0] vcart_addr_h;
    wire        vcart_read_h;
    wire [7:0]  vcart_data_h;
    wire        vcart_data_valid_h;
    wire        vcart_stall_h;
    wire        vcart_cache_idle_h;
    wire        vcart_core_hold_h;
    wire        vcart_core_reset_h;
    wire        vcart_enable_h;
    wire        vcart_activate_h;
    wire        vcart_upload_ready_usb;
    wire        vcart_hreset;
    wire        vcart_memreset_usb;
    (* ASYNC_REG = "TRUE" *) reg [1:0] vcart_cache_idle_usb_sync;
    (* ASYNC_REG = "TRUE" *) reg [1:0] upload_busy_h_sync;
    wire vcart_effective_hold_h = vcart_core_hold_h | upload_busy_h_sync[1];

    always @(posedge PHY_CLKOUT or posedge usb_rom_reset) begin
        if (usb_rom_reset)
            vcart_cache_idle_usb_sync <= 2'b00;
        else
            vcart_cache_idle_usb_sync <= {
                vcart_cache_idle_usb_sync[0], vcart_cache_idle_h
            };
    end
    assign vcart_ps_request = upload_busy_x ? upload_ps_request :
                                                cache_ps_request;
    assign vcart_ps_rnw = upload_busy_x ? upload_ps_rnw : cache_ps_rnw;
    assign vcart_ps_addr = upload_busy_x ? upload_ps_addr : cache_ps_addr;
    assign vcart_ps_din = upload_busy_x ? upload_ps_din : cache_ps_din;
    assign vcart_ps_burst_length = upload_busy_x ? upload_ps_burst_length :
                                                        cache_ps_burst_length;

    assign FPGA_LED_EN = 1'd1;

    wire lock_o;

    wire fClk;
    wire pClk;
    wire hClk;
    wire gClk;
    wire xClk;

    Gowin_PLL u_Gowin_PLL(
        .reset(1'd0),//input reset
        .clkout0(fClk), //output clkout0 ~150MHz
        .clkout1(pClk), //output clkout1 ~33.554MHz
        .clkout2(hClk), //output clkout2 ~16.777MHz
        .clkout3(gClk), //output clkout3 ~8.388MHz
        .clkout4(xClk), //output clkout4 ~75MHz
//        .clkout5(hdmiclk), //output clkout4 ~75MHz
        .lock(lock_o), //output lock
        .clkin(CLK_FPGA) //input clkin
    );

    reg [13:0] voltageSim = 14'd1500;
    reg voltageSimDir = 1'b0;

    reg [22:0] secondCounter = 'd0;
    reg secondEna;
    reg halfSecondEna;
    reg [16:0] percentCounter = 'd0;
    reg percentEna;

    always@(posedge gClk) begin
        percentEna <= 1'b0;
        if (percentCounter == 83886) begin
            percentEna     <= 1'b1;
            percentCounter <= 17'd0;
        end else begin
            percentCounter <= percentCounter + 1'd1;
        end

        secondEna      <= 1'b0;
        halfSecondEna  <= 1'b0;
        if (secondCounter == 4194303) begin
            halfSecondEna  <= 1'b1;
        end
        if (secondCounter == 8388607) begin
            secondEna      <= 1'b1;
            halfSecondEna  <= 1'b1;
            secondCounter  <= 23'd0;
            percentCounter <= 17'd0;
        end else begin
            secondCounter <= secondCounter + 1'd1;
        end

        if (secondEna) begin
            if (voltageSimDir) begin
                voltageSim <= voltageSim + 50;
                if (voltageSim > 1800) begin
                  voltageSimDir <= 1'b0;
                end
            end else begin
                voltageSim <= voltageSim - 50;
                if (voltageSim < 950) begin
                  voltageSimDir <= 1'b1;
                end
            end
        end
    end

    wire low_battery;
    wire boot_rom_enabled;
    wire LED_Green;
    wire LED_Red;
    wire LED_Yellow;
    wire LED_White;
    wire [7:0]  pmic_sys_status;

    always@(posedge xClk)
    begin
        if (LED_White) begin
            FPGA_LED_R <= 1'd0;
            FPGA_LED_B <= 1'd0;
            FPGA_LED_G <= 1'd0;
        end else if (LED_Green) begin
            FPGA_LED_R <= 1'd1;
            FPGA_LED_B <= 1'd1;
            FPGA_LED_G <= 1'd0;
        end else if (LED_Yellow) begin
            FPGA_LED_R <= 1'd0;
            FPGA_LED_B <= 1'd1;
            FPGA_LED_G <= secondCounter[4];
        end else if (LED_Red) begin
            FPGA_LED_R <= 1'd0;
            FPGA_LED_B <= 1'd1;
            FPGA_LED_G <= 1'd1;
        end else begin
            FPGA_LED_R <= 1'd1;
            FPGA_LED_B <= 1'd1;
            FPGA_LED_G <= 1'd1;
        end
    end

    wire [15:0]       hWrBurstQ;
    wire [15:0]       hWrBurstQ2;
    wire              hValid;
    wire              hHsync;
    wire              hVsync;

    wire gb_lcd_clkena;
    wire [14:0] gb_lcd_data;
    wire [1:0] gb_lcd_mode;
    wire gb_lcd_on;
    wire gb_lcd_vsync;
    wire LCD_INIT_DONE;

    wire              hGBNewLine;
    wire [22:0]       hGBAddress;
    wire              hGBWrite;
    wire [15:0]       hGBData;
    wire              LCD_ENABLE_UVC;


    reg LCD_VSYNC_r1;
    always@(posedge gClk)
        LCD_VSYNC_r1 <= LCD_VSYNC;

    reg memrst = 1'd0;

    // memrst is created in xClk and CART_DET can make it only one xClk wide.
    // Catch it asynchronously, then release independently on clean hClk and
    // USB clock edges.  The USB copy resets the complete ROM-loader epoch
    // (protocol plus bridge/run-control USB halves), not the USB device.
    virtual_cart_reset_sync u_virtual_cart_hreset_sync(
        .clk(hClk),
        .async_reset(memrst),
        .reset_out(vcart_hreset)
    );

    virtual_cart_reset_sync u_virtual_cart_usbreset_sync(
        .clk(PHY_CLKOUT),
        .async_reset(memrst),
        .reset_out(vcart_memreset_usb)
    );

    // ABORT and USB disconnect may arrive during a non-preemptive two-byte
    // PSRAM write.  The loader keeps busy asserted while draining that word;
    // retain the whole-core hold until that ownership is safely released.
    always @(posedge hClk or posedge memrst) begin
        if (memrst)
            upload_busy_h_sync <= 2'b00;
        else
            upload_busy_h_sync <= {upload_busy_h_sync[0], upload_busy_x};
    end

    reg LCD_EN1;
    reg LCD_EN0;
    reg LCD_EN;
    wire qMenuInit;
    wire LCD_BACKLIGHT_INIT;
    always@(posedge gClk or posedge memrst) begin
        if(memrst) begin
            LCD_EN <= 1'd0;
            LCD_EN0 <= 1'd0;
            LCD_EN1 <= 1'd0;
        end else begin
            if(LCD_VSYNC&~LCD_VSYNC_r1) begin
                LCD_EN0 <= LCD_INIT_DONE & LCD_BACKLIGHT_INIT;
                LCD_EN1 <= LCD_EN0;
                LCD_EN  <= LCD_EN1;
            end
            // synthesis translate_off
            LCD_EN  <= 1'd1;
            // synthesis translate_on
        end
    end

    wire [31:0] debug_system;
    wire [15:0] system_control;
    wire [17:0] LCD_DB_UVC;
    wire menuDisabled;
    wire slideOutActive;
    wire hDrawOSD;
    vid_system_top #(ISSIMU)
    u_vid_system_top(
        .gClk(gClk),
        .hClk(hClk),
        .pClk(pClk),
        .reset(memrst),

        .BTN_MENU(menuDisabled),
        .slideOutActive(slideOutActive),

        .LCD_DB(LCD_DB),
        .LCD_ENABLE_UVC(LCD_ENABLE_UVC),
        .LCD_DB_UVC(LCD_DB_UVC),
        .LCD_DOTCLK(LCD_DOTCLK),
        .LCD_ENABLE(LCD_ENABLE),
        .LCD_HSYNC(LCD_HSYNC),
        .LCD_EN(LCD_EN),
        .LCD_RESET(LCD_RESET),
        .LCD_SPI_CSX(LCD_SPI_CSX),
        .LCD_SPI_SCLK(LCD_SPI_SCLK),
        .LCD_SPI_SDA(LCD_SPI_SDA),
        .LCD_TE(LCD_TE),
        .LCD_VSYNC(LCD_VSYNC),
        .LCD_GENLOCK(),

        .frameBlendEnable(system_control[1]),
        .colorCorrectionEnableLCD(system_control[2]),
        .colorCorrectionEnableUVC(system_control[3]),
        .voltageLow(low_battery),
        .lowBattDispMode(system_control[14:13]),
        .showTimer(1'b0), //system_control[8]),
        .runTimer(system_control[9]),
        .resetTimer(system_control[10]),
        .gSecondEna(secondEna),
        .gPercentEna(percentEna),
        .debug_system(debug_system),
        .debug_system_on(1'b0),

        .hDrawOSD(hDrawOSD),
        .hGBNewLine(hGBNewLine),
        .hGBAddress(hGBAddress),
        .hGBWrite(hGBWrite),
        .hGBData(hGBData),

        .hValid(hValid),
        .hHsync(hHsync),
        .hVsync(hVsync),
        .hWrBurstQ(hWrBurstQ),
        .hWrBurstQ2(hWrBurstQ2),

        .LCD_INIT_DONE(LCD_INIT_DONE),
        .gb_lcd_clkena(gb_lcd_clkena),
        .gb_lcd_mode(gb_lcd_mode),
        .gb_lcd_on(gb_lcd_on),
        .gb_lcd_vsync(gb_lcd_vsync),
        .gb_lcd_data(gb_lcd_data)
    );

    wire [15:0] left, right;
    wire [7:0]  volume;
    wire        hHeadphones;

    aud_system_top u_aud_system_top(
        .gClk(gClk),
        .hClk(hClk),
        .reset_n(lock_o),
        .left(left),
        .right(right),

        .AUD_BCLK(AUD_BCLK),
        .AUD_DIN(AUD_DIN),
        .AUD_DOUT(),
        .AUD_MCLK(AUD_MCLK),
        .AUD_RESET(AUD_RESET),
        .AUD_WCLK(AUD_WCLK),

        .software_mute(system_control[0]),
        .pmic_sys_status(pmic_sys_status),
        .volume(volume),
        .hHeadphones(hHeadphones),
        .SCL(SCL),
        .SDA(SDA)
    );

    reg [17:0] CART_DET_sr;
    always@(posedge xClk)
        CART_DET_sr <= {CART_DET_sr[16:0], CART_DET};

    // CART_DET = 0 (no cart inserted)
    always@(posedge xClk or negedge lock_o)
        if(~lock_o)
            memrst <= 1'd1;
        else
            memrst <= CART_DET_sr[17:2] == 16'h7FFF || CART_DET_sr[17:2] == 16'h8000;

    mem_system_top #(ISSIMU)
    u_mem_system_top
    (
        .xClk(xClk),
        .fClk(fClk),
        .hClk(hClk),
        .reset(memrst),

        .QSPI_CLK(QSPI_CLK),
        .QSPI_MOSI(QSPI_MOSI),
        .QSPI_MISO(QSPI_MISO),
        .QSPI_CS(QSPI_CS),
        .QSPI_WP(QSPI_WP),
        .QSPI_HD(QSPI_HD),

        .PS_CE_N(PS_CE_N),
        .PS_CLK(PS_CLK),
        .PS_DQ(PS_DQ),
        .PS_DQS(PS_DQS),

        .BIST_failed(BIST_failed),
        .BIST_finished(BIST_finished),
        .qMenuInit(qMenuInit),
        .hGBNewLine(hGBNewLine),
        .hGBAddress(hGBAddress),
        .hGBWrite(hGBWrite),
        .hGBData(hGBData),

        // mm_burst_read_to_stream
        .hValid(gb_lcd_clkena),
        .hHsync(gb_lcd_mode[1]),
        .hVsync(gb_lcd_vsync),
        .hWrBurstQ(hWrBurstQ),
        .hWrBurstQ2(hWrBurstQ2),

        .vcart_request(vcart_ps_request),
        .vcart_rnw(vcart_ps_rnw),
        .vcart_addr(vcart_ps_addr),
        .vcart_din(vcart_ps_din),
        .vcart_burst_length(vcart_ps_burst_length),
        .vcart_ready(vcart_ps_ready),
        .vcart_write_next(vcart_ps_write_next),
        .vcart_done(vcart_ps_done),
        .vcart_dout_valid(vcart_ps_dout_valid),
        .vcart_dout(vcart_ps_dout)
    );

    virtual_cart_upload_bridge u_virtual_cart_upload_bridge(
        .usb_clk(PHY_CLKOUT),
        .usb_reset(usb_rom_reset),
        // BEGIN is not acknowledged until the core is held and any older
        // cache refill has completed, so PSRAM port 0 cannot change owners in
        // the middle of an arbiter transaction.
        .begin_gate_usb(vcart_upload_ready_usb &
                        vcart_cache_idle_usb_sync[1]),
        .begin_valid_usb(usb_rom_begin_valid),
        .begin_size_usb(usb_rom_begin_size),
        .begin_crc32_usb(usb_rom_begin_crc32),
        .begin_ready_usb(usb_rom_begin_ready),
        .write_valid_usb(usb_rom_write_valid),
        .write_addr_usb(usb_rom_write_addr),
        .write_data_usb(usb_rom_write_data),
        .write_ready_usb(usb_rom_write_ready),
        .commit_valid_usb(usb_rom_commit_valid),
        .commit_ready_usb(usb_rom_commit_ready),
        .commit_status_usb(usb_rom_commit_status),
        .abort_pulse_usb(usb_rom_abort_pulse),
        .run_pulse_usb(usb_rom_run_pulse),
        .xclk(xClk),
        .xreset(memrst),
        .ps_available(vcart_ps_ready),
        .active_base_x(vcart_active_base_x),
        .upload_busy_x(upload_busy_x),
        .ps_req(upload_ps_request),
        .ps_rnw(upload_ps_rnw),
        .ps_addr(upload_ps_addr),
        .ps_din(upload_ps_din),
        .ps_burst_len(upload_ps_burst_length),
        .ps_write_next(vcart_ps_write_next & upload_busy_x),
        .ps_done(vcart_ps_done & upload_busy_x)
    );

    virtual_cart_mbc0_cache u_virtual_cart_mbc0_cache(
        .hclk(hClk),
        .hreset(vcart_hreset),
        .enable(vcart_enable_h),
        .core_hold(vcart_effective_hold_h | vcart_core_reset_h),
        .invalidate(vcart_activate_h),
        .cart_addr(vcart_addr_h),
        .cart_rd(vcart_read_h),
        .cart_data(vcart_data_h),
        .cart_data_valid(vcart_data_valid_h),
        .core_stall(vcart_stall_h),
        .idle(vcart_cache_idle_h),
        .xclk(xClk),
        .xreset(memrst),
        .rom_base(vcart_active_base_x),
        .ps_req(cache_ps_request),
        .ps_rnw(cache_ps_rnw),
        .ps_addr(cache_ps_addr),
        .ps_din(cache_ps_din),
        .ps_burst_len(cache_ps_burst_length),
        .ps_dout(vcart_ps_dout),
        .ps_dout_valid(vcart_ps_dout_valid & ~upload_busy_x),
        .ps_done(vcart_ps_done & ~upload_busy_x)
    );

    reg usb_rom_begin_seen;
    reg usb_rom_begin_pulse;
    always @(posedge PHY_CLKOUT or posedge usb_rom_reset) begin
        if (usb_rom_reset) begin
            usb_rom_begin_seen <= 1'b0;
            usb_rom_begin_pulse <= 1'b0;
        end else begin
            usb_rom_begin_pulse <= 1'b0;
            if (!usb_rom_begin_valid)
                usb_rom_begin_seen <= 1'b0;
            else if (!usb_rom_begin_seen) begin
                usb_rom_begin_seen <= 1'b1;
                usb_rom_begin_pulse <= 1'b1;
            end
        end
    end

    wire usb_rom_commit_ok_pulse = usb_rom_commit_valid &&
                                    usb_rom_commit_ready &&
                                    usb_rom_commit_status == 8'h00;

    virtual_cart_run_control u_virtual_cart_run_control(
        .usb_clk(PHY_CLKOUT),
        .usb_reset(usb_rom_reset),
        .upload_begin_usb(usb_rom_begin_pulse),
        .upload_abort_usb(usb_rom_abort_pulse),
        .upload_commit_ok_usb(usb_rom_commit_ok_pulse),
        .run_pulse_usb(usb_rom_run_pulse),
        .hold_usb(),
        .upload_ready_usb(vcart_upload_ready_usb),
        .run_ready_usb(usb_rom_run_ready),
        .hclk(hClk),
        .hreset(vcart_hreset),
        .core_hold_hclk(vcart_core_hold_h),
        .core_reset_hclk(vcart_core_reset_h),
        .virtual_enable_hclk(vcart_enable_h),
        .activate_pulse_hclk(vcart_activate_h)
    );

    wire IR_RX_FILTER;

    wire lcd_on_int;
    wire lcd_off_overwrite;

    wire [8:0] MCU_buttons;

    wire BTN_MENU_ored = BTN_MENU & ~MCU_buttons[8]; // BTN_MENU is low active


    wire BTN_A_filtered;
    wire BTN_B_filtered;
    wire BTN_DPAD_DOWN_filtered;
    wire BTN_DPAD_LEFT_filtered;
    wire BTN_DPAD_RIGHT_filtered;
    wire BTN_DPAD_UP_filtered;
    wire BTN_SEL_filtered;
    wire BTN_START_filtered;

    button_debouncer debouncer_A         (gClk, BTN_A         , BTN_A_filtered         );
    button_debouncer debouncer_B         (gClk, BTN_B         , BTN_B_filtered         );
    button_debouncer debouncer_DPAD_DOWN (gClk, BTN_DPAD_DOWN , BTN_DPAD_DOWN_filtered );
    button_debouncer debouncer_DPAD_LEFT (gClk, BTN_DPAD_LEFT , BTN_DPAD_LEFT_filtered );
    button_debouncer debouncer_DPAD_RIGHT(gClk, BTN_DPAD_RIGHT, BTN_DPAD_RIGHT_filtered);
    button_debouncer debouncer_DPAD_UP   (gClk, BTN_DPAD_UP   , BTN_DPAD_UP_filtered   );
    button_debouncer debouncer_SEL       (gClk, BTN_SEL       , BTN_SEL_filtered       );
    button_debouncer debouncer_START     (gClk, BTN_START     , BTN_START_filtered     );

    wire [63:0] paletteBGIn;
    wire [63:0] paletteOBJ0In;
    wire [63:0] paletteOBJ1In;
    wire gbc_mode;
    wire [63:0] gpd;

    wire usb_bridge_enable;
    wire [7:0] usb_bridge_rx_data;
    wire usb_bridge_rx_valid;
    wire usb_bridge_rx_ready;

    emu_system_top u_emu_system_top(
        .hclk(hClk),
        .pclk(pClk),
        .reset_n(~memrst),//lock_o),
        .POWER_GOOD(~POWER_ON_FPGA),

        .customPaletteEna(paletteBGIn[63]),
        .paletteOff(system_control[12]),
        .paletteBGIn(paletteBGIn),
        .paletteOBJ0In(paletteOBJ0In),
        .paletteOBJ1In(paletteOBJ1In),
        .gbc_mode(gbc_mode),
        .gpd(gpd),

        .usb_bridge_enable(usb_bridge_enable),
        .usb_bridge_rx_data(usb_bridge_rx_data),
        .usb_bridge_rx_valid(usb_bridge_rx_valid),
        .usb_bridge_rx_ready(usb_bridge_rx_ready),

        .vcart_enable(vcart_enable_h),
        .vcart_core_hold(vcart_effective_hold_h),
        .vcart_core_reset(vcart_core_reset_h),
        .vcart_stall(vcart_stall_h),
        .vcart_data(vcart_data_h),
        .vcart_data_valid(vcart_data_valid_h),
        .vcart_addr(vcart_addr_h),
        .vcart_read(vcart_read_h),

        .BTN_NODIAGONAL(system_control[11]),
        .BTN_A(BTN_A_filtered | MCU_buttons[3]),
        .BTN_B(BTN_B_filtered | MCU_buttons[2]),
        .BTN_DPAD_DOWN(BTN_DPAD_DOWN_filtered | MCU_buttons[7]),
        .BTN_DPAD_LEFT(BTN_DPAD_LEFT_filtered | MCU_buttons[6]),
        .BTN_DPAD_RIGHT(BTN_DPAD_RIGHT_filtered | MCU_buttons[5]),
        .BTN_DPAD_UP(BTN_DPAD_UP_filtered | MCU_buttons[4]),
        .BTN_MENU(~BTN_MENU_ored),
        .BTN_SEL(BTN_SEL_filtered | MCU_buttons[1]),
        .BTN_START(BTN_START_filtered | MCU_buttons[0]),
        .MENU_CLOSED(menuDisabled & ~slideOutActive),

        .CART_A(CART_A),
        .CART_CLK(CART_CLK),
        .CART_CS(CART_CS),
        .CART_D(CART_D),
        .CART_RD(CART_RD),
        .CART_RST(CART_RST),
        .CART_WR(CART_WR),
        .CART_DATA_DIR_E(CART_DATA_DIR_E),

        .IR_RX(IR_RX),
        .IR_LED(IR_LED),

        .LINK_CLK(LINK_CLK),
        .LINK_IN(LINK_IN),
        .LINK_OUT(LINK_OUT),

        .lcd_on_int(lcd_on_int),
        .lcd_off_overwrite(lcd_off_overwrite),

        .boot_rom_enabled(boot_rom_enabled),

        // audio
        .left(left),
        .right(right),
        // video
        .LCD_INIT_DONE(LCD_INIT_DONE),
        .gb_lcd_clkena(gb_lcd_clkena),
        .gb_lcd_mode(gb_lcd_mode),
        .gb_lcd_on(gb_lcd_on),
        .gb_lcd_vsync(gb_lcd_vsync),
        .gb_lcd_data(gb_lcd_data)
    );

    reg UART_TXD;
    wire UART_RXD;
    always@(posedge PHY_CLKOUT or negedge usblocked)
    begin
        if(~usblocked)
        begin
            UART_TXD     <= 1'd1;
            ESP32_MCU_D4 <= 1'd1;
        end
        else
        begin
            UART_TXD     <= ESP32_MCU_D3;
            ESP32_MCU_D4 <= UART_RXD;
        end
    end
    wire UART_DTR;
    wire UART_RTS;
    wire [1:0] DTRRTS = {UART_DTR, UART_RTS};



    reg [11:0] ESP_BOOT_DELAY_COUNTER = 0;
    reg [7:0] ESP_BOOT_DELAY_SHIFT = 0;


    reg ESP32_EN_INT = 1;
    reg ESP32_IO0_INT = 1;

    // 8MHz clock
    always@(posedge gClk) begin

        ESP32_IO0 <= ESP32_IO0_INT;

        ESP_BOOT_DELAY_COUNTER <= ESP_BOOT_DELAY_COUNTER + 1'b1;

        if(ESP_BOOT_DELAY_COUNTER == 0) begin
            ESP_BOOT_DELAY_SHIFT <= {ESP_BOOT_DELAY_SHIFT[6:0], ESP32_EN_INT};
            ESP32_EN <= ESP_BOOT_DELAY_SHIFT[7];
           end

        if(~ESP32_EN_INT) begin
            ESP_BOOT_DELAY_SHIFT <= 8'b0;
            ESP32_EN <= 0;
        end
    end

    always@(posedge PHY_CLKOUT or negedge usblocked)
    begin
        if(~usblocked)
        begin
            ESP32_EN_INT <= 1'd1;
            ESP32_IO0_INT <= 1'd1;
        end
        else
        begin
            ESP32_EN_INT <= ~UART_RTS;
            ESP32_IO0_INT <= (DTRRTS == 2'b00);
        end
    end

    wire clk24;
    wire [7:0] debugs;

    assign HDMI_D_P[2] = lcd_on_int;
    assign HDMI_D_N[2] = hDrawOSD;
    assign HDMI_D_P[1] = lcd_off_overwrite;
    assign HDMI_D_N[1] = gb_lcd_on;
    assign HDMI_D_P[0] = gb_lcd_vsync;
    assign HDMI_D_N[0] = gb_lcd_mode[1];
    assign HDMI_CLK_P = gb_lcd_clkena;
    assign HDMI_CLK_N = hGBWrite;

    reg hr1;
    reg vr1;
    reg he1;
    reg [17:0] d1;

    always@(posedge gClk or posedge memrst)
    begin
        if(memrst)
        begin
            hr1 <= 'd0;
            vr1 <= 'd0;
            he1 <= 'd0;
            d1  <= 'd0;
        end
        else
        begin
            hr1 <= LCD_HSYNC;
            vr1 <= LCD_VSYNC;
            he1 <= LCD_ENABLE_UVC;
            d1  <= LCD_DB_UVC;
        end
    end

    reg [23:0] usbinitcnt;
    reg usbrst = 1'd1;

    // 8388607 = 1s
    always@(posedge gClk or negedge lock_o)
        if(~lock_o)
        begin
            usbinitcnt <= 'd0;
            usbrst     <= 1'd1;
        end
        else
            if(usbinitcnt < 8388607)
            begin
                usbinitcnt <= usbinitcnt + 1'd1;
                usbrst <= 1'd1;
            end
            else
                usbrst <= 1'd0;

    usbuvcuart_top u_usb_top(
        .CLK_24MHz(CLK_24MHz),
        .ERST(usbrst),
        .pClk(PHY_CLKOUT),
        .usblocked(usblocked),
        .hClk(gClk),
        .gbClk(hClk),

        .usbBridgeEnable(usb_bridge_enable),
        .usbBridgeRxData(usb_bridge_rx_data),
        .usbBridgeRxValid(usb_bridge_rx_valid),
        .usbBridgeRxReady(usb_bridge_rx_ready),

        .usbRomSessionActive(usb_rom_session_active),
        .usbRomValid(usb_rom_valid),
        .usbRomBeginValid(usb_rom_begin_valid),
        .usbRomBeginSize(usb_rom_begin_size),
        .usbRomBeginCrc32(usb_rom_begin_crc32),
        .usbRomBeginReady(usb_rom_begin_ready),
        .usbRomWriteValid(usb_rom_write_valid),
        .usbRomWriteAddr(usb_rom_write_addr),
        .usbRomWriteData(usb_rom_write_data),
        .usbRomWriteReady(usb_rom_write_ready),
        .usbRomCommitValid(usb_rom_commit_valid),
        .usbRomCommitReady(usb_rom_commit_ready),
        .usbRomCommitStatus(usb_rom_commit_status),
        .usbRomRunValid(usb_rom_run_valid),
        .usbRomRunReady(usb_rom_run_ready),
        .usbRomRunStatus(usb_rom_run_status),
        .usbRomRunPulse(usb_rom_run_pulse),
        .usbRomAbortPulse(usb_rom_abort_pulse),
        .usbRomExternalReset(vcart_memreset_usb),
        .usbRomReset(usb_rom_reset),

        .UART_TXD(UART_RXD), // output
        .UART_RXD(UART_TXD), // input
        .E_UART_DTR(UART_DTR), // used for ESP32_EN
        .E_UART_RTS(UART_RTS), // used for ESP32_IO0 (bootloader select)

        .left(left),
        .right(right),

        .hLineValid(hr1),
        .hEnable(he1),
        .hFrameValid(vr1),
        .hData(d1),
        .debugs(debugs),
        .playerNum({4'd0, system_control[7:4]}),
        .usb_dxp_io(usb_dxp_io),
        .usb_dxn_io(usb_dxn_io),
        .usb_rxdp_i(usb_rxdp_i),
        .usb_rxdn_i(usb_rxdn_i),
        .usb_pullup_en_o(usb_pullup_en_o),
        .usb_term_dp_io(usb_term_dp_io),
        .usb_term_dn_io(usb_term_dn_io)
    );

    wire [13:0] hAdcValue_r1;
    wire hAdcReq_ext;
    wire hAdcReady_r1;
    adc_wrap u_adc_wrap(
        .clk(gClk),
        .reset_n(lock_o),
        .hAdcReq_ext(hAdcReq_ext),
        .hAdcValue_r1(hAdcValue_r1),
        .hAdcReady_r1(hAdcReady_r1),
        .VBAT_ADC_P(VBAT_ADC_P),
        .VBAT_ADC_N(VBAT_ADC_N)
    );

    wire [7:0]  uart_tx_data;
    wire        uart_tx_busy;
    wire        uart_tx_val;

    wire [15:0] uart_rx_data;
    wire        uart_rx_val;

    wire menu_gated = qMenuInit&(CART_DET_sr[6:3]==4'b1111) ? BTN_MENU_ored : 1'b1;

    system_monitor u_system_monitor(
        .clk(gClk),
        .reset(~lock_o),
        .BTN_A(BTN_A_filtered),
        .BTN_B(BTN_B_filtered),
        .BTN_DPAD_DOWN(BTN_DPAD_DOWN_filtered),
        .BTN_DPAD_LEFT(BTN_DPAD_LEFT_filtered),
        .BTN_DPAD_RIGHT(BTN_DPAD_RIGHT_filtered),
        .BTN_DPAD_UP(BTN_DPAD_UP_filtered),
        .BTN_MENU(menu_gated),
        .BTN_SEL(BTN_SEL_filtered),
        .BTN_START(BTN_START_filtered),
        .menuDisabled(menuDisabled),
        .LCD_BACKLIGHT_INIT(LCD_BACKLIGHT_INIT),
        .LCD_INIT_DONE(LCD_INIT_DONE & ~boot_rom_enabled),
        .LCD_PWM(LCD_PWM),
        .hAdcReq_ext(hAdcReq_ext),
        //.hAdcValue_r1(voltageSim),
        .hAdcValue_r1(hAdcValue_r1),
        .hAdcReady_r1(hAdcReady_r1),
        .ADC_SEL(ADC_SEL),
        .hButtons(9'd0),
        .MCU_buttons(MCU_buttons),
        .hVolume(volume[6:0]),
        .pmic_sys_status(pmic_sys_status),
        .hHeadphones(hHeadphones),
        .gSecondEna(secondEna),
        .gHalfSecondEna(halfSecondEna),
        .debug_system(debug_system),
        .low_battery(low_battery),
        .LED_Green(LED_Green),
        .LED_Red(LED_Red),
        .LED_Yellow(LED_Yellow),
        .LED_White(LED_White),
        .system_control(system_control),
        .paletteBGIn(paletteBGIn),
        .paletteOBJ0In(paletteOBJ0In),
        .paletteOBJ1In(paletteOBJ1In),
        .gbc_mode(gbc_mode),
        .gpd(gpd),
        .uart_rx_data(uart_rx_data[7:0]),
        .uart_rx_val(uart_rx_val),
        .uart_tx_busy(uart_tx_busy),
        .uart_tx_data(uart_tx_data),
        .uart_tx_val(uart_tx_val)
    );

    UART2
    #(.CLK_FREQ(30'd8388608))
    u_UART2
    (
        .CLK(gClk), // clock
        .RST(~lock_o), // reset
        // UART INTERFACE
        .UART_TXD(ESP32_MCU_D11), //output
        .UART_RXD(ESP32_MCU_D12), //input
        .UART_RTS(), //output // when UART_RTS = 0, UART This Device Ready to receive.
        .UART_CTS(1'd0), //input// when UART_CTS = 0, UART Opposite Device Ready to receive.
        // UART Control Reg
        .BAUD_RATE(32'd115200), //input 32
        .PARITY_BIT(8'd0), // input 8
        .STOP_BIT(8'd0), // input 8
        .DATA_BITS(8'd8), // input 8
        // USER DATA INPUT INTERFACE
        .TX_DATA({8'd0, uart_tx_data}), //input 16
        .TX_DATA_VAL(uart_tx_val), //input 1 when TX_DATA_VAL = 1, data on TX_DATA will be transmit, DATA_SEND can set to 1 only when BUSY = 0
        .TX_BUSY(uart_tx_busy), //output when BUSY = 1 transiever is busy, you must not set DATA_SEND to 1
        // USER FIFO CONTROL INTERFACE
        .RX_DATA(uart_rx_data), //output 16
        .RX_DATA_VAL(uart_rx_val)//output
    );

    assign I2S_BCLK = menuDisabled;

endmodule
