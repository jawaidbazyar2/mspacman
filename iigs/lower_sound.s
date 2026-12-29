*
* lower_sound.s: the arcade's three WSG voices on DOC oscillators 0-2
* (make iigs-lower). Put after lower_host.s, which defines GAME.
*
* SoundInit gives each of the eight PROM waves a 4 KB DOC table at
* $8000 + wave * $1000, one cycle with each sample repeated 128 times
* (iigs/wave_data.s, py/gen_wave_data.py). A free-running oscillator
* wraps one entry short of its table, which at 128 entries per sample
* is inaudible. It enables 4 oscillators (the scan rate the frequency
* tables are built for, about 149 kHz) and starts 0-2 free-running at
* volume 0; 3 stays halted. After each game frame LowerSound reads the
* voice registers at $5040 in the game bank and writes the wave page,
* frequency and volume that changed:
*
*   wave   $5045+5v & 7, * $10 + $80 -> DOC $80+v
*   freq   nibbles $5050+5v+k        -> DOC $00+v / $20+v (sum of FreqNib,
*          saturating at $FFFF; voices 1 and 2 have no k = 0 nibble)
*   vol    VolScale[$5055+5v]: WSG n -> DOC n*4 ($00..$3C),
*          and 0 when $5001 bit 0 is clear -> DOC $40+v
*
* The oscillators never stop; a silent voice is volume 0.
*
	mx	%00

G_VOICE	equ	GAME+$5040
G_SOUND_ON	equ	GAME+$5001
DOC_WAVE_PAGE	equ	$80	; DOC RAM page of wave 0
DOC_TABLE_PAGES	equ	$10	; 4 KB per wave
DOC_SIZE_RES	equ	$23	; $C0+o: table size 4 (4 KB) << 3, resolution 3
WAVE_STRETCH	equ	128	; table bytes per sample
DOC_OSCS_E1	equ	$06	; $E1: (4 - 1) * 2, the SR of wave_data.s
GLU_REGS	equ	$00	; SOUNDCTL: DOC registers, no auto-increment
GLU_RAM_INC	equ	$60	; SOUNDCTL: DOC RAM, auto-increment

SD_V	equ	$58	; voice = oscillator number
SD_X	equ	$5A	; voice * 5: its offset in the voice registers
SD_ACC	equ	$60	; 32 bits: D in 24.8

* The DOC can generate interrupts on any oscillator. Its register RAM
* is dynamic: rows outside the game's four-oscillator scan decay. Save
* every programmable row before reducing the scan count. Both routines
* run under SEI with DBR = host. The GLU reads one transfer behind.
SaveSound
	php
	sep	#$30
	jsr	GluWait
	lda	>SOUNDCTL
	and	#$60
	sta	|SavedGlu
	lda	>SOUNDADRL
	sta	|SavedAddr
	lda	>SOUNDADRH
	sta	|SavedAddr+1
	jsr	GluRegs
	ldy	#$BF
]stop	jsr	DocPeek
	sta	|SavedDoc,y
	lda	#1
	jsr	DocPoke
	dey
	cpy	#$A0
	bcs	]stop
	ldy	#$E0			; acknowledge any already presented request
	jsr	DocPeek
	ldy	#$E1
	jsr	DocPeek
	sta	|SavedCount
	ldy	#$DF
]save	jsr	DocPeek
	sta	|SavedDoc,y
	jsr	NextDocReg
	bcc	]save
	plp
	rts

* Halt the game voices and refresh even the unscanned control rows
* before increasing the count. Re-arm the saved interrupt enables last.
RestoreSound
	php
	sep	#$30
	jsr	GluWait
	jsr	GluRegs
	ldy	#$BF
]stop	lda	#1
	jsr	DocPoke
	dey
	cpy	#$A0
	bcs	]stop
	ldy	#$DF
]regs	lda	|SavedDoc,y
	jsr	DocPoke
	jsr	NextDocReg
	bcc	]regs
	ldy	#$E1
	lda	|SavedCount
	jsr	DocPoke
	ldy	#$BF
]ctrl	lda	|SavedDoc,y
	jsr	DocPoke
	dey
	cpy	#$A0
	bcs	]ctrl
	jsr	GluWait
	lda	|SavedAddr
	sta	>SOUNDADRL
	lda	|SavedAddr+1
	sta	>SOUNDADRH
	lda	>SYS_VOL
	and	#$0F
	ora	|SavedGlu
	sta	>SOUNDCTL
	plp
	rts

