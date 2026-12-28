import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'shell_api.dart';
import 'system_update_types.dart';
import 'types.dart';

export 'system_update_types.dart'
    show
        LazyCatAvailableSystemUpdate,
        LazyCatOsStatus,
        LazyCatOsStatusKind,
        LazyCatSystemUpdateCheckResult,
        LazyCatSystemUpdateDownloadEntry,
        LazyCatSystemUpdateInfo,
        LazyCatSystemUpdateState,
        LazyCatSystemUpdateTask;

typedef LazyCatJsonGet =
    Future<Map<String, dynamic>> Function(Uri uri, Duration timeout);

Future<Map<String, dynamic>> defaultLazyCatJsonGet(
  Uri uri,
  Duration timeout,
) async {
  final client = HttpClient()..connectionTimeout = timeout;
  try {
    final request = await client.getUrl(uri).timeout(timeout);
    request.headers.set(HttpHeaders.acceptHeader, 'application/json');
    final response = await request.close().timeout(timeout);
    final body = await utf8.decoder.bind(response).join().timeout(timeout);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw LazyCatBridgeException(
        'System update request GET ${uri.path} failed with HTTP ${response.statusCode}',
        code: 'HTTP_${response.statusCode}',
        details: body,
      );
    }
    final trimmed = body.trim();
    if (trimmed.isEmpty) {
      return const <String, dynamic>{};
    }
    final decoded = jsonDecode(trimmed);
    if (decoded is Map) {
      return decoded.cast<String, dynamic>();
    }
    throw LazyCatBridgeException(
      'Unexpected response format from ${uri.path}',
      code: 'INVALID_RESPONSE',
      details: body,
    );
  } finally {
    client.close(force: true);
  }
}

final class LazyCatSystemUpdateService {
  static const daemonServiceName = 'cloud.lazycat.base.daemon';
  static const upgraderGetInfoMethod =
      '/cloud.lazycat.boxservice.daemon.OSUpgraderService/GetInfo';
  static const upgraderDownloadMethod =
      '/cloud.lazycat.boxservice.daemon.OSUpgraderService/Download';
  static const upgraderPauseMethod =
      '/cloud.lazycat.boxservice.daemon.OSUpgraderService/PauseDownload';
  static const upgraderInstallMethod =
      '/cloud.lazycat.boxservice.daemon.OSUpgraderService/Install';
  static const driverGetInfoMethod =
      '/cloud.lazycat.boxservice.daemon.DriverService/GetInfo';

  static const legacyLocalMethod =
      '/cloud.lazycat.boxservice.daemon.OSUpgradeService/Local';
  static const legacyProgressMethod =
      '/cloud.lazycat.boxservice.daemon.OSUpgradeService/Progress';
  static const legacyUpdateStatusMethod =
      '/cloud.lazycat.boxservice.daemon.OSUpgradeService/GetUpdateStatus';
  static const legacySelectMethod =
      '/cloud.lazycat.boxservice.daemon.OSUpgradeService/Select';
  static const legacyStartMethod =
      '/cloud.lazycat.boxservice.daemon.OSUpgradeService/Start';
  static const legacyPauseMethod =
      '/cloud.lazycat.boxservice.daemon.OSUpgradeService/Pause';
  static const legacyStartUpgradeMethod =
      '/cloud.lazycat.boxservice.daemon.OSUpgradeService/StartUpgrade';

  static const testflightServerKey = 'testflight';
  static const defaultTestflightHost = 'testflight.lazycat.cloud';
  static const systemVersionPath = '/api/system/version';
  static const systemVersionInfoPath = '/api/system/version-info';

  final LazyCatShellApi _shellApi;
  final LazyCatJsonGet _httpGetJson;

  const LazyCatSystemUpdateService(
    this._shellApi, {
    LazyCatJsonGet httpGetJson = defaultLazyCatJsonGet,
  }) : _httpGetJson = httpGetJson;

  Future<String> resolveTestflightOrigin({
    Duration timeout = const Duration(seconds: 15),
  }) async {
    var host = '';
    try {
      host = (await _shellApi.queryLzcServer(
        testflightServerKey,
        timeout: timeout,
      )).trim();
    } catch (_) {}
    if (host.isEmpty) {
      host = defaultTestflightHost;
    }
    if (host.startsWith('http://') || host.startsWith('https://')) {
      return host.endsWith('/') ? host.substring(0, host.length - 1) : host;
    }
    return 'https://$host';
  }

  Future<LazyCatSystemUpdateInfo> getInfo(
    String boxId, {
    Duration timeout = const Duration(seconds: 30),
  }) async {
    try {
      final response = await _callDaemon(
        boxId,
        upgraderGetInfoMethod,
        timeout: timeout,
      );
      return LazyCatSystemUpdateInfo.fromJson(response);
    } on LazyCatBridgeException catch (error) {
      if (!_isUnimplemented(error)) {
        rethrow;
      }
      return _getLegacyInfo(boxId, timeout: timeout);
    }
  }

