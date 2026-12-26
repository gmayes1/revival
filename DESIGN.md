---
version: alpha
name: Revival film
description: "A 4K picture of a restored tape: sound as terrain, with a few measured facts beside it."
---

# Revival design

Revival is a command-line tool, but `revival visualize` draws a 3840 × 2160 film at 60 fps. This file covers that picture.

This file takes Apple's [Human Interface Guidelines: Layout](https://developer.apple.com/design/human-interface-guidelines/layout), as revised on 9 September 2026, and settles what it means for a film watched on a computer or a TV. Read it before changing anything people see. If it and Apple's page disagree, Apple's page wins: fix this file in the same change.

## The frame

- The sound field fills the frame. Titles, the legend, credits and one metric card at a time sit over it.
- The metric card is 1640 × 800 px, 150 px from the top and 160 px from the trailing edge, with 34 px corners on near-black at 78%. It fades in and out over 0.6 s.
- The Lineage card is a full frame. Its text starts 240 px in and keeps the same margin on the other side.
- Titles are 92 px. Card headings are 64 px, their subtitles 40 px and Lineage text 38 to 42 px. All of it is the system font.

Code: `swift/Sources/revival/Visualize.swift`, `swift/Sources/revival/Metrics.swift` and `swift/Sources/revival/Lineage.swift`.

## What leads, and when

| Moment | What leads | Rule |
|---|---|---|
| Opening, to 9 seconds | The song's title | At top leading, with the band and the date. The field is already moving |
| After that | The credit, the legend and the instruments' colors | The same corner, quieter. They stay, so people can check a color at any time |
| Listening to the tape, then the restoration | The sound field | A heading at bottom leading says which one you are hearing. It changes on the same frame as the sound |
| A measurement | One metric card | At top trailing, over the quieter part of the field. Then it leaves |
| Lineage card | What was done to the tape | The whole frame, still, long enough to read |

- **You always know which version you're hearing.** The words, and gray against color, both say so. Color alone doesn't.
- **One card at a time.** Two would make people choose between reading and listening.
- **A card never covers the sound it describes.** If the loud part of the field is under it, move the camera, not the card.
- **Safe area:** Apple asks for 60 pt at the top and bottom and 80 pt at the sides of a 1920 × 1080 TV screen. In this frame that is 120 px and 160 px. All text stays inside. The field runs past it to every edge.
- **A label sits next to what it measures.** The legend uses the field's own gray and colors.
- **Numbers are measurements.** Don't round or restyle them so that they claim more.
- **Everything keeps its place for the whole film,** including across parts, so two films can be cut together.

## Before you finish

1. Render stills of the title, each metric card and the Lineage card.
2. Look at them at 1080p from a TV's distance, not only at 4K on a desk.
3. Try the longest song title, and a passage that is nearly silent.
4. Mute it. You should still know which version is playing.

## If this becomes a player

1. The sound field fills the window. The song's title is at top leading.
2. One control matters: Tape or Restored. It switches without losing your place, and it stays on screen while other controls hide.
3. Play, the scrubber and volume float over the field on Liquid Glass, near the top or center of a Mac window, never at its bottom edge.
4. Measurements open in an inspector on the trailing side. In a narrow window they are a sheet.
5. The Lineage card becomes a page of real text that follows Dynamic Type.

Then replace this section with the real screens and their known gaps.

## Known gaps

- The legend and the credit's second line are 44 px (`swift/Sources/revival/Visualize.swift:94`), and the line under the heading is 42 px. On a TV that is 22 and 21 pt, just under the 23 pt minimum Apple gives for tvOS.
