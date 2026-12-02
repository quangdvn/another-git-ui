# CR-08: a small gap where the graph's lanes meet the HEAD ring

Requested by the owner on 2026-12-03, with a screenshot of the commit graph: "can you a small cut in the circle of the top root branch". Status: open.

## Problem

- The checked-out commit (HEAD) is drawn as a dot inside a ring.
- The lane lines run to the node's centre, so a short piece of line shows between the dot and the ring, and the ring looks threaded on the line.

## Change

- The lane lines stop a little before the HEAD ring, leaving a 2 pt gap, so the ring and its dot stand on their own.
- The lines are clipped rather than painted over, so the gap looks the same on a selected or hovered row's tint.
- Other nodes are unchanged.

## Steps

1. [ ] `GraphCell`: on a HEAD row, draw the lanes in a context clipped outside a circle 2 pt wider than the ring, then draw the dot and the ring.

→ verify:
- Light and dark snapshots of a HEAD row and a plain row.
- A real run: the top commit's ring has a clear gap above and below.

## Done when

The HEAD ring reads as a marker around its commit, not a bead on the line.
