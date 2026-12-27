import 'dart:io';

import 'package:fl_clash/core/lazycat/lazycat.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../core/lazycat/fakes.dart';
import '../helpers/app_paths.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'sets coexist flag in patch when external LazyCat virtual interface appears and clears when it exits',
    () async {
      final root = Directory.systemTemp.createTempSync('lazycat_coexist');
      addTearDown(() => root.deleteSync(recursive: true));
      await useAppPaths(root);

      final detector = LazyCatExternalDetector(
        probeTcp: (_, _) async => false,
        listInterfaces: () async => const [],
        probeAndroidVpn: () async => false,
      );
      final bridge = FakeLazyCatBridge();
      final manager = LazyCatRuntimeManager(bridge: bridge);
      final container = ProviderContainer(
        overrides: [
          lazyCatRuntimeManagerProvider.overrideWithValue(manager),
          lazyCatExternalDetectorProvider.overrideWithValue(detector),
          isDeveloperBuildProvider.overrideWithValue(false),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await manager.dispose();
      });
      container.listen(lazyCatSettingProvider, (_, _) {});
      container.listen(lazyCatRuntimeProvider, (_, _) {});
      container.listen(lazyCatExternalClientProvider, (_, _) {});

      await container.read(lazyCatActionProvider.notifier).setEnabled(true);
      expect(container.read(lazyCatPatchArgProvider).coexist, isFalse);

      container
          .read(lazyCatExternalClientProvider.notifier)
          .setSource(LazyCatExternalClientSource.virtualInterface);
      expect(container.read(lazyCatPatchArgProvider).coexist, isTrue);

      await container
          .read(lazyCatExternalClientProvider.notifier)
          .probe(isAndroid: false, virtualInterfaceOnly: true);
      expect(
        container.read(lazyCatExternalClientProvider),
        LazyCatExternalClientSource.none,
      );
      expect(container.read(lazyCatPatchArgProvider).coexist, isFalse);
    },
  );
}
