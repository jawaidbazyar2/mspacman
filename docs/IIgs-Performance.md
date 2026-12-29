# IIgs frame timing

The largest pause during play came from updating the score. Every one of
the 3,006 active frames that originally exceeded 46,666 CPU cycles had a
score change. Eating a dot could repaint all six score digits and all six
high-score digits. A typical dot only changes the tens digit in each.

## What changed

Pac-Man already remembers the glyph drawn at each score position. The
lowered Ms. Pac-Man host now does the same in [hud_body.s](../iigs/hud_body.s).
It compares glyphs after suppressing leading zeros, invalidates the second
player's digits when they disappear, and repaints the first high-score
cell on updates because tunnel sprites can reach it. The latter case
occurs in `c-play1` at frame 25,870.

The games also differ in the work they do between draws. Pac-Man uses
fixed scatter targets and a stationary bonus item. Ms. Pac-Man picks
corners by maze and moves the fruit along a path. These decisions still
run on their original ticks, including the random draws whose result the
arcade discards.

- [target.s](../lower/target.s) looks up the square of each coordinate
  difference. The sum still wraps at 16 bits. [rng.s](../lower/rng.s)
  adds four shifted byte products to advance the same 32-bit generator.
- [actor.s](../lower/actor.s) works on both packed coordinates together.
  [actor_publish.s](../iigs/actor_publish.s) uses tables for the existing
  6/8 scale. Speed masks, dot pauses and the number of ticks are unchanged.
- [lower_host.s](../iigs/lower_host.s) uses word copies for tiles, handles
  uniform maze flashes through the palette and keeps the full cell scan
  for mixed updates. [render_body.s](../iigs/render_body.s) keeps the
  original order when sprites tie on Y.
- [lower_sound.s](../iigs/lower_sound.s) checks each voice's frequency
  independently of neighboring volume changes. It sums the same fixed-point
  contributions for each changed voice.

## CPU measurements

Active play means the completed frame has game mode `$4E00 = 3` and
level state `$4E04 = 3`. The Ms. Pac-Man runs use the same 78,224 active
frames from 11 recordings, with 4,464 score changes. The baseline includes
the joystick and refresh-rate support. The Pac-Man figures use 46,323
active frames from that project's own recordings and cycle logs. They
give a point of comparison across different routes and levels.

| Cycles per active frame | Pac-Man | Ms. Pac-Man before | Ms. Pac-Man after |
|---|---:|---:|---:|
| Game logic, median | 11,294 | 11,969 | 10,060 |
| Game logic, 99th percentile | 16,151 | 20,004 | 14,679 |
| Complete loop, median | 24,533 | 28,642 | 24,344 |
| Complete loop, 99th percentile | 31,434 | 51,177 | 31,362 |
| Complete loop, maximum | 37,865 | 62,710 | 38,584 |
| Complete loop on score changes, median | — | 47,736 | 29,222 |
| HUD on score changes, median | — | 17,191 | 2,661 |

The logic rows come from the standalone harness. The host's `tick`
column also includes the call into the game bank and the replay adapter.
The complete loop runs from `MainLoop` to its next entry with VBL waiting
disabled. The CPU profiler counts instructions with zero memory wait
states. At 2.8 MHz and 60 Hz, 46,666 cycles is an upper bound. Video
refresh, shadow writes and I/O reduce the available time.

Across all 124,997 replayed frames, the screen, backing strip, game RAM,
host input state and DOC registers matched the saved baseline after each
loop. The remaining 500 loops above 46,666 cycles are outside active play,
including full-screen changes and board setup. The game can still take
multiple refreshes during these transitions.

## Video timing

`make lower-iigs-timing` runs the fixed-address host in GSSquared with
recorded inputs and the normal VBL wait. It counts master clocks at
`MainLoop` just after the VBL edge. One NTSC refresh is 262 × 912 clocks.
Each continuous run of N active frames gives N−1 intervals, excluding
crossings into and out of play. At each endpoint the test checks the game
state, input cursor and Ensoniq registers. This measures emulated IIgs
timing. Physical hardware and host display presentation can differ.

The original sample capped each session at 6,100 replayed frames. The
timed run below includes the score, game logic and sprite changes. The
CPU table above also includes the subsequent maze flash and sound changes.

| Recording | Active intervals | Missed before | Missed after |
|---|---:|---:|---:|
| `c-shakedown` | 1,483 | 93 | 0 |
| `c-play1` | 5,149 | 236 | 0 |
| `c-play3` | 5,533 | 241 | 0 |
| Total | 12,165 | 570 | 0 |

The extended run of the same optimized build covered all nine recordings
with active play. GSSquared counted 78,132 refreshes for 78,132 active
intervals, with no missed refreshes.

## Reproduce

To save a baseline before making a change, run `make iigs-lower IIGS_BUILD=build/iigs-baseline`.
Keep the assets and ROM image fixed. The profiler loads the matching host
symbols and game binaries from each directory.

```sh
make lower-check
make lower-only-check
make lower-iigs-profile IIGS_PROFILE_ARGS="--logic-log build/lower/frame_cycles.txt --reference build/iigs-baseline"
make lower-iigs-check
make lower-iigs-timing IIGS_TIMING_FRAMES=6100 \
  IIGS_TIMING_SESSIONS="corpus/c-shakedown corpus/c-play1 corpus/c-play3"
```

Use `make lower-iigs-profile` alone to check all frames against the corpus
without a saved build. The TSV files in `build/iigs/` contain per-frame
CPU costs (`*-profile.tsv`) and per-run refresh counts (`*-timing.tsv`).
The default timing run covers all of `c-shakedown`. Set
`IIGS_TIMING_SESSIONS='corpus/c-*'` for every recording. Both full-emulator
targets use the same debug socket, so run them one at a time.
