# Library fast scroller: build plan

Design: `docs/superpowers/specs/2026-12-12-library-fast-scroller-design.md`. Read `AGENTS.md` first; its merge-surface rules bind. Do not commit.

Budget for upstream-owned files: one `part` line in `lib/services/api_service.dart`, in `lib/screens/library_screen.dart` one `part` line, one new Stack child line, and edits to lines that are already fork lines. Nothing else upstream.

## 1. `lib/services/fork/fast_scroll_model.dart` (pure Dart)

- `ForkJumpBucket { String key; String rail; String bubble; int index; bool major; }`, `index` = first row of the bucket in the listing.
- `forkJumpBucketsFromServer(Map json, {required String locale})`: reads BookOrbit's `{buckets:[{key,label,index,isUnknown}], total, kind: letter|temporal|category, granularity: {unit: day|month|year, step}|null}`. Skips malformed or out-of-range entries and keeps indexes ascending. Keys: `2019`, `2019-10`, `2019-10-07`. Bubble: `2019` (step 1), `1990–1999` (step 10), `Oct 2019`, `7 Oct 2019`; unknown dates: `No date`. Rail: the year for the first bucket of a year (`major`), else the month (`Oct`) or day (`7 Oct`). Letters: rail = bubble = key, all major. Use `intl`'s DateFormat.
- `forkLetterBuckets(Iterable<String> names)`: for lists fully in memory. A-Z after stripping accents (as the server does: other scripts keep their letter, everything else `#`); a bucket starts only where a letter is first seen.
- `forkDateBuckets(Iterable<int?> epochMs, ...)` / `forkYearBuckets(Iterable<int?>)`: the same for offline lists; always months.
- `forkRailLabels(buckets, {total, height, minGap})`: the labels that fit, majors placed first, then the others, each at `index / total * height`, none nearer than `minGap`, sorted by position.
- `forkBucketAt(buckets, index)`: binary search, last bucket with `bucket.index <= index`.
- `ForkSparsePages`: the rows beyond the part of the list loaded in order. `reset(listing, total)`, `total`, `itemAt(index)`, `put(page, items)`, `pagesFor(Set<int> wanted, loadedCount)` (page size 80, skips loaded, loading and fully covered pages), loading and failed marks, `extras(Set ids)` = its items not already in the ordered list. A changed total clears the pages, since every later row has moved.

Tests: `test/fork/fast_scroll_model_test.dart`, written first.

## 2. `lib/services/fork/bookorbit_jump_buckets.dart` (a `part` of `api_service.dart`)

An extension with `Future<Map<String, dynamic>?> forkJumpBuckets(libraryId, {sort, desc, filter, collapseSeries})`: `POST /libraries/:id/books/jump-buckets` with the body `_libraryItems` would send (same `_translateFilter`, `_translateSort`, `collapseSeries`, `q`), no `pagination`, plus `maxBuckets: 64`. Null for sorts BookOrbit cannot honour (duration, file size, sequence, random: `_translateSort` maps some of these to title, so check the app's sort before translating), for narrator, series-id and unsupported filters, and on any error (servers before 2.7 answer 404). Test the body and the nulls in `test/fork/` against a mock client, as the other BookOrbit service tests do.

## 3. `lib/screens/fork/library_fast_scroll.dart` (a `part` of `library_screen.dart`)

State lives in a `ForkFastScroll` object (a ChangeNotifier in `lib/widgets/fork/fast_scroller.dart`) held by Expando on the screen state, and reachable from the Books tab by Expando on its scroll controller, so the tab needs no new parameter.

- `_forkAskBookTotal(lib, api, filter)` (already a fork line in `_loadPage`) also passes `sort` and `desc`. It configures the Books listing, keyed by server, library, sort, direction, filter and collapse, and asks for the buckets once per listing. Stale answers (another listing since, or unmounted) are dropped.
- **Sparse mode** (Books, online, BookOrbit): not for random sort, Downloaded / Subscribed, `_hideEbookOnly`, narrator or series filters, or the Watchlist and Book Dock, where rows do not match the server's. Pages are fetched with `api.getLibraryItems` using the listing's own arguments and `limit: 80`, at most two at once, newest wish first, and register `updatedAt` / `hasCover` as `_loadPage` does. A failed page retries once after 2 s, then on the next scroll.
- **In-order mode** (everything else, Series, Authors): when the handle first shows, load the remaining pages one after another through the screen's own loaders, stopping on failure, on a tab or listing change, and above 3000 rows. Labels come from the lists in memory, once complete.
- `_visibleLibraryItems`' existing fork line returns the ordered items followed by the sparse extras, so selection and cover shapes see them. With no extras it must return the same list instance as today.
- The scroll listener's existing fork line becomes `if (_forkLibraryScroll(n)) return false; // Fork`: ticks as now and shows the handle; true while the handle is dragged, so jumps don't hide and show the bars. After a drag that ends at the top, `resetReveal()`.
- One new child in the `ForkStackOverCard` list: the scroller, a `Positioned` with both top and bottom set.

## 4. `lib/widgets/fork/library_books_tab_fork.dart`

In sparse mode the grid has `total` cells. Below the ordered count: as now. Beyond: `sparse.itemAt(index)` through the same tile code, else `ForkSparsePlaceholder(index)`, a quiet cover-shaped box that registers its index while mounted. `maybeLoadAhead` must ignore rows far past the ordered part (only within the next page of it). The retry cell stays at the first missing row. Watchlist list rows are untouched. If the cell ratio changes while scrolled, keep the same fraction of the list on screen.

## 5. `lib/widgets/fork/fast_scroller.dart` and `deferred_grid_cell.dart`

- `ForkFastScroller`: handle (a 28 by 48 solid tab flush with the right edge, up and down arrows, 48 dp touch target), rail labels, bubble. Thumb fraction = pixels / maxScrollExtent; dragging calls `jumpTo(fraction * max)`, keeping the finger's offset within the handle. Row beside the thumb = `fraction * total`, so bubble and labels agree. Track: 136 dp from the top, `libraryGridBottomPadding` from the bottom, constant, so it never shifts mid-drag. The scroll position drives only a small `AnimatedBuilder`; labels are laid out once per drag.
- Slide 200 ms, no animation in e-ink mode (`PlayerSettings.einkMode`) or with reduced motion. Semantics: a labelled adjustable control, one step = one bucket or a tenth of the list.
- Nothing takes touches while the handle is hidden. Timers, listeners and the Expando holder are disposed.
- `ForkHaptics.frequentTick()` when the bubble's bucket changes.
- While the thumb is moving (a jump in the last 100 ms), `DeferredGridCell` holds new cells and shows the placeholder instead of nothing, and no sparse page is asked for; both resume when it pauses or lets go. Normal scrolling keeps its present behaviour.

Widget tests: `test/fork/fast_scroller_test.dart` (shows on scroll and hides after; hidden on short lists; a drag reaches the end; labels only while dragging; bubble text; touches pass through when hidden; cells held while the thumb moves).

## 6. Notes

`FORK_NOTES.md`: rows for every new file, and updates to the touched rows. No new setting.