* Y is an 8-bit register number. Skip controls (handled separately)
* and the read-only sample latches. Carry set after register zero.
NextDocReg
	dey
	cpy	#$BF
	bne	:data
	ldy	#$9F
:data	cpy	#$7F
	bne	:end
	ldy	#$5F
:end	cpy	#$FF
	rts

DocPeek
	jsr	GluWait
	tya
	sta	>SOUNDADRL
	lda	>SOUNDDATA
	jsr	GluWait
	lda	>SOUNDDATA
	rts

SavedDoc	ds	$E0
SavedCount	db	0
SavedAddr	ds	2
SavedGlu	db	0

* Load the waves, enable 4 oscillators, start 0-2.
	mx	%00
SoundInit
	php
	sep	#$20
	rep	#$10
	jsr	GluWait
	lda	>SYS_VOL
	and	#$0F
	ora	#GLU_RAM_INC
	sta	>SOUNDCTL
	lda	#0
	sta	>SOUNDADRL
	lda	#DOC_WAVE_PAGE
	sta	>SOUNDADRH
	ldy	#0			; WaveSamples index, 8 waves x 32
]smp	lda	|WaveSamples,y
	ldx	#WAVE_STRETCH
]rep	jsr	GluWait
	sta	>SOUNDDATA
	dex
	bne	]rep
	iny
	cpy	#8*32
	bne	]smp

	jsr	GluWait
	jsr	GluRegs
	ldy	#$E1
	lda	#DOC_OSCS_E1
	jsr	DocPoke
	ldx	#2
]osc	txy
	lda	#0
	jsr	DocPoke			; $00+o: frequency low
	tya
	ora	#$20
	tay
	lda	#0
	jsr	DocPoke			; $20+o: frequency high
	tya
	eor	#$20!$40
	tay
	lda	#0
	jsr	DocPoke			; $40+o: volume
	tya
	eor	#$40!$C0
	tay
	lda	#DOC_SIZE_RES
	jsr	DocPoke			; $C0+o: 4 KB table, resolution 3
	tya
	eor	#$C0!$80
	tay
	lda	#DOC_WAVE_PAGE
	jsr	DocPoke			; $80+o: wave 0
	tya
	eor	#$80!$A0
	tay
	lda	#0
	jsr	DocPoke			; $A0+o: free-run, no IRQ, running
	dex
	bpl	]osc

	rep	#$30
	lda	#$FFFF			; never written, except freq saturating
	sta	|SndFreq
	sta	|SndFreq+2
	sta	|SndFreq+4
	sta	|SndVol
	sta	|SndVol+1
	sta	|SndWave
	sta	|SndWave+1
	sta	|SndOn
	ldx	#30
]sh	sta	|SndRegs,x
	dex
	dex
	bpl	]sh
	plp
	rts

* Add the 24.8 frequency contribution of one nibble. X stays on this
* voice's five-byte stride. Only voice zero has the low nibble.
FREQADD	MAC
	lda	>G_VOICE+$10+]1,x
	and	#$000F
	asl
	asl
	tay
	lda	|]2,y
	clc
	adc	<SD_ACC
	sta	<SD_ACC
	lda	|]2+2,y
	adc	<SD_ACC+2
	sta	<SD_ACC+2
	<<<

* Mirror the voice registers into the DOC, writing what changed. With
* $5001 and $5044-$505F as last frame left them, the DOC is untouched.
LowerSound
	php
	rep	#$30
	sep	#$20
	lda	>G_SOUND_ON
	cmp	|SndOn
	beq	:same
	brl	:chg
:same	rep	#$20
]off	=	30
	lup	14
	lda	>G_VOICE+]off
	cmp	|SndRegs+]off
	bne	:chg
]off	=	]off-2
	--^
	plp
	rts
* Scan-line IRQs never touch the GLU. Keep paddle timing independent
* of how many of the three voices have to be updated.
:chg	sep	#$20
	jsr	GluWait
	jsr	GluRegs
	rep	#$30
	stz	<SD_V
	stz	<SD_X
* $5055, $505A and $505F are volumes. Checking just the frequency
* bytes avoids recomputing two pitches on a single volume change.
]voice	ldx	<SD_X
	lda	<SD_V
	bne	:upper
	lda	>G_VOICE+$10,x
	eor	|SndRegs+$10,x
	and	#$00FF
	bne	:sum
:upper	lda	>G_VOICE+$11,x
	cmp	|SndRegs+$11,x
	bne	:sum
	lda	>G_VOICE+$13,x
	cmp	|SndRegs+$13,x
	bne	:sum
	brl	:vol
