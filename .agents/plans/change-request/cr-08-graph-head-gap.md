# CR-08: a small gap where the graph's lanes meet the HEAD ring

Requested by the owner on 2026-12-03, with a screenshot of the commit graph: "can you a small cut in the circle of the top root branch". Status: withdrawn 2026-12-03. This misread the request: the owner meant that the HEAD ring is cut off on its left side. That's BF-07, which also removes this gap.

## Problem

- The checked-out commit (HEAD) is drawn as a dot inside a ring.
- The lane lines run to the node's centre, so a short piece of line shows between the dot and the ring, and the ring looks threaded on the line.

## Change

- The lane lines stop a little before the HEAD ring, leaving a 2 pt gap, so the ring and its dot stand on their own.
- The lines are clipped rather than painted over, so the gap looks the same on a selected or hovered row's tint.
- Other nodes are unchanged.

## Steps

1. [x] `GraphCell`: on a HEAD row, draw the lanes in a context clipped outside a circle 2 pt wider than the ring, then draw the dot and the ring.

→ verify:
- Light and dark snapshots of a HEAD row and a plain row.
- A real run: the top commit's ring has a clear gap above and below.

- Done 2026-12-03:
  - `GraphCell` strokes the lanes through a copy of the canvas context, which a HEAD row clips with an even-odd path: the cell minus a circle of the ring radius plus 2.7 pt.
  - The test `lanesLeaveAGapAroundTheHeadRing` reads rendered pixels instead of snapshots. 8 pt below the HEAD node there's no line, while a plain row has one there, and the line resumes 16 pt below. It fails without the change.
  - Real run (installed build, another-git-ui): the top commit's ring stands apart, with a gap before the line.

## Done when

The HEAD ring reads as a marker around its commit, not a bead on the line.
