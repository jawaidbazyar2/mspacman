#!/usr/bin/env python3
"""Pack the title's palette and pixels into the 17,600-byte playfield buffer."""
from itertools import groupby
from pathlib import Path
import sys


def pack(page):
    if len(page) != 32768 or any(page[32000:0x7e00]):
        raise ValueError('expected a 32 KB SHR page using palette zero on every line')
    data = bytearray(page[0x7e00:0x7e20])
    literals = bytearray()

    # One count byte per block. Bit 7 selects a repeated byte, the low
    # seven bits give the length minus one. See ShowTitle in iigs/title.s.
    def flush():
        for i in range(0, len(literals), 128):
            block = literals[i:i+128]
            data.append(len(block)-1)
            data.extend(block)
        literals.clear()

    for value, group in groupby(page[:32000]):
        count = len(bytes(group))
        if count >= 3:
            flush()
            while count >= 3:
                n = min(128, count)
                data.extend((0x80 | (n-1), value))
                count -= n
        literals.extend([value] * count)
    flush()
    if len(data) > 17600:
        raise ValueError(f'title needs {len(data)} bytes, exceeds the playfield buffer')
    return data


if __name__ == '__main__':
    source, dest = map(Path, sys.argv[1:])
    data = pack(source.read_bytes())
    dest.write_bytes(data)
    print(f'{dest} {len(data):,} bytes')