:sum	lda	#$0080			; round D to nearest
	sta	<SD_ACC
	stz	<SD_ACC+2
	lda	<SD_V
	bne	:four
	FREQADD	0;FreqNib0
:four	FREQADD	1;FreqNib1
	FREQADD	2;FreqNib2
	FREQADD	3;FreqNib3
	FREQADD	4;FreqNib4

	lda	<SD_V
	asl
	tax
	lda	<SD_ACC+2
	and	#$FF00
	beq	:fits
	lda	#$FFFF			; past 16 bits: saturate
	bra	:freq
:fits	lda	<SD_ACC+1
:freq	cmp	|SndFreq,x
	beq	:vol
	sta	|SndFreq,x
	sep	#$20
	ldy	<SD_V
	jsr	DocPoke			; $00+v: frequency low
	xba
	pha
	tya
	ora	#$20
	tay
	pla
	jsr	DocPoke			; $20+v: frequency high
	rep	#$20

:vol	ldx	<SD_X
	lda	#0			; B = 0, so the nibble zero-extends
	sep	#$20
	lda	>G_SOUND_ON
	and	#$01
	beq	:setvol
	lda	>G_VOICE+$15,x
	and	#$0F
	rep	#$20
	tay
	sep	#$20
	lda	|VolScale,y		; n -> n*4, 15 -> $3C
:setvol	ldx	<SD_V
	cmp	|SndVol,x
	beq	:wave
	sta	|SndVol,x
	pha
	txa
	ora	#$40
	tay
	pla
	jsr	DocPoke			; $40+v: volume

:wave	ldx	<SD_X
	lda	>G_VOICE+$05,x
	and	#$07
	asl
	asl
	asl
	asl				; * DOC_TABLE_PAGES
	clc
	adc	#DOC_WAVE_PAGE
	ldx	<SD_V
	cmp	|SndWave,x
	beq	:next
	sta	|SndWave,x
	pha
	txa
	ora	#$80
	tay
	pla
	jsr	DocPoke			; $80+v: wave page

:next	rep	#$30
	lda	<SD_X
	clc
	adc	#5
	sta	<SD_X
	inc	<SD_V
	lda	<SD_V
	cmp	#3
	bcs	:done
	jmp	]voice
:done
]off	=	30
	lup	14
	lda	>G_VOICE+]off
	sta	|SndRegs+]off
]off	=	]off-2
	--^
	sep	#$20
	lda	>G_SOUND_ON
	sta	|SndOn
	plp
	rts

* Volume 0 on oscillators 0-2. They keep running. The shadow is dirtied
* so the next LowerSound rewrites the DOC instead of matching it and
* leaving the mute in place. The rack-test skip (Control-S, RackMute)
* holds that mute until the intermission; the Esc pause holds it until
* the resume.
SoundMute
	php
	sep	#$20
	rep	#$10
	jsr	GluWait
	jsr	GluRegs
	ldx	#2
]o	txa
	ora	#$40
	tay
	lda	#0
	jsr	DocPoke			; $40+o: volume 0
	dex
	bpl	]o
	stz	|SndVol
	stz	|SndVol+1
	stz	|SndVol+2
	lda	#$FF
	sta	|SndOn
	plp
	rts

* M=8. Point SOUNDCTL at the DOC registers, no auto-increment.
* Bits 3-0 are write-only (a read returns $F), so the Control Panel
* nibble at SYS_VOL is copied in. The game does not choose it.
GluRegs
	lda	>SYS_VOL
	and	#$0F
	ora	#GLU_REGS
	sta	>SOUNDCTL
	rts

* M=8. Spin while the GLU is busy; A is kept.
GluWait
	pha
]b	lda	>SOUNDCTL
	bmi	]b
	pla
	rts

* M=8. DOC register Y (low byte) = A; A and Y are kept. SOUNDCTL is in
* register mode.
DocPoke
	pha
	jsr	GluWait
	tya
	sta	>SOUNDADRL
	pla
	sta	>SOUNDDATA
	rts

* VolScale (WSG 0..15 -> DOC volume) is generated in wave_data.s.

* Last values written per oscillator; $FF/$FFFF until SoundInit's
* first frame writes them all.
SndFreq	ds	6
SndVol	ds	3
SndWave	ds	3
* $5040-$505F and $5001 as of the last DOC update. The nibbles are 4
* bits, so the $FF fill never matches.
SndRegs	ds	32
SndOn	ds	2
