DEF rLCDC EQU $ff40
DEF rLY EQU $ff44
DEF rBGP EQU $ff47
DEF rVBK EQU $ff4f
DEF rBGPI EQU $ff68
DEF rBGPD EQU $ff69
DEF rUsbData EQU $ff72
DEF rUsbStatus EQU $ff73
DEF rUsbControl EQU $ff74

SECTION "Cartridge Header", ROM0[$100]
    nop
    jp Start
    ds $150 - @, 0

SECTION "Main", ROM0[$150]
Start:
    di
    ld sp, $dfff

.waitVBlank:
    ldh a, [rLY]
    cp 144
    jr c, .waitVBlank

    xor a
    ldh [rLCDC], a
    ldh [rVBK], a

    ld hl, HexTiles
    ld de, $8000
    ld bc, HexTilesEnd - HexTiles
.copyTiles:
    ld a, [hli]
    ld [de], a
    inc de
    dec bc
    ld a, b
    or c
    jr nz, .copyTiles

    ld hl, $9800
    ld bc, 32 * 32
.clearMap:
    xor a
    ld [hli], a
    dec bc
    ld a, b
    or c
    jr nz, .clearMap

    ; CGB background-map attributes live in VRAM bank 1.  The boot ROM may
    ; leave them nonzero, which can select the wrong tile bank/palette or flip
    ; otherwise blank cells.  Clear the matching attribute map too.
    ld a, 1
    ldh [rVBK], a
    ld hl, $9800
    ld bc, 32 * 32
.clearAttributes:
    xor a
    ld [hli], a
    dec bc
    ld a, b
    or c
    jr nz, .clearAttributes
    xor a
    ldh [rVBK], a

    ld a, $e4
    ldh [rBGP], a

    ; This cartridge is CGB-only, so FF47 is not the active background
    ; palette.  Program CGB palette 0 explicitly: color 0 is white and color
    ; 3 (both tile bitplanes set by HexTiles) is black.
    ld a, $80
    ldh [rBGPI], a
    ld a, $ff
    ldh [rBGPD], a
    ld a, $7f
    ldh [rBGPD], a
    xor a
    ld b, 6
.clearCgbColors:
    ldh [rBGPD], a
    dec b
    jr nz, .clearCgbColors

    ld a, $91
    ldh [rLCDC], a

    ld hl, $9800
    ld a, l
    ld [wCursor], a
    ld a, h
    ld [wCursor + 1], a
    xor a
    ld [wColumn], a
    ld [wRow], a

    ld a, $c3
    ldh [rUsbControl], a

.poll:
    ldh a, [rUsbStatus]
    bit 0, a
    jr z, .poll

.waitDrawTime:
    ldh a, [rLY]
    cp 144
    jr c, .waitDrawTime

    ldh a, [rUsbData]
    call DrawByte

.waitNextFrame:
    ldh a, [rLY]
    cp 144
    jr nc, .waitNextFrame
    jr .poll

DrawByte:
    ld b, a
    ld a, [wCursor]
    ld l, a
    ld a, [wCursor + 1]
    ld h, a

    ld a, b
    swap a
    and $0f
    inc a
    ld [hli], a
    ld a, b
    and $0f
    inc a
    ld [hli], a

    ld a, [wColumn]
    inc a
    cp 10
    jr c, .saveColumn

    xor a
    ld [wColumn], a
    ld de, 12
    add hl, de
    ld a, [wRow]
    inc a
    cp 18
    jr c, .saveRow

    xor a
    ld hl, $9800
.saveRow:
    ld [wRow], a
    jr .saveCursor

.saveColumn:
    ld [wColumn], a
.saveCursor:
    ld a, l
    ld [wCursor], a
    ld a, h
    ld [wCursor + 1], a
    ret

MACRO TILE
    db \1, \1, \2, \2, \3, \3, \4, \4
    db \5, \5, \6, \6, \7, \7, \8, \8
ENDM

HexTiles:
    TILE $00, $00, $00, $00, $00, $00, $00, $00 ; blank
    TILE $38, $44, $4c, $54, $64, $44, $38, $00 ; 0
    TILE $10, $30, $10, $10, $10, $10, $38, $00 ; 1
    TILE $38, $44, $04, $08, $10, $20, $7c, $00 ; 2
    TILE $38, $44, $04, $18, $04, $44, $38, $00 ; 3
    TILE $08, $18, $28, $48, $7c, $08, $08, $00 ; 4
    TILE $7c, $40, $78, $04, $04, $44, $38, $00 ; 5
    TILE $18, $20, $40, $78, $44, $44, $38, $00 ; 6
    TILE $7c, $04, $08, $10, $20, $20, $20, $00 ; 7
    TILE $38, $44, $44, $38, $44, $44, $38, $00 ; 8
    TILE $38, $44, $44, $3c, $04, $08, $30, $00 ; 9
    TILE $38, $44, $44, $7c, $44, $44, $44, $00 ; A
    TILE $78, $44, $44, $78, $44, $44, $78, $00 ; B
    TILE $38, $44, $40, $40, $40, $44, $38, $00 ; C
    TILE $78, $44, $44, $44, $44, $44, $78, $00 ; D
    TILE $7c, $40, $40, $78, $40, $40, $7c, $00 ; E
    TILE $7c, $40, $40, $78, $40, $40, $40, $00 ; F
HexTilesEnd:

SECTION "State", WRAM0
wCursor: ds 2
wColumn: ds 1
wRow: ds 1
