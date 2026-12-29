#!/usr/bin/env python3
"""Count zero-wait CPU cycles by IIgs host phase with make lower-iigs-profile.

Pass IIGS_PROFILE_ARGS="--reference DIR" to compare every screen, backing
strip, game RAM and DOC register against an earlier build of the same assets.
Use lower-iigs-timing to measure actual video refreshes.
"""

from __future__ import annotations

import argparse
import ctypes as c
from collections import defaultdict
from contextlib import ExitStack
from pathlib import Path

import gs2_lower_check as gs
from lower_cycles import DEFAULT_BUDGET

# Border colors in iigs/equates.s. Fast replay skips the VBL wait.
PHASES = {0: "input", 3: "erase", 14: "tiles", 12: "draw", 7: "copy",
          9: "tick", 1: "sound", 5: "diff", 6: "actors", 11: "hud", 13: "sort"}
MODE = gs.OFF_WORK + 0x200
SCORE_OFFSETS = (MODE + 0x80, MODE + 0x84, MODE + 0x88)
REGIONS = ((gs.SHR_ADDR, 0x8000), (0x042000, 200 * 88),
           (gs.GAME + 0x4000, 0x1100), (gs.HB, 0x20))


class Machine:
    """Memory interface shared with the full emulator's replay checks."""

    def __init__(self, lib: c.CDLL, stack: ExitStack, images: Path, s: gs.Session, end: int):
        self.lib = lib
        self.loop = gs.main_loop(images)
        self.ram = bytearray(1 << 24)
        self.regs = bytearray(256)
        self.waves = bytearray(65536)
        self.bus = lib.profile_create(*(c.c_ubyte.from_buffer(b)
                                        for b in (self.ram, self.regs, self.waves)))
        stack.callback(lib.profile_destroy, self.bus)
        gs.load_images(self, images)
        self.ram[gs.CHECK_MODE] = 1
        gs.preload(self, s, end)
        self.advance()  # finish initialization, stop at the first MainLoop
        bad = gs.doc_ram_diff(self)
        if bad:
            raise ValueError(bad)

    def write_mem(self, domain: int, addr: int, data: bytes) -> None:
        if domain != gs.MEM_MAIN or not 0 <= addr <= len(self.ram) - len(data):
            raise ValueError(f"invalid write at {addr:06X}")
        self.ram[addr:addr + len(data)] = data

    def read_mem(self, domain: int, addr: int, size: int) -> bytes:
        mem = self.waves if domain == gs.MEM_ENSONIQ else self.ram
        return bytes(mem[addr:addr + size])

    def advance(self) -> list[int]:
        cycles = (c.c_uint32 * 16)()
        if not self.lib.profile_frame(self.bus, self.loop, cycles):
            raise RuntimeError("host did not reach MainLoop")
        return list(cycles)

    def check(self, rec: bytes, ptr: int) -> None:
        got = int.from_bytes(self.ram[gs.IO_PTR:gs.IO_PTR + 3], "little")
        if got != ptr:
            raise ValueError(f"input cursor {got:06X}, expected {ptr:06X}")
        off = gs.first_diff(rec, gs.capture(self))
        if off >= 0:
            raise ValueError(f"game mismatch at {gs.field(off)}")
        r = self.regs
        if r[0xE1] != gs.DOC_E1 or r[0xA0:0xA4] != bytes((0, 0, 0, 1)):
            raise ValueError("DOC oscillator count or controls")
        for v, want in enumerate(gs.doc_expected(rec)):
            got = (r[v] | r[32 + v] << 8, r[64 + v], r[128 + v] << 8)
            if want != got or r[192 + v] != (gs.TABLE_SIZE_CODE << 3 | gs.RESOLUTION):
                raise ValueError(f"DOC oscillator {v}: {got}, expected {want}")

    def compare(self, other: Machine) -> None:
        for addr, size in REGIONS:
            a, b = self.ram[addr:addr + size], other.ram[addr:addr + size]
            if a != b:
                i = next(i for i in range(size) if a[i] != b[i])
                raise ValueError(f"reference mismatch at {addr+i:06X}: {a[i]:02X}, expected {b[i]:02X}")
        if self.regs != other.regs:
            raise ValueError("reference DOC registers differ")


