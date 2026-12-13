part of '../library_grid_tiles.dart';

// Keep the current tile implementations separate from the retained upstream bodies.
const bool kForkGridTiles = true;

extension _ForkGridBookTileState on _GridBookTileState {
  Widget _forkBuild(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final l = AppLocalizations.of(context)!;
    final itemId = widget.item['id'] as String? ?? '';
    // Only this book's slice of the library: a whole-provider watch rebuilt
    // every tile in the grid on any library change (a progress sync, another
    // book finishing), a frame-long stall on a grid of thirty tiles.
    final lib = context.read<LibraryProvider>();
    // The 400 thumbnail blurs on desktop and web tiles, and on any tile past
    // 400 physical pixels: ask for the big cover there. Phones keep the
    // thumbnail, which is sharp at their tile size and a fraction of the
    // download.
    final bigCover =
        AppPlatform.lacksPhonePlugins || coverGridDecodeWidth(context) > 400;
    final (
      coverUrl,
      progress,
      isFinished,
      isSkimmed,
      isPodcastLibrary,
      isSubscribed,
      unfinishedCount,
    ) = context
        .select<
          LibraryProvider,
          (String?, double, bool, bool, bool, bool, int)
        >((lib) {
          final pd = lib.getProgressData(itemId);
          final podcasts = lib.isPodcastLibrary;
          return (
            lib.getCoverUrl(
              itemId,
              width: bigCover ? 800 : 400,
              coverRatio: widget.coverAspectRatio,
            ),
            lib.getProgress(itemId),
            pd?['isFinished'] == true,
            pd?['skimmed'] == true,
            podcasts,
            podcasts && lib.isPodcastSubscribed(itemId),
            podcasts ? lib.getUnfinishedEpisodeCount(widget.item) : 0,
          );
        });

    final media = widget.item['media'] as Map<String, dynamic>? ?? {};
    final metadata = media['metadata'] as Map<String, dynamic>? ?? {};
    final title = metadata['title'] as String? ?? l.unknown;
    final subtitle = metadata['subtitle'] as String? ?? '';
    final author = metadata['authorName'] as String? ?? '';
    final isExplicit =
        PlayerSettings.showExplicitBadge && metadata['explicit'] == true;
    final isDownloaded = _shownDownloaded = _dl.isDownloaded(itemId); // Fork
    final hasEbook = PlayerSettings.showEbookBadge && hasEbookFile(widget.item);
    final readAlong = hasEbook && hasReadAlongEbook(widget.item);

    final gesturePolicy = MediaCardGesturePolicy(
      isWeb: AppPlatform.lacksPhonePlugins,
    );
    final canEdit =
        itemId.isNotEmpty &&
        !isPodcastLibrary &&
        !lib.isOffline &&
        isDesktopWorkspace(context) &&
        (context.watch<AuthProvider?>()?.canUpdateMetadata ?? false);
    // Desktop hover actions. Once select mode is on the tile draws its own
    // check, so the hover circle is only the way in: clicking it starts
    // select mode with this book picked, like the home rows.
    // A podcast show is keyed apart from its downloaded episodes.
    return ForkOfflineUnplayable(itemId: isPodcastLibrary ? null : itemId, child: HoverCoverActions(
      onMenu: (!widget.selectionMode && itemId.isNotEmpty && !isPodcastLibrary)
          ? () =>
                showQuickActionsSheet(context, itemId, initialItem: widget.item)
          : null,
      editItemId: canEdit && !widget.selectionMode ? itemId : null,
      selectionMode: widget.selectionMode,
      onSelectionToggle: widget.selectionMode ? null : widget.onSelectionToggle,
      child: PressScale(
        // Fork: dips under the finger
        // opaque so taps on the blank space below the title (the tile's tall
        // aspect ratio leaves a gap when the Column children stop short)
        // still trigger the onTap. Without this, taps in that blank strip
        // miss the Column's hit test and nothing happens.
        behavior: HitTestBehavior.opaque,
        onTap: () {
          if (widget.selectionMode && widget.onSelectionToggle != null) {
            widget.onSelectionToggle!();
            return;
          }
          if (itemId.isNotEmpty) {
            if (lib.isPodcastItem(widget.item)) {
              EpisodeListSheet.show(context, widget.item);
            } else {
              CoverFlight.launch(
                context,
                itemId,
              ); // Fork: the cover flies to the sheet
              showBookDetailSheet(context, itemId);
            }
          }
        },
        // Long-press a book cover for the quick-actions sheet (podcasts skipped).
        // Selection mode owns the gesture instead, so a long-press can't fire a
        // sheet over a grid the user is ticking through.
        onLongPress:
            (!widget.selectionMode &&
                gesturePolicy.allowsLongPressShortcuts &&
                itemId.isNotEmpty &&
                !isPodcastLibrary)
            ? () => showQuickActionsSheet(
                context,
                itemId,
                initialItem: widget.item,
              )
            : null,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Cover
            CoverFlightSource(
              // Fork: where the cover flies from
              itemId: itemId,
              borderRadius: 10,
              flying: (_) => coverUrl != null
                  ? _forkBlurCover(
                      coverUrl,
                      lib.mediaHeaders,
                      cs,
                      widget.coverAspectRatio,
                      title,
                      author,
                      flying: true,
                    )
                  : CoverPlaceholder(title: title, author: author),
              child: forkCoverInSlot(
                widget.coverSlot,
                AspectRatio(
                  // Fork
                  aspectRatio: widget.coverAspectRatio,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        // Cover image
                        coverUrl != null
                            ? _forkBlurCover(
                                coverUrl,
                                lib.mediaHeaders,
                                cs,
                                widget.coverAspectRatio,
                                title,
                                author,
                              )
                            : CoverPlaceholder(title: title, author: author),

                        // Progress bar at bottom of cover
                        if (progress > 0 && !isFinished)
                          Positioned(
                            left: 0,
                            right: 0,
                            bottom: 0,
                            child: EasedCoverProgress(
                              // Fork
                              key: ValueKey(itemId),
                              value: progress,
                              color: cs.primary,
                            ),
                          ),

                        // Unplayed-episode count badge (podcasts only)
                        if (unfinishedCount > 0)
                          Positioned(
                            top: 4,
                            right: 4,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: cs.primary,
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Text(
                                '$unfinishedCount',
                                style: TextStyle(
                                  color: cs.onPrimary,
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ),

                        // Subscribed bell (sits below unplayed badge when both show)
                        if (isSubscribed)
                          Positioned(
                            top: unfinishedCount > 0 ? 26 : 4,
                            right: 4,
                            child: Container(
                              padding: const EdgeInsets.all(3),
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.6),
                                shape: BoxShape.circle,
                              ),
                              child: const CachedIcon(
                                Icons.notifications_rounded,
                                size: 11,
                                color: Colors.white,
                              ),
                            ),
                          ),

                        // Explicit badge
                        if (isExplicit)
                          Positioned(
                            top:
                                (unfinishedCount > 0 ? 26 : 4) +
                                (isSubscribed ? 22 : 0),
                            right: 4,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 4,
                                vertical: 1,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.red.withValues(alpha: 0.85),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                l.libraryGridTilesExplicitBadge,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 9,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                          ),

                        if (hasEbook && !widget.selectionMode)
                          Positioned(
                            top: widget.sequenceBadge != null ? 24 : 4,
                            left: 4,
                            child: EbookCoverBadge(readAlong: readAlong),
                          ),

                        // Sequence badge
                        if (widget.sequenceBadge != null)
                          Positioned(
                            top: 4,
                            left: 4,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 5,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.7),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                l.libraryGridTilesSequence(
                                  widget.sequenceBadge!,
                                ),
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 9,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ),

                        if (WatchlistInfo.of(widget.item) != null)
                          WatchlistCoverBadges(item: widget.item),

                        // ── State badges (downloaded / finished) ──
                        if (isFinished || isDownloaded)
                          Positioned(
                            left: 0,
                            right: 0,
                            bottom: 0,
                            child: CoverStateBadges(
                              isDownloaded: isDownloaded,
                              isFinished: isFinished,
                              isSkimmed: isSkimmed,
                            ),
                          ),

                        // ── Batch selection ──
                        if (widget.selectionMode) ...[
                          if (widget.selected)
                            Positioned.fill(
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  border: Border.all(
                                    color: cs.primary,
                                    width: 3,
                                  ),
                                  borderRadius: BorderRadius.circular(10),
                                  color: cs.primary.withValues(alpha: Tints.soft),
                                ),
                              ),
                            ),
                          Positioned(
                            top: 4,
                            left: 4,
                            child: Container(
                              width: 26,
                              height: 26,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: widget.selected
                                    ? cs.primary
                                    : Colors.black.withValues(alpha: 0.55),
                                border: Border.all(
                                  color: widget.selected
                                      ? cs.primary
                                      : Colors.white70,
                                ),
                              ),
                              child: Icon(
                                widget.selected
                                    ? Icons.check_rounded
                                    : Icons.circle_outlined,
                                size: 17,
                                color: widget.selected
                                    ? cs.onPrimary
                                    : Colors.white70,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 5),
            // Title
            CachedLineText(
              title,
              style: tt.labelSmall?.copyWith(
                fontWeight: FontWeight.w600,
                color: cs.onSurface,
                fontSize: 11 * coverGridTextScale(context),
              ),
            ),
            // Subtitle. A book without one hands the line to the author instead
            // of leaving a gap under the title.
            if (widget.showSubtitle && subtitle.isNotEmpty)
              CachedLineText(
                subtitle,
                style: tt.labelSmall?.copyWith(
                  color: cs.onSurfaceVariant.withValues(alpha: 0.75),
                  fontSize: 10 * coverGridTextScale(context),
                ),
              ),
            // Author
            if (author.isNotEmpty && widget.showAuthor)
              CachedLineText(
                author,
                style: tt.labelSmall?.copyWith(
                  color: cs.onSurfaceVariant,
                  fontSize: 10 * coverGridTextScale(context),
                ),
              ),
          ],
        ),
      ),
    ));
  }

