*
* Side HUD (gutters) + demo score / dot eating
*
* Text is arcade 6×6 glyph tiles: score digits $00–$09, ASCII $40–$5B (space
* $40). Tile art is single-ink, so glyphs are recolored to COL_DIGIT at
* blit time. HUD pixels go to SHR only. The backing strip carries no HUD copy.
*
	mx	%00			; force 16-bit asm (compiled blit sep must not leak)

* Tile-code strings, $FF-terminated. Arcade writes "1UP" backwards (#50/#55/#31
* at descending VRAM addresses); upright we draw left→right.
HudStr1UP
	db	$31,$55,$50,$FF		; "1UP"
HudStr2UP
	db	$32,$55,$50,$FF		; "2UP"
HudStrHighScore
	db	$48,$49,$47,$48,$40	; "HIGH "
	db	$53,$43,$4F,$52,$45	; "SCORE"
	db	$FF
* The arcade's nine-cell credit band ($403B down to $4033): CREDIT, a
* space, then the two digits; or FREE PLAY across all nine.
HudStrCredit
	db	$43,$52,$45,$44,$49,$54,$40,$FF	; "CREDIT "
HudStrFreePlay
	db	$46,$52,$45,$45,$40		; "FREE "
	db	$50,$4C,$41,$59,$FF		; "PLAY"
HudStrPaused
	db	$50,$41,$55,$53,$45,$44,$FF	; "PAUSED"

InitHUD
* Demo state: no score, 10000 to beat, three lives, level 1 (cherry).
	php
	rep	#$30
	lda	#$FFFF
	ldx	#GLYPH_BYTES-2
]init	sta	|SH_GLYPH,x
	dex
	dex
	bpl	]init
	sep	#$30
	lda	#0
	sta	>SCORE_LO
	sta	>SCORE_MID
	sta	>SCORE_HI
	sta	>SCORE2_LO
	sta	>SCORE2_MID
	sta	>SCORE2_HI
	sta	>HISCORE_LO
	sta	>HISCORE_MID
	sta	>LEVEL
	sta	>CREDITS
	lda	#$01
	sta	>HISCORE_HI		; BCD 01/00/00 = 10000
	lda	#START_LIVES
	sta	>LIVES
	plp
	rts

DrawSideHUD
* Level start: everything in both gutters.
	php
	rep	#$30
	jsr	DrawHudChrome
	jsr	DrawScore
	jsr	DrawHiscore
	jsr	DrawLives
	jsr	DrawLevelFruit
	plp
	rts

DrawHudChrome
* Static labels; redrawn only at level start.
	php
	rep	#$30
	lda	#HUD_1UP_X
	sta	<R_X
	lda	#HUD_1UP_Y
	sta	<R_Y
	ldx	#HudStr1UP
	jsr	DrawHudString
	lda	#HUD_HS_LABEL_X
	sta	<R_X
	lda	#HUD_HS_LABEL_Y
	sta	<R_Y
	ldx	#HudStrHighScore
	jsr	DrawHudString
	jsr	DrawCredits
	plp
	rts

DrawCredits
* CREDITS (BCD, $FF free play) as the arcade's show_credits ($2BA1) draws
* it. All nine cells are painted opaque each time, so switching between
* the two forms or dropping from 10 to 9 leaves nothing behind.
	php
	rep	#$30
	lda	#HUD_CREDIT_X
	sta	<R_X
	lda	#HUD_CREDIT_Y
	sta	<R_Y
	lda	>CREDITS
	and	#$00FF
	cmp	#$00FF
	bne	:count
	ldx	#HudStrFreePlay
	jsr	DrawHudString
	plp
	rts
:count	ldx	#HudStrCredit
	jsr	DrawHudString
	lda	>CREDITS
	and	#$00F0
	beq	:space
	lsr
	lsr
	lsr
	lsr
	clc
	adc	#TEXT_DIGIT0
	bra	:tens
:space	lda	#TILE_EMPTY
:tens	sta	<R_TILE
	jsr	BlitTileAbs
	lda	<R_X
	clc
	adc	#HUD_GLYPH_W
	sta	<R_X
	lda	>CREDITS
	and	#$000F
	clc
	adc	#TEXT_DIGIT0
	sta	<R_TILE
	jsr	BlitTileAbs
	plp
	rts

* Esc toggles this line once per pause or resume. The frozen loop
* leaves the screen alone, including the credit count above it.
DrawPause
	php
	rep	#$30
	lda	#HUD_CREDIT_X
	sta	<R_X
	lda	#HUD_PAUSE_Y
	sta	<R_Y
	lda	>DEMO_FREEZE
	and	#$00FF
	beq	:clear
	ldx	#HudStrPaused
	jsr	DrawHudString
	bra	:done
