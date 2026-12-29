* Startup only. The 32-byte palette and packed screen occupy the
* playfield backing strip until InitPlayfield reuses it for the game.
TITLE_FRAMES	equ	600		; ten seconds at 60 Hz
	mx	%00
ShowTitle
	phb
	sep	#$20
	lda	#BANK_SHR
	pha
	plb
	ldx	#31			; first packet follows the palette
	ldy	#0
:next	inx
	lda	>BCK_PIXELS,x
	bmi	:run
* Bit 7 clear: copy the next A+1 literal bytes.
	sta	<R_TMP
:copy	inx
	lda	>BCK_PIXELS,x
	sta	|SHR_PIXELS,y
	iny
	dec	<R_TMP
	bpl	:copy
	bra	:check
* Bit 7 set: repeat the next byte (A & 127)+1 times.
:run	and	#$7F
	sta	<R_TMP
	inx
	lda	>BCK_PIXELS,x
:fill	sta	|SHR_PIXELS,y
	iny
	dec	<R_TMP
	bpl	:fill
:check	cpy	#SHR_PIXEL_BYTES
	bcc	:next
	plb

* Reveal the complete screen at a blanking edge. Count only visible
* refreshes, independently of disk speed and the DOC startup time.
	lda	>KBDSTRB		; discard any key left by the launcher
	jsr	WaitVBL
	rep	#$20
	ldx	#30
:pal	lda	>BCK_PIXELS,x
	sta	>SHR_PALETTE,x
	dex
	dex
	bpl	:pal
	sep	#$20
	ldx	#TITLE_FRAMES
TitleWait
	jsr	WaitVBL
	lda	>KBD
	bmi	:key
	dex
	bne	TitleWait
	bra	TitleDismiss
:key	sta	|TitleKey		; include bit 7 so zero can mean released
	lda	>KBDSTRB		; consume the press, including Escape
TitleDismiss
	rep	#$20
	jmp	BlackPalette
