import 'package:material_ui/material_ui.dart';
import 'package:morph_ui/morph_ui.dart'
    show
        MorphAppBarButton,
        MorphAppBarChromeItem,
        MorphAppBarVariant,
        MorphPillSize,
        MorphPillTone,
        MorphStatusPill,
        MorphThemeData,
        isMorphCupertino;

import '../ledger_engine.dart';

class SyncStatusPill extends StatelessWidget
    implements MorphAppBarChromeItem {
  const SyncStatusPill({
    super.key,
    required this.engine,
    required this.onTap,
  });

  final FlutterLedgerEngine engine;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final conflictsCount = engine.pendingConflicts.length;
    final pendingCount = engine.pendingSyncCount;

    late final MorphPillTone tone;
    late final IconData? icon;
    late final String label;
    var loading = false;

    if (engine.isOfflineMode) {
      tone = MorphPillTone.neutral;
      icon = Icons.cloud_off_rounded;
      label = '仅存本地';
    } else if (engine.serverResetDetected) {
      tone = MorphPillTone.error;
      icon = Icons.warning_amber_rounded;
      label = '云端重置';
    } else if (conflictsCount > 0) {
      tone = MorphPillTone.error;
      icon = Icons.sync_problem_rounded;
      label = '$conflictsCount 差异';
    } else if (engine.isSyncing) {
      tone = MorphPillTone.info;
      icon = null;
      label = '同步中';
      loading = true;
    } else if (engine.lastSyncError != null) {
      tone = MorphPillTone.error;
      icon = Icons.cloud_off_rounded;
      label = '未连云端';
    } else if (engine.lastSyncAt == null) {
      tone = MorphPillTone.warning;
      icon = Icons.cloud_queue_rounded;
      label = pendingCount > 0 ? '待传 $pendingCount' : '未同步';
    } else if (pendingCount > 0) {
      tone = MorphPillTone.warning;
      icon = Icons.cloud_upload_outlined;
      label = '待传 $pendingCount';
    } else {
      tone = MorphPillTone.success;
      icon = Icons.cloud_done_outlined;
      label = '已同步';
    }

    final morphTheme = MorphThemeData.of(context);
    final isFloatingCupertino = isMorphCupertino(context) &&
        morphTheme.appBarVariant == MorphAppBarVariant.floating;

    if (isFloatingCupertino) {
      final theme = Theme.of(context);
      final cs = theme.colorScheme;
      final isDark = theme.brightness == Brightness.dark;
      final Color iconColor;
      switch (tone) {
        case MorphPillTone.neutral:
          iconColor = cs.onSurfaceVariant;
        case MorphPillTone.error:
          iconColor = cs.error;
        case MorphPillTone.primary:
        case MorphPillTone.info:
          iconColor = cs.primary;
        case MorphPillTone.warning:
          iconColor =
              isDark ? const Color(0xFFFFB74D) : const Color(0xFFC26D00);
        case MorphPillTone.success:
          iconColor =
              isDark ? const Color(0xFF34D399) : const Color(0xFF15803D);
      }
      final showDot = tone == MorphPillTone.error ||
          (tone == MorphPillTone.warning && pendingCount > 0);
      final Widget glyph = loading
          ? SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: iconColor,
              ),
            )
          : Stack(
              clipBehavior: Clip.none,
              children: <Widget>[
                Icon(icon, size: 21, color: iconColor),
                if (showDot)
                  Positioned(
                    top: -1,
                    right: -2,
                    child: Container(
                      width: 7,
                      height: 7,
                      decoration: BoxDecoration(
                        color: iconColor,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color:
                              isDark ? const Color(0xFF1C1C1E) : Colors.white,
                          width: 1.2,
                        ),
                      ),
                    ),
                  ),
              ],
            );
      return MorphAppBarButton(
        onPressed: onTap,
        tooltip: '前往云端同步设置（$label）',
        semanticLabel: '云端同步状态: $label',
        child: glyph,
      );
    }

    return MorphStatusPill(
      label: label,
      tone: tone,
      icon: icon,
      loading: loading,
      size: MorphPillSize.regular,
      maxWidth: 108,
      onTap: onTap,
      tooltip: '前往云端同步设置',
      semanticLabel: '云端同步状态: $label',
    );
  }
}