:clear	lda	#6
	jsr	ClearHudGlyphs
:done	plp
	rts

DrawHudString
* X = code-bank offset of a $FF-terminated tile-code string; R_X/R_Y = origin.
* Reads via DB=PHK so static ($02) and GS/OS (relocated code) both work.
* Advances R_X one glyph per character.
	php
	rep	#$30
	stx	<R_SAVE
	phb
	phk
	plb
]ch	ldx	<R_SAVE
	lda	|$0000,x
	and	#$00FF
	cmp	#$00FF
	beq	:done
	sta	<R_TILE
	jsr	BlitTileAbs
	lda	<R_X
	clc
	adc	#HUD_GLYPH_W
	sta	<R_X
	lda	<R_SAVE
	inc
	sta	<R_SAVE
	bra	]ch
:done	plb
	plp
	rts

DrawScore
	php
	rep	#$30
	lda	#HUD_SCORE_X
	sta	<R_X
	lda	#HUD_SCORE_Y
	sta	<R_Y
	ldx	#0			; SCORE_LO + 0..2
	jsr	DrawScoreBCD
	plp
	rts

DrawScore2
	php
	rep	#$30
	lda	#HUD_SCORE2_X
	sta	<R_X
	lda	#HUD_SCORE2_Y
	sta	<R_Y
	ldx	#SCORE2_OFF		; SCORE_LO + 9..11 == SCORE2_LO..HI
	jsr	DrawScoreBCD
	plp
	rts

Draw2UP
	php
	rep	#$30
	lda	#HUD_2UP_X
	sta	<R_X
	lda	#HUD_2UP_Y
	sta	<R_Y
	ldx	#HudStr2UP
	jsr	DrawHudString
	plp
	rts

* Erase the 2UP label and its six digits. One-player games, and the
* return from a two-player game, leave this band black.
Hide2UP
	php
	rep	#$30
* Clear the cached digits too. P2 can start again with the same score.
	lda	#TILE_EMPTY
	ldx	#HUD_SCORE_DIGITS*2-2
]p2	sta	|SH_GLYPH+{SCORE2_OFF*4},x
	dex
	dex
	bpl	]p2
	lda	#HUD_2UP_X
	sta	<R_X
	lda	#HUD_2UP_Y
	sta	<R_Y
	lda	#3
	jsr	ClearHudGlyphs
	lda	#HUD_SCORE2_X
	sta	<R_X
	lda	#HUD_SCORE2_Y
	sta	<R_Y
	lda	#HUD_SCORE_DIGITS
	jsr	ClearHudGlyphs
	plp
	rts

* A = glyph count. R_X/R_Y = origin. Writes that many blank tiles.
ClearHudGlyphs
	php
	rep	#$30
	sta	<R_ACT
]cg	lda	#TILE_EMPTY
	sta	<R_TILE
	jsr	BlitTileAbs
	lda	<R_X
	clc
	adc	#HUD_GLYPH_W
	sta	<R_X
	lda	<R_ACT
	dec
	sta	<R_ACT
	bne	]cg
	plp
	rts

DrawHiscore
	php
	rep	#$30
* A sprite emerging from the right tunnel can reach x=251. Repaint
* the leftmost glyph at x=248 on score changes, even when it is blank.
	lda	#$FFFF
	sta	|SH_GLYPH+{3*4}
	lda	#HUD_HISCORE_X
	sta	<R_X
	lda	#HUD_HISCORE_Y
	sta	<R_Y
	ldx	#3			; SCORE_LO + 3..5 == HISCORE_LO..HI
	jsr	DrawScoreBCD
	plp
	rts

* Two word-sized glyph codes per packed byte. Keep the same gaps as
* SCORE_LO..SCORE2_HI so each score uses its existing byte offset.
GLYPH_BYTES	equ	{SCORE2_OFF+3}*4
SH_GLYPH	ds	GLYPH_BYTES

DrawScoreBCD
* X = byte offset from SCORE_LO (0=P1, 3=hiscore, 9=P2); R_X/R_Y = origin.
* Six digits high→low, blanking up to HUD_BLANK_LEAD leading zeros so a fresh
* score reads "00" like the arcade (j_2abe / j_2ace).
	php
	rep	#$30
* Keep the score offset in X and the output cache cursor in Y.
	txa
	asl
	asl
	tay
	lda	#HUD_BLANK_LEAD
	sta	<R_IDX
	lda	>SCORE_LO+2,x
	jsr	:pair
	lda	>SCORE_LO+1,x
	jsr	:pair
	lda	>SCORE_LO,x
	jsr	:pair
	plp
	rts

