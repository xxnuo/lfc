import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/core/lazycat/lazycat.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/providers/lazycat.dart';
import 'package:fl_clash/providers/route_state.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class LazyCatLifecycleBridge extends ConsumerStatefulWidget {
  const LazyCatLifecycleBridge({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<LazyCatLifecycleBridge> createState() =>
      _LazyCatLifecycleBridgeState();
}

class _LazyCatLifecycleBridgeState
    extends ConsumerState<LazyCatLifecycleBridge> {
  static const _externalClientPollInterval = Duration(seconds: 5);

  StreamSubscription<LazyCatIncomingTfaPrompt>? _tfaSub;
  StreamSubscription<LazyCatNotificationEvent>? _notifySub;
  ProviderSubscription<List<LazyCatBoxInfo>>? _boxesSub;
  Timer? _externalClientTimer;
  var _probingExternalClient = false;
  var _hasExternalClientBaseline = false;
  final Set<String> _checkingUpdateBoxIds = <String>{};

  @override
  void initState() {
    super.initState();
    ref.listenManual(appVisibleProvider, (prev, visible) {
      if (prev == false && visible) {
        unawaited(
          ref.read(lazyCatActionProvider.notifier).dispatchNetworkChanged(),
        );
        if (system.isDesktop && ref.read(lazyCatSettingProvider).enable) {
          unawaited(_probeExternalClient());
        }
      }
    });
    ref.listenManual(coreStatusProvider, (prev, next) {
      if (next == CoreStatus.connected && prev != CoreStatus.connected) {
        if (ref.read(lazyCatSettingProvider).enable) {
          unawaited(ref.read(lazyCatActionProvider.notifier).syncToCore());
        }
      }
    }, fireImmediately: true);
    ref.listenManual(lazyCatSettingProvider.select((s) => s.enable), (
      prev,
      next,
    ) {
      if (prev != next) {
        unawaited(ref.read(lazyCatActionProvider.notifier).syncFromSetting());
        if (next) {
          _attachRuntimeListeners();
        } else {
          _detachRuntimeListeners();
        }
      }
    });
    if (ref.read(lazyCatSettingProvider).enable) {
      unawaited(ref.read(lazyCatActionProvider.notifier).syncFromSetting());
      _attachRuntimeListeners();
    }
    ref.listenManual(lazyCatPatchArgProvider, (prev, next) {
      if (prev != next) {
        unawaited(ref.read(lazyCatActionProvider.notifier).syncToCore());
      }
    });
    ref.listenManual(routeTrackerProvider.select((s) => s.hostEpoch), (
      prev,
      next,
    ) {
      if (prev != null && prev != next) {
        unawaited(
          ref.read(lazyCatActionProvider.notifier).dispatchNetworkChanged(),
        );
        if (system.isDesktop && ref.read(lazyCatSettingProvider).enable) {
          unawaited(_probeExternalClient());
        }
      }
    });
  }

  void _attachRuntimeListeners() {
    if (_tfaSub != null) {
      return;
    }
    final manager = ref.read(lazyCatRuntimeManagerProvider);
    _tfaSub = manager.tfaPrompts.listen(_onTfaPrompt);
    _notifySub = manager.notifications.listen(_onNotification);
    _boxesSub = ref.listenManual(
      lazyCatRuntimeProvider.select((snapshot) => snapshot.boxes),
      _onBoxesChanged,
      fireImmediately: true,
    );
    if (system.isDesktop) {
      _hasExternalClientBaseline = false;
      unawaited(_probeExternalClient());
      _externalClientTimer = Timer.periodic(
        _externalClientPollInterval,
        (_) => unawaited(_probeExternalClient()),
      );
    }
  }

  void _detachRuntimeListeners() {
    unawaited(_tfaSub?.cancel());
    unawaited(_notifySub?.cancel());
    _boxesSub?.close();
    _externalClientTimer?.cancel();
    _tfaSub = null;
    _notifySub = null;
    _boxesSub = null;
    _externalClientTimer = null;
    _hasExternalClientBaseline = false;
  }

  Future<void> _probeExternalClient() async {
    if (!mounted || _probingExternalClient) {
      return;
    }
    _probingExternalClient = true;
    try {
      final wasCoexisting =
          ref.read(lazyCatExternalClientProvider) ==
          LazyCatExternalClientSource.virtualInterface;
      final next = await ref
          .read(lazyCatExternalClientProvider.notifier)
          .probe(virtualInterfaceOnly: true);
      if (!mounted) {
        return;
      }
      final isCoexisting = next == LazyCatExternalClientSource.virtualInterface;
      if (_hasExternalClientBaseline && wasCoexisting != isCoexisting) {
        final context = globalState.navigatorKey.currentContext;
        if (context != null && context.mounted) {
          final lc = LazyCatL10n.of(context);
          dialogs.showBanner(
            isCoexisting ? lc.coexistEnteredBanner : lc.coexistExitedBanner,
          );
        }
      }
      _hasExternalClientBaseline = true;
    } catch (_) {
    } finally {
      _probingExternalClient = false;
    }
  }

  void _onTfaPrompt(LazyCatIncomingTfaPrompt prompt) {
    final context = globalState.navigatorKey.currentContext;
    if (context == null || prompt.tfaCode.isEmpty) {
      return;
    }
    final lc = LazyCatL10n.of(context);
    final code = formatLazyCatTfaCode(prompt.tfaCode);
    final label = prompt.boxName.isNotEmpty
        ? '${prompt.boxName} · ${lc.tfaCode}: $code (${lc.tfaTapToCopy})'
        : '${lc.tfaCode}: $code (${lc.tfaTapToCopy})';
    dialogs.showBanner(
      label,
      onTap: () => unawaited(dialogs.copy(prompt.tfaCode)),
    );
  }

  void _onNotification(LazyCatNotificationEvent event) {
    final context = globalState.navigatorKey.currentContext;
    if (context != null) {
      final parts = <String>[
        if (event.title.trim().isNotEmpty) event.title.trim(),
        if (event.body.trim().isNotEmpty) event.body.trim(),
      ];
      if (parts.isNotEmpty) {
        dialogs.showBanner(parts.join(' · '));
      }
    }
    unawaited(_refreshUnreadSilently());
  }

  Future<void> _refreshUnreadSilently() async {
    try {
      await ref
          .read(lazyCatActionProvider.notifier)
          .loadMessages(includeTfa: false);
    } catch (_) {}
  }

  void _onBoxesChanged(List<LazyCatBoxInfo>? prev, List<LazyCatBoxInfo> next) {
    final prevReady = <String>{
      if (prev != null)
        for (final box in prev)
          if (box.status == LazyCatBoxStatus.ready && box.boxId.isNotEmpty)
            box.boxId,
    };
    for (final box in next) {
      if (box.status == LazyCatBoxStatus.ready &&
          box.boxId.isNotEmpty &&
          !prevReady.contains(box.boxId)) {
        unawaited(_checkSystemUpdateSilently(box.boxId));
      }
    }
  }

  Future<void> _checkSystemUpdateSilently(String boxId) async {
    if (!_checkingUpdateBoxIds.add(boxId)) {
      return;
    }
    try {
      await ref
          .read(lazyCatActionProvider.notifier)
          .checkBoxSystemUpdate(boxId);
    } catch (_) {
    } finally {
      _checkingUpdateBoxIds.remove(boxId);
    }
  }

  @override
  void dispose() {
    _detachRuntimeListeners();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return widget.child;
  }
}
