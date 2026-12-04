import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:timeago/timeago.dart' as timeago;

import '/app_localizations.dart';
import '/app_state.dart';
import '/services/connectivity_service.dart';
import '/services/sighting_queue_service.dart';

const Color _kShellBackground = Color(0xFFFFFDEA);

/// Opens the Outbox sheet listing every sighting waiting to be delivered.
Future<void> showOutboxSheet(BuildContext context) {
  // Make sure the list reflects what's on disk before we show it.
  // ignore: unawaited_futures
  SightingQueueService().refreshItems();
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: _kShellBackground,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (_) => const _OutboxSheet(),
  );
}

/// A Settings-style row that opens the Outbox and shows a live pending count
/// badge. Matches the existing Settings row layout (title + trailing).
class OutboxSettingsTile extends StatelessWidget {
  const OutboxSettingsTile({super.key});

  @override
  Widget build(BuildContext context) {
    context.select<FFAppState, String>((s) => s.languageCode);
    // Ensure the count reflects disk state the first time Settings renders.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      SightingQueueService().refreshItems();
    });
    return Padding(
      padding: const EdgeInsets.fromLTRB(0, 0, 0, 1),
      child: Container(
        width: double.infinity,
        child: Padding(
          padding: const EdgeInsets.all(16.0),
          child: InkWell(
            splashColor: Colors.transparent,
            focusColor: Colors.transparent,
            hoverColor: Colors.transparent,
            highlightColor: Colors.transparent,
            onTap: () => showOutboxSheet(context),
            child: Row(
              mainAxisSize: MainAxisSize.max,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  t('outbox_title'),
                  style: const TextStyle(
                    fontFamily: 'Sora',
                    color: Colors.black,
                    fontSize: 16.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ValueListenableBuilder<int>(
                      valueListenable: SightingQueueService().pendingCount,
                      builder: (context, count, _) {
                        return AnimatedSwitcher(
                          duration: const Duration(milliseconds: 250),
                          transitionBuilder: (c, a) =>
                              ScaleTransition(scale: a, child: c),
                          child: count == 0
                              ? const SizedBox.shrink()
                              : Container(
                                  key: ValueKey<int>(count),
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 8, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: Colors.blueGrey.shade700,
                                    borderRadius: BorderRadius.circular(20),
                                  ),
                                  child: Text(
                                    '$count',
                                    style: const TextStyle(
                                      fontFamily: 'Sora',
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                        );
                      },
                    ),
                    const SizedBox(width: 8),
                    const Icon(Icons.chevron_right_rounded,
                        color: Colors.black45, size: 24),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _OutboxSheet extends StatelessWidget {
  const _OutboxSheet();

  @override
  Widget build(BuildContext context) {
    // Rebuild on language change so labels update live.
    context.select<FFAppState, String>((s) => s.languageCode);

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
        child: ValueListenableBuilder<List<PendingSighting>>(
          valueListenable: SightingQueueService().items,
          builder: (context, items, _) {
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: Colors.black26,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    const Icon(Icons.outbox_rounded,
                        color: Colors.black87, size: 22),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        t('outbox_title'),
                        style: const TextStyle(
                          fontFamily: 'Sora',
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                          color: Colors.black87,
                        ),
                      ),
                    ),
                    _ConnectivityChip(),
                  ],
                ),
                const SizedBox(height: 12),
                if (items.isEmpty)
                  _EmptyState()
                else
                  Flexible(
                    child: ListView.separated(
                      shrinkWrap: true,
                      itemCount: items.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 10),
                      itemBuilder: (_, i) => _OutboxTile(sighting: items[i]),
                    ),
                  ),
                if (items.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  ValueListenableBuilder<bool>(
                    valueListenable: ConnectivityService().isOnline,
                    builder: (context, online, _) {
                      return SizedBox(
                        width: double.infinity,
                        child: ElevatedButton.icon(
                          onPressed: online
                              ? () async {
                                  await SightingQueueService().flush();
                                }
                              : null,
                          icon: const Icon(Icons.sync_rounded, size: 18),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.black87,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 14),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                          label: Text(
                            online ? t('sync_all') : t('waiting_for_signal'),
                            style: const TextStyle(
                                fontFamily: 'Sora', fontWeight: FontWeight.w600),
                          ),
                        ),
                      );
                    },
                  ),
                ],
              ],
            );
          },
        ),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 36),
      child: Column(
        children: [
          Icon(Icons.check_circle_outline_rounded,
              size: 48, color: Colors.green.shade600),
          const SizedBox(height: 12),
          Text(
            t('outbox_empty'),
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontFamily: 'Sora',
              fontSize: 14,
              color: Colors.black54,
            ),
          ),
        ],
      ),
    );
  }
}