  Future<LazyCatSystemUpdateCheckResult> checkUpdate(
    String boxId, {
    String boxName = '',
    String pcVersion = '',
    DateTime? now,
    Duration timeout = const Duration(seconds: 30),
  }) async {
    final checkedAt = now ?? DateTime.now().toUtc();
    final info = await getInfo(boxId, timeout: timeout);
    var bsid = info.bsid.trim();
    if (bsid.isEmpty) {
      bsid = await _queryDriverBsid(boxId, timeout: timeout);
    }

    final origin = await resolveTestflightOrigin(timeout: timeout);
    final versionUri = Uri.parse('$origin$systemVersionPath').replace(
      queryParameters: <String, String>{
        'bsid': bsid,
        'currentVersion': info.currentVersion,
        'currentBaseosVersion': info.currentBaseosVersion,
        'pcVersion': pcVersion,
        'boxName': boxName,
      },
    );
    final versionResp = await _httpGetJson(versionUri, timeout);
    final versionData = _unwrapCloudData(versionResp, systemVersionPath);

    final latestVersion = readUpdateString(
      versionData,
      'latestVersion',
      altKey: 'latest_version',
    );
    final latestBaseosVersion = readUpdateString(
      versionData,
      'latestBaseosVersion',
      altKey: 'latest_baseos_version',
    );
    final baseosSuffix = readUpdateString(
      versionData,
      'baseosSuffix',
      altKey: 'baseos_suffix',
    );
    final groupName = readUpdateString(
      versionData,
      'groupName',
      altKey: 'group_name',
    );

    final updateOs =
        latestVersion.isNotEmpty && info.currentVersion != latestVersion;
    final updateBaseos =
        latestBaseosVersion.isNotEmpty &&
        info.currentBaseosVersion != latestBaseosVersion;
    if (!updateOs && !updateBaseos) {
      return LazyCatSystemUpdateCheckResult(info: info, checkedAt: checkedAt);
    }

    final detailUri = Uri.parse('$origin$systemVersionInfoPath').replace(
      queryParameters: <String, String>{
        'bsid': bsid,
        'version': latestVersion,
        'baseosVersion': latestBaseosVersion,
        'baseosSuffix': baseosSuffix,
        'needUpdateOs': updateOs ? '1' : '0',
        'needUpdateBaseos': updateBaseos ? '1' : '0',
      },
    );
    final detailResp = await _httpGetJson(detailUri, timeout);
    final detailData = _unwrapCloudData(detailResp, systemVersionInfoPath);
    final rawModules = detailData['modules'];
    final modules = rawModules is List
        ? List<LazyCatSystemUpdateDownloadEntry>.unmodifiable(
            rawModules.whereType<Map>().map(
              (item) => LazyCatSystemUpdateDownloadEntry.fromJson(
                item.cast<String, dynamic>(),
              ),
            ),
          )
        : const <LazyCatSystemUpdateDownloadEntry>[];
    final declaredSize = readUpdateInt(detailData, 'size');
    final totalBytes = declaredSize > 0
        ? declaredSize
        : modules.fold<int>(0, (sum, entry) => sum + entry.size);

    return LazyCatSystemUpdateCheckResult(
      info: info,
      update: LazyCatAvailableSystemUpdate(
        targetVersion: latestVersion,
        targetBaseosVersion: latestBaseosVersion,
        updateOs: updateOs,
        updateBaseos: updateBaseos,
        totalBytes: totalBytes,
        changelog: readUpdateString(detailData, 'changelog'),
        baseosSuffix: baseosSuffix,
        groupName: groupName,
        modules: modules,
      ),
      checkedAt: checkedAt,
    );
  }

  Future<LazyCatSystemUpdateInfo> startDownload(
    String boxId, {
    LazyCatAvailableSystemUpdate? update,
    String boxName = '',
    String pcVersion = '',
    Duration timeout = const Duration(seconds: 30),
  }) async {
    var target = update;
    if (target == null || !target.hasUpdate) {
      final check = await checkUpdate(
        boxId,
        boxName: boxName,
        pcVersion: pcVersion,
        timeout: timeout,
      );
      target = check.update;
    }
    if (target == null || !target.hasUpdate) {
      throw const LazyCatBridgeException(
        'No system update available to download',
        code: 'NO_UPDATE',
      );
    }
    try {
      await _callDaemon(
        boxId,
        upgraderDownloadMethod,
        request: <String, dynamic>{
          'version': target.targetVersion,
          'baseosVersion': target.targetBaseosVersion,
          'entries': target.modules
              .map((entry) => entry.toProtoJson())
              .toList(),
        },
        timeout: timeout,
      );
    } on LazyCatBridgeException catch (error) {
      if (!_isUnimplemented(error)) {
        rethrow;
      }
      await _callDaemon(
        boxId,
        legacySelectMethod,
        request: <String, dynamic>{'version': target.targetVersion},
        timeout: timeout,
      );
      await _callDaemon(boxId, legacyStartMethod, timeout: timeout);
    }
    return getInfo(boxId, timeout: timeout);
  }

