; ***************************************************************************
;
; cart-ram.asm — proves the otto cart profile end-to-end
;
; An MCGenjin cart declaring 32KB of NONVOLATILE cart RAM on CS0.
; Every boot it: pattern-tests the first and last 8KB banks of the RAM,
; then bumps a boot counter that must survive power-off (the console
; persists it as <base>.mg0).
;
; ***************************************************************************

;otto title: cart-ram
;otto author: otto

BAT_LINE	=	64
BAT_SIZE	=	64 * 32
SAT_ADDR	=	BAT_SIZE
CHR_ZERO	=	BAT_SIZE / 16
CHR_0x10	=	CHR_ZERO + 16
CHR_0x20	=	CHR_ZERO + 32

__trampolineptr	=	$FFCF			; Keep .proc thunks below the
						; otto cart header at $FFD0.

		include "bare-startup.asm"

		.list
		.mlist

		include	"common.asm"
		include	"vdc.asm"
		include	"font.asm"
		include "joypad.asm"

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

		; Palette.

		stz	<_al
		lda	#1
		sta	<_ah
		lda	#<cpal
		sta	<_bp + 0
		lda	#>cpal
		sta	<_bp + 1
		ldy	#^cpal
		call	load_palettes
		call	xfer_palettes

		; ------------------------------------------------------------
		; Cart RAM integrity: pattern-test the first and last 8KB
		; banks of the 32KB CS0 RAM (physical banks $40 and $43).

		lda	#$40
		jsr	test_bank
		bne	.ram_bad
		lda	#$43
		jsr	test_bank
		bne	.ram_bad

		; ------------------------------------------------------------
		; Boot counter in nonvolatile cart RAM.
		; CS0 bank $40 at MPR4: $8000/$8001 = magic, $8002 = count.

		lda	#$40
		tam4
		lda	$8000
		cmp	#$B8
		bne	.fresh
		lda	$8001
		cmp	#$0B
		bne	.fresh

		lda	$8002			; Remembered: bump the count.
		inc	a
		cmp	#10
		bcc	.keep
		lda	#1			; Wrap 1-9 to keep it one digit.
.keep:		sta	$8002
		lda	#<.msg_remembered
		sta	<_si + 0
		lda	#>.msg_remembered
		sta	<_si + 1
		bra	.show

.fresh:		lda	#$B8			; First boot: plant the magic.
		sta	$8000
		lda	#$0B
		sta	$8001
		lda	#1
		sta	$8002
		lda	#<.msg_fresh
		sta	<_si + 0
		lda	#>.msg_fresh
		sta	<_si + 1
		bra	.show

.ram_bad:	lda	#<.msg_bad
		sta	<_si + 0
		lda	#>.msg_bad
		sta	<_si + 1

.show:		lda	#<(12*64 + 7)		; Message row.
		sta	<_di + 0
		lda	#>(12*64 + 7)
		sta	<_di + 1
		call	vdc_di_to_mawr
		jsr	print_msg

		lda	#<(14*64 + 7)		; "boot count N" row.
		sta	<_di + 0
		lda	#>(14*64 + 7)
		sta	<_di + 1
		call	vdc_di_to_mawr
		lda	#<.msg_count
		sta	<_si + 0
		lda	#>.msg_count
		sta	<_si + 1
		jsr	print_msg
		lda	$8002			; Count digit (RAM still at MPR4).
		clc
		adc	#'0'
		jsr	print_chr

		call	set_dspon

		; Forever: pulse the background like the starter.

.loop:		call	wait_vsync
		inc	<_al
		lda	<_al
		lsr	a
		lsr	a
		lsr	a
		and	#7
		stz	VCE_CTA + 0
		stz	VCE_CTA + 1
		sta	VCE_CTW + 0
		stz	VCE_CTW + 1
		bra	.loop

.msg_fresh:	db	"cart ram initialized",0
.msg_remembered: db	"cart ram remembers!",0
.msg_bad:	db	"cart ram BAD",0
.msg_count:	db	"boot count ",0

; Pattern-test 256 bytes of the CS0 bank in A (mapped at MPR4).
; Returns Z=1 on pass, Z=0 on fail. Uses A, Y.

test_bank:	tam4
		cly
.fill:		tya
		eor	#$5A
		sta	$9E00,y
		iny
		bne	.fill
.verify:	tya
		eor	#$5A
		cmp	$9E00,y
		bne	.done
		iny
		bne	.verify			; Y wrapped to 0: Z=1, pass.
.done:		rts

; Print the zero-terminated CHR-mapped string at _si. Uses A, Y.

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
cpal:		dw	$0000,$0001,$01B2,$01B2,$0002,$004C,$0169,$01B2
		dw	$0000,$0000,$0000,$0000,$0000,$0000,$0000,$0000

my_font:	incbin	"font8x8-ascii-bold-short.dat"

; ***************************************************************************
; The otto cart header: MCGenjin hardware declaration at ROM offset $1FD0.
; This is what makes it an *otto cart* rather than a bare HuCard image:
; the cartridge tells the machine what hardware it carries.
; ***************************************************************************

		.code
		.bank	0
		.org	$FFD0

		db	"MCGENJIN"		; Magic.
		db	$00			; Mapper revision.
		db	$01			; ROM size in 256KB pages.
		db	$00			; Region (0 = don't care).
		db	$22			; CS0: 32KB nonvolatile RAM.
		db	$00			; CS1: unused.
