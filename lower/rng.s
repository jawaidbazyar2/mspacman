*
* rng.c: the game's random numbers, and board.c lift_random_byte, the
* host generator the ROM's three `ld a,r` reads were replaced with.
*

* rom_random ($2A23): rng_rom_ptr = (ptr * 5 + 1) & $1FFF, then the ROM
* byte there. Reads/writes rng_rom_ptr_lo/hi. -> A.
rom_random
	rep	#$20
	lda	rng_rom_ptr_lo
	sta	T0
	asl
	asl
	clc
	adc	T0
	inc
	and	#$1FFF
	sta	rng_rom_ptr_lo
	tax
	sep	#$20
	lda	|$0000,x
	rts

* lift_random_byte: same 32-bit generator as board.c. Multiply each
* byte by the constant once via the table, then add at byte offsets
* 0, 1, 2, 3. Discard only bits past bit 31. T8 holds the caller's
* maze pointer and must survive. -> A = high byte of the new state.
lift_random_byte
	rep	#$20
	lda	HB_RAND+2
	sta	T2
	lda	HB_RAND
	sta	T0
	phb
	phk
	plb			; table lives in the code bank

	and	#$00FF
	asl
	asl
	tax
	lda	|RandProducts,x
	clc
	adc	#$F35F		; add 1013904223 ($3C6EF35F)
	sta	T4
	lda	|RandProducts+2,x
	adc	#$3C6E
	sta	T6

	lda	T1
	and	#$00FF
	asl
	asl
	tax
	lda	|RandProducts,x
	clc
	adc	T5		; bits 8..23
	sta	T5
	sep	#$20
	lda	|RandProducts+2,x
	adc	T7		; propagate carry to bits 24..31
	sta	T7

	rep	#$20
	lda	T2
	and	#$00FF
	asl
	asl
	tax
	lda	|RandProducts,x
	clc
	adc	T6		; bits 16..31
	sta	T6

	lda	T2
	xba
	and	#$00FF
	asl
	asl
	tax
	sep	#$20
	lda	|RandProducts,x
	clc
	adc	T7		; bits 24..31
	sta	T7
	plb
	rep	#$20
	lda	T4
	sta	HB_RAND
	lda	T6
	sta	HB_RAND+2
	sep	#$20
	xba
	rts

RandProducts
]n	=	0
	lup	256
	adrl	]n*1664525
]n	=	]n+1
	--^
