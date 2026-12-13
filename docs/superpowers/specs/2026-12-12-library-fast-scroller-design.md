# Library fast scroller

Approved by the owner on 2026-12-12.

**Why:** a BookOrbit library of about 1800 books takes a lot of flicking. One drag should cross it, as in Google Photos.

## What it does

- Phones, BookOrbit only, on the Library's Books, Series and Authors tabs, when the list is more than three screens long. Off in search, Book requests, the Watchlist and the desktop layout. Audiobookshelf stays exactly as upstream.
- A handle slides in at the right edge when the list scrolls and slides out 1.5 s after it stops. It keeps clear of the header and of the bars at the bottom.
- Dragging it scrolls the whole list. Labels appear down the side, spaced by how many books each covers; where they would overlap, year starts win. A bubble beside the thumb names the exact spot ("October 2019", "M"), with a light tick at each new label.
- Labels follow the sort: letters (title, author), dates (added, updated, started, finished, progress), years (published). Other sorts have the handle alone.
- The Books grid is full length from the first page. Books load where you land; until then, plain cover-shaped placeholders.
- Solid, rounded rectangles (radius 8, side labels 6), no pills. Not frosted: a blur would be drawn again on every frame of a scroll.

## Added later the same day

- Every date label names its month with the year, beside the handle and down the side.
- On the date added sort, a day holding an import (60 or more entries, in a month holding over a fifth of the list) is listed by title, with letters inside it. The same with series collapsed, a series by its name.
- One order for as long as a list is open, whatever fails or changes meanwhile.

## Approaches

1. **Full-length grid with pages loaded where you land** (picked): instant on any size, needs placeholders.
2. Load the whole library first: simple, but a wait on every big list.
3. Scroll only what is loaded: never reaches the end.

## Non-goals

A setting to turn it off, the Narrators and Lists tabs, Audiobookshelf.
