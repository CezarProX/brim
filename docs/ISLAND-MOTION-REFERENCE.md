# Island motion reference (reference films, measured 2026-12-04)

What the competitor's island does, frame by frame, and what Brim matches. All films are 60 fps
recordings from the reference site (kept outside the repository). Every
frame of each transition was extracted with `ffmpeg` and read in order; sizes were measured by
segmenting the island from the backdrop per frame, and springs were fitted to the measured
curves (least squares over SwiftUI's `spring(response:dampingFraction:)` step response).

Tools (kept out of the repo, in the worktree's `.context/tools/`): `diff.py` (motion runs),
`strip.py` (labelled frame strips), `measure.py` (island/bubble boxes per frame), `fit.py`
(spring fit), `region.py` (opacity/sharpness of a region over time), `resample.py` (Brim's
timestamped captures to an even 60 fps sequence), `film.sh` (runs `IslandMotionFilmTests`).

Caveat: `island-20261203t` and `island-closer-20261203w2` have a moving site camera (zoom/pan),
so their absolute sizes are not usable; timing and the order of events are. Shape curves come
from `dynamic-island-20261203w2`, whose camera is still during the open and close.

## Idle → expanded (open)

Film `dynamic-island-20261203w2`, frames 109–135. Hover lands on frame 109.

| frame | what happens |
|---|---|
| 110–111 | compact content (artwork, waveform) blurs and fades; the pill has not moved yet |
| 112 | shell starts growing; it is empty from here until 120 |
| 112–123 | width 148 → 284 px, height 36 → 151 px; corners grow with the height |
| 121 | incoming content appears at ~40% opacity, still soft (shell at 92–94% of its travel) |
| 122 | ~80%, nearly sharp |
| 123 | content fully shown |
| 124–131 | overshoot: width +0.7%, height +2%, then settles by ~135 |

Fit (rms < 0.01 of the travel): **response 0.38 s, damping 0.77**, the shell starting one frame
after the trigger. Width and height share the same spring (no stagger).

## Expanded → idle (close)

Film `dynamic-island-20261203w2`, frames 477–504.

| frame | what happens |
|---|---|
| 478 | open content at ~30% opacity, blurred; shell starts shrinking |
| 479 | content gone; the shell shrinks empty |
| 478–490 | height 153 → 33, width 288 → 64: it closes past the compact size, down to a bare pill |
| 491–504 | the bare pill regrows to the compact width (64 → 136) |
| 497–503 | compact content blurs in while it regrows; sharp by 503–504 |

Fit: **response 0.34 s, damping 0.80** for the collapse (no visible overshoot); the regrow fits
the same spring. The close is two-phase (collapse to a bare pill, then grow out with content).

## Bubble beside the island: split (a bubble appears)

Film `island-20261203t`, frames 530–544 (black page, grey 1.5 px outline round the shapes).

- 533: the pill's outline bulges at its ends: the bubble is coming out from *under* the edge.
- 534–536: bubble slides out; pill and bubble share one outline (a gooey union with a neck).
- 537–539: the neck thins; 540: pinch-off (two outlines touching); 541–544: gap opens to rest.
- 11 frames from first bulge to rest. The bubble's glyph rides out with it, fully opaque, no blur.

## Bubble → island swap (the bubble's activity takes the island)

Film `island-20261203t`, frames 557–605 (timer in the left bubble takes over from music).

- 559: the island's content disappears in one frame; the bubble's glyph goes on 560.
- 560–561: the empty bubble touches the island; a concave neck joins them (one outline).
- 562–567: the bump shrinks into the island while it widens toward the timer's size and the
  whole group re-centres. 568: a single pill. Merge ≈ 9 frames.
- (568–594 the site holds an empty pill; this looks like the demo's pacing, not motion.)
- 595–601: timer content blurs in; 601–605: the displaced song splits out as the new left bubble.

## Opening the island with bubbles showing ("bubble opened directly")

Film `island-20261203t`, frames 650–688.

- 650–674: hover; the compact content blurs progressively (a hover-intent ramp).
- 675: content gone. 676–683: shell grows; the bubbles ride outward on its edges and are then
  overtaken and absorbed by the growing shell (gone by 683). The open island shows no bubbles.
- 686–688: open content fades in.

## Content A → content B (open island)

Film `home-np-20261203w1`, frames 268–300 (Playing Next opening under the player).

- 268–271: the shell grows downward; the navigation capsule rides on its bottom edge.
- 274–278: the new rows fade in while the shell is still growing (~50% of its travel), at the
  bottom, through the glass; the existing player content does not move or fade.
- 280: settled. The grown area is translucent while moving, then reads as the dark glass.

## Open island resizing (Home edit)

Films `yours-add/move/size-20261203w1` show Home's widget editing inside the open island
(`diff.py` runs: add 94–111 and 196–217, move 186–206, size 99–162). Read for add 92–124 only:
the open island widens over ~12 frames as a widget is added, the new widget fading in while the
shell is still growing, with the backdrop showing through the glass at the moving edge. This is
feature content (Home widgets), not the shell; Brim's open-island resizes ride `NotchMotion.layout`.
Move and size were not read frame by frame.

## Glass

Two looks appear in the films.

- **Liquid glass** (`island-closer-20261203w2`, a deep blue illustrated backdrop): the whole
  island, open and closed, is clear glass with a neutral dark veil. Measured inside vs outside on
  full-resolution frames: (12, 13, 77) over (12, 18, 205): the backdrop's hue is kept, darkened
  ~62%. Almost no blur: the dots and lines behind stay legible, but they are refracted, smeared
  and stretched along the edges (lensing), strongest at the bottom edge and corners. A thin
  lighter rim runs round the outline.
- **Dynamic glass** (`home-np-20261203w1`): black from the top to ~75% of the height, melting into
  glass at the bottom edge: (13, 14, 42) over (18, 11, 205) at the very bottom (~80% darkening),
  with the same refraction visible in that band.
- Mid-morph (closer film 104–111) the growing shape is the same uniform glass, never a slab of
  another size or colour.

Brim before this round: the shell's glass was the frosted `hudWindow` material under the veil,
which turns any backdrop into neutral grey (the blue was gone entirely in the films), with the
melt from black to that grey.

## Brim, measured with the same tools

`IslandMotionFilmTests` (`QS_MOTION_FILM=<dir>`) opens a copy of the island in a panel over a blue
dotted backdrop like the films', with fixtures (a song on the island, an agent and a timer in the
bubbles), and captures this process's own windows with `CGWindowListCreateImage` (no Screen
Recording permission) as fast as it can, every frame timestamped. `resample.py` turns that into an
even 60 fps sequence. Median capture interval 5–11 ms. Capturing runs on the main thread with the
animation, so a few frames repeat in places; these are noted, not hidden.

| | open spring (fit) | content arrival | bubble swap | bubble open |
|---|---|---|---|---|
| reference | 0.38 s / 0.77 | at 92–100% of the shell's travel, ~3 frames | merge 9 f, then split | absorbed |
| Brim before | 0.49 s / 0.64 (8% overshoot, ~35 f to settle) | from ~45% of the travel, cropped by the shell | glyph cut over in place, content cross-faded ~15 f | bubbles jumped to their final places in one frame |
| Brim after | 0.36–0.38 s / 0.80 (close 0.31 s / 0.88) | at 95–100% of the travel, ~3 frames | glyph out, merge under the island ~5 f, split ~6 f, content blurs in | clicked bubble merges into the opening island, the song splits off |

How the open content is timed: pure SwiftUI content (the closed island's rows, activity cards,
page changes) is windowed on the shell transaction's own progress (`IslandMorphTiming`). The open
card's content is mounted at the start of the open but kept hidden, and revealed with a 0.08 s
ease when the open spring reaches 86% (`IslandContentReveal.swift`): content hosted in AppKit or
in layers of its own (the Home shelf's scroll view, Canvas waveforms) takes its opacity from the
transaction it changes in, as one Core Animation tween, and ignored the window.

Glass, sampled in the films over the same blue (settings as on the development Mac: level 1,
untinted, clarity 0.59):

| | glass over the blue |
|---|---|
| reference, liquid glass | (12, 13, 77) over (12, 18, 205) |
| Brim before, Liquid Glass style | (54, 52, 131): light lilac frost |
| Brim after, Liquid Glass style | (16, 14, 77) over (17, 11, 201) |
| Brim before, Dynamic Glass (lower band) | (92–98, 92–98, 93–99): neutral grey, no blue |
| Brim after, Dynamic Glass (lower band) | (18–39, 17–37, 67–79): the blue darkened |

## Round two (measured on film, pill, black surface)

| | reference | Brim round 2 |
|---|---|---|
| close, collapse | 13 f to a bare 64 px pill (47% of compact) | frames 3–15 to a bare 166 px pill (51% of compact) |
| close, regrow | 14 f back to compact, content blurring in | frames 16–28, compact content in over the regrow's second half |
| bubbles after a close | split from the formed pill | held through the close, pinch off at frames 29–37 |
| glass during the close | stays glass | stays glass (the black closes over it only in the close's last quarter); no rectangle on pill or notch |
| opening with bubbles | absorbed by the growing shell by frame 8 | absorbed by frame 6 |
| bubble arrive / leave / swap | split ~11 f / merge ~9 f | one keyframe clock on the open spring per change; arrive ~10 f, leave ~8 f |
| page change (open) | new rows fade in at ~50% of the resize | page hidden, revealed when the layout spring reaches 86% |

Glass: at rest the island is Liquid Glass (NSGlassEffectView, outside the clip, masked to the
outline) under the veil: filmed over a page of text it blurs what is behind so the card's text does
not compete, and over the blue it keeps the colour, (18, 17, 67) against the reference's (12, 13, 77).
While the shell moves, the material is down and the veil alone tints the wallpaper: the window
server's blur region lags a moving mask by several frames, and on film that showed as a blurred
panel of the wrong size inside the opening and closing shell (the visible-rectangle class of bug).
The material fades in with the content and goes at once when a close starts. Edge refraction and a
stronger rim are not added: SwiftUI cannot sample the desktop behind the window, and the existing
0.75 pt rim was left as is. (Superseded by round three.)

## Round three: the glass (measured 2026-12-04)

### The reference's recipe

Measured on the reference site's films (h264, ±3 levels of noise; scale ≈ 2 px/pt from the title's
cap height). "M" is measured from pixels, "E" estimated.

| | Dynamic Glass | Liquid Glass (uniform plate) | Black |
|---|---|---|---|
| fill, top to bottom | pure black to 50% of the height, eased fade to 30% black by 97% (0.69 at 75%, 0.50 at 85%) (M); a 7–10% white veil at the bottom edge (E) | one flat navy plate, (12, 13, 75) over (12, 18, 203): ~62% darkening, no melt (M) | opaque black |
| blur | light: σ ≈ 0.5 pt in the upper melt, 1–2 pt at the bottom edge (E); about 1% of the card's height, not a frosted slab | wallpaper detail visible, dimmed (M) | none |
| rim | a lower lip: 0.5 pt line at ~45% white on the bottom edge, a soft 4 pt ramp above it, round the lower corners, gone a third of the way up the sides; none at the top (M) | thin light line round the outline (E) | none over a wallpaper |
| shadow | none (M) | none | soft, ≈ blur 24 pt, y 6–8 pt, 0.45 (fitted) |
| refraction | at rest only the last 3–4 pt above the bottom edge: backdrop smeared horizontally by 1–3 px (E); in motion the bottom 20–25% shows long horizontal streaks, tens of px, stopping exactly at the outline (E) | same band at the bottom and corners | none |

In motion the material is there from the first frame, clipped exactly to the outline, overshoot
included; the melt is deeper while the shape is small (bottom 0.78 black at two-thirds size, 0.29 at
full size). No film shows an all-clear Liquid Glass island; the magnification factor at the edge
could not be measured.

### Why 1.1.0 dropped the glass in motion, and what replaced it

Filmed in isolation (a probe panel with one glass shape animated on the island's spring over a page
of text), four constructions were compared under the same moving outline:

| construction | blurred region vs outline in motion | display link |
|---|---|---|
| `NSGlassEffectView` at canvas size, `CAShapeLayer` mask (1.1.0's glass) | on the outline every frame | 120 Hz |
| `NSGlassEffectView` shaped with the private `_setPath:` | on the outline every frame | 120 Hz |
| SwiftUI `glassEffect(.clear, in: shape)` | on the outline every frame | 120 Hz |
| behind-window `NSVisualEffectView` under the same mask (1.1.0's frost layer) | several frames late: the open-sized panel inside the shell | stalls up to 289 ms |

So the "wrong-sized panel" was the frost `NSVisualEffectView` laid over the glass, not the glass.
The island now draws SwiftUI `glassEffect(.clear)` in the shell's own outline (`ShellSystemGlass`),
sized each frame from the in-flight outline, kept mounted and shown at once when the island opens
(inserted on open, it materialized over the whole spring and the text showed through sharp). The
frosted material survives only before macOS 26, still shown once settled; Reduce Transparency is a
solid fill; low battery is black (`ShellMaterialPolicy`).

On top of the glass: Liquid Glass keeps the 0.62 plate, and Clarity now sets it (0.85 − 0.4 × clarity,
the reference's depth at 0.59). Dynamic Glass takes its depth from the melt, tuned to the reference's
curve at full level; its plate only adds what readability on a white wallpaper still needs once the
melt is counted. The rim is the reference's lower lip (`ShellRim`).

Not reproduced: the edge refraction. The film harness composites the windows through
`CGWindowListCreateImageFromArray`, and on that path every glass construction (system glass shaped by
its own outline included) renders as a plain blur with no lensing, so refraction can be neither shown
nor ruled out on film. Since the glass now owns the outline, whatever refraction the system draws on
screen falls on the island's edge rather than on a rectangle cut away by a mask (inferred, not seen:
this Mac grants no Screen Recording).

Film harness: its two windows sit just above the desktop, under every app window, take no clicks
and never come forward; the capture composites only them. `QS_MOTION_SCENES` films a subset;
`QS_MOTION_PACING=1` captures nothing and logs display-link ticks per scene.
