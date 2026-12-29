/* mspac-lower --selftest: the core, the call stub, register widths,
 * decimal mode, and the game bank, before any game logic is trusted. */
#include "game.h"
#include "hook.h"
#include "shadow.h"

#include <stdio.h>
#include <stdlib.h>

const char *lower_fail_text(uint8_t reason, uint16_t detail)
{
	static char buf[64];
	switch (reason) {
	case FAIL_BAD_TASK:
		snprintf(buf, sizeof buf, "task %02X is not in the table", detail & 0xFFu);
		return buf;
	case FAIL_NOT_EMPTY:
		return "task list did not empty";
	default:
		snprintf(buf, sizeof buf, "fail reason %u", reason);
		return buf;
	}
}

static int call(const char *name, L65Regs *r)
{
	unsigned id = lower_find(name);
	char err[192];
	if (id == (unsigned)-1) {
		fprintf(stderr, "selftest: %s is not in lower/entries.txt\n", name);
		return -1;
	}
	if (l65_call(id, r, err, sizeof err) != 0) {
		fprintf(stderr, "selftest: %s: %s\n", name, err);
		return -1;
	}
	return 0;
}

/* Exercise both bytes independently, including off-maze positions and
 * distances large enough for the sum of squares to wrap. The self-test
 * board has zero ROM and RAM, so every direction step is (0,0), every
 * tile is open, and best_dir tries the same distance three times. */
static int check_coords(Board *board)
{
	WorkRam *ram = work_ram(board->mem);
	for (unsigned w = 0; w < 65536; w++) {
		unsigned x = w >> 8, y = w & 255u;
		L65Regs r = { 0, (uint16_t)w, 0 };
		if (call("pos_to_tile", &r))
			return 1;
		if (r.x != (((x / 8 + 0x1E) << 8) | (y / 8 + 0x20))) {
			fprintf(stderr, "selftest: pos_to_tile(%04X) gave %04X\n", w, r.x);
			return 1;
		}
		r.x = (uint16_t)w;
		if (call("tile_cell", &r))
			return 1;
		if (r.x != 0x4040 + (x % 32) * 32 + (uint8_t)(y - 0x20)) {
			fprintf(stderr, "selftest: tile_cell(%04X) gave %04X\n", w, r.x);
			return 1;
		}
		for (unsigned end = 0; end <= 255; end += 255) {
			L65Regs path = { 0, (uint16_t)(end * 257), (uint16_t)w };
			int dx = (int)x - (int)end, dy = (int)y - (int)end;
			if (call("best_dir", &path))
				return 1;
			uint16_t d = (uint16_t)(ram->path_min_dist_lo | ram->path_min_dist_hi << 8);
			if (d != (uint16_t)(dx * dx + dy * dy) || (path.a & 255u) != 3) {
				fprintf(stderr, "selftest: best_dir from %02X%02X to %04X gave "
					"distance %04X, direction %u\n", end, end, w, d, path.a & 255u);
				return 1;
			}
		}
	}
	return 0;
}

static int check_random(Board *board)
{
	/* Every table index in every byte position, then a stream of mixed bytes. */
	for (unsigned i = 0; i < 256 + 4096; i++) {
		if (i < 256)
			board->rand_state = i * 0x01010101u;
		uint32_t state = board->rand_state;
		uint32_t want = state * LIFT_RAND_MUL + LIFT_RAND_ADD;
		L65Regs r = { 0, 0, 0 };
		if (call("lift_random_byte", &r))
			return 1;
		if (board->rand_state != want || (r.a & 255u) != (want >> 24)) {
			fprintf(stderr, "selftest: random state %08X became %08X, returned %02X, "
				"expected %08X\n", state, board->rand_state, r.a & 255u, want);
			return 1;
		}
	}
	return 0;
}

int lower_selftest(void)
{
	static Board board;
	int bad = 0;

	board_init(&board);
	g_lower_board = &board;
	if (check_coords(&board) || check_random(&board))
		return 1;

	for (unsigned a = 0; a < 256; a += 37) {
		for (unsigned x = 0; x < 256; x += 41) {
			L65Regs r = { (uint16_t)a, (uint16_t)x, 0 };
			if (call("st_add", &r) != 0)
				return 1;
			if ((r.a & 0xFFu) != ((a + x) & 0xFFu)) {
				fprintf(stderr, "selftest: st_add %02X+%02X gave %02X\n", a, x,
					r.a & 0xFFu);
				bad++;
			}
		}
	}

	for (unsigned a = 0; a < 100; a += 7) {
		for (unsigned x = 0; x < 100; x += 11) {
			uint8_t ba = (uint8_t)((a / 10) << 4 | a % 10);
			uint8_t bx = (uint8_t)((x / 10) << 4 | x % 10);
			bool carry;
			uint8_t want = bcd_add(ba, bx, false, &carry);
			L65Regs r = { ba, bx, 0 };
			if (call("st_bcd", &r) != 0)
				return 1;
			if ((r.a & 0xFFu) != want) {
				fprintf(stderr, "selftest: st_bcd %02X+%02X gave %02X, want %02X\n",
					ba, bx, r.a & 0xFFu, want);
				bad++;
			}
		}
	}

	L65Regs w = { 0, 0x4C44, 0xBEEF };
	if (call("st_store16", &w) != 0)
		return 1;
	if (board.mem[0x4C44] != 0xEF || board.mem[0x4C45] != 0xBE) {
		fprintf(stderr, "selftest: st_store16 wrote %02X %02X\n",
			board.mem[0x4C44], board.mem[0x4C45]);
		bad++;
	}
	L65Regs l = { 0, 0x4C44, 0 };
	if (call("st_load16", &l) != 0)
		return 1;
	if (l.x != 0xBEEF) {
		fprintf(stderr, "selftest: st_load16 read %04X\n", l.x);
		bad++;
	}
	L65Regs rom = { 0, 0x0000, 0 };
	if (call("st_load16", &rom) != 0)
		return 1;
	if (rom.x != (uint16_t)(board.rom[0] | board.rom[1] << 8)) {
		fprintf(stderr, "selftest: ROM word at $0000 read %04X\n", rom.x);
		bad++;
	}

	L65Regs fault = { 0, 0x6000, 0 };
	char err[192];
	unsigned id = lower_find("st_load16");
	if (l65_call(id, &fault, err, sizeof err) == 0) {
		fprintf(stderr, "selftest: a read at the $6000 mirror did not fault\n");
		bad++;
	}

	if (bad) {
		printf("lower: selftest %d failures\n", bad);
		return 1;
	}
	printf("lower: selftest ok\n");
	return 0;
}
