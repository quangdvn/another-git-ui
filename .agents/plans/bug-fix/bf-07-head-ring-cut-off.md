# BF-07: the HEAD ring is cut off on its left side

Reported by the owner on 2026-12-03, with a screenshot of the commit graph: "the left arrow points to the circle of the top branch, and you can see a small cut on the left side of the circle, seems like a small UI bug". Status: fixed 2026-12-03 (`fix/head-ring-cut-off`).

## Cause

- Lanes are 14 pt wide, so the first lane's centre is 7 pt from the graph's left edge.
- The HEAD ring has a 7 pt radius and a 1.4 pt stroke, so it reaches 7.7 pt from the centre, past the edge.
- The graph's canvas draws only inside its frame, so the ring's outer 0.7 pt on the left is cut off. With a single lane, the right side is cut off too.

## Also

- CR-08 read the owner's first request ("a small cut in the circle") as asking for a gap between the lanes and the ring, and added one (#47).
- It was a misreading, so the gap goes, and CR-08 is marked withdrawn.

## Steps

1. [x] `GraphCell` leaves a 1 pt margin on each side of the lanes, which fits the ring plus its stroke, and widens its frame by that much.
2. [x] The lanes run to the node again, without the CR-08 clip.

→ verify:
- A test that reads rendered pixels: the HEAD ring in lane 0 has clear pixels to its left and right; it fails before the fix.
- A real run: the top commit's ring is a whole circle.

- Done 2026-12-03:
  - `GraphCell.margin` is 1 pt, so lane centres sit at `margin + laneWidth × (column + 0.5)` and the frame is 2 pt wider.
  - The CR-08 clip is gone.
  - SwiftUI's canvas itself draws past its frame. The cut comes from the row clipping the graph at the cell's edge, which the old ring overhung by 0.7 pt. The ring now stays 0.3 pt inside.
- Evidence:
  - `theHeadRingInTheFirstLaneIsWhole` checks that the rendered ring is mirror-symmetric. On the old code it fails 28–30 px left of the centre at 4×, where the ring was cut.
  - A 6× snapshot of the HEAD row: before, the ring overhangs the cell's left edge by 0.7 pt; after, it sits inside it.
  - Real runs of the installed build (Computer Use), 2026-12-03: screenshots of the graph show the HEAD ring on the top row whole, in this repository and in another clone.

## Done when

Every node and ring in the graph is drawn in full.