def profile(lib: c.CDLL, args: argparse.Namespace, s: gs.Session,
            stats: dict[str, list[int]], logic: dict[int, int] | None) -> None:
    end = gs.last_frame(s, args.frames)
    active = 0
    ptr = gs.STREAM
    with ExitStack() as stack:
        host = Machine(lib, stack, args.images, s, end)
        ref = Machine(lib, stack, args.reference, s, end) if args.reference else None
        out = stack.enter_context((args.images / f"{s.name}-profile.tsv").open("w"))
        print("frame", "mode", "state", "board", "score_changed", "cycles",
              *PHASES.values(), sep="\t", file=out)
        for i in range(s.start + 1, end + 1):
            rec = s.records[i]
            ptr += len(s.reads[i])
            try:
                cycles = host.advance()
                host.check(rec, ptr)
                if ref:
                    ref.advance()
                    host.compare(ref)
            except (RuntimeError, ValueError) as exc:
                raise SystemExit(f"{s.name} frame {i}: {exc}") from exc
            score = any(rec[k:k + 3] != s.records[i - 1][k:k + 3] for k in SCORE_OFFSETS)
            mode, state = rec[MODE], rec[MODE + 4]
            total = sum(cycles)
            print(i, mode, state, rec[MODE + 0x13] + 1, int(score), total,
                  *(cycles[k] for k in PHASES), sep="\t", file=out)
            if mode == state == 3:
                active += 1
                stats["whole loop"].append(total)
                for k, name in PHASES.items():
                    stats[name].append(cycles[k])
                if logic is not None:
                    # lower/host/only.c numbers replayed ticks from 1.
                    if i - s.start not in logic:
                        raise SystemExit(f"missing logic cycles for {s.name} frame {i}")
                    stats["logic only"].append(logic[i - s.start])
                if score:
                    stats["scoring loop"].append(total)
                    stats["scoring HUD"].append(cycles[11])
    print(f"{s.name}: {end-s.start} frames checked, {active} active")


def report(label: str, values: list[int]) -> None:
    if not values:
        return
    values.sort()
    n = len(values)
    over = sum(v > DEFAULT_BUDGET for v in values)
    print(f"{label:<16} {n:7} {values[n//2]:7} {values[99*n//100]:7} {values[-1]:7} {over:7}")


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--lib", type=Path, required=True)
    ap.add_argument("--images", type=Path, required=True)
    ap.add_argument("--reference", type=Path)
    ap.add_argument("--logic-log", type=Path, help="matching frame_cycles.txt from lower-only-check")
    ap.add_argument("--frames", type=int, default=0)
    ap.add_argument("sessions", type=Path, nargs="+")
    args = ap.parse_args()
    lib = c.CDLL(str(args.lib.resolve()))
    lib.profile_create.argtypes = [c.POINTER(c.c_ubyte)] * 3
    lib.profile_create.restype = c.c_void_p
    lib.profile_destroy.argtypes = [c.c_void_p]
    lib.profile_destroy.restype = None
    lib.profile_frame.argtypes = [c.c_void_p, c.c_uint32, c.POINTER(c.c_uint32)]
    logs = defaultdict(dict)
    if args.logic_log:
        for line in args.logic_log.read_text().splitlines():
            session, tick, cycles = line.split()
            logs[Path(session).name][int(tick)] = int(cycles)
    stats = defaultdict(list)
    for path in args.sessions:
        profile(lib, args, gs.Session(path), stats, logs[path.name] if args.logic_log else None)
    print(f"Active play, CPU cycles without wait states, budget {DEFAULT_BUDGET}")
    print("phase             frames  median     p99     max    over")
    for name, values in stats.items():
        report(name, values)


if __name__ == "__main__":
    main()