class _ConnectivityChip extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: ConnectivityService().isOnline,
      builder: (context, online, _) {
        final color = online ? Colors.green : Colors.grey;
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: color.withOpacity(0.12),
            borderRadius: BorderRadius.circular(20),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 8,
                height: 8,
                decoration:
                    BoxDecoration(color: color, shape: BoxShape.circle),
              ),
              const SizedBox(width: 6),
              Text(
                online ? t('online') : t('offline'),
                style: TextStyle(
                  fontFamily: 'Sora',
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: color.shade700,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _OutboxTile extends StatelessWidget {
  const _OutboxTile({required this.sighting});
  final PendingSighting sighting;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.black12),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          _Thumbnail(sighting: sighting),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  sighting.lifeStage == 'N/A'
                      ? t('locust_sighting')
                      : tStageOrRaw(sighting.lifeStage),
                  style: const TextStyle(
                    fontFamily: 'Sora',
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: Colors.black87,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  timeago.format(sighting.createdAt),
                  style: const TextStyle(
                    fontFamily: 'Sora',
                    fontSize: 12,
                    color: Colors.black45,
                  ),
                ),
                const SizedBox(height: 6),
                _StatusRow(sighting: sighting),
              ],
            ),
          ),
          _TileActions(sighting: sighting),
        ],
      ),
    );
  }

  /// Best-effort: show the localized life stage if it matches a known option,
  /// otherwise the raw string.
  String tStageOrRaw(String stage) => stage;
}

class _Thumbnail extends StatelessWidget {
  const _Thumbnail({required this.sighting});
  final PendingSighting sighting;

  @override
  Widget build(BuildContext context) {
    Widget placeholder = Container(
      width: 48,
      height: 48,
      decoration: BoxDecoration(
        color: Colors.black.withOpacity(0.05),
        borderRadius: BorderRadius.circular(8),
      ),
      child: const Icon(Icons.bug_report_outlined,
          color: Colors.black38, size: 24),
    );

    if (!sighting.hasPhoto) return placeholder;
    final file = File(sighting.photoFilePath!);
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: Image.file(
        file,
        width: 48,
        height: 48,
        fit: BoxFit.cover,
        errorBuilder: (_, __, ___) => placeholder,
      ),
    );
  }
}

class _StatusRow extends StatelessWidget {
  const _StatusRow({required this.sighting});
  final PendingSighting sighting;

  @override
  Widget build(BuildContext context) {
    late final Color color;
    late final String label;
    late final Widget leading;

    switch (sighting.status) {
      case PendingStatus.uploading:
        color = Colors.blue;
        label = t('status_uploading');
        leading = const SizedBox(
          width: 12,
          height: 12,
          child: CircularProgressIndicator(strokeWidth: 2),
        );
        break;
      case PendingStatus.failed:
        color = Colors.orange.shade800;
        label = t('status_failed');
        leading = Icon(Icons.error_outline_rounded, size: 14, color: color);
        break;
      case PendingStatus.pending:
        color = Colors.blueGrey;
        label = t('status_will_send');
        leading = Icon(Icons.schedule_rounded, size: 14, color: color);
        break;
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        leading,
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            label,
            style: TextStyle(
              fontFamily: 'Sora',
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: color,
            ),
          ),
        ),
      ],
    );
  }
}

class _TileActions extends StatelessWidget {
  const _TileActions({required this.sighting});
  final PendingSighting sighting;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        ValueListenableBuilder<bool>(
          valueListenable: ConnectivityService().isOnline,
          builder: (context, online, _) {
            final canRetry =
                online && sighting.status != PendingStatus.uploading;
            return IconButton(
              tooltip: t('retry'),
              visualDensity: VisualDensity.compact,
              onPressed: canRetry
                  ? () => SightingQueueService().retry(sighting.id)
                  : null,
              icon: Icon(Icons.refresh_rounded,
                  size: 20, color: canRetry ? Colors.black54 : Colors.black26),
            );
          },
        ),
        IconButton(
          tooltip: t('discard'),
          visualDensity: VisualDensity.compact,
          onPressed: () => _confirmDiscard(context),
          icon: const Icon(Icons.delete_outline_rounded,
              size: 20, color: Colors.black54),
        ),
      ],
    );
  }

  Future<void> _confirmDiscard(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _kShellBackground,
        title: Text(t('discard_report_title'),
            style: const TextStyle(fontFamily: 'Sora')),
        content: Text(t('discard_report_body'),
            style: const TextStyle(fontFamily: 'Sora')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(t('cancel'),
                style: const TextStyle(fontFamily: 'Sora')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(t('discard'),
                style: const TextStyle(
                    fontFamily: 'Sora', color: Colors.red)),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await SightingQueueService().discard(sighting.id);
    }
  }
}
