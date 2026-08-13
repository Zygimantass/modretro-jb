PLATFORM := $(shell uname -s)
.DELETE_ON_ERROR:
ifneq ($(findstring MINGW,$(PLATFORM)),)
PLATFORM := windows32
endif
ifneq ($(findstring MSYS,$(PLATFORM)),)
PLATFORM := windows32
endif

OBJ := ./obj
BIN := ./bin
UPSTREAM_SRC := ../../../../Gameboy_MiSTer/BootROMs/src

ifeq ($(PLATFORM),windows32)
_ := $(shell chcp 65001)
EXESUFFIX := .exe
NATIVE_CC := clang -IWindows -Wno-deprecated-declarations --target=i386-pc-windows
NULL := NUL
else
EXESUFFIX :=
NATIVE_CC := cc
NULL := /dev/null
endif

IMG_COMPRESS := $(OBJ)/logo-compress$(EXESUFFIX)
LOGO_PNG := $(OBJ)/paradigm_mark.png
LOGO_1BPP := $(OBJ)/paradigm_mark.1bpp
LOGO_RLE := $(OBJ)/paradigm_mark.rle

.PHONY: default bootroms clean check
default: bootroms

bootroms: cgb_boot.mif.vmem check

$(LOGO_PNG): paradigm_mark.svg render_logo.py
	@mkdir -p $(dir $@)
	python3 render_logo.py $< $@

$(LOGO_1BPP): $(LOGO_PNG)
	@mkdir -p $(dir $@)
	rgbgfx -d 1 -L 0,0:16,3 -Z -o $@ $<

$(IMG_COMPRESS): logo-compress.c
	@mkdir -p $(dir $@)
	$(NATIVE_CC) -std=c99 -Wall -Werror $< -o $@

$(LOGO_RLE): $(LOGO_1BPP) $(IMG_COMPRESS)
	$(realpath $(IMG_COMPRESS)) < $< > $@

$(BIN)/cgb_boot.raw: cgb_boot.asm $(UPSTREAM_SRC)/hardware.inc $(LOGO_RLE)
	@mkdir -p $(dir $@)
	rgbasm -i $(OBJ) -i $(UPSTREAM_SRC) -o $(OBJ)/cgb_boot.o $<
	rgblink -p 0 -m $(BIN)/cgb_boot.map -o $@ $(OBJ)/cgb_boot.o

$(BIN)/cgb_boot.bin: $(BIN)/cgb_boot.raw
	dd if=$< of=$@ bs=2048 count=1 2> $(NULL)
	test "$$(wc -c < $@ | tr -d ' ')" = 2048

cgb_boot.mif.vmem: $(BIN)/cgb_boot.bin
	hexdump -v -e '1/1 "%02X \r\n"' $< > $@
	test "$$(wc -l < $@ | tr -d ' ')" = 2048

check: cgb_boot.mif.vmem $(BIN)/cgb_boot.bin $(LOGO_1BPP) $(LOGO_RLE)
	python3 check_bootrom.py \
		$(BIN)/cgb_boot.bin $(LOGO_1BPP) $(LOGO_RLE) cgb_boot.mif.vmem

clean:
	rm -rf $(OBJ) $(BIN)
