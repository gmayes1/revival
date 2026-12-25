---
version: alpha
name: Revival film
description: "A 4K picture of a restored tape: sound as terrain, with a few measured facts beside it."
---

# Revival design

Revival is a command-line tool, but `revival visualize` draws a 3840 × 2160 film at 60 fps. This file covers that picture.

Layout follows Apple's [Human Interface Guidelines: Layout](https://developer.apple.com/design/human-interface-guidelines/layout), as revised on 9 September 2026. Read this file before changing anything people see. If it and Apple's page disagree, Apple's page wins: fix this file in the same change.

## The frame

- The sound field fills the frame. Titles, the legend, credits and one metric card at a time sit over it.
- The metric card is 1640 × 800 px, 150 px from the top and 140 px from the trailing edge, with 34 px corners on near-black at 78%. It fades in and out over 0.6 s.
- The Lineage card is a full frame. Its text starts 240 px in and keeps the same margin on the other side.
- Titles are 92 px. Card headings are 64 px, their subtitles 40 px and Lineage text 38 to 42 px. All of it is the system font.

Code: `swift/Sources/revival/Visualize.swift`, `swift/Sources/revival/Metrics.swift` and `swift/Sources/revival/Lineage.swift`.

## Layout rules

Apple's page is about apps. These are its rules that carry over to a film watched on a computer or a TV:

- **Hierarchy:** the sound field leads. Show one card at a time, and take it away when it has been read.
- **Safe areas:** on a TV, Apple asks for 60 pt at the top and bottom and 80 pt at the sides of a 1920 × 1080 screen. In this frame that is 120 px and 160 px. Keep text inside it.
- **Grouping:** a label sits next to what it measures. The legend uses the same colors as the field.
- **Consistency:** titles, cards and credits keep their places for the whole film.
- **Full bleed:** the field reaches every edge and is never stretched.
- Numbers are measurements. Don't round or restyle them so that they claim more.

## Before you finish

1. Render stills of the title, each metric card and the Lineage card.
2. Look at them at 1080p from a TV's distance, not only at 4K on a desk.
3. Try the longest song title.

## If this gets a window or a screen

A player or an app for the restored audio would be the likely first case.

Follow the Layout page in full. The rules that shape a first version:

- Start from system structures, such as `NavigationSplitView`, `TabView` or a `Form`.
- Put the most important thing at the top, on the leading edge.
- Choose layouts from size classes and available space, never from the device model or orientation.
- Stay inside the safe areas. Only backgrounds run past them.
- Use text styles so text follows Dynamic Type, and let rows stack as it grows.
- Set controls apart from content with Liquid Glass and scroll edge effects, not solid bars.
- On the Mac, keep controls and critical information away from the bottom of the window.

Then replace this section with the real design: colors, type, spacing, components and known gaps.

## Known gaps

- The metric card is 140 px from the trailing edge (`swift/Sources/revival/Visualize.swift:155`), inside Apple's 160 px TV margin.
