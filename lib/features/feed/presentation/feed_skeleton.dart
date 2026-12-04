import 'package:material_ui/material_ui.dart';

import '../../../app/feed_card_theme.dart';
import '../../../shared/ui/responsive_card_grid.dart';

/// First-load placeholder for a video channel.
///
/// Static on purpose: a shimmer repaints every placeholder for as long as the
/// first page takes, which is exactly when the main isolate is also parsing the
/// response. The blocks repeat a real card's geometry (16:9 cover, two title
/// lines, one metadata line), so the grid does not jump when data lands.
final class SliverFeedSkeleton extends StatelessWidget {
  const SliverFeedSkeleton({super.key, this.count = 6});

  final int count;

  @override
  Widget build(BuildContext context) => SliverResponsiveCardGrid(
    itemCount: count,
    itemBuilder: (context, index) => const _SkeletonCard(),
  );
}

final class _SkeletonCard extends StatelessWidget {
  const _SkeletonCard();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final cardTheme = FeedCardTheme.resolve(context);
    final strong = scheme.onSurface.withValues(alpha: .06);
    final soft = scheme.onSurface.withValues(alpha: .04);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AspectRatio(
          aspectRatio: 16 / 9,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHighest.withValues(alpha: .65),
              borderRadius: BorderRadius.circular(cardTheme.coverRadius),
            ),
          ),
        ),
        const SizedBox(height: 11),
        _bar(strong, 13, .92),
        const SizedBox(height: 7),
        _bar(soft, 13, .58),
        const SizedBox(height: 10),
        _bar(soft, 10, .38),
      ],
    );
  }

  Widget _bar(Color color, double height, double widthFactor) =>
      FractionallySizedBox(
        alignment: Alignment.centerLeft,
        widthFactor: widthFactor,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(4),
          ),
          child: SizedBox(height: height),
        ),
      );
}
