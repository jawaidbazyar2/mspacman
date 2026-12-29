# Apple IIgs Design Guide

Design notes for porting arcade Ms. Pac-Man (`mspacmab`) to the Apple IIgs. This document records display and systems decisions as they are locked; remaining stubs are called out below.

| Section | Status |
|---------|--------|
| §1 Display & tile scale | **Locked** |
| §2 Color / SHR palette | **Capacity locked** (13/16; target pack + fruit prebake live) |
| §3 Sprite drawing | **Locked (v1)** |
| §3 coords / motion | **Locked** (arcade sim → SHR blit) |
| §3.1 Frame loop & VBL | **Locked (v1)** |
| §3.2 Graphics asset pipeline | **Locked (v1)** |
| §3.3 Render harness (Merlin32) | **Dual builds live** (demo + game) |
| §3.4 Side HUD | **Live (v1)** — chrome, scores, lives, level fruit |
| §4 Input | **Locked (v1 keyboard)** |
| §5 Sound | TBD |
| §6 CPU / memory model | **Locked** — semantic 65816 + structural Z80 anchors |

Related: [Rom.Files.md](../Rom.Files.md) (arcade hardware / ROM map), [AGENTS.md](../AGENTS.md) (repo conventions).

---

## 1. Display & tile scale

### Arcade baseline

| Item | Value |
|------|--------|
| Full visible frame | 224×288 (portrait; cabinet CRT mounted 90°) |
| Full tile grid | 28×36 = 224×288 |
| Tile size | 8×8 |
| Typical row split | ~3 top (scores) + **31 maze** + ~2 bottom (lives / level fruit) |
| IIgs target mode | SHR **320×200**, 16 colors |

The arcade monitor is a normal 4:3 CRT on its side, so the physical screen is **3:4** portrait. The game’s tile engine still thinks in an 8×8, 28×36 grid.

### Layout decision: maze only, HUD on the sides

Do **not** render the full 36-row arcade frame on the IIgs.

- Move score, life counts, and level-fruit indicators into **side HUD panels**.
- The scaled playfield is the **maze only: 28×31 tiles** (224×248 arcade pixels).

That frees vertical resolution so tiles can be larger than if the full 36-row chrome stayed in-band.

### Fit constraint (integer tiles)

For tile size \(W \times H\) pixels on a 28×31 maze:

- \(28W \le 320\) → \(W \le 11\)
- \(31H \le 200\) → \(H \le 6\) (\(31 \times 6 = 186\); \(31 \times 7 = 217 > 200\))

Largest integer tile height is **6 px**. Arcade maze aspect is \(224:248 = 28:31\); displayed aspect with tiles \(W \times H\) is \((28W):(31H)\), which matches when **\(W = H\)** (square tiles).

Fitting all 36 rows instead would cap height at 5 px/tile. Dropping the HUD rows unlocks 5→6 and a cleaner scale (\(5/8 = 0.625\) → \(6/8 = 0.75\)).

### Chosen mapping

**Upright play, 6×6 pixel tiles, 28×31 maze; HUD on the sides.**

| | Arcade maze | IIgs |
|--|-------------|------|
| Tile | 8×8 | **6×6** |
| Grid | 28×31 | 28×31 |
| Playfield | 224×248 | **168×186** |
| Scale | — | \(6/8 = 0.75\) per axis |
| Screen | — | 320×200 SHR |
| Horizontal leftover | — | \(320 - 168 = 152\) px total (~76 per side if centered) |
| Vertical leftover | — | \(200 - 186 = 14\) px total (~7 per side if centered) |

Rationale:

- Fits the full maze with no row/column crop.
- Square tiles preserve maze aspect (no squash/stretch).
- Integer 6×6 blits are simpler on the 65816 than fractional scales.
- Side gutters (~76 px each if centered) hold score, lives, and level fruit.
- 0.75 scale is closer to native than a full-frame 0.625 mapping.