  Widget _forkBlurCover(
    String coverUrl,
    Map<String, String> headers,
    ColorScheme cs,
    double aspectRatio,
    String title,
    String author, {
    bool flying =
        false, // Fork: the cover flight's copy keeps the tile's decode
  }) {
    final placeholder = CoverPlaceholder(title: title, author: author);
    final isSquare = (aspectRatio - 1.0).abs() < 0.01;
    // Decode at the width the grid actually gave the tile. The desktop grid
    // sizes tiles by a zoomable extent, not the phone column count, so the
    // phone estimate came out small and the cover was stretched to fit.
    return LayoutBuilder(
      builder: (context, constraints) {
        final tileWidth = constraints.maxWidth;
        var decodeWidth = tileWidth.isFinite && tileWidth > 0
            ? (tileWidth * MediaQuery.devicePixelRatioOf(context)).round()
            : coverGridDecodeWidth(context);
        decodeWidth = forkFlightDecodeWidth(
          this,
          decodeWidth,
          flying: flying,
        ); // Fork
        if (!isSquare) {
          return ForkFadingCover(
            image: _forkCoverProvider(coverUrl, headers, decodeWidth),
            url: forkFadeCovers ? coverUrl : null,
            fit: BoxFit.cover,
            placeholder: const ForkLoadingCover(),
            error: placeholder,
            fade: forkFadeCovers && !flying,
          );
        }
        // The letterbox fill behind non-square art. A real gaussian here means one
        // offscreen blur layer per tile, which piles up GPU memory on dense grids
        // and gets the app OOM-killed mid-scroll - a tiny decode stretched to size
        // looks the same under the scrim at tile sizes and costs nothing.
        return Stack(
          fit: StackFit.expand,
          children: [
            ForkFadingCover(
              image: _forkCoverProvider(coverUrl, headers, 32),
              fit: BoxFit.cover,
              tint: Colors.black.withValues(alpha: 0.15),
              placeholder: const ForkLoadingCover(),
              error: const SizedBox.shrink(),
              fade: forkFadeCovers && !flying,
            ),
            ForkFadingCover(
              image: _forkCoverProvider(coverUrl, headers, decodeWidth),
              url: forkFadeCovers ? coverUrl : null,
              fit: BoxFit.contain,
              error: placeholder,
              fade: forkFadeCovers && !flying,
            ),
          ],
        );
      },
    );
  }
}

