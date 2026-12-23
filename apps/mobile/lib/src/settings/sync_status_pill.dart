import 'package:material_ui/material_ui.dart';
import 'package:morph_ui/morph_ui.dart'
    show MorphPillSize, MorphPillTone, MorphStatusPill;

import '../ledger_engine.dart';

class SyncStatusPill extends StatelessWidget {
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

    return Padding(
      padding: const EdgeInsets.only(right: 4),
      child: MorphStatusPill(
        label: label,
        tone: tone,
        icon: icon,
        loading: loading,
        size: MorphPillSize.regular,
        maxWidth: 108,
        onTap: onTap,
        tooltip: '前往云端同步设置',
        semanticLabel: '云端同步状态: $label',
      ),
    );
  }
}