  Future<LazyCatSystemUpdateInfo> pauseDownload(
    String boxId, {
    Duration timeout = const Duration(seconds: 30),
  }) async {
    try {
      await _callDaemon(boxId, upgraderPauseMethod, timeout: timeout);
    } on LazyCatBridgeException catch (error) {
      if (!_isUnimplemented(error)) {
        rethrow;
      }
      await _callDaemon(boxId, legacyPauseMethod, timeout: timeout);
    }
    return getInfo(boxId, timeout: timeout);
  }

  Future<LazyCatSystemUpdateInfo?> installUpdate(
    String boxId, {
    Duration timeout = const Duration(seconds: 30),
  }) async {
    try {
      await _callDaemon(boxId, upgraderInstallMethod, timeout: timeout);
    } on LazyCatBridgeException catch (error) {
      if (!_isUnimplemented(error)) {
        rethrow;
      }
      await _callDaemon(boxId, legacyStartUpgradeMethod, timeout: timeout);
    }
    return null;
  }

  Future<LazyCatOsStatus> queryOsStatus(
    String boxId, {
    Duration timeout = const Duration(seconds: 30),
  }) async {
    final response = await _shellApi.queryOsStatus(boxId, timeout: timeout);
    return LazyCatOsStatus.fromJson(response);
  }

  Future<Map<String, dynamic>> _callDaemon(
    String boxId,
    String method, {
    Map<String, dynamic> request = const <String, dynamic>{},
    required Duration timeout,
  }) {
    return _shellApi.callBoxService(
      boxId: boxId,
      serviceName: daemonServiceName,
      method: method,
      request: request,
      timeout: timeout,
    );
  }

  Future<String> _queryDriverBsid(
    String boxId, {
    required Duration timeout,
  }) async {
    try {
      final response = await _callDaemon(
        boxId,
        driverGetInfoMethod,
        timeout: timeout,
      );
      return readUpdateString(response, 'bsid').trim();
    } catch (_) {
      return '';
    }
  }

  Future<LazyCatSystemUpdateInfo> _getLegacyInfo(
    String boxId, {
    required Duration timeout,
  }) async {
    final local = await _callDaemon(boxId, legacyLocalMethod, timeout: timeout);
    final progress = await _callDaemon(
      boxId,
      legacyProgressMethod,
      timeout: timeout,
    );
    var installing = false;
    try {
      final status = await _callDaemon(
        boxId,
        legacyUpdateStatusMethod,
        timeout: timeout,
      );
      installing = readUpdateBool(status, 'installing');
    } catch (_) {}

    final state = installing
        ? LazyCatSystemUpdateState.installing
        : _parseLegacyDownloaderStatus(progress['status']);
    final version = readUpdateString(progress, 'version');
    final complete = readUpdateInt(progress, 'complete');
    final total = readUpdateInt(progress, 'total');
    final error = readUpdateString(progress, 'error');

    return LazyCatSystemUpdateInfo(
      currentVersion: readUpdateString(local, 'version'),
      task:
          state == LazyCatSystemUpdateState.idle &&
              version.isEmpty &&
              error.isEmpty
          ? null
          : LazyCatSystemUpdateTask(
              state: state,
              targetVersion: version,
              completedBytes: complete,
              totalBytes: total,
              error: error,
            ),
    );
  }

  LazyCatSystemUpdateState _parseLegacyDownloaderStatus(Object? raw) {
    final normalized = raw?.toString().trim().toLowerCase() ?? '';
    return switch (normalized) {
      'idle' || '0' || '' => LazyCatSystemUpdateState.idle,
      'downloading' || '1' => LazyCatSystemUpdateState.downloading,
      'paused' || '2' => LazyCatSystemUpdateState.paused,
      'completed' || '3' => LazyCatSystemUpdateState.downloaded,
      'error' || '4' => LazyCatSystemUpdateState.error,
      _ => LazyCatSystemUpdateState.unknown,
    };
  }

  bool _isUnimplemented(LazyCatBridgeException error) {
    final code = (error.code ?? '').toLowerCase();
    final msg = error.message.toLowerCase();
    return code.contains('unimplemented') ||
        msg.contains('unimplemented') ||
        msg.contains('unknown service') ||
        msg.contains('method not found');
  }

  Map<String, dynamic> _unwrapCloudData(
    Map<String, dynamic> envelope,
    String path,
  ) {
    if (envelope['success'] == false) {
      final msg = readUpdateString(envelope, 'msg', altKey: 'message');
      throw LazyCatBridgeException(
        msg.isNotEmpty ? msg : 'System update API $path returned failure',
        code: 'CLOUD_API_ERROR',
        details: envelope,
      );
    }
    final data = envelope['data'];
    if (data is Map) {
      return data.cast<String, dynamic>();
    }
    return envelope;
  }
}
