# Headless Gowin FPGA Designer build for the EVT1 X2 board.
#
# Run with the full/Standard Gowin FPGA Designer shell:
#   gw_sh build_evt1_x2_headless.tcl

set script_dir [file dirname [file normalize [info script]]]
cd $script_dir

set_device GW5A-EV25UG256CC1/I0 -device_version A

set_option -output_base_name evt1_x2
set_option -synthesis_tool gowinsynthesis
set_option -top_module top
set_option -verilog_std sysv2017
set_option -vhdl_std vhd2008
set_option -rw_check_on_ram 1

set_option -clock_route_order 1
set_option -timing_driven 1
set_option -cst_warn_to_error 1
set_option -place_option 0
set_option -route_option 1
set_option -ireg_in_iob 1
set_option -oreg_in_iob 1
set_option -ioreg_in_iob 1
set_option -replicate_resources 0
set_option -route_maxfan 23
set_option -correct_hold_violation 1

set_option -use_sspi_as_gpio 1
set_option -use_mspi_as_gpio 1
set_option -use_i2c_as_gpio 1
set_option -use_cpu_as_gpio 1

set_option -bit_format bin
set_option -bit_crc_check 1
set_option -bit_compress 0
set_option -bit_security 1
set_option -bit_incl_bsram_init 1
set_option -bg_programming jtag_sspi_qsspi
set_option -multi_boot 0
set_option -secure_mode 0
set_option -loading_rate 210/2
set_option -program_done_bypass 0
set_option -power_on_reset_monitor 1
set_option -turn_off_bg 0
set_option -wakeup_mode 0
set_option -user_code 1337D00D
set_option -unused_pin default

