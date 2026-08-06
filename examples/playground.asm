; ***************************************************************************
;
; playground.asm — the first interactive otto program
;
; A sprite you steer with the d-pad; button I plays a PSG square blip.
; Exercises: otto cart header, sprites + auto SATB-DMA, per-frame input,
; direct PSG programming — the core loop of any otto game.
;
; ***************************************************************************

;otto title: playground
;otto author: otto

BAT_LINE	=	64
BAT_SIZE	=	64 * 32
SAT_ADDR	=	BAT_SIZE		; SATB source: VRAM $0800.
CHR_ZERO	=	BAT_SIZE / 16
CHR_0x10	=	CHR_ZERO + 16
CHR_0x20	=	CHR_ZERO + 32

SPR_VRAM	=	$1000			; 16x16 pattern (after the font).
SPR_CODE	=	SPR_VRAM >> 5

__trampolineptr	=	$FFCF			; Keep .proc thunks below the
						; otto cart header at $FFD0.

		include "bare-startup.asm"

		.list
		.mlist

		include	"common.asm"
		include	"vdc.asm"
		include	"font.asm"
		include "joypad.asm"

		.zp
spr_x:		ds	1
spr_y:		ds	1
blip_timer:	ds	1

		.code

bare_main:	call	init_256x224		; Initialize VDC & VRAM.

		; Upload the font to VRAM (colors 4-7, like the starter).

		stz	<_di + 0
		lda	#>(CHR_0x10 * 16)
		sta	<_di + 1
		lda	#$FF
		sta	<_al
		stz	<_ah
		lda	#16 + 96
		sta	<_bl
		lda	#<my_font
		sta	<_bp + 0
		lda	#>my_font
		sta	<_bp + 1
		ldy	#^my_font
		call	dropfnt8x8_vdc

		; Upload the 16x16 sprite pattern (64 words) to SPR_VRAM.

		lda	#<SPR_VRAM
		sta	<_di + 0
		lda	#>SPR_VRAM
		sta	<_di + 1
		call	vdc_di_to_mawr
		cly
.spr_copy:	lda	spr_data, y
		sta	VDC_DL
		lda	spr_data + 1, y
		sta	VDC_DH
		iny
		iny
		cpy	#128
		bcc	.spr_copy

		; BG palette 0 and sprite palette 0.

		stz	<_al
		lda	#1
		sta	<_ah
		lda	#<bg_pal
		sta	<_bp + 0
		lda	#>bg_pal
		sta	<_bp + 1
		ldy	#^bg_pal
		call	load_palettes
		lda	#16			; Sprite palettes are 16-31.
		sta	<_al
		lda	#1
		sta	<_ah
		lda	#<spr_pal
		sta	<_bp + 0
		lda	#>spr_pal
		sta	<_bp + 1
		ldy	#^spr_pal
		call	load_palettes
		call	xfer_palettes

		; Instructions.

		lda	#<(24*64 + 5)
		sta	<_di + 0
		lda	#>(24*64 + 5)
		sta	<_di + 1
		call	vdc_di_to_mawr
		cly
.tloop:		lda	.msg, y
		beq	.tdone
		clc
		adc	#<CHR_ZERO
		sta	VDC_DL
		lda	#$00
		adc	#>CHR_ZERO
		sta	VDC_DH
		iny
		bra	.tloop
.tdone:

		; PSG channel 0: load a square wave, leave it silent.

		stz	PSG_R0			; Select channel 0.
		lda	#$FF
		sta	PSG_R1			; Main amplitude: full.
		sta	PSG_R5			; L/R amplitude: full.
		lda	#$40			; DDA on+off resets the
		sta	PSG_R4			; waveform write index.
		stz	PSG_R4
		cly
.wave:		cpy	#16
		lda	#$00			; 16 samples low ...
		bcc	.wr
		lda	#$1F			; ... 16 samples high.
