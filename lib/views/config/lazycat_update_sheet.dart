import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/core/core.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/features/form/form.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class LazyCatSystemUpdateSheet extends ConsumerStatefulWidget {
  const LazyCatSystemUpdateSheet({required this.box, super.key});

  final LazyCatBoxInfo box;

  @override
  ConsumerState<LazyCatSystemUpdateSheet> createState() =>
      _LazyCatSystemUpdateSheetState();
}

class _LazyCatSystemUpdateSheetState
    extends ConsumerState<LazyCatSystemUpdateSheet> {
  LazyCatSystemUpdateInfo? _info;
  LazyCatSystemUpdateCheckResult? _checkResult;
  LazyCatOsStatus? _osStatus;
  var _loading = true;
  var _busy = false;
  String? _error;
  Timer? _pollTimer;

  String get _boxId =>
      widget.box.boxId.isNotEmpty ? widget.box.boxId : widget.box.identityKey;

  bool get _shouldPoll {
    final taskState = _effectiveInfo?.task?.state;
    return taskState == LazyCatSystemUpdateState.downloading ||
        taskState == LazyCatSystemUpdateState.installing ||
        _osStatus?.status == LazyCatOsStatusKind.upgrading;
  }

  LazyCatSystemUpdateInfo? get _effectiveInfo => _info ?? _checkResult?.info;

  @override
  void initState() {
    super.initState();
    unawaited(_loadAll(forceCheck: false));
  }

  @override
  void dispose() {
    _stopPolling();
    super.dispose();
  }

  void _stopPolling() {
    _pollTimer?.cancel();
    _pollTimer = null;
  }

  void _syncPolling() {
    if (_shouldPoll) {
      _pollTimer ??= Timer.periodic(
        const Duration(seconds: 3),
        (_) => unawaited(_pollProgress()),
      );
    } else {
      _stopPolling();
    }
  }

  Future<void> _loadAll({required bool forceCheck}) async {
    if (mounted) {
      setState(() {
        _loading = _effectiveInfo == null && _osStatus == null;
        _busy = true;
        _error = null;
      });
    }
    final action = ref.read(lazyCatActionProvider.notifier);
    LazyCatSystemUpdateInfo? info = _info;
    LazyCatSystemUpdateCheckResult? check = _checkResult;
    LazyCatOsStatus? osStatus = _osStatus;
    String? checkError;
    String? infoError;
    String? statusError;

    await Future.wait([
      action
          .getBoxSystemUpdateInfo(_boxId)
          .then((value) => info = value)
          .catchError((Object e) {
            infoError = compactError(e);
            return info ?? const LazyCatSystemUpdateInfo();
          }),
      action
          .queryBoxOsStatus(_boxId)
          .then((value) => osStatus = value)
          .catchError((Object e) {
            statusError = compactError(e);
            return osStatus ??
                const LazyCatOsStatus(status: LazyCatOsStatusKind.unknown);
          }),
      action
          .checkBoxSystemUpdate(_boxId, force: forceCheck)
          .then((value) => check = value)
          .catchError((Object e) {
            checkError = compactError(e);
            return check ??
                LazyCatSystemUpdateCheckResult(
                  info: info ?? const LazyCatSystemUpdateInfo(),
                );
          }),
    ]);

    if (!mounted) {
      return;
    }
    final resolvedInfo = info ?? check?.info;
    final visibleError =
        checkError ??
        (resolvedInfo == null ? (infoError ?? statusError) : null);
    setState(() {
      _info = resolvedInfo;
      _checkResult = check;
      _osStatus = osStatus;
      _error = visibleError;
      _loading = false;
      _busy = false;
    });
    _syncPolling();
  }

  Future<void> _pollProgress() async {
    if (!mounted) {
      _stopPolling();
      return;
    }
    final action = ref.read(lazyCatActionProvider.notifier);
    try {
      final results = await Future.wait([
        action.getBoxSystemUpdateInfo(_boxId),
        action.queryBoxOsStatus(_boxId),
      ]);
      if (!mounted) {
        return;
      }
      setState(() {
        _info = results[0] as LazyCatSystemUpdateInfo;
        _osStatus = results[1] as LazyCatOsStatus;
      });
      _syncPolling();
    } catch (_) {}
  }

  Future<void> _startDownload() async {
    if (_busy) {
      return;
    }
    setState(() => _busy = true);
    try {
      final info = await ref
          .read(lazyCatActionProvider.notifier)
          .downloadBoxSystemUpdate(_boxId, update: _checkResult?.update);
      if (mounted) {
        setState(() => _info = info);
        _syncPolling();
      }
    } catch (error) {
      if (mounted) {
        dialogs.showBanner(compactError(error), level: BannerLevel.error);
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _pauseDownload() async {
    if (_busy) {
      return;
    }
    setState(() => _busy = true);
    try {
      final info = await ref
          .read(lazyCatActionProvider.notifier)
          .pauseBoxSystemUpdate(_boxId);
      if (mounted) {
        setState(() => _info = info);
        _syncPolling();
      }
    } catch (error) {
      if (mounted) {
        dialogs.showBanner(compactError(error), level: BannerLevel.error);
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _confirmAndInstall() async {
    if (_busy) {
      return;
    }
    final lc = LazyCatL10n.of(context);
    final confirmed = await dialogs.showMessage(
      context: context,
      title: lc.installConfirmTitle,
      message: TextSpan(text: lc.installConfirmMessage),
      confirmText: lc.installNow,
      destructive: true,
    );
    if (confirmed != true || !mounted) {
      return;
    }
    setState(() => _busy = true);
    try {
      final info = await ref
          .read(lazyCatActionProvider.notifier)
          .installBoxSystemUpdate(_boxId);
      if (mounted) {
        setState(() {
          _info =
              info ??
              LazyCatSystemUpdateInfo(
                bsid: _effectiveInfo?.bsid ?? '',
                currentVersion: _effectiveInfo?.currentVersion ?? '',
                currentBaseosVersion:
                    _effectiveInfo?.currentBaseosVersion ?? '',
                task: const LazyCatSystemUpdateTask(
                  state: LazyCatSystemUpdateState.installing,
                ),
              );
        });
        _syncPolling();
      }
    } catch (error) {
      if (mounted) {
        dialogs.showBanner(compactError(error), level: BannerLevel.error);
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  (String, RecordTone) _osStatusPresentation(
    LazyCatOsStatusKind kind,
    LazyCatL10n lc,
  ) {
    return switch (kind) {
      LazyCatOsStatusKind.normal => (lc.osStatusNormal, RecordTone.success),
      LazyCatOsStatusKind.upgrading => (
        lc.osStatusUpgrading,
        RecordTone.warning,
      ),
      LazyCatOsStatusKind.booting => (lc.osStatusBooting, RecordTone.warning),
      LazyCatOsStatusKind.exception => (lc.osStatusException, RecordTone.error),
      LazyCatOsStatusKind.pending => (lc.osStatusPending, RecordTone.neutral),
      LazyCatOsStatusKind.unknown => (lc.osStatusUnknown, RecordTone.neutral),
    };
  }

  (String, RecordTone) _taskStatePresentation(
    LazyCatSystemUpdateState state,
    LazyCatL10n lc,
  ) {
    return switch (state) {
      LazyCatSystemUpdateState.downloading => (
        lc.updateStateDownloading,
        RecordTone.warning,
      ),
      LazyCatSystemUpdateState.paused => (
        lc.updateStatePaused,
        RecordTone.neutral,
      ),
      LazyCatSystemUpdateState.downloaded => (
        lc.updateStateDownloaded,
        RecordTone.success,
      ),
      LazyCatSystemUpdateState.installing => (
        lc.updateStateInstalling,
        RecordTone.warning,
      ),
      LazyCatSystemUpdateState.error => (lc.updateStateError, RecordTone.error),
      LazyCatSystemUpdateState.idle ||
      LazyCatSystemUpdateState.unknown => (lc.upToDate, RecordTone.neutral),
    };
  }

  String _formatBytes(int bytes) {
    if (bytes <= 0) {
      return '';
    }
    const kb = 1024;
    const mb = kb * 1024;
    const gb = mb * 1024;
    if (bytes >= gb) {
      return '${(bytes / gb).toStringAsFixed(2)} GB';
    }
    if (bytes >= mb) {
      return '${(bytes / mb).toStringAsFixed(1)} MB';
    }
    if (bytes >= kb) {
      return '${(bytes / kb).toStringAsFixed(1)} KB';
    }
    return '$bytes B';
  }

  Widget _buildTaskSection(BuildContext context, LazyCatSystemUpdateTask task) {
    final lc = LazyCatL10n.of(context);
    final (label, tone) = _taskStatePresentation(task.state, lc);
    final progress = task.progress;
    final percentText = progress == null ? '' : '${(progress * 100).round()}%';
    final bytesText = task.totalBytes > 0
        ? '${_formatBytes(task.completedBytes)} / ${_formatBytes(task.totalBytes)}'
        : '';
    final detail = <String>[
      if (percentText.isNotEmpty) percentText,
      if (bytesText.isNotEmpty) bytesText,
    ].join(' · ');
    return generateSection(
      title: lc.updateProgress,
      items: [
        DecorationListItem(
          minVerticalPadding: 14,
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: infoSectionContentGap,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  RecordLabel(label: label, tone: tone),
                  if (detail.isNotEmpty)
                    Text(detail, style: context.listValueStyle.toTabular),
                ],
              ),
              if (task.state == LazyCatSystemUpdateState.downloading ||
                  task.state == LazyCatSystemUpdateState.paused ||
                  task.state == LazyCatSystemUpdateState.installing)
                LinearProgressIndicator(
                  value: progress,
                  minHeight: 4,
                  backgroundColor: context.colorScheme.primary.opacity15,
                ),
              if (task.error.isNotEmpty)
                Text(
                  task.error,
                  style: AppTextStyle.footnote
                      .of(context)
                      .copyWith(color: context.colorScheme.error),
                ),
            ],
          ),
        ),
      ],
    );
  }

  List<Widget> _buildAdminActions(
    BuildContext context,
    LazyCatL10n lc,
    bool hasUpdate,
    LazyCatSystemUpdateTask? task,
  ) {
    final taskState = task?.state ?? LazyCatSystemUpdateState.idle;
    final items = <Widget>[];
    if (taskState == LazyCatSystemUpdateState.downloading) {
      items.add(
        ListItem(
          leading: const GlyphIcon(AppGlyphs.clock),
          title: Text(lc.pauseDownload),
          onTap: _busy ? null : () => unawaited(_pauseDownload()),
        ),
      );
    } else if (taskState == LazyCatSystemUpdateState.downloaded) {
      items.add(
        ListItem(
          leading: const GlyphIcon(AppGlyphs.verified),
          title: Text(lc.installNow),
          onTap: _busy ? null : () => unawaited(_confirmAndInstall()),
        ),
      );
    } else if (hasUpdate &&
        (taskState == LazyCatSystemUpdateState.idle ||
            taskState == LazyCatSystemUpdateState.paused ||
            taskState == LazyCatSystemUpdateState.error)) {
      items.add(
        ListItem(
          leading: const GlyphIcon(AppGlyphs.cloudDownload),
          title: Text(lc.downloadUpdate),
          onTap: _busy ? null : () => unawaited(_startDownload()),
        ),
      );
    }
    return items;
  }

  List<Widget> _buildAvailableUpdateWidgets(
    BuildContext context,
    LazyCatL10n lc,
    LazyCatAvailableSystemUpdate? update,
    bool hasUpdate,
  ) {
    if (!hasUpdate || update == null) {
      if (_checkResult == null) {
        return const <Widget>[];
      }
      return [
        generateSection(
          title: lc.availableUpdate,
          items: [
            ListItem(
              leading: const GlyphIcon(AppGlyphs.checkCircle),
              title: Text(lc.upToDate),
            ),
          ],
        ),
      ];
    }
    final sizeLabel = _formatBytes(update.totalBytes);
    return [
      generateSection(
        title: lc.availableUpdate,
        items: [
          if (update.targetVersion.isNotEmpty)
            DetailRow.text(
              title: lc.targetVersion,
              value: update.targetVersion,
            ),
          if (update.targetBaseosVersion.isNotEmpty)
            DetailRow.text(
              title: lc.baseosVersion,
              value: update.targetBaseosVersion,
            ),
          if (sizeLabel.isNotEmpty)
            DetailRow.text(title: lc.updateSize, value: sizeLabel),
        ],
      ),
      if (update.changelog.trim().isNotEmpty)
        generateSection(
          title: lc.changelog,
          items: [
            DecorationListItem(
              minVerticalPadding: 14,
              title: SelectableText(
                update.changelog.trim(),
                style: AppTextStyle.footnote.of(context),
              ),
            ),
          ],
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final lc = LazyCatL10n.of(context);
    final info = _effectiveInfo;
    final update = _checkResult?.update;
    final hasUpdate = _checkResult?.hasUpdate ?? false;
    final task = info?.task;
    final showTask =
        task != null && task.state != LazyCatSystemUpdateState.idle;
    final osStatus = _osStatus;
    final osPresentation = osStatus == null
        ? null
        : _osStatusPresentation(osStatus.status, lc);
    final adminActions = widget.box.isAdminLogin
        ? _buildAdminActions(context, lc, hasUpdate, task)
        : const <Widget>[];
    final statusItems = <Widget>[
      if (info != null && info.currentVersion.isNotEmpty)
        DetailRow.text(title: lc.currentVersion, value: info.currentVersion),
      if (info != null && info.currentBaseosVersion.isNotEmpty)
        DetailRow.text(
          title: lc.baseosVersion,
          value: info.currentBaseosVersion,
        ),
      if (osPresentation != null)
        DetailRow(
          title: lc.boxOsStatus,
          value: RecordLabel(label: osPresentation.$1, tone: osPresentation.$2),
        ),
      if (osStatus != null && osStatus.exceptionReason.isNotEmpty)
        DetailRow.stacked(
          title: lc.osStatusException,
          value: osStatus.exceptionReason,
        ),
    ];
    return Scaffold(
      title: lc.systemUpdate,
      iconActions: [
        IconButtonData(
          glyph: AppGlyphs.refresh,
          tooltip: lc.checkUpdate,
          isLoading: _busy,
          onPressed: _busy ? null : () => unawaited(_loadAll(forceCheck: true)),
        ),
      ],
      body: NullStatusSwitcher(
        isLoading: _loading,
        child: SectionsView(
          bottom: context.listInsets.margin,
          banner: ErrorBanner(message: _error),
          children: [
            if (statusItems.isNotEmpty) generateSection(items: statusItems),
            ..._buildAvailableUpdateWidgets(context, lc, update, hasUpdate),
            if (showTask) _buildTaskSection(context, task),
            generateSection(
              footer: widget.box.isAdminLogin ? null : lc.adminOnlyNote,
              last: true,
              items: [
                ListItem(
                  leading: const GlyphIcon(AppGlyphs.refresh),
                  title: Text(lc.checkUpdate),
                  onTap: _busy
                      ? null
                      : () => unawaited(_loadAll(forceCheck: true)),
                ),
                ...adminActions,
              ],
            ),
          ],
        ),
      ),
    );
  }
}
