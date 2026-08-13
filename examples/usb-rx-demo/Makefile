ROM := usb_rx_demo.gb

.PHONY: all clean

all: $(ROM)

$(ROM): usb_rx_demo.asm
	rgbasm -o usb_rx_demo.o $<
	rgblink -o $@ -n usb_rx_demo.sym usb_rx_demo.o
	rgbfix -v -p 0 -C -t "USB RX DEMO" $@

clean:
	rm -f usb_rx_demo.o usb_rx_demo.sym $(ROM)