.wr:		sta	PSG_R6
		iny
		cpy	#32
		bne	.wave

		lda	#128			; Start in the middle.
		sta	<spr_x
		lda	#104
		sta	<spr_y
		stz	<blip_timer

		call	set_dspon		; BG + sprites on.

		; ------------------------------------------------------------
		; Main loop: move the sprite, fire the blip, update the SATB.

.loop:		call	wait_vsync

		lda	joynow			; D-pad -> sprite position.
		bit	#$80
		beq	.not_l
		dec	<spr_x
.not_l:		bit	#$20
		beq	.not_r
		inc	<spr_x
.not_r:		bit	#$10
		beq	.not_u
		dec	<spr_y
.not_u:		bit	#$40
		beq	.not_d
		inc	<spr_y
.not_d:
		lda	joytrg			; Button I: start a blip.
		bit	#$01
		beq	.no_press
		stz	PSG_R0			; Channel 0.
		lda	#254			; ~440 Hz.
		sta	PSG_R2
		stz	PSG_R3
		lda	#$9F			; Channel on, full volume.
		sta	PSG_R4
		lda	#8			; Blip lasts 8 frames.
		sta	<blip_timer
.no_press:	lda	<blip_timer		; Time out the blip.
		beq	.silent
		dec	<blip_timer
		bne	.silent
		stz	PSG_R0
		lda	#$80			; Channel on, volume 0.
		sta	PSG_R4
.silent:
		lda	#<SAT_ADDR		; Rewrite sprite 0's SATB
		sta	<_di + 0		; entry (auto-DMA'd to the
		lda	#>SAT_ADDR		; VDC each vblank).
		sta	<_di + 1
		call	vdc_di_to_mawr
		lda	<spr_y
		clc
		adc	#64
		sta	VDC_DL
		cla
		sta	VDC_DH
		lda	<spr_x
		clc
		adc	#32
		sta	VDC_DL
		cla
		sta	VDC_DH
		lda	#<SPR_CODE
		sta	VDC_DL
		lda	#>SPR_CODE
		sta	VDC_DH
		lda	#$80			; In front of BG, palette 0.
		sta	VDC_DL
		cla
		sta	VDC_DH

		jmp	.loop

.msg:		db	"d-pad moves - button I beeps",0

; 16x16 sprite: white ring (color 1) around an amber fill (color 2).

spr_data:	dw	$FFFF			; Plane 0: the ring.
		dw	$8001,$8001,$8001,$8001,$8001,$8001,$8001
		dw	$8001,$8001,$8001,$8001,$8001,$8001,$8001
		dw	$FFFF
		dw	$0000			; Plane 1: the fill.
		dw	$7FFE,$7FFE,$7FFE,$7FFE,$7FFE,$7FFE,$7FFE
		dw	$7FFE,$7FFE,$7FFE,$7FFE,$7FFE,$7FFE,$7FFE
		dw	$0000
		dw	0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0	; Plane 2.
		dw	0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0	; Plane 3.

		.data

		align	2
bg_pal:		dw	$0000,$0001,$01B2,$01B2,$0002,$004C,$0169,$01B2
		dw	$0000,$0000,$0000,$0000,$0000,$0000,$0000,$0000
spr_pal:	dw	$0000,$01FF,$0170,$0000,$0000,$0000,$0000,$0000
		dw	$0000,$0000,$0000,$0000,$0000,$0000,$0000,$0000

my_font:	incbin	"font8x8-ascii-bold-short.dat"

; ***************************************************************************
; The otto cart header (MCGenjin declaration at ROM offset $1FD0).
; ***************************************************************************

		.code
		.bank	0
		.org	$FFD0

		db	"MCGENJIN"		; Magic.
		db	$00			; Mapper revision.
		db	$01			; ROM size in 256KB pages.
		db	$00			; Region (0 = don't care).
		db	$00			; CS0: unused.
		db	$00			; CS1: unused.
