import 'package:flutter/material.dart';

import '/app_localizations.dart';

/// Reusable UI building blocks for loading, empty and error states.
///
/// These replace the bare `CircularProgressIndicator`/blank screens that
/// previously appeared while Firestore streams were fetching. A skeleton
/// matches the shape of real content so the page doesn't visibly jump when
/// data arrives — it just crystallizes.

// ════════════════════════════════════════════════════════════════════════
//  Shimmer skeleton primitive
// ════════════════════════════════════════════════════════════════════════

/// A lightweight shimmer effect built on a looping AnimationController plus
/// a ShaderMask — zero extra dependencies. Use it to wrap any neutral-grey
/// placeholder shape to make it feel alive during loads.
class Shimmer extends StatefulWidget {
  const Shimmer({
    super.key,
    required this.child,
    this.baseColor,
    this.highlightColor,
    this.duration = const Duration(milliseconds: 1400),
  });

  final Widget child;
  final Color? baseColor;
  final Color? highlightColor;
  final Duration duration;

  @override
  State<Shimmer> createState() => _ShimmerState();
}

class _ShimmerState extends State<Shimmer>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller =
      AnimationController(vsync: this, duration: widget.duration)..repeat();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final base = widget.baseColor ?? const Color(0xFFE6E3D3);
    final highlight = widget.highlightColor ?? const Color(0xFFF5F2DF);
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        return ShaderMask(
          blendMode: BlendMode.srcATop,
          shaderCallback: (rect) {
            final t = _controller.value;
            return LinearGradient(
              begin: Alignment(-1.0 - 2 * (1 - t), 0),
              end: Alignment(1.0 + 2 * t, 0),
              colors: [base, highlight, base],
              stops: const [0.35, 0.5, 0.65],
            ).createShader(rect);
          },
          child: widget.child,
        );
      },
    );
  }
}

/// A grey rounded placeholder block. Combine with [Shimmer] for skeletons.
class SkeletonBox extends StatelessWidget {
  const SkeletonBox({
    super.key,
    this.width,
    this.height = 16,
    this.radius = 8,
  });

  final double? width;
  final double height;
  final double radius;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: const Color(0xFFE6E3D3),
        borderRadius: BorderRadius.circular(radius),
      ),
    );
  }
}

// ════════════════════════════════════════════════════════════════════════
//  Page-level skeletons tuned to existing screens
// ════════════════════════════════════════════════════════════════════════

/// Matches the home page layout: title → risk card → map area.
class HomePageSkeleton extends StatelessWidget {
  const HomePageSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFFFFDEA),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 400),
            child: Shimmer(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.start,
                children: [
                  const SizedBox(height: 30),
                  const SkeletonBox(width: 180, height: 24, radius: 6),
                  const SizedBox(height: 20),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: SkeletonBox(
                      width: double.infinity,
                      height: 120,
                      radius: 16,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: SkeletonBox(
                      width: double.infinity,
                      height: MediaQuery.of(context).size.height * 0.32,
                      radius: 16,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Matches the reports page layout: title + list of observation rows.
class ReportsPageSkeleton extends StatelessWidget {
  const ReportsPageSkeleton({super.key, this.rowCount = 6});

  final int rowCount;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFFFFDEA),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 400),
            child: Shimmer(
              child: Column(
                children: [
                  const SizedBox(height: 20),
                  const SkeletonBox(width: 140, height: 28, radius: 6),
                  const SizedBox(height: 20),
                  Expanded(
                    child: ListView.separated(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      itemCount: rowCount,
                      separatorBuilder: (_, __) => const SizedBox(height: 12),
                      itemBuilder: (_, __) => Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          const SkeletonBox(width: 48, height: 48, radius: 12),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: const [
                                SkeletonBox(width: double.infinity, height: 14),
                                SizedBox(height: 8),
                                SkeletonBox(width: 140, height: 12),
                              ],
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
      ),
    );
  }
}

// ════════════════════════════════════════════════════════════════════════
//  Friendly error + empty states
// ════════════════════════════════════════════════════════════════════════

/// Full-screen friendly error state with a retry button. Used when a
/// StreamBuilder's snapshot has an error.
class FriendlyErrorState extends StatelessWidget {
  const FriendlyErrorState({
    super.key,
    required this.onRetry,
    this.title,
    this.message,
    this.backgroundColor = const Color(0xFFFFFDEA),
  });

  final VoidCallback onRetry;
  final String? title;
  final String? message;
  final Color backgroundColor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      backgroundColor: backgroundColor,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.cloud_off_rounded,
                  size: 64,
                  color: theme.colorScheme.primary.withOpacity(0.7),
                ),
                const SizedBox(height: 16),
                Text(
                  title ?? "Something went wrong",
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontFamily: 'Sora',
                    fontWeight: FontWeight.w700,
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 8),
                Text(
                  message ??
                      "We couldn't load the latest data. Check your connection and try again.",
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontFamily: 'Sora',
                    color: Colors.black54,
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 20),
                ElevatedButton.icon(
                  onPressed: onRetry,
                  icon: const Icon(Icons.refresh_rounded),
                  label: Text(t('retry')),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Friendly empty state for when data loads successfully but returns no rows.
class FriendlyEmptyState extends StatelessWidget {
  const FriendlyEmptyState({
    super.key,
    required this.title,
    this.message,
    this.icon = Icons.inbox_outlined,
    this.action,
  });

  final String title;
  final String? message;
  final IconData icon;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 56,
              color: theme.colorScheme.primary.withOpacity(0.5),
            ),
            const SizedBox(height: 12),
            Text(
              title,
              style: theme.textTheme.titleMedium?.copyWith(
                fontFamily: 'Sora',
                fontWeight: FontWeight.w700,
              ),
              textAlign: TextAlign.center,
            ),
            if (message != null) ...[
              const SizedBox(height: 6),
              Text(
                message!,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontFamily: 'Sora',
                  color: Colors.black54,
                ),
                textAlign: TextAlign.center,
              ),
            ],
            if (action != null) ...[
              const SizedBox(height: 16),
              action!,
            ],
          ],
        ),
      ),
    );
  }
}

/// Returns a human-friendly relative time like "2h ago" for a past DateTime.
/// Pure Dart so it works anywhere — no intl dependency for this small case.
String humanRelativeTime(DateTime then, {DateTime? now}) {
  final current = now ?? DateTime.now();
  final diff = current.difference(then);
  if (diff.inSeconds.abs() < 60) return 'just now';
  if (diff.inMinutes.abs() < 60) return '${diff.inMinutes}m ago';
  if (diff.inHours.abs() < 24) return '${diff.inHours}h ago';
  if (diff.inDays.abs() < 7) return '${diff.inDays}d ago';
  if (diff.inDays.abs() < 30) return '${(diff.inDays / 7).floor()}w ago';
  if (diff.inDays.abs() < 365) return '${(diff.inDays / 30).floor()}mo ago';
  return '${(diff.inDays / 365).floor()}y ago';
}
