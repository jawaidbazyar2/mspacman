* Paddle 0/1 as an arcade stick. NTSC has 912 master clocks per line.
* 20% and 80% of a 2.8 ms timer round to +9 and +35 lines. The last
* sample is six lines before the line-192 VBL. No paddle polling.
JOY_START	equ	151
JOY_EARLY	equ	JOY_START+9
JOY_LATE	equ	JOY_START+35
JOY_MID	equ	JOY_START+5
JOY_SPLIT	equ	JOY_MID/2+$80	; VERTCNT between strobe and early
SCB_IRQ	equ	$40
SCAN_ENABLE	equ	$02
ACK_SCAN	equ	$DF		; leave the one-second flag alone

* Called with interrupts masked, DBR = host. SaveSound also takes the
* DOC oscillators out of interrupt mode before we can execute CLI.
	mx	%00
InstallIRQ
	lda	>INTMGRV
	sta	|SavedIRQ
	lda	>INTMGRV+2
	sta	|SavedIRQ+2
	sep	#$20
	lda	>INTEN
	and	#$1F
	sta	|SavedIntEn
	lda	>KMSTATUS
	and	#$54
	sta	|SavedKM
	lda	>VGCINT
	and	#$07
	sta	|SavedVGC
	lda	#0
	sta	>INTEN
	sta	>KMSTATUS
	sta	>VGCINT
	stz	|JoyMode
	lda	#$5C			; JML to this segment wherever GS/OS put it
	sta	>INTMGRV
	phk
	pla
	sta	>INTMGRV+3
	rep	#$20
	lda	#StickIRQ
	sta	>INTMGRV+1
	rts

* Disarm while SHR shadowing and linear addressing are still active.
* Restore the original JML before unmasking any source.
RestoreIRQ
	rep	#$30
	lda	|SavedIRQ
	sta	>INTMGRV
	lda	|SavedIRQ+2
	sta	>INTMGRV+2
	sep	#$20
	lda	#0
	sta	>VGCINT
	lda	#ACK_SCAN
	sta	>VGCACK
	ldx	#255
]scb	lda	|SavedShadowSCB,x
	sta	>SHR_SCB,x
	lda	|SavedSCB,x
	sta	>$E19D00,x
	dex
	bpl	]scb
	lda	|SavedIntEn
	sta	>INTEN
	lda	|SavedKM
	sta	>KMSTATUS
	lda	|SavedVGC
	sta	>VGCINT
	rts

* M8/X16, A = 1 for paddles or 0 for keyboard. Ignore auto-repeat.
* The game's SCBs are all palette 0, 320 mode and no fill.
SelectStick
	cmp	|JoyMode
	beq	:out
	sei
	sta	|JoyMode
	stz	|JoyShift
	stz	|DirHold
	lda	#$0F
	sta	|DirLatch
	lda	#$0C
	sta	|JoySample
	lda	#0
	sta	>VGCINT
	lda	#ACK_SCAN
	sta	>VGCACK
	lda	|JoyMode
	beq	:tag
	lda	#SCB_IRQ
:tag	sta	>SHR_SCB+JOY_START
	sta	>SHR_SCB+JOY_EARLY
	sta	>SHR_SCB+JOY_LATE
	beq	:out			; keyboard leaves IRQs masked
	lda	#SCAN_ENABLE
	sta	>VGCINT
	cli
:out	rts

* Native IRQ may interrupt a blit or the game, with any DBR, D, M or X.
* Use only the low accumulator and a temporary DBR. ROM enters with V
* set for native BRK. Pass it and unrelated IRQs (e.g. a slot card)
* through the original jump with the incoming registers and flags.
StickIRQ
	bvs	SavedIRQ
	php
	sep	#$20
	pha
	lda	>VGCINT
	and	#$22			; SCB request and enable
	cmp	#$22
	bne	:other
	phb
	phk
	plb
	lda	#ACK_SCAN
	sta	>VGCACK
* VERTCNT = ($100 + line) >> 1. Identify the strobe by scan position
* so enabling midway through the group cannot rotate the phases.
	lda	>VERTCNT
	cmp	#JOY_SPLIT
	bcs	:sample
	lda	>PTRIG
	lda	#1			; sentinel followed by two bits per read
	sta	|JoyShift
	bra	:done
:sample	lda	|JoyShift
	beq	:done			; no strobe yet
	lda	>PDL0
	asl
	rol	|JoyShift
	lda	>PDL1
	asl
	rol	|JoyShift
	lda	|JoyShift
	cmp	#$10
	bcc	:done			; only the early pair so far
	and	#$0F
	sta	|JoySample		; publish all four bits in one store
	stz	|JoyShift
:done	plb
	pla
	plp
	rti
:other	pla
	plp
SavedIRQ	ds	4		; displaced JML

* Index = early X,Y then late X,Y. 00 on an axis means left/up,
* 10 centered, 11 right/down. 01 is impossible, decode it as idle.
* Emit active-low IN0 bits. Both axes can assert, as on the board.
JoyPort	db	$C,$F,$F,$F	; both already expired
	db	$D,$5,$F,$F	; left, left+down
	db	$E,$F,$A,$F	; up, up+right
	db	$F,$7,$B,$3	; center, down, right, right+down
JoyMode	db	0
JoyShift	db	0
JoySample	dw	$000C
SavedIntEn	db	0
SavedKM	db	0
SavedVGC	db	0
SavedSCB	ds	256
SavedShadowSCB	ds	256
	mx	%00
