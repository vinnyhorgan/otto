; ***************************************************************************
;
; save.asm — saving on otto
;
; otto has 2 KB of battery-backed save memory built into the machine, exactly
; like a PC Engine Duo. It is NOT on the cartridge: every cart shares the same
; 2 KB, the way the PC Engine's "file cabinet" always worked.
;
; The save memory lives in bank $F7. Map it into a spare MPR and it is just
; memory. The first 16 bytes belong to the system — the "HUBM" signature and
; the file cabinet's own header, whose free-space pointer is $8010 — so leave
; them alone and start your data at $10, which is what SAVE_SLOT below does.
;
; This cart keeps a boot counter that survives a power cycle.
;
; ***************************************************************************

;otto title: save
;otto author: otto

BAT_LINE	=	64
BAT_SIZE	=	64 * 32
CHR_ZERO	=	BAT_SIZE / 16
CHR_0x10	=	CHR_ZERO + 16

SAVE_BANK	=	$F7			; Where the save memory lives.
SAVE_BASE	=	$A000			; MPR5, so bank $F7 lands here.
SAVE_SLOT	=	SAVE_BASE + $10		; Past the "HUBM" signature.

		include "bare-startup.asm"

		.list
		.mlist

		include	"common.asm"
		include	"vdc.asm"
		include	"font.asm"
		include "joypad.asm"

		.code

bare_main:	call	init_256x224		; Initialize VDC & VRAM.

		; Upload the font to VRAM.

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

		; Palette.

		stz	<_al
		lda	#1
		sta	<_ah
		lda	#<the_palette
		sta	<_bp + 0
		lda	#>the_palette
		sta	<_bp + 1
		ldy	#^the_palette
		call	load_palettes
		call	xfer_palettes

		; ------------------------------------------------------------
		; Map the save memory in, and look for our data.

		lda	#SAVE_BANK
		tam5

		lda	SAVE_SLOT + 0		; Our signature: "ot"
		cmp	#'o'
		bne	.first_boot
		lda	SAVE_SLOT + 1
		cmp	#'t'
		bne	.first_boot

		lda	SAVE_SLOT + 2		; Found it: count this boot.
		inc	a
		cmp	#10
		bcc	.store
		lda	#1			; Wrap 1-9, one digit to print.
.store:		sta	SAVE_SLOT + 2
		lda	#<.msg_again
		sta	<_si + 0
		lda	#>.msg_again
		sta	<_si + 1
		bra	.report

.first_boot:	lda	#'o'			; Nothing there yet: claim it.
		sta	SAVE_SLOT + 0
		lda	#'t'
		sta	SAVE_SLOT + 1
		lda	#1
		sta	SAVE_SLOT + 2
		lda	#<.msg_first
		sta	<_si + 0
		lda	#>.msg_first
		sta	<_si + 1

		; ------------------------------------------------------------
		; Report.

.report:	lda	#<(12*64 + 6)
		sta	<_di + 0
		lda	#>(12*64 + 6)
		sta	<_di + 1
		call	vdc_di_to_mawr
		jsr	print_msg

		lda	#<(14*64 + 6)
		sta	<_di + 0
		lda	#>(14*64 + 6)
		sta	<_di + 1
		call	vdc_di_to_mawr
		lda	#<.msg_count
		sta	<_si + 0
		lda	#>.msg_count
		sta	<_si + 1
		jsr	print_msg
		lda	SAVE_SLOT + 2		; The count, as a digit.
		clc
		adc	#'0'
		jsr	print_chr

		call	set_dspon

		; Idle. The save is already written — otto commits the save
		; memory to storage when the machine is powered down.

.loop:		call	wait_vsync
		bra	.loop

.msg_first:	db	"save memory claimed",0
.msg_again:	db	"otto remembers!",0
.msg_count:	db	"boot count ",0

; Print the zero-terminated string at _si. Uses A, Y.

print_msg:	cly
.ploop:		lda	[_si], y
		beq	.pdone
		jsr	print_chr
		iny
		bra	.ploop
.pdone:		rts

print_chr:	clc				; ASCII -> BAT entry.
		adc	#<CHR_ZERO
		sta	VDC_DL
		lda	#$00
		adc	#>CHR_ZERO
		sta	VDC_DH
		rts

		.data

		align	2
the_palette:	dw	$0000,$0001,$01B2,$01B2,$0002,$004C,$0169,$01B2
		dw	$0000,$0000,$0000,$0000,$0000,$0000,$0000,$0000

my_font:	incbin	"font8x8-ascii-bold-short.dat"
