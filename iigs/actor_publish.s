*
* Publish arcade #4D positions → soft-sprite ACT_* (replaces ISR sprite ports).
* == ISR #0176 publish, adapted for upright SHR 6/8 mapping.
*
	mx	%00

* Arcade pixel (Y in A, X in X) → R_X / R_Y screen sprite coords.
* Resolve tile and sub-tile offsets at assembly time, once for each
* input byte. The center at subpixel 4 maps to the tile's sprite base.
ArcadeToScreen
	php
	rep	#$30
	and	#$00FF
	asl
	phx
	tax
	lda	|ArcPixelY,x
	sta	<R_Y
	pla
	and	#$00FF
	asl
	tax
	lda	|ArcPixelX,x
	sta	<R_X
	plp
	rts

* X is mirrored: (29 - (ax >> 3)) modulo 256. Columns 255 and 254
* stay far to the right so ActorTunnelVis hides them. Sub-tile offsets
* are the signed floor of (4 - (ax & 7)) * 6/8.
ArcPixelX
]col	=	29
	lup	32
]x	=	{]col*PF_TILE_W}+SPR_BASE_X
	dw	]x+3,]x+2,]x+1,]x,]x,]x-1,]x-2,]x-3
]col	=	{]col-1}&$FF
	--^

* Y starts one arcade row down. Hide ay < 8 above the playfield.
* The other rows add the signed floor of ((ay & 7) - 4) * 6/8.
ArcPixelY
	lup	8
	dw	SPR_Y_LIMIT
	--^
]y	=	SPR_BASE_Y
	lup	31
	dw	]y-3,]y-3,]y-2,]y-1,]y,]y,]y+1,]y+2
]y	=	]y+PF_TILE_H
	--^

* A = dir 0..3 → A = $20 + dir*2 + ((FRAME>>3)&1)
GhostSprFromDir
	php
	rep	#$30
	and	#$0003
	asl
	sta	<R_TMP
	lda	>FRAME_COUNT
	lsr
	lsr
	lsr
	and	#$0001
	clc
	adc	<R_TMP
	clc
	adc	#$0020
	sep	#$20
	plp
	rts

* X = actor base ($8400…). Uses R_X / R_Y after ArcadeToScreen.
* FLAG_NODRAW outside the PF sprite band (tunnel null zone + vertical clip).
* Leftmost arcade column can map ACT_X < SPR_BASE_X (72) → BCK underflow
* and tunnel garbage; arcade X>=$F0 alone was not enough on the left.
* Vertical: 12-row blit with Y ≥ SPR_Y_LIMIT writes past SHR into $C0xx.
ActorTunnelVis
	php
	rep	#$30
	lda	<R_X
	cmp	#SPR_BASE_X		; 72 — BCK / sprite origin
	bcc	:hide
	cmp	#SPR_BASE_X+168		; 72+28*6 — past rightmost tile origin
	bcs	:hide
	lda	<R_Y
	cmp	#SPR_Y_LIMIT		; 189 — last row of 12px cell would be ≥200
	bcs	:hide
	sep	#$20
	lda	>ACTORS+ACT_FLAGS,x
	and	#$FD			; clear FLAG_NODRAW
	sta	>ACTORS+ACT_FLAGS,x
	plp
	rts
:hide	sep	#$20
	lda	>ACTORS+ACT_FLAGS,x
	ora	#FLAG_NODRAW
	sta	>ACTORS+ACT_FLAGS,x
	plp
	rts

ActorPublish
	php
	rep	#$30
* Blinky — LDX has no 24-bit form; load X via LDA/TAX so GS/OS EXT works.
	sep	#$30
	lda	>RED_X
	tax
	lda	>RED_Y
	jsr	ArcadeToScreen
	rep	#$30
	ldx	#0
	lda	<R_X
	sta	>ACTORS+ACT_X,x
	lda	<R_Y
	sta	>ACTORS+ACT_Y,x
	jsr	ActorTunnelVis
	lda	>RED_DIR
	jsr	GhostSprFromDir
	sep	#$20
	sta	>ACTORS+ACT_SPR,x
	lda	>RED_STATE
	beq	:rCol
	lda	#COL_EYES
	bra	:rSet
:rCol	lda	>RED_FRIGHT
	beq	:rN
	jsr	FrightSlot
	bra	:rSet
:rN	lda	#COL_BLINKY
:rSet	sta	>ACTORS+ACT_COLOR,x
* Pinky
	sep	#$30
	lda	>PINK_X
	tax
	lda	>PINK_Y
	jsr	ArcadeToScreen
	rep	#$30
	ldx	#16
	lda	<R_X
	sta	>ACTORS+ACT_X,x
	lda	<R_Y
	sta	>ACTORS+ACT_Y,x
	jsr	ActorTunnelVis
	lda	>PINK_DIR
	jsr	GhostSprFromDir
	sep	#$20
	sta	>ACTORS+ACT_SPR,x
	lda	>PINK_STATE
	beq	:pCol
	lda	#COL_EYES
	bra	:pSet
:pCol	lda	>PINK_FRIGHT
	beq	:pN
	jsr	FrightSlot
	bra	:pSet
:pN	lda	#COL_PINKY
:pSet	sta	>ACTORS+ACT_COLOR,x
* Inky
	sep	#$30
	lda	>BLUE_X
	tax
	lda	>BLUE_Y
	jsr	ArcadeToScreen
	rep	#$30
	ldx	#32
	lda	<R_X
	sta	>ACTORS+ACT_X,x
	lda	<R_Y
	sta	>ACTORS+ACT_Y,x
	jsr	ActorTunnelVis
	lda	>BLUE_DIR
	jsr	GhostSprFromDir
	sep	#$20
	sta	>ACTORS+ACT_SPR,x
	lda	>BLUE_STATE
	beq	:bCol
	lda	#COL_EYES
	bra	:bSet