:pair	and	#$00FF
	sta	<R_SAVE
	lsr
	lsr
	lsr
	lsr
	jsr	:digit
	lda	<R_SAVE
	and	#$000F
* A = digit 0..9. Only a leading zero can become a blank.
:digit	bne	:ink
	lda	<R_IDX
	beq	:zero
	dec	<R_IDX
	lda	#TILE_EMPTY
	bra	:put
:zero	lda	#TILE_DIGIT0
	bra	:put
:ink	stz	<R_IDX
	clc
	adc	#TILE_DIGIT0
* Compare after blanking. A pellet usually changes only the tens
* digit of the player score and high score.
:put	cmp	|SH_GLYPH,y
	beq	:next
	sta	|SH_GLYPH,y
	sta	<R_TILE
	phx
	phy
	jsr	BlitTileAbs
	ply
	plx
:next	iny
	iny
	lda	<R_X
	clc
	adc	#HUD_GLYPH_W
	sta	<R_X
	rts

DrawLives
* LIVES icons left gutter, one sprite cell apart. Masked blit over black.
	php
	rep	#$30
	lda	>LIVES
	and	#$00FF
	beq	:done
	sta	<R_ACT
	lda	#HUD_LIVES_X
	sta	<R_X
	lda	#HUD_LIVES_Y
	sta	<R_Y
]life	jsr	ScreenXY
	phb
	sep	#$20
	lda	#BANK_SHR
	pha
	plb
	rep	#$30
	ldx	#MSPAC_LIFE_SPR*4	; (slot*2 + even parity) * 2
	lda	<R_DEST
	tay
	jsr	MsPacBlitGo
	plb
	lda	<R_X
	clc
	adc	#HUD_LIVES_DX
	sta	<R_X
	lda	<R_ACT
	dec
	sta	<R_ACT
	bne	]life
:done	plp
	rts

DrawLevelFruit
* Level fruit icon, right gutter. Arcade j_8793 holds at banana past level 7.
	php
	rep	#$30
	lda	>LEVEL
	and	#$00FF
	cmp	#MAX_FRUIT_TYPE+1
	bcc	:ok
	lda	#MAX_FRUIT_TYPE
:ok	asl
	asl				; (type*2 + even parity) * 2
	sta	<R_TMP
	lda	#HUD_FRUIT_X
	sta	<R_X
	lda	#HUD_FRUIT_Y
	sta	<R_Y
	jsr	ScreenXY
	phb
	sep	#$20
	lda	#BANK_SHR
	pha
	plb
	rep	#$30
	ldx	<R_TMP
	lda	<R_DEST
	tay
	jsr	FruitBlitGo
	plb
	plp
	rts

* The 2-bit source pens occupy the low two bits of each nibble.
* Fold both bits into bit 0 to map any ink to white in four pixels
* at once. Overlap words at offsets 0 and 1 to cover a 3-byte row.
HUDROW	MAC
	lda	>AST_TILES+]1,x
	lsr
	ora	>AST_TILES+]1,x
	and	#COL_DIGIT*$1111
	sta	|SHR_PIXELS+]2,y
	lda	>AST_TILES+]1+1,x
	lsr
	ora	>AST_TILES+]1+1,x
	and	#COL_DIGIT*$1111
	sta	|SHR_PIXELS+]2+1,y
	<<<

BlitTileAbs
* R_X (even) / R_Y = absolute screen pixel, R_TILE = tile code.
	php
	rep	#$30
	jsr	ScreenXY
	lda	<R_TILE
	and	#$00FF
	jsr	Mul18
	tax
	ldy	<R_DEST
	phb
	sep	#$20
	lda	#BANK_SHR
	pha
	plb
	rep	#$20
	HUDROW	0;0
	HUDROW	3;160
	HUDROW	6;320
	HUDROW	9;480
	HUDROW	12;640
	HUDROW	15;800
	plb
	plp
	rts

DemoScoreTick
* Demo: +10 points every SCORE_PERIOD frames (FRAME_COUNT already bumped).
	php
	rep	#$30
	lda	>FRAME_COUNT
	beq	:done
	sta	<R_TMP
	lda	#SCORE_PERIOD
	sta	<R_ACT
* 16-bit remainder — do not AND #$00FF (remainder 256 would look like 0)
	lda	<R_TMP
:div	cmp	<R_ACT
	bcc	:rem
	sec
	sbc	<R_ACT
	bra	:div