Sprites (arcade 16×16 = 2×2 tiles) become **12×12** under the same scale. Soft-sprite and frame-loop details are in [§3](#3-sprite-drawing) and [§3.1](#31-frame-loop--vbl).

```
Arcade 28×36 frame
        │
        ├─► 31-row maze (8×8) ──► scale 8→6 ──► playfield 168×186 ──┐
        │                                                             ├─► SHR 320×200
        └─► score / lives / fruit ─────────────────► side HUD (152 px leftover)
```

### Pixel aspect

On a true 3:4 portrait CRT, a 224×288 raster has pixel aspect ratio (PAR) ≈ \(0.964\) — about **4%** from square:

\[
\mathrm{PAR} = \frac{3/4}{224/288} = \frac{216}{224} \approx 0.964
\]

Treating IIgs framebuffer pixels as square, that mismatch is small enough to ignore. **Square logical pixels and 6×6 tiles remain the default.**

**Later caveat (not solved in v1):** real IIgs video on a 4:3 display makes SHR 320×200 pixels themselves non-square (PAR ≈ \(5/6\)). That host-display effect is larger than the arcade’s ~4% and is a CRT-compensation topic, not a reason to abandon 6×6.

### Rejected alternatives (base mapping)

| Alternative | Why not |
|-------------|---------|
| 5×5 on the full 36-row frame | Valid if HUD stays in-band; superseded once chrome moves to the sides |
| 7×6 / 8×6 (non-square) | Larger on screen but stretches or squashes the maze |
| Float tile sizes (~6.45) | Worse for tile drawing and collision alignment |
| Rotated sideways on a landscape TV | Authentic cabinet geometry; poor living-room UX |
| Crop maze rows to reach 7×7 | \(31 \times 7 = 217 > 200\); not worth losing playfield |

---

## 2. Color / SHR palette

### Decision

Map the arcade **color PROM** (`82s123.7f`) and **palette PROM** (`82s126.4a`) into **one SHR palette 0** (16 pens). **Capacity is locked: everything fits.**

With SHR **shadowing on**, the harness owns bank `$01`:

| Range | Role |
|-------|------|
| `$9D00–$9DFF` | SCB — one byte per scanline; low nibble selects palette 0–15 (we use **0**, 320 mode) |
| `$9E00–$9FFF` | 16 palettes × 32 bytes; **palette 0** at `$9E00` holds pens 0–15 |

Build: `make palette` → `build/gfx/palette.bin` + generated `iigs/palette_data.s` ([`py/gen_palette.py`](../py/gen_palette.py)). `LoadPalette` writes palette 0 at `$01/9E00` only (no `$E1` poke).

Scanline palette tricks (SCB ≠ 0) remain optional later.

### Capacity verdict (locked)

The color PROM has only **12 unique non-black RGBs** (four of its 16 entries are duplicate black). Every maze wall bank, ghost, fruit, Ms. Pac, and HUD color in Ms. Pac-Man is chosen from that set.

| Budget | Count |
|--------|------:|
| Black / transparency | 1 |
| Distinct arcade chromatic RGBs | 12 |
| **Required** | **13** |
| SHR pens available | 16 |
| **Free** | **3** |

The palette uses 12 of the 16 pens: teal (only the undrawn HUD pear bank `#17`) shares light blue. Pens **5**, **8**, **12** and **14** are free.

Fruit, ghosts, and maze **share** many RGBs (cherry red = Blinky red, Clyde orange = peach fruit accent, eye pale = pellet pale, etc.). Pinky pink and Inky cyan are ghost-only; green / pear-teal are fruit-only. Sharing is required and desirable — one global pen per RGB.

**Not a capacity problem:** arcade hardware gives each tile/sprite cell its own 4-entry palette bank via color RAM. SHR cannot. We solve that by **prebaking** final SHR pen indices into pixel data (below), not by allocating a private bank per object.

### Prebake model (asset pipeline)

Arcade graphics are **2bpp**: each pixel is palette-bank pen 0–3. At runtime the hardware looks up that pen in the cell’s color-RAM bank. On the IIgs there is no per-cell bank — only palette 0.

**Pipeline rule:** Python asset generators resolve `(sprite_or_tile, arcade_color_bank, 2bpp_pen) → SHR pen` using the known color tables, and write **4bpp bitmaps already indexed into palette 0**.

| Source | Known color choice | Prebake does |
|--------|-------------------|--------------|
| Maze tiles | Level maze bank from `#95AE` (`#1D`, `#16`, `#14`, `#07`, `#18`, …) | Tile art keeps the raw 2bpp pens 0–3 (pens 0–3 of palette 0 hold bank `#1D`). The lowered build resolves the level's bank into a recolored tile sheet when the bank changes (`docs/ColorMap.md` §6.3) |
| Dots `#10` | Bank pen 1 | Raw pen **1** |
| Power pills `#14`/`#15` | Bank pen 1, like dots | Raw pen **1**; the blink redraws the cells (below) |
| Ghosts `$20–$27` | Sprite color `#01/#03/#05/#07` (body) + eyes | Eye white → pen 1; pupil → pen 15; body → pens **3/7/9/11**; compiled blits bake body color |
| Frightened `$1C/$1D` | Banks `#11` (blue) / `#12` (flash) | Their own compiled blits: deep blue **15** with a peach **2** face, or pale **1** with a red **3** face |
| Moving fruit `$00–$07` | Ms. Pac table `#879D` (sprite + color bank) | Even/odd compiled blits with **all four bank pens resolved to SHR indices** (no runtime recolor) |
| Fruit / ghost points `$08–$0F`, `$28–$2B` | Color `$01` / bank `$18` | `py/gen_compiled_points.py`: opaque ink → SHR pen 1. Eat-fruit writes `fruit_points+2` (`$08–$0E` = 100–5000) |
| HUD level fruit | Arcade uses tile bases `#90+` + colors at `#3B08` (max **7** icons) | v1 draws the current level's fruit with the same compiled actor blit (§3.4). The lowered build draws the whole 7-icon row with those blits, in two gutter rows of four |
| Ms. Pac | Yellow bank `#09` (and related) | Prebake yellow / red / blue onto pens **13** / **3** / **15** |

Harness today still uses a partial pack (`gen_palette.py` maze `#1D` in 0–3 + color-ROM 0–11 in 4–15, omitting green/teal). That is demo scaffolding. The **target** is: one fixed RGB→pen map covering all 12 chromatic colors; generators emit correct indices; runtime almost never remaps pixels.

### Full arcade RGB set → target SHR pens

Decoded with MAME `pacman` weights from `82s123.7f`. Color-ROM indices in brackets.

| Pen | SHR `$0RGB` | RGB | Color ROM | Roles |
|-----|-------------|-----|-----------|--------|
| **0** | `$0000` | `(0,0,0)` | 0/4/8/10 | Black, empty path, sprite transparency |
| **1** | `$0DDF` | `(222,222,255)` | 15 | Dots, eye white, fruit highlight, many maze pen1s |
| **2** | `$0FBA` | `(255,184,174)` | 14 | Maze `#1D` wall fill; some chrome / frightened accents |
| **3** | `$0F00` | `(255,0,0)` | 1 | Maze `#1D` wall ink; Blinky body; fruit red; Ms. Pac bow; red text |
| **4** | `$00F0` | `(0,255,0)` | 12 | **Green** — strawberry leaf, peach leaf, pear |
| **5** | `$0000` | — | — | Free |
| **6** | `$0D95` | `(222,151,81)` | 2 | Brown — fruit stems, maze `#14` fill |
| **7** | `$0FBF` | `(255,184,255)` | 3 | Pinky body; ghost-house door; PINKY text; maze `#18` fill |
| **8** | `$0000` | — | — | Free |
| **9** | `$00FF` | `(0,255,255)` | 5 | Inky body; cyan text; maze `#18` dots |
| **10** | `$04BF` | `(71,184,255)` | 6 | Light blue — banana, maze `#16` fill; stands in for teal |
| **11** | `$0FB5` | `(255,184,81)` | 7 | Sue body; fruit orange; orange text |
| **12** | `$0000` | — | — | Free |
| **13** | `$0FF0` | `(255,255,0)` | 9 | Ms. Pac body; banana; maze `#16` dots, `#18` edges |
| **14** | `$0000` | — | — | Free |
| **15** | `$022F` | `(33,33,255)` | 11 | Ghost pupils; frightened body; pretzel blue; maze `#07` |

| Consumer | Pens (target) |
|----------|----------------|
| Maze tiles | 0 + level bank’s three chromatics |
| Dots, power pills | 0 + the bank's pen 1 |
| Ghosts | 0, 1, 15, body **3/7/9/11** |
| Frightened ghosts | 0, **15** + **2** (blue), **1** + **3** (flash) |
| Fruit (actor + HUD) | baked mix of 1, 3, 4, 6, 10, 11, 13, 15 |
| Ms. Pac | 0, **3** (bow), 13 (yellow), 15 (blue) |

Only the maze wall pens, 12 (outline) and 14 (fill), are written at run time: `SetMazePens` loads them per maze, and the level-end flash is those two palette words. Every other RGB has exactly one pen, and objects that share a color share its pen. The full per-object color map, including the lowered build's per-cell tile bank remap, is in `docs/ColorMap.md`.

### Power-pill blink

Arcade blinks energizers by toggling **color RAM** between the maze color and black every 10 VBLANKs (`#0C0D` → Ms. Pac `FLASHEN` at `#9524`). Pill pixels are bank pen 1, like the dots.

| Build | How |
|-------|-----|
| Lowered | The game's own toggle: a pill cell in bank `#00` resolves to black and redraws |
| Static harness | `BlinkPowerPills` flips `POWER_FLASH_CNT` bit 7 every 10 frames and queues every `TILE_POWER` cell; `ApplyDirty` draws them blank while the bit is set |

---

## 3. Sprite drawing

### Arcade model (source of truth)

Arcade Ms. Pac-Man is **not** a framebuffer game. It composites two layers in hardware:

| Layer | Hardware | Role |
|-------|----------|------|
| Background | Tilemap in Video RAM `4000–43FF` + Color RAM `4400–47FF`; pixels from graphics ROM `5e` | Maze walls, dots, power pills, chrome text |
| Actors | Up to **six** 16×16 hardware sprites; pixels from graphics ROM `5f` | Red / pink / blue / orange ghost, Ms. Pac, fruit |

Each VBLANK the Z80 publishes sprite code/color and XY from a shadow buffer (`4Cxx`) into sprite RAM / position ports (`4FF2+`, `5062+`). The maze is drawn once per level (task table); afterward only **dirty** tile/color cells change (eaten dot, power-pill flash, HUD strings).

**Dots and power pills are tiles, not sprites.** Dots use tile code `#10` plus a bitfield at `4E16–4E33`. Power pills live in `4E34–4E37` and flash via tile/color RAM updates. Fruit is the sixth hardware sprite when active — not a maze tile.

Do **not** model the four power pills as soft sprites on the IIgs. Keep the soft-sprite set at **≤6 actors** (pac + 4 ghosts + fruit).

### IIgs mapping

| Layer | Arcade | IIgs (v1) |
|-------|--------|-----------|
| Mode | Tilemap + HW sprites | SHR **320×200**, 16 colors |
| Maze | 28×31 × 8×8 | 28×31 × **6×6** → 168×186 playfield |
| Actors | 6 × 16×16 HW | 6 × **12×12** soft sprites |
| Dots / power pills | Tile + color RAM | Dirty **tile** updates |
| HUD | Top/bottom tile rows | Side gutters (§1, §3.4) |

### Soft-sprite rules (v1)

- Soft-blit actors over the 168×186 playfield only (HUD is separate).
- **Logical size 12×12; blit cell 14×12.** Visible art is 12×12 (arcade 16×16 at 0.75). Store and blit as a **14×12** cell with **masking** so the two extra horizontal pixels stay transparent. At 4bpp, 14 px = **exactly 7 bytes/row** — a fixed width for every sprite frame (even and odd).
- **Backing-store erase:** PF strip at `BCK_PIXELS` (static `$04/2000` or GS/OS data segment; stride **`S_BCK`**, no sprites). On erase, long-copy the 14×12 rect from BCK → SHR (`S_SHR`). Draw is masked blit only (no per-actor save-under).
- **Dirty tiles update SHR + BCK:** `DrawTile` dual-cursor (`S_SHR` / `S_BCK`). Erase sprites first, apply dirty, then draw.
- **Draw order (v1):** fruit, then Ms. Pac, then ghosts (back → front). When matching arcade eat-ghost / power-pill priority matters visually, adjust ghost↔pac order to match the VBLANK priority swaps in `mspac.asm`; fruit stays under the actors.

### Game coordinates & motion (locked)

**Simulate in arcade space; convert only at blit.**

Arcade actors advance **0 or 1 pixel per frame** (direction table `#32FF` ±1), gated by **32-bit rotating step schedules** (duty cycle of 1 px steps — not Q-format fixed-point). Tiles are **8×8**; centers use `pos & 7 == 4`. AI, collisions, speeds, and pattern timing stay in that model.

| Layer | Units | Role |
|-------|-------|------|
| **Logic** | Arcade pixels / 8×8 tiles | Positions, speed bits, ghost AI, dots, collisions — unchanged from `mspacmab` semantics |
| **Display** | SHR pixels / 6×6 tiles | Soft-blit only |

Blit map (after sprite centering offsets):

\[
x_{\mathrm{shr}} = \mathrm{PF\_ORIGIN\_X} + \lfloor x_{\mathrm{arcade}} \times 6/8 \rfloor,\quad
y_{\mathrm{shr}} = \mathrm{PF\_ORIGIN\_Y} + \lfloor y_{\mathrm{arcade}} \times 6/8 \rfloor
\]

Do **not** retune the 32-bit patterns for 6×6 or step 1 IIgs pixel per logic tick as gameplay motion — that changes tile phase and breaks arcade timing/patterns. (Harness **rails** that `inc`/`dec` screen XY are demo-only, not the gameplay model.) Display may skip/dup an SHR pixel under 0.75 scale; that is visual only.

The lowered host looks up each byte coordinate in `ArcPixelX` and `ArcPixelY` in [actor_publish.s](../iigs/actor_publish.s). The tables include the mirrored X axis, tunnel wrap and clipping above the first row. They preserve all eight sub-tile positions at the original 6/8 scale.

### Positioning & 4bpp packing (locked)

SHR **320** mode stores **two pixels per byte** (4 bits each). That constrains horizontal blits, not gameplay motion. Tile rows are **3 bytes** (6 px) and sprite erase/draw cells **7 bytes** (14 px). Use **overlapped 16-bit** copies: tiles word@0 + word@1; sprite erase words@0,2,4 + word@5 — never a plain word store that extends past the cell. Masked sprite blit stays per-byte/nibble.

| Axis | Decision |
|------|----------|
| **X** | Blit at the mapped SHR X (arbitrary pixel; even/odd forms). Do **not** restrict to byte boundaries. Sprite cell centering: **`SPR_OFF_X = -4`** on the 14-wide cell. |
| **Y** | Mapped SHR Y; **`SPR_OFF_Y = -3`** centers 12px art on the 6px tile. |

**Asset storage (locked):**

1. Ship / store only the **even** form of each frame: 14×12 pixels packed to **7 bytes × 12 rows**, plus a matching 7×12 mask. Art is **centered** in the cell (1 transparent column left + 1 right).
2. **Odd** forms are precomputed by `py/gen_shr_gfx.py` (`sprites14x12.odd.bin` + `.odd.mask.bin`) — nibble-shift one pixel right into the same 7-byte cell — and injected with the even assets. (On-target `GenOddSprites` is deferred; host-side shift is the harness source of truth.)
3. At draw time, pick even or odd by `X & 1`. Both forms are the same byte width — no variable-width blit path.

| Sprite X | Screen start | Runtime asset |
|----------|--------------|----------------|
| even | high nibble of a byte | stored even form + mask |
| odd | low nibble (straddles bytes) | startup-generated odd form + mask |

### Blit implementation sequence

1. **Ghosts:** build-time **compiled** masked blits (`py/gen_compiled_ghosts.py`) for walk frames `$20–$27` × 4 body colors × even/odd; erase restores from `$01` BCK strip.
2. **Fruit (demo):** `py/gen_compiled_fruits.py` — 8 types × even/odd, colors prebaked from `#879D`. Harness actor 4 sits at fixed tile (14,17); `AdvanceFruit` cycles `ACT_SPR` every 360 frames. The same blits draw the HUD level fruit (§3.4), and the lowered build's 7-icon row.
3. **Ms. Pac (walk):** `py/gen_compiled_mspac.py` — 4 dirs × 3 mouths × even/odd (24 blits), bank `#09` prebaked; west/north apply H / HV flips. Harness actor 5 on rails; `ACT_SPR = dir*3 + mouth` from arcade `#869C` phase tables. Death frames later.

```mermaid
flowchart TB
  subgraph once [Level start / rare]
    MazeTiles[Draw maze tiles]
    DotTiles[Draw dot / power-pill tiles]
    HUD[Draw side HUD]
  end
  subgraph everyFrame [Every frame after VBL]
    Erase[Restore BG under old sprite rects]
    Dirty[Apply dirty tiles: eaten dots, pill flash]
    Draw[Blit soft sprites at new positions]
    Logic[Game logic / sound / input]
  end
  MazeTiles --> DotTiles --> HUD
  HUD --> Erase --> Dirty --> Draw --> Logic
```

---

## 3.1 Frame loop & VBL

### Decision

**Erase(old) → draw(new) → commit old←new → logic → WaitVBL.** Actor registers hold both **new** (`ACT_X`/`ACT_Y`, written by game/rails) and **old** (`ACT_OX`/`ACT_OY`, last drawn). Move/logic must not sit between erase and draw (that lengthens the invisible hole and flickers). Do not trail the beam with per-sprite scanline waits in v1.

### Per-frame loop

1. `EraseAllSprites`: BCK→SHR restore of every actor's old rect, top→bottom from `DP_SORT`.
2. `ApplyDirty`: eaten dots and other queued tiles → SHR **and** BCK. This must sit between erase and draw: erase replays whatever BCK holds, so a pellet has to leave BCK before the next erase can put it back.
3. `DrawAllSprites`: masked blit at the new pose, **same** `DP_SORT` (no re-sort — actors move ≤1px/frame; teleports are horizontal).
4. `CopySpritePos`: old ← new.
5. Run logic / rails / sound (writes next **new** XY; rails also update `ACT_SPR`).
6. `SortActorsByY` by `ACT_OY` — yellow before VBL; feeds next frame's erase+draw.
7. `WaitVBL` (poll input around this edge), then loop.

Level start draws maze once, draws the side HUD, draws sprites at initial new (== old), commits, then enters the loop.

### Arcade VBLANK IRQ vs main-loop JSR

On arcade (`mspacmab` / locked `mspac.asm`), hardware VBLANK fires an interrupt (bootleg **IM 1** → `RST 38` at `$0038` → `$1F9B` → `$008D`). That ISR publishes sprites/sound, then runs the per-frame core: timers, timed tasks (`RST #30`), and game-mode dispatch (`$03C8`, including gameplay at `$06BE`). Heavy video work is queued via `RST #28` and drained on the main thread (`$238D`), not inside the IRQ.

The behavioral contract is **one logic tick per VBLANK**, not “logic must live in an ISR.” On IIgs we keep a regular `MainLoop` and `jsr` that same one-frame update after commit / before `WaitVBL` (step 5 above). `WaitVBL` is the clock; no VBL interrupt handler is required. Arcade’s exact IRQ order (sound → sprite ports → logic) need not be mirrored — draw-before-logic is the soft-sprite choice above. Deferred maze/HUD work maps to level-start draws and in-loop dirty tiles, not a second task CPU.

### Arcade modes (attract / play / intermission)

Mode switching is a **nested state machine** in locked `mspac.asm`, not separate programs. Each VBLANK, `$03C8` dispatches on `game_mode` (`#4E00`):

| `#4E00` | Mode | Role |
|--------|------|------|
| 0 | Power-on | Clear / dips / scores → enter demo |
| 1 | Attract | Marquee + maze demo until a credit |
| 2 | Credit | “PUSH START” / spend credit → start game |
| 3 | Playing | Core play via `level_state` (`#4E04`) |

Sub-counters advance the steps inside attract (`game_mode_sub1` `#4E02`) and the coin screen (`game_mode_sub2` `#4E03`). Timed tasks (`RST #30`) and deferred tasks (`RST #28`) bump those counters.

**Intermissions are not a top-level mode.** They are mid-level steps of `level_state` while still in `#4E00 = 3`. After a cleared board (flash sequence → `#0A2C`), a level-index table at `$0A44` picks Act 1 / 2 / 3 or skips; Ms. Pac scripts set `intermission_flag` (`#4F00`), then `level_state` advances into next-board setup and back to maze play (`#03`). Attract’s marquee reuses some of that motion path and also touches `#4F00`.

IIgs port implication: keep the same nesting — one outer “screen family” (attract / coin / play) and an inner play-state for ready / maze / death / flash / cutscene / next level — rather than inventing a flat enum that treats intermission as a peer of attract.

### Why this shape

| Approach | Verdict |
|----------|---------|
| Finish all erase/draw inside ~4.5 ms VBL only | Rejected for v1. At 2.8 MHz that is ~12k cycles — tight for masked erase+draw of 6×12×12. |
| Erase → move → draw (move in the hole) | Rejected — long invisible gap → flicker. |
| Erase(old) → draw(new) → commit → logic → VBL | **Chosen.** Tight blit pair; logic publishes next frame’s new regs after sprites are visible. |
| Trail the beam (per-sprite scanline waits) | Not used in v1 — deferred redraws caused worse flicker than tear. |
| Y-sort erase/draw (no beam wait) | **Used** — one `SortActorsByY` (`ACT_OY`) after rails; erase and draw share `DP_SORT`. |
| Per-actor fused erase+draw | Dropped — dirty tiles need a seam between the two passes, so erase-all and draw-all are separate. |

### Cycle-budget sketch

Numbers are order-of-magnitude checks, not a commitment to a blit implementation:

| Work | Size |
|------|------|
| Full playfield 168×186 @ 4bpp | ≈ 15.6 KB — **do not** redraw every frame |
| One 14×12 sprite cell @ 4bpp | 84 bytes |
| Six actors erase + draw | 504 bytes touched each way |
| One dirty 6×6 tile | 18 bytes |
| Hot path | ~6 erase + ≤6 draw + a handful of dirty tiles |

Conclusion: soft-sprite erase/redraw at 60 Hz is plausible; a full maze redraw every frame is not the plan.

### Shadowing

Write SHR through bank `$01` shadow at full CPU speed. Avoid long poke loops into bank `$E1` (Mega II / 1 MHz path).

- **v1:** draw with shadowing on (direct shadow writes that mirror to the screen).
- **v1.1 (if needed):** draw into a shadow buffer with shadowing off, then PEI / dirty-rect refresh with shadowing on — only if v1 misses frame budget.

### Prior art

| Reference | What to take |
|-----------|----------------|
| [GS.Pacman](https://github.com/peterhirschberg/GS.Pacman) (Peter Hirschberg) | Best Pac-Man-specific IIgs reference (external). ORCA/65816, SHR 320, `waitForVbl` → `eraseGhosts` / `erasePac` → `drawFruit` / `drawPac` / `drawGhosts` → logic/sound; maze drawn once in `drawMaze`. |
| BuGS (local disks under `IIgsDisks/`) | Centipede soft-sprite / fixed-fps precedent (Mr. Sprite / John Brooks). Useful for blit technique, not maze semantics. |
| This repo | Merlin32 render module + GSSquared harness under [`iigs/`](../iigs/); arcade truth remains locked `mspac.asm` + `boot1`–`boot6`. |

### Non-goals (still)

- Arcade's 7-icon level-fruit strip (`#3B08`) in the static build — its HUD shows the current level's fruit only. The lowered build draws the strip (§3.4).
- No beam-trailing plan beyond “measure first, then consider.”
- Attract / coin / intermission VMs (game build is maze-play first; see §6).

---

## 3.2 Graphics asset pipeline

### Decision

The game's tile and sprite art is **two hand-cleaned contact sheets** in `assets/`. They started as the ROM scale below and were touched up by an artist. `make gfx` ingests them (`py/gen_shr_gfx.py --from-ppm assets`). Do not switch the build back to the ROM scale. Fix art by editing the sheets.

| Input | Source | Output |
|-------|--------|--------|
| Tiles | `assets/tiles_6x6_clean.ppm` (256 × 6×6) | `build/gfx/tiles6.bin` — 256 × **6×6** @ 4bpp (3 bytes/row), arcade pens 0–3 |
| Sprites | `assets/sprites_14x12_clean.ppm` (64 × 14×12) | `build/gfx/sprites14x12.bin` + `.mask.bin` + `.odd.bin` + `.odd.mask.bin` — 64 × **14×12** cells (7 bytes/row) |

Sheet format (the layout `--ppm` writes for `tiles_6x6.ppm` / `sprites_14x12.ppm`): binary P6, zoom 4 (every pixel a solid 4×4 block), a 1-pixel `(32,32,32)` gutter around each cell, 16 tile columns / 8 sprite columns, in code order. Cell pixels are arcade pens 0–3 drawn as black `(0,0,0)`, red `(255,0,0)`, white `(255,255,255)`, amber `(255,184,0)`. For a ghost, amber is the body and white the pupil. The ingest rejects any other color or a broken block.

Every sprite compiler reads the even cells from `sprites14x12.bin`: ghosts, Ms. Pac (flips applied to the 14×12 cell), fruit and points. Each prebakes its color bank and shifts its own odd form.

`make gfx-rom` still writes the ROM scale, with PPM sheets, to `build/gfx/rom/` as the starting point for new art. The game does not use it.

### ROM scale algorithm (`make gfx-rom`)

Scale factor is \(6/8 = 0.75\) for both (8→6, 16→12). Sprites are padded to the locked 14×12 masked cell (art centered, 1 transparent column each side).

1. Decode `5e` / `5f` with the MAME `pacman` char/sprite bit layouts → pen maps (indices 0–3).
2. **Upright tiles/sprites:** rotate 90° CW (MAME `ROT90`), then **row XOR 3** (`out[i]=in[i^3]` — reverse each 4-row half). That fixes bevel direction without a full V-flip, which would open a black gap through two-tile horizontal walls (`DF`/`E5`). Same transform for sprites so 16→12 scale does not sample empty gap rows.
3. **Symmetric nearest subsample** 8→6 / 16→12 (keeps edge pixels for thin wall stems). Replace dot tiles `#10`/`#11` with a centered 2×2 and power pills `#14`/`#15` with a solid disc (ROM+scale otherwise yields a colon / H-bowtie).
4. Pad each 12×12 sprite to 14×12; build a matching mask (opaque where pen ≠ 0).
5. Pack SHR 320 **4bpp** (high nibble = left pixel).
6. Maze build also emits **`maze1_cells.bin`**: per-cell 6×6 copies with shared-edge stitching (narrow lines meet at corners).
7. Optional: write **PPM** contact sheets under `build/gfx/ppm/` for eyeballing (uses color/palette PROMs when present).

Pen 0 remains transparency for sprites. Asset generators **prebake** §2 target pen indices into each nibble (resolve arcade 2bpp + color bank → SHR pen); do not ship raw bank-local 0–3 indices for actors/fruit/HUD.

### Build

```bash
make gfx        # binaries from assets/*_clean.ppm
make gfx-ppm    # binaries + PPM previews of the ingested art (zoom ×4)
make gfx-rom    # ROM scale + PPM sheets under build/gfx/rom/ (not used by the game)
make tiles-preview              # 8×8 maze + sheet (production upright = CW+row^3)
make tiles-preview COMPARE=native,cw,upright
# or:
python3 py/gen_shr_gfx.py --from-ppm assets --out build/gfx
python3 py/gen_shr_gfx.py --ppm --out build/gfx/rom
python3 py/preview_tiles_8x8.py --orient upright --compare native,cw
```


Helpers: [`py/gen_shr_gfx.py`](../py/gen_shr_gfx.py), [`py/preview_tiles_8x8.py`](../py/preview_tiles_8x8.py) (8×8 only — validate rotate/flip before 6×6).

Level-1 maze tilemap (walls RLE + dots + power pills → upright 28×31):

```bash
make maze    # → build/gfx/maze1_28x31.bin (+ maze1_color.bin)
```

Helper: [`py/gen_maze1.py`](../py/gen_maze1.py).

---

## 3.3 Render harness (Merlin32 + GSSquared)

### Decision

Two Merlin32 builds share the soft-render shell (`frame_body.s`: erase → dirty → draw → commit → **`FrameTick`** → sort → VBL). Mode-specific work is only the tick + init:

| Build | Make | Output | `FrameTick` | Notes |
|-------|------|--------|-------------|-------|
| **Demo** | `make iigs` | `build/iigs/harness.bin` | `DemoTick` (rails) | Unchanged rail-tour workflow |
| **Game** | `make iigs-game` | `build/iigs/game.bin` | `LogicTick` | Ported arcade play (level 1) |

| Piece | Path |
|-------|------|
| Shared shell | [`iigs/frame_body.s`](../iigs/frame_body.s), render/HUD/SHR, compiled blits |
| Demo | [`iigs/all_demo.s`](../iigs/all_demo.s) / [`link_demo.s`](../iigs/link_demo.s), `demo_tick.s`, `rails_body.s` |
| Game | [`iigs/all_game.s`](../iigs/all_game.s) / [`link_game.s`](../iigs/link_game.s), `game_tick.s`, logic modules |
| Host driver | **gs2-debug MCP** (live debug; [`AGENTS.md`](../AGENTS.md)); `make iigs-test` / `iigs-demo` still wrap [`py/gs2_render_test.py`](../py/gs2_render_test.py) for PNG / one-command demo |
| Port checklist | [`IIgs-LogicPort.md`](IIgs-LogicPort.md) |

```bash
make iigs             # demo → harness.bin
make iigs-test        # GS2 + harness.bin → frame.png
make iigs-demo        # interactive rail demo
make iigs-game        # game → game.bin
make iigs-game-test   # GS2 + game.bin → game_frame.png
make iigs-game-demo   # interactive game build
```

**Boot into Applesoft:** wait ~5s after spawn → **Control-Reset** (Ctrl+F12; not Control-OA-Reset) → BASIC `%` prompt → poke trampoline at `$00/0300` → type `CALL 768`.

Harness maze tiles must match `make gfx` upright orientation (CW + row XOR 3).

**Rail demo:** four ghosts tour a shared pellet-tile waypoint loop (`rails_data.s`). Loop: erase→draw→commit→`DemoTick`→VBL until any key, or host sets `DEMO_FREEZE`. **Border** phase colors: `BRD_*` in `equates.s`.

**Game build:** keyboard stick (A/Z/←/→), Esc/Q quit; arcade `#4D`/`#4E` mirror; publish → `ACT_*` each tick (§6).

---

## 3.4 Side HUD (v1)

The 76 px gutters either side of the playfield carry the chrome the arcade puts in its top/bottom rows ([`iigs/hud_body.s`](../iigs/hud_body.s)). HUD pixels go to **SHR only**. The backing strip carries no HUD copy. A sprite in the right tunnel can reach the first high-score glyph at x=248, so `DrawHiscore` always repaints that cell on a high-score update.

| Gutter | Contents | Origin |
|--------|----------|--------|
| Left | `1UP`, P1 score, then `2UP` and P2 score in a two-player game, life icons, `CREDIT nn` or `FREE PLAY`, `PAUSED` while paused | `(8,4)` / `(8,12)` / `(8,20)` / `(8,28)` / `(8,40)` / `(8,58)` / `(8,66)` |
| Right | `HIGH SCORE`, high score, level fruit | `(248,4)` / `(248,12)` / `(252,28)` |

- **Text** uses arcade score digits `$00–$09` and ASCII `$40–$5B` (`$40` = space). `BlitTileAbs` combines the two source bits in each nibble to map all ink to `COL_DIGIT` (pen 1 white). Two overlapping word stores cover each three-byte row of the opaque 6×6 cell.
- **Score updates** cache the six displayed glyphs per score in `SH_GLYPH` after leading zeros become spaces. Clearing the second player's score invalidates those six entries so a new player can start at the same score. See [IIgs frame timing](IIgs-Performance.md) for the cost of these updates.
- **Scores** are 3 BCD bytes lo/mid/hi like arcade `#4E80` / `#4E84` / `#4E88`; `ScoreAdd10` uses 65816 decimal mode where the Z80 chains `add`/`daa` (`j_2a65`). `DrawScoreBCD` blanks up to 4 leading zeros so a fresh score reads `00` (`j_2abe` / `j_2ace`), and `CheckHighScore` copies P1 over the high score on an MSB→LSB win (`j_2a91`). A one-player game (`num_players` at `#4E70` = 0) shows `1UP` and player 1's score. A two-player game also shows `2UP` and player 2's score; `LowerHud` drops that pair when the game returns to one player.
- **Life icons** are the compiled Ms. Pac blit (dir W, mouth partially open), not tiles; the **level fruit** is the compiled fruit blit clamped at banana like `j_8793`. Both are masked blits over black.
- **Lowered build fruit row:** `DrawFruitRow` in [`iigs/lower_host.s`](../iigs/lower_host.s) follows `draw_fruit_row` (`$2BEA`): one fruit per level up to seven, cherry first. It starts at the right like the arcade's row, at `(294,28)`, runs left, and wraps after four icons to `(294,40)`. Seven 14 px icons don't fit across the 76 px gutter.
- **Credits:** the arcade's `show_credits` (`$2BA1`) writes `CREDIT` and the count into the bottom chrome (`$403B`–`$4033`), which `LowerTiles` drops. `LowerHud` diffs `credits` (`$4E6E`) instead and `DrawCredits` repaints the same nine cells in the left gutter: `CREDIT`, a space, the tens digit (blank below 10), the ones digit, or `FREE PLAY` when the count is `$FF`. The digits are text-font glyphs `$30`–`$39`, not the score digits. All nine cells are opaque, so going from 10 to 9 erases the tens digit, which the arcade leaves on screen.
- **Harness demo only:** score ticks +10 every 300 frames, lives are fixed at 3, and level stays 0 — real game state replaces `InitHUD` later.

Dot eating rides the same seam: `EatDotsAtPac` maps Ms. Pac's `ACT_X`/`ACT_Y` back to a tile, clears `$10`/`$14` from `TILEMAP`, and queues the cell so `ApplyDirty` rewrites it empty into **both** SHR and BCK before the next erase (§3.1).

Host check (MCP `read_mem` / `write_mem`, domain `MAIN`): `FRAME_COUNT` `$04A900`, score+hiscore `$04A908` (6 BCD bytes), `LIVES`/`LEVEL` `$04A90E`, `TILEMAP` `$04A000`. Poke score at `$04A908` to reach the 10000 rollover without waiting 1000 ticks.

---

## 4. Input

### Lowered IIgs host

The GS/OS build unpacks the title from the 17,600-byte playfield backing strip before clearing that strip for play. The card waits for a key or 600 refreshes. The host consumes the dismissal key and its repeats. Direct injection and replay start at game reset.

Keyboard steering uses arrows, WASD or keypad 8/4/6/2. The host reads the keypad flag ($C025 bit 4) and Control modifier (bit 1) before clearing the strobe. This keeps number-row starts and credits separate from steering and distinguishes Control-J and Control-K from Down and Up.

Control-J enables analog steering. [joystick.s](../iigs/joystick.s) strobes both paddles on NTSC line 151 and reads them on lines 160 and 186. An axis expired by the first read means left or up. One still running at the last read means right or down. The handler publishes both axes together. Control-K disables the scan interrupts and restores keyboard steering. Either mode change clears the turn latch. On quit the host restores the original interrupt vector, enables, scan-line controls and DOC registers before returning to GS/OS.

The game samples the stick only in `steer`, and only on a half-tick where Ms. Pac-Man actually steps. The points freeze after a frightened ghost skips that for about a second, and a dot pause or a clear speed-pattern bit skips it for a frame. The host samples the selected input every frame. A direction pressed on a frame with no steering read is kept and reported in `IN0` until a frame that does steer, so the turn is waiting when she moves again. A held direction replaces that remembered direction. Replay follows the logged reads and does not use the latch.

---

## 5. Sound

The lowered build (`make iigs-lower`, `make iigs-lower-gsos`) plays the arcade's Namco WSG on the Ensoniq DOC. Code: [`iigs/lower_sound.s`](../iigs/lower_sound.s). Data: `iigs/wave_data.s`, generated by `py/gen_wave_data.py` from the sound PROM `82s126.1m`. The prototype builds (`iigs`, `iigs-game`) stay silent.

**The arcade side.** The WSG has three voices. Each has a 3-bit wave select (`$5045`/`$504A`/`$504F`), a frequency of five nibbles from `$5050` (voice 0, 20 bits) or four (voices 1 and 2, no low nibble), and a 4-bit volume (`$5055`/`$505A`/`$505F`). Each voice plays one of eight 32-sample, 4-bit waves at `F × 96000 / 2^20` Hz. Bit 0 of `$5001` enables sound. Songs and effects both write these registers once per frame: a song picks its wave with the `$F1` command and changes the frequency per note. The DOC side therefore only mirrors register state; it knows nothing about songs.

**DOC layout.**

| Item | Value |
|------|-------|
| Wave tables | DOC RAM `$8000`–`$FFFF`, one 4 KB table per wave at `$8000 + wave × $1000`: one cycle, each sample repeated 128 times. Each wave's own nibble span is stretched onto `$01`–`$FF` (its lowest sample is `$01`, its highest is `$FF`). `$00` is never stored; it halts an oscillator |
| Oscillators | 0, 1, 2 for voices 0, 1, 2. Free-run, no IRQ, channel 0, 4 KB table, resolution 3 (`$C0+o = $23`). Pointer register = `$80 + wave × $10` |
| Enabled | 4 (`$E1 = $06`), set by `SoundInit`. Scan rate `7159090 / 8 / 6` ≈ 149,148 Hz, above the arcade WSG's 96 kHz. GSSquared resets to one oscillator, so the count is never assumed |
| Others | All 32 halted at startup, then 0–2 started; 3 stays halted |
| Amplifier | `$C03C` bits 3–0, write-only (a read returns `$F`). Mode writes copy the Control Panel nibble at `$E100CA` so the store does not change the amplifier. Loudness is the oscillator volume |

**Why these choices.** A free-running DOC oscillator wraps one entry short of its table: it subtracts `(size − 1)` from its position, not `size` (MAME, GSSquared, Peter Ferrie's hardware notes). The first version used 256-byte tables holding 8 copies of the wave. It lost one whole sample per pass, a phase hiccup every 8 cycles, heard as a buzz on every sound. With one cycle per 4 KB table, the lost entry is 1/128 of a sample. Its scan rate was 26 kHz with 32 oscillators enabled, so harmonics above 13 kHz (any note above about 820 Hz) folded back as aliasing. With 4 enabled, the folding point is about 75 kHz.

**Frequency.** At resolution R, a table plays `SR × D / 2^(17+R)` cycles a second, whatever its size. So `D = F × 12000 × 2^R / SR` ≈ `F × 0.644` at R = 3. Over the corpus, audible F runs from `$80` (D = 82, within 0.6%) to `$9800` (D = `$61D6`). D saturates at `$FFFF`, which only F above about `$18D00` would reach. F arrives as nibbles, so the 65816 sums five 16-entry lookup tables (24.8 fixed point, plus `$80` to round) and needs no multiply. Playback is nearest-sample, as on the arcade. Changing `SR` (the enabled count), the resolution or the table size means regenerating the tables (`py/gen_wave_data.py` holds all the constants).

**Volume.** WSG volume n writes DOC volume `n × 4` (table `VolScale`), so arcade 15 is `$3C`. A voice is 0 while `$5001` bit 0 is clear. The oscillators never stop; a silent voice has volume 0.

**Per frame.** `LowerSound` runs right after the game frame, before `FrameDone`. It computes wave page, D and volume per voice, and writes only the DOC registers that differ from its shadow (at most 12 GLU writes a frame), polling the GLU busy bit. The joystick handler can interrupt these writes because it never uses the GLU. On quit, `RestoreSound` halts the game voices and restores the saved DOC registers.

**Check.** `make lower-iigs-check` reads the DOC through GSSquared's Ensoniq `STATE_GET` (device 22) at every `FrameDone`. It compares oscillators 0–2 (frequency, volume, wave pointer, control, size, resolution), `$E1`, and the output rate with values computed from the frame record's voice registers. It checks the 32 KB of wave tables in DOC RAM once per session.

---

## 6. CPU / memory model

### Locked port approach

**Semantic 65816 + structural Z80 anchors** (game build only):

- Idiomatic Merlin32 (16-bit regs, DP, long banks).
- Same routine responsibilities / call order as locked [`src/mspac.asm`](../src/mspac.asm) (`j_08eb`, `j_1017`×2, `j_1806`, `j_2966`, …).
- Every module carries listing anchors (`; == j_xxxx`).
- `#4D`/`#4E` field meanings (and offsets in the `$02/8460` mirror) preserved for MAME dumps.
- No Z80 emulator; no full `RST #28`/`#30` task CPU — AI runs inline at the same control points the Z80 enqueued tasks.
- Soft-render replaces VRAM / sprite ports; keyboard replaces `IN0`.

**First playable scope:** single-maze (level 1). Attract / credit / intermissions stubbed (`game_mode = 3`).

Living checklist: [`IIgs-LogicPort.md`](IIgs-LogicPort.md).

### Memory (both builds)

**Detailed map:** [`IIgs-MemoryMap.md`](IIgs-MemoryMap.md).

| Bank / range | Contents |
|--------------|----------|
| `$02/0000` | Code (up to the whole bank) |
| `$04/A000` | **Static** work RAM: tilemap, actors, dirty list, HUD, row LUTs; GS/OS = OMF data segment `Work` |
| `$04/A460` | **Game only:** arcade `#4D00`–`#4E3F` mirror (`RAM4D`) |
| `$03/0000` | Tiles, even/odd sprites+masks, maze, stitched cells |
| `$01/2000` | SHR (`S_SHR`) — normal shadow |
| `$04/2000` | **Static** BCK strip (`S_BCK`); GS/OS = OMF data segment `BCK_PIXELS` |
| `$E1/2000` | Displayed SHR (host capture) |

Playfield origin: **(76, 7)**. Demo writes screen-space `ACT_*` from rails; game simulates arcade pixels and **publishes** via `ActorPublish` (6/8 map).

### Dual host builds

| | Static | GS/OS |
|--|--------|-------|
| Entry | [`all_demo.s`](../iigs/all_demo.s) / [`all_game.s`](../iigs/all_game.s) + [`mem_static.s`](../iigs/mem_static.s) | [`link_gsos_game.s`](../iigs/link_gsos_game.s) + [`mem_gsos.s`](../iigs/mem_gsos.s) |
| Output | `build/iigs/game.bin` (inject) | `build/iigs/MSPACMAN.SYS16` (`make iigs-gsos` → `cp2` onto `mspacmangs.2mg`) |
| BCK | `$04/2000` long | Relocatable data segment (loader patches `>BCK_PIXELS` refs) |
| Assets | Inject `$03` | OMF `PUTBIN` segment |
| Shared | `frame_body` `GameEnter` / render / logic puts | same |
