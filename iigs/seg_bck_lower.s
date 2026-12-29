*
* GS/OS OMF data segment — playfield backing store.
* Loader relocates all >BCK_PIXELS refs in the code segment.
*
	rel
	ent	BCK_PIXELS

* Startup unpacks the title once, then clears the same storage for
* the playfield backing strip (200 rows x 88 bytes).
BCK_PIXELS
	putbin	title.bin
	ds	17600-*