/// A cover at [width] pixels, from the phone or through the cover cache.
ImageProvider _forkCoverProvider(
  String url,
  Map<String, String> headers,
  int width,
) => ResizeImage.resizeIfNeeded(
  width,
  null,
  url.startsWith('/')
      ? FileImage(File(url))
      : CachedNetworkImageProvider(
              url,
              headers: headers,
              cacheKey: CoverCache.keyFor(url),
              imageRenderMethodForWeb: ImageRenderMethodForWeb.HttpGet,
            )
            as ImageProvider,
);

extension _ForkStackedCovers on _StackedCovers {
  Widget _forkBuild(BuildContext context) {
    // Cap at 3 stacked covers (front + two back). 4 was visually busy and the
    // extra image decodes + per-shadow blur repaints made the Series grid
    // visibly janky during scroll.
    final count = coverUrls.length.clamp(1, 3);

    const inset = 5.0;
    final totalOffset = count > 1 ? inset * (count - 1) : 0.0;

    return AspectRatio(
      aspectRatio: coverAspectRatio,
      child: RepaintBoundary(
        child: Stack(
          children: [
            // Back covers (furthest back first so front paints on top). Drop
            // the per-back-cover BoxShadow blur — front cover's shadow is
            // enough visual depth and blurred shadows are expensive.
            for (int i = count - 1; i > 0; i--)
              Positioned(
                top: (totalOffset - i * inset),
                right: (totalOffset - i * inset),
                left: i * inset,
                bottom: i * inset,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: _coverImage(context, coverUrls[i]),
                ),
              ),
            // Front cover (bottom-left)
            Positioned(
              top: totalOffset,
              right: totalOffset,
              left: 0,
              bottom: 0,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                  boxShadow: count > 1
                      ? [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.2),
                            blurRadius: 3,
                            offset: const Offset(-1, 1),
                          ),
                        ]
                      : [],
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      _coverImage(
                        context,
                        coverUrls.isNotEmpty ? coverUrls[0] : null,
                      ),
                      // Series progress bar
                      if (seriesProgress > 0 && booksFinished < numBooks)
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: 0,
                          child: EasedCoverProgress(
                            // Fork
                            key: ValueKey(progressId),
                            value: seriesProgress,
                            color: cs.primary,
                          ),
                        ),
                      // Finished banner
                      if (booksFinished > 0 && booksFinished >= numBooks)
                        const Positioned(
                          left: 0,
                          right: 0,
                          bottom: 0,
                          child: CoverStateBadges(
                            isDownloaded: false,
                            isFinished: true,
                          ),
                        ),
                      // Book count badge
                      Positioned(
                        top: 6,
                        right: 6,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: cs.surfaceContainerHighest,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              CachedIcon(
                                Icons.auto_stories_rounded,
                                size: 11,
                                color: cs.onSurfaceVariant,
                              ),
                              const SizedBox(width: 3),
                              Text(
                                booksFinished > 0 && booksFinished < numBooks
                                    ? '$booksFinished/$numBooks'
                                    : '$numBooks',
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                  color: cs.onSurface,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _forkCoverImage(BuildContext context, String? url) {
    if (url == null) return _placeholder();
    final decodeWidth = coverGridDecodeWidth(context);
    // A collapsed series sits among the Books grid's fading covers.
    if (forkFadeCovers &&
        context.findAncestorWidgetOfExactType<GridSeriesTile>() != null) {
      return ForkFadingCover(
        image: _forkCoverProvider(url, mediaHeaders, decodeWidth),
        url: url,
        fit: BoxFit.cover,
        placeholder: ColoredBox(color: cs.surfaceContainerHighest),
        error: _placeholder(),
      );
    }
    // Series stacked covers are always cropped to fit - no blur padding needed
    if (url.startsWith('/')) {
      return Image.file(
        File(url),
        fit: BoxFit.cover,
        cacheWidth: decodeWidth,
        errorBuilder: (_, __, ___) => _placeholder(),
      );
    }
    return CachedNetworkImage(
      imageRenderMethodForWeb: ImageRenderMethodForWeb.HttpGet,
      imageUrl: url,
      cacheKey: CoverCache.keyFor(url),
      fit: BoxFit.cover,
      httpHeaders: mediaHeaders,
      memCacheWidth: decodeWidth,
      // No fade: a fading cover redraws its tile through an extra layer
      // every frame for over a second, on every cover a fling brings in.
      fadeInDuration: Duration.zero,
      fadeOutDuration: Duration.zero,
      placeholder: (_, __) => ColoredBox(color: cs.surfaceContainerHighest),
      errorWidget: (_, __, ___) => _placeholder(),
    );
  }
}

extension _ForkGridSeriesTile on GridSeriesTile {
  Widget _forkBuild(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final l = AppLocalizations.of(context)!;
    final lib = context.read<LibraryProvider>();
    final auth = context.read<AuthProvider>();

    final collapsedSeries =
        item['collapsedSeries'] as Map<String, dynamic>? ?? {};
    final seriesName =
        collapsedSeries['name'] as String? ?? l.libraryGridTilesUnknownSeries;
    final seriesId = collapsedSeries['id'] as String? ?? '';
    final media = item['media'] as Map<String, dynamic>? ?? {};
    final metadata = media['metadata'] as Map<String, dynamic>? ?? {};
    final author = metadata['authorName'] as String? ?? '';

    // Gather up to 4 cover URLs from libraryItemIds
    final itemIds =
        (collapsedSeries['libraryItemIds'] as List<dynamic>?)
            ?.map((e) => e as String)
            .toList() ??
        [item['id'] as String? ?? ''];
    final rawNumBooks = collapsedSeries['numBooks'] as int? ?? 0;
    final numBooks = rawNumBooks > 0 ? rawNumBooks : itemIds.length;
    final (coverUrls, finished, seriesProgress) = forkStackSlice(
      context,
      itemIds,
    ); // Fork

    return PressScale(
      // Fork: dips under the finger
      behavior: HitTestBehavior.opaque,
      onTap: () {
        if (seriesId.isNotEmpty) {
          showSeriesBooksSheet(
            context,
            seriesName: seriesName,
            seriesId: seriesId,
            books: const [],
            // Some servers list only the cover books here; a short list would
            // make the sheet stop at those instead of fetching the series.
            itemIds: forkSeriesTileItemIds(
              itemIds,
              numBooks,
              auth.apiService?.forkSeriesNeedsServerOrder == true,
            ),
            serverUrl: auth.serverUrl,
            token: auth.token,
          );
        }
      },
      onLongPress: seriesId.isNotEmpty
          ? () => showSeriesScanMenu(context, seriesId, seriesName)
          : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _StackedCovers(
            coverUrls: coverUrls,
            numBooks: numBooks,
            mediaHeaders: lib.mediaHeaders,
            cs: cs,
            seriesProgress: seriesProgress,
            booksFinished: finished,
            coverAspectRatio: coverAspectRatio,
            progressId: seriesId,
          ),
          const SizedBox(height: 5),
          CachedLineText(
            seriesName,
            style: tt.labelSmall?.copyWith(
              fontWeight: FontWeight.w600,
              color: cs.onSurface,
              fontSize: 11 * coverGridTextScale(context),
            ),
          ),
          if (author.isNotEmpty)
            CachedLineText(
              author,
              style: tt.labelSmall?.copyWith(
                color: cs.onSurfaceVariant,
                fontSize: 10 * coverGridTextScale(context),
              ),
            ),
        ],
      ),
    );
  }
}

extension _ForkGridSeriesTileDirect on GridSeriesTileDirect {
  Widget _forkBuild(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final l = AppLocalizations.of(context)!;
    final lib = context
        .read<LibraryProvider>(); // Fork: only this series' slice, below
    final auth = context.read<AuthProvider>();

    final seriesName =
        series['name'] as String? ?? l.libraryGridTilesUnknownSeries;
    final seriesId = series['id'] as String? ?? '';
    final books = series['books'] as List<dynamic>? ?? [];
    // Some servers send the series list without the books, carrying only
    // libraryItemIds + numBooks (the collapsed-series shape). Covers, count and
    // progress only need the ids, so fall back to those.
    final itemIds = books.isNotEmpty
        ? books
              .map((b) => (b as Map<String, dynamic>)['id'] as String? ?? '')
              .where((id) => id.isNotEmpty)
              .toList()
        : ((series['libraryItemIds'] as List<dynamic>?)
                  ?.map((e) => e.toString())
                  .toList() ??
              const <String>[]);
    final rawNumBooks = series['numBooks'] as int? ?? 0;
    final numBooks = books.isNotEmpty
        ? books.length
        : (rawNumBooks > 0 ? rawNumBooks : itemIds.length);

    // Get author from first book
    String author = '';
    if (books.isNotEmpty) {
      final firstBook = books.first as Map<String, dynamic>? ?? {};
      final media = firstBook['media'] as Map<String, dynamic>? ?? {};
      final metadata = media['metadata'] as Map<String, dynamic>? ?? {};
      author = metadata['authorName'] as String? ?? '';
    }

    final (coverUrls, finished, seriesProgress) = forkStackSlice(
      context,
      itemIds,
    ); // Fork

    return PressScale(
      // Fork: dips under the finger
      behavior: HitTestBehavior.opaque,
      onTap: () {
        // When seriesId is missing (e.g. collapsed-series tiles inferred from
        // book metadata in the author sheet), open the sheet with the books
        // we already have rather than dropping the tap silently.
        showSeriesBooksSheet(
          context,
          seriesName: seriesName,
          seriesId: seriesId.isEmpty ? null : seriesId,
          books: seriesId.isEmpty ? books : const [],
          itemIds: forkSeriesTileItemIds(
            itemIds,
            numBooks,
            auth.apiService?.forkSeriesNeedsServerOrder == true,
          ),
          serverUrl: auth.serverUrl,
          token: auth.token,
          parentSeriesId: parentSeriesId,
        );
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          watchlistSeriesCovers(
            seriesId,
            books,
            _StackedCovers(
              coverUrls: coverUrls,
              numBooks: numBooks,
              mediaHeaders: lib.mediaHeaders,
              cs: cs,
              seriesProgress: seriesProgress,
              booksFinished: finished,
              coverAspectRatio: coverAspectRatio,
              progressId: seriesId,
            ),
          ),
          const SizedBox(height: 5),
          CachedLineText(
            seriesName,
            style: tt.labelSmall?.copyWith(
              fontWeight: FontWeight.w600,
              color: cs.onSurface,
              fontSize: 11 * coverGridTextScale(context),
            ),
          ),
          if (author.isNotEmpty)
            CachedLineText(
              author,
              style: tt.labelSmall?.copyWith(
                color: cs.onSurfaceVariant,
                fontSize: 10 * coverGridTextScale(context),
              ),
            ),
        ],
      ),
    );
  }
}

extension _ForkGridListTile on GridListTile {
  Widget _forkBuild(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final l = AppLocalizations.of(context)!;
    final lib = context.read<LibraryProvider>();
    final (coverUrls, finished, progress) = forkStackSlice(
      context,
      bookIds,
    ); // Fork: only these books' slice

    return PressScale(
      // Fork: dips under the finger
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Stack(
            children: [
              _StackedCovers(
                coverUrls: coverUrls.isEmpty ? const [null] : coverUrls,
                numBooks: count,
                mediaHeaders: lib.mediaHeaders,
                cs: cs,
                seriesProgress: progress,
                booksFinished: finished,
                coverAspectRatio: coverAspectRatio,
                progressId: name,
              ),
              if (isSmartScope)
                Positioned(
                  top: 6,
                  left: 6,
                  child: Container(
                    padding: const EdgeInsets.all(4),
                    decoration: BoxDecoration(
                      color: cs.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Icon(
                      Icons.filter_alt_rounded,
                      size: 14 * coverGridTextScale(context),
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 5),
          Row(
            children: [
              Icon(
                isPlaylist
                    ? Icons.playlist_play_rounded
                    : isSmartScope
                    ? Icons.filter_alt_rounded
                    : Icons.collections_bookmark_rounded,
                size: 12 * coverGridTextScale(context),
                color: cs.onSurfaceVariant,
              ),
              const SizedBox(width: 3),
              Expanded(
                child: Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: tt.labelSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: cs.onSurface,
                    fontSize: 11 * coverGridTextScale(context),
                  ),
                ),
              ),
            ],
          ),
          Text(
            isPlaylist
                ? l.playlistDetailItemCount(count)
                : isSmartScope
                ? l.smartScopeBookCount(count)
                : l.collectionDetailBookCount(count),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: tt.labelSmall?.copyWith(
              color: cs.onSurfaceVariant,
              fontSize: 10 * coverGridTextScale(context),
            ),
          ),
        ],
      ),
    );
  }
}

extension _ForkGridAuthorTile on GridAuthorTile {
  Widget _forkBuild(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final l = AppLocalizations.of(context)!;
    final auth = context.read<AuthProvider>();
    final lib = context.read<LibraryProvider>();

    final name = author['name'] as String? ?? l.unknown;
    final authorId = author['id'] as String? ?? '';
    final numBooks = author['numBooks'] as int? ?? 0;

    String? imageUrl;
    // Only authors with a photo get a request: the server answers 404 for
    // the rest, and a burst of those reads as probing to fail2ban and
    // CrowdSec in front of it (GH #418).
    final hasPhoto = (author['imagePath'] as String?)?.isNotEmpty == true;
    if (authorId.isNotEmpty && hasPhoto && auth.apiService != null) {
      final ts = (author['updatedAt'] as num?)?.toInt();
      imageUrl = auth.apiService!.getAuthorImageUrl(authorId, updatedAt: ts);
    }

    final headers = lib.mediaHeaders;

    return Semantics(
      selected: selectionMode ? isSelected : null,
      child: PressScale(
        // Fork: dips under the finger
        behavior: HitTestBehavior.opaque,
        onTap: () {
          if (selectionMode) {
            onSelectionToggle?.call();
            return;
          }
          if (authorId.isNotEmpty) {
            showAuthorDetailSheet(
              context,
              authorId: authorId,
              authorName: name,
            );
          }
        },
        onLongPress: onSelectionToggle,
        child: Column(
          children: [
            // Circular avatar
            AspectRatio(
              aspectRatio: 1,
              child: Stack(
                fit: StackFit.expand,
                clipBehavior: Clip.none,
                children: [
                  Container(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: cs.surfaceContainerHighest,
                      border: selectionMode && isSelected
                          ? Border.all(color: cs.primary, width: 3)
                          : null,
                    ),
                    padding: selectionMode && isSelected
                        ? const EdgeInsets.all(3)
                        : EdgeInsets.zero,
                    clipBehavior: Clip.antiAlias,
                    child: imageUrl != null
                        ? ClipOval(
                            child: CachedNetworkImage(
                              imageRenderMethodForWeb:
                                  ImageRenderMethodForWeb.HttpGet,
                              imageUrl: imageUrl,
                              cacheKey: CoverCache.keyFor(imageUrl),
                              fit: BoxFit.cover,
                              httpHeaders: headers,
                              memCacheWidth: coverGridDecodeWidth(context),
                              fadeInDuration: Duration.zero,
                              fadeOutDuration: Duration.zero,
                              placeholder: (_, __) => _placeholder(cs),
                              errorWidget: (_, __, ___) => _placeholder(cs),
                            ),
                          )
                        : ClipOval(child: _placeholder(cs)),
                  ),
                  if (selectionMode)
                    Positioned(
                      top: 0,
                      left: 0,
                      child: Container(
                        width: 28,
                        height: 28,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: isSelected
                              ? cs.primary
                              : cs.surfaceContainerHighest,
                          border: Border.all(
                            color: isSelected ? cs.primary : cs.outlineVariant,
                          ),
                        ),
                        child: Icon(
                          isSelected
                              ? Icons.check_rounded
                              : Icons.circle_outlined,
                          size: 18,
                          color: isSelected
                              ? cs.onPrimary
                              : cs.onSurfaceVariant,
                        ),
                      ),
                    ),
                  if (numBooks > 0)
                    Positioned(
                      top: 0,
                      right: 0,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: cs.surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            CachedIcon(
                              Icons.auto_stories_rounded,
                              size: 11,
                              color: cs.onSurfaceVariant,
                            ),
                            const SizedBox(width: 3),
                            Text(
                              watchlistAuthorBadge(author) ?? '$numBooks',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                color: cs.onSurface,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  if (author['watchlist'] is Map)
                    WatchlistAuthorOverlay(author: author),
                  if (isMatching)
                    Positioned.fill(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: Colors.black.withValues(alpha: 0.55),
                        ),
                        child: const Center(
                          child: SizedBox(
                            width: 22,
                            height: 22,
                            child: AdaptiveSpinner(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 5),
            Text(
              name,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: tt.labelSmall?.copyWith(
                fontWeight: FontWeight.w600,
                color: cs.onSurface,
                fontSize: 11 * coverGridTextScale(context),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