:rem	cmp	#0
	bne	:done
	jsr	ScoreAdd10
	jsr	DrawScore
	jsr	CheckHighScore
:done	plp
	rts

ScoreAdd10
* +$10 through the 3-byte BCD score — 65816 decimal mode does the arcade's
* add/daa chain (j_2a65). PLP restores D, but clear it explicitly anyway.
	php
	sep	#$20
	sed
	clc
	lda	>SCORE_LO
	adc	#$10
	sta	>SCORE_LO
	lda	>SCORE_MID
	adc	#$00
	sta	>SCORE_MID
	lda	>SCORE_HI
	adc	#$00
	sta	>SCORE_HI
	cld
	plp
	rts

* X = word index into GhostScoreTab (0,2,4,6 for 200/400/800/1600).
* == j_2a65 add/daa of table #2B1B…#2B21 (ghost ladder).
ScoreAddBCD
	php
	sep	#$30
	sed
	clc
	lda	>SCORE_LO
	adc	GhostScoreTab,x
	sta	>SCORE_LO
	lda	>SCORE_MID
	adc	GhostScoreTab+1,x
	sta	>SCORE_MID
	lda	>SCORE_HI
	adc	#$00
	sta	>SCORE_HI
	cld
	plp
	rts

* Little-endian BCD words from #2B1B (ghost 1..4).
GhostScoreTab
	db	$00,$02			; 200
	db	$00,$04			; 400
	db	$00,$08			; 800
	db	$00,$16			; 1600

CheckHighScore
* Compare P1 vs high score MSB→LSB (arcade j_2a91); copy + redraw when beaten.
	php
	sep	#$30
	lda	>SCORE_HI
	cmp	>HISCORE_HI
	bcc	:done
	bne	:beat
	lda	>SCORE_MID
	cmp	>HISCORE_MID
	bcc	:done
	bne	:beat
	lda	>SCORE_LO
	cmp	>HISCORE_LO
	bcc	:done
	beq	:done
:beat	lda	>SCORE_LO
	sta	>HISCORE_LO
	lda	>SCORE_MID
	sta	>HISCORE_MID
	lda	>SCORE_HI
	sta	>HISCORE_HI
	rep	#$30
	jsr	DrawHiscore
:done	plp
	rts

EatDotsAtPac
* Tile under Ms. Pac: clear any dot / power pill from TILEMAP and queue the
* cell so ApplyDirty writes empty into SHR *and* BCK — otherwise the next
* EraseSprite would restore the eaten pellet from the backing store.
	php
	rep	#$30
	ldx	#80			; PAC_ACTOR base
	lda	>ACTORS+ACT_X,x
	sec
	sbc	#SPR_BASE_X
	bcc	:done			; left of the playfield
	jsr	Div6
	cmp	#PF_COLS
	bcs	:done
	sta	<R_TX
	ldx	#80
	lda	>ACTORS+ACT_Y,x
	sec
	sbc	#SPR_BASE_Y
	bcc	:done
	jsr	Div6
	cmp	#PF_ROWS
	bcs	:done
	sta	<R_TY
* idx = ty*28 + tx, as ty*32 - ty*4 (same shape as ApplyDirty)
	lda	<R_TY
	asl
	asl
	asl
	asl
	asl
	sta	<R_TMP
	lda	<R_TY
	asl
	asl
	sta	<R_OFF
	lda	<R_TMP
	sec
	sbc	<R_OFF
	clc
	adc	<R_TX
	tax
	lda	>TILEMAP,x
	and	#$00FF
	cmp	#TILE_DOT
	beq	:eat
	cmp	#TILE_POWER
	bne	:done
:eat	sep	#$20
	lda	#TILE_EMPTY
	sta	>TILEMAP,x
	rep	#$30
	lda	>DIRTY_COUNT
	asl
	tax
	sep	#$20
	lda	<R_TX
	sta	>DIRTY_LIST,x
	lda	<R_TY
	sta	>DIRTY_LIST+1,x
	rep	#$30
	lda	>DIRTY_COUNT
	inc
	sta	>DIRTY_COUNT
:done	plp
	rts

Div6
* A = A / 6 for small positives (sprite pixel → tile). 16-bit A in and out.
* No php/plp: callers branch on the returned quotient. Clobbers R_TMP/R_OFF.
	sta	<R_TMP
	lda	#0
	sta	<R_OFF
]d6	lda	<R_TMP
	cmp	#6
	bcc	:out
	sec
	sbc	#6
	sta	<R_TMP
	lda	<R_OFF
	inc
	sta	<R_OFF
	bra	]d6
:out	lda	<R_OFF
	rts