:bCol	lda	>BLUE_FRIGHT
	beq	:bN
	jsr	FrightSlot
	bra	:bSet
:bN	lda	#COL_INKY
:bSet	sta	>ACTORS+ACT_COLOR,x
* Clyde
	sep	#$30
	lda	>ORANGE_X
	tax
	lda	>ORANGE_Y
	jsr	ArcadeToScreen
	rep	#$30
	ldx	#48
	lda	<R_X
	sta	>ACTORS+ACT_X,x
	lda	<R_Y
	sta	>ACTORS+ACT_Y,x
	jsr	ActorTunnelVis
	lda	>ORANGE_DIR
	jsr	GhostSprFromDir
	sep	#$20
	sta	>ACTORS+ACT_SPR,x
	lda	>ORANGE_STATE
	beq	:oCol
	lda	#COL_EYES
	bra	:oSet
:oCol	lda	>ORANGE_FRIGHT
	beq	:oN
	jsr	FrightSlot
	bra	:oSet
:oN	lda	#COL_CLYDE
:oSet	sta	>ACTORS+ACT_COLOR,x
* Fruit — inactive: FLAG_NODRAW (never blit at 0,0; BckXY X-72 underflows)
	sep	#$20
	lda	>FRUIT_ACTIVE
	bne	:frOn
	rep	#$30
	ldx	#64
	lda	#FLAG_NODRAW
	sep	#$20
	sta	>ACTORS+ACT_FLAGS,x
	bra	:pac
:frOn	sep	#$30
	lda	>FRUIT_PIXEL_X
	tax
	lda	>FRUIT_PIXEL_Y
	jsr	ArcadeToScreen
	rep	#$30
	ldx	#64
	lda	<R_X
	sta	>ACTORS+ACT_X,x
	lda	<R_Y
	sta	>ACTORS+ACT_Y,x
	jsr	ActorTunnelVis		; same X/Y band as ghosts (was clear-only)
	sep	#$20
	lda	>LEVEL
	cmp	#MAX_FRUIT_TYPE+1
	bcc	:fs
	lda	#MAX_FRUIT_TYPE
:fs	sta	>ACTORS+ACT_SPR,x
* Ms. Pac
:pac	sep	#$30
	lda	>PAC_X
	tax
	lda	>PAC_Y
	jsr	ArcadeToScreen
	rep	#$30
	ldx	#80
	lda	<R_X
	sta	>ACTORS+ACT_X,x
	lda	<R_Y
	sta	>ACTORS+ACT_Y,x
	jsr	ActorTunnelVis
	lda	>PAC_DIR
	and	#$0003
	sta	<R_TMP
	bit	#$0001
	bne	:useY
	lda	>PAC_X
	and	#$00FF
	bra	:gotAx
:useY	lda	>PAC_Y
	and	#$00FF
:gotAx	and	#$0007
	lsr
	sta	<R_ACT
	lda	<R_TMP
	asl
	asl
	clc
	adc	<R_ACT
	tay
	lda	GameMouthTab,y
	and	#$00FF
	sta	<R_ACT
	lda	<R_TMP
	asl
	clc
	adc	<R_TMP
	clc
	adc	<R_ACT
	sep	#$20
	sta	>ACTORS+ACT_SPR,x
	jsr	EatGhostPublish		; after TunnelVis — == j_1235 points + hide pac
	plp
	rts

GameMouthTab
	db	0,1,2,1
	db	0,1,0,2
	db	0,1,0,2
	db	0,1,2,1

* == j_1235 display: eaten ghost → points frame $28+; pac color 0 → NODRAW.
* Clears FLAG_POINTS on all ghosts first so freeze end restores body blit.
EatGhostPublish
	php
	sep	#$20
	ldx	#0
]clr	lda	>ACTORS+ACT_FLAGS,x
	and	#$FB			; clear FLAG_POINTS
	sta	>ACTORS+ACT_FLAGS,x
	rep	#$30
	txa
	clc
	adc	#16
	tax
	sep	#$20
	cpx	#64
	bcc	]clr
	lda	>GHOSTS_KILLED_PENDING
	beq	:out
	dec				; 0..3
	rep	#$30
	and	#$0003
	asl
	asl
	asl
	asl				; *16 actor base
	tax
	sep	#$20
	lda	>GHOSTS_KILLED_COUNT
	beq	:out
	dec				; 0..3 → ACT_SPR index for PointsBlit
	and	#$03
	sta	>ACTORS+ACT_SPR,x
	lda	>ACTORS+ACT_FLAGS,x
	ora	#FLAG_POINTS
	and	#$FD			; clear FLAG_NODRAW so points show
	sta	>ACTORS+ACT_FLAGS,x
	ldx	#80			; PAC_ACTOR
	lda	>ACTORS+ACT_FLAGS,x
	ora	#FLAG_NODRAW
	sta	>ACTORS+ACT_FLAGS,x
:out	plp
	rts

* A = COL_FRIGHT, or COL_FLASH in the white phase of the end-of-fright
* flash (FrightTick). m = 1 in and out; keeps X.
FrightSlot
	rep	#$20
	lda	>FRIGHT_TIMER
	cmp	#$0100
	sep	#$20
	bcs	:blue
	lda	>FRIGHT_FLASH_PHASE
	beq	:blue
	lda	#COL_FLASH
	rts
:blue	lda	#COL_FRIGHT
	rts
	mx	%00