add_file -type verilog "src/Gameboy_MiSTer/rtl/hdma.v"
add_file -type verilog "src/Gameboy_MiSTer/rtl/timer.v"
add_file -type verilog "src/fifo1k/fifo1k.v"
add_file -type verilog "src/gowin_adc/gowin_adc.v"
add_file -type verilog "src/gowin_pll_preevt/gowin_pll.v"
add_file -type verilog "src/rtl/BSP/ST7785_init.v"
add_file -type verilog "src/rtl/BSP/ST7785_panel_master.v"
add_file -type verilog "src/rtl/BSP/adc_wrap.v"
add_file -type verilog "src/rtl/BSP/aud_system_top.v"
add_file -type verilog "src/rtl/BSP/button_debounce.v"
add_file -type verilog "src/rtl/BSP/gb_burst_write.v"
add_file -type verilog "src/rtl/BSP/i2c_master.sv"
add_file -type verilog "src/rtl/BSP/mem_system_top.sv"
add_file -type verilog "src/rtl/BSP/mm_burst_read_to_stream.v"
add_file -type verilog "src/rtl/BSP/mm_burst_write.v"
add_file -type verilog "src/rtl/BSP/mpmc.v"
add_file -type verilog "src/rtl/BSP/polling_master.v"
add_file -type verilog "src/rtl/BSP/qspi_slave.v"
add_file -type verilog "src/rtl/BSP/system_monitor.sv"
add_file -type verilog "src/rtl/BSP/system_monitor_arbiter.sv"
add_file -type verilog "src/rtl/BSP/tlv320_init.v"
add_file -type verilog "src/rtl/BSP/uart/fixed_point_divider/fixed_point_divider.v"
add_file -type verilog "src/rtl/BSP/uart/uart.v"
add_file -type verilog "src/rtl/BSP/uart_packet_wrapper_rx.sv"
add_file -type verilog "src/rtl/BSP/uart_packet_wrapper_tx.sv"
add_file -type verilog "src/rtl/BSP/vid_system_top.sv"
add_file -type verilog "src/rtl/BSP/vid_tpg.v"
add_file -type verilog "src/rtl/EMU/CORE/cheatcodes.sv"
add_file -type verilog "src/rtl/EMU/CORE/dpramV.v"
add_file -type verilog "src/rtl/EMU/CORE/dpram_difV.v"
add_file -type verilog "src/rtl/EMU/CORE/gb.v"
add_file -type verilog "src/rtl/EMU/CORE/link.v"
add_file -type verilog "src/rtl/EMU/CORE/sprites.v"
add_file -type verilog "src/rtl/EMU/CORE/video.v"
add_file -type verilog "src/rtl/EMU/CORE/videoBypass.v"
add_file -type verilog "src/rtl/EMU/cart.v"
add_file -type verilog "src/rtl/EMU/virtual_cart_bus_data_hold.sv"
add_file -type verilog "src/rtl/EMU/virtual_cart_mbc0_cache.sv"
add_file -type verilog "src/rtl/EMU/virtual_cart_rom_loader.sv"
add_file -type verilog "src/rtl/EMU/virtual_cart_run_control.sv"
add_file -type verilog "src/rtl/EMU/virtual_cart_upload_bridge.sv"
add_file -type verilog "src/rtl/EMU/emu_system_top.v"
add_file -type verilog "src/rtl/USB/USBUVCUART/Gowin_PLL_UVC/Gowin_PLL_UVC.v"
add_file -type verilog "src/rtl/USB/USBUVCUART/color_space_convertor/color_space_convertor.v"
add_file -type verilog "src/rtl/USB/USBUVCUART/fifo_video/fifo_video.v"
add_file -type verilog "src/rtl/USB/USBUVCUART/sync_fifo/sync_rx_pkt_fifo.v"
add_file -type verilog "src/rtl/USB/USBUVCUART/sync_fifo/sync_tx_pkt_fifo.v"
add_file -type verilog "src/rtl/USB/USBUVCUART/sync_fifo/usb_fifo.v"
add_file -type verilog "src/rtl/USB/USBUVCUART/usb_cdc_rx_bridge.v"
add_file -type verilog "src/rtl/USB/USBUVCUART/usb_rom_protocol.v"
add_file -type verilog "src/rtl/USB/USBUVCUART/uart/uart.v"
add_file -type verilog "src/rtl/USB/USBUVCUART/usb2_0_softphy/static_macro_define.v"
add_file -type verilog "src/rtl/USB/USBUVCUART/usb2_0_softphy/usb2_0_softphy_encryption.v"
add_file -type verilog "src/rtl/USB/USBUVCUART/usb2_0_softphy/usb2_0_softphy_name.v"
add_file -type verilog "src/rtl/USB/USBUVCUART/usb2_0_softphy/usb2_0_softphy_top.v"
add_file -type verilog "src/rtl/USB/USBUVCUART/usb_device_controller/usb_device_controller.v"
add_file -type verilog "src/rtl/USB/USBUVCUART/usb_video/usb_defs.v"
add_file -type verilog "src/rtl/USB/USBUVCUART/usb_video/usb_descriptor_video.v"
add_file -type verilog "src/rtl/USB/USBUVCUART/usb_video/uvc_defs.v"
add_file -type verilog "src/rtl/USB/USBUVCUART/usbuvcuart_top.v"
add_file -type verilog "src/top.v"
add_file -type vhdl "src/Gameboy_MiSTer/rtl/T80/T80_ALU.vhd"
add_file -type vhdl "src/Gameboy_MiSTer/rtl/T80/T80_Pack.vhd"
add_file -type vhdl "src/Gameboy_MiSTer/rtl/T80/T80_Reg.vhd"
add_file -type vhdl "src/Gameboy_MiSTer/rtl/gb_savestates.vhd"
add_file -type vhdl "src/Gameboy_MiSTer/rtl/gb_statemanager.vhd"
add_file -type vhdl "src/Gameboy_MiSTer/rtl/reg_savestates.vhd"
add_file -type vhdl "src/rtl/BSP/MultiPortRamCtrl.vhd"
add_file -type vhdl "src/rtl/BSP/PSRAMBIST_Burst.vhd"
add_file -type vhdl "src/rtl/BSP/PSRAMController.vhd"
add_file -type vhdl "src/rtl/BSP/overlayBatteryBack.vhd"
add_file -type vhdl "src/rtl/BSP/overlayBatteryFront.vhd"
add_file -type vhdl "src/rtl/BSP/overlayDebug.vhd"
add_file -type vhdl "src/rtl/BSP/overlayTimerBack.vhd"
add_file -type vhdl "src/rtl/BSP/overlayTimerFront.vhd"
add_file -type vhdl "src/rtl/BSP/overlayTimerNumber.vhd"
add_file -type vhdl "src/rtl/BSP/uart/uart_rx.vhd"
add_file -type vhdl "src/rtl/BSP/uart/uart_tx.vhd"
add_file -type vhdl "src/rtl/EMU/CORE/T80/GBse.vhd"
add_file -type vhdl "src/rtl/EMU/CORE/T80/T80.vhd"
add_file -type vhdl "src/rtl/EMU/CORE/T80/T80_MCode.vhd"
add_file -type vhdl "src/rtl/EMU/CORE/bus_savestates.vhd"
add_file -type vhdl "src/rtl/EMU/CORE/gbc_snd.vhd"
add_file -type vhdl "src/rtl/EMU/CORE/speedcontrol.vhd"
add_file -type cst "src/board/evt1_x2/evt1_x2.cst"
add_file -type sdc "src/board/evt1_x2/evt1_x2.sdc"
add_file -type other "src/rtl/BSP/tlv320regs.hex"

run all
