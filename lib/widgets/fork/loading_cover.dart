import 'package:flutter/material.dart';

// The grid tiles reach the fade through this import.
export 'fading_cover.dart';

/// What a grid cover shows for the frame or two its image takes to come off
/// disk: the placeholder's gradient without its title and author. Every tile
/// scrolling in passes through this, and laying out that wrapped text only to
/// drop it a frame later cost each new row of a fling its 120 Hz frame.
class ForkLoadingCover extends StatelessWidget {
  const ForkLoadingCover({super.key});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [cs.primaryContainer, cs.surfaceContainerHighest],
        ),
      ),
    );
  }
}
