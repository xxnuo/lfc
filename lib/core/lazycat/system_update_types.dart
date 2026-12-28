import 'package:collection/collection.dart';

const _entryListEquals = ListEquality<LazyCatSystemUpdateDownloadEntry>();

enum LazyCatOsStatusKind {
  booting,
  normal,
  exception,
  upgrading,
  pending,
  unknown;

  static LazyCatOsStatusKind parse(Object? value) {
    if (value == null) {
      return LazyCatOsStatusKind.unknown;
    }
    final normalized = value.toString().trim().toUpperCase().replaceFirst(
      'STATUS_',
      '',
    );
    return switch (normalized) {
      'BOOTING' || '0' => LazyCatOsStatusKind.booting,
      'NORMAL' || '1' => LazyCatOsStatusKind.normal,
      'EXCEPTION' || '2' => LazyCatOsStatusKind.exception,
      'UPGRADING' || '3' => LazyCatOsStatusKind.upgrading,
      'PENDING' || '4' => LazyCatOsStatusKind.pending,
      _ => LazyCatOsStatusKind.unknown,
    };
  }
}

final class LazyCatOsStatus {
  final LazyCatOsStatusKind status;
  final String exceptionReason;

  const LazyCatOsStatus({required this.status, this.exceptionReason = ''});

  factory LazyCatOsStatus.fromJson(Map<String, dynamic> json) {
    final status = LazyCatOsStatusKind.parse(json['status']);
    final rawReason = (json['exceptionReason'] ?? json['exception_reason'])
        ?.toString()
        .trim();
    final normalizedReason = rawReason?.toUpperCase() ?? '';
    final effectiveReason =
        status == LazyCatOsStatusKind.exception &&
            rawReason != null &&
            rawReason.isNotEmpty &&
            normalizedReason != 'UNKNOWN' &&
            normalizedReason != '0'
        ? rawReason
        : '';
    return LazyCatOsStatus(status: status, exceptionReason: effectiveReason);
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is LazyCatOsStatus &&
            other.status == status &&
            other.exceptionReason == exceptionReason);
  }

  @override
  int get hashCode => Object.hash(status, exceptionReason);
}

enum LazyCatSystemUpdateState {
  idle,
  downloading,
  paused,
  downloaded,
  installing,
  error,
  unknown;

  static LazyCatSystemUpdateState parse(Object? value) {
    if (value == null) {
      return LazyCatSystemUpdateState.idle;
    }
    final normalized = value.toString().trim().toUpperCase();
    if (normalized.isEmpty) {
      return LazyCatSystemUpdateState.idle;
    }
    return switch (normalized) {
      'IDLE' || '0' => LazyCatSystemUpdateState.idle,
      'DOWNLOADING' || '1' => LazyCatSystemUpdateState.downloading,
      'DOWNLOAD_PAUSED' || 'PAUSED' || '2' => LazyCatSystemUpdateState.paused,
      'DOWNLOAD_COMPLETED' ||
      'DOWNLOADED' ||
      'COMPLETED' ||
      '3' => LazyCatSystemUpdateState.downloaded,
      'INSTALLING' || '4' => LazyCatSystemUpdateState.installing,
      'ERROR' || '5' => LazyCatSystemUpdateState.error,
      _ => LazyCatSystemUpdateState.unknown,
    };
  }
}

final class LazyCatSystemUpdateDownloadEntry {
  final String url;
  final int size;
  final String hash;
  final int diffSize;

  const LazyCatSystemUpdateDownloadEntry({
    required this.url,
    this.size = 0,
    this.hash = '',
    this.diffSize = 0,
  });

  factory LazyCatSystemUpdateDownloadEntry.fromJson(Map<String, dynamic> json) {
    return LazyCatSystemUpdateDownloadEntry(
      url: readUpdateString(json, 'url'),
      size: readUpdateInt(json, 'size'),
      hash: readUpdateString(json, 'hash'),
      diffSize: readUpdateInt(json, 'diffSize', altKey: 'diff_size'),
    );
  }

  Map<String, dynamic> toProtoJson() => <String, dynamic>{
    'url': url,
    if (size > 0) 'size': size,
    if (hash.isNotEmpty) 'hash': hash,
    if (diffSize > 0) 'diffSize': diffSize,
  };

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is LazyCatSystemUpdateDownloadEntry &&
            other.url == url &&
            other.size == size &&
            other.hash == hash &&
            other.diffSize == diffSize);
  }

  @override
  int get hashCode => Object.hash(url, size, hash, diffSize);
}

final class LazyCatSystemUpdateTask {
  final LazyCatSystemUpdateState state;
  final String targetVersion;
  final String targetBaseosVersion;
  final int completedBytes;
  final int totalBytes;
  final String error;

  const LazyCatSystemUpdateTask({
    required this.state,
    this.targetVersion = '',
    this.targetBaseosVersion = '',
    this.completedBytes = 0,
    this.totalBytes = 0,
    this.error = '',
  });

  factory LazyCatSystemUpdateTask.fromJson(Map<String, dynamic> json) {
    return LazyCatSystemUpdateTask(
      state: LazyCatSystemUpdateState.parse(json['state']),
      targetVersion: readUpdateString(
        json,
        'targetVersion',
        altKey: 'target_version',
      ),
      targetBaseosVersion: readUpdateString(
        json,
        'targetBaseosVersion',
        altKey: 'target_baseos_version',
      ),
      completedBytes: readUpdateInt(
        json,
        'completedBytes',
        altKey: 'completed_bytes',
      ),
      totalBytes: readUpdateInt(json, 'totalBytes', altKey: 'total_bytes'),
      error: readUpdateString(json, 'error'),
    );
  }

  double? get progress {
    if (totalBytes <= 0) {
      return null;
    }
    return (completedBytes / totalBytes).clamp(0.0, 1.0);
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is LazyCatSystemUpdateTask &&
            other.state == state &&
            other.targetVersion == targetVersion &&
            other.targetBaseosVersion == targetBaseosVersion &&
            other.completedBytes == completedBytes &&
            other.totalBytes == totalBytes &&
            other.error == error);
  }

  @override
  int get hashCode => Object.hash(
    state,
    targetVersion,
    targetBaseosVersion,
    completedBytes,
    totalBytes,
    error,
  );
}

final class LazyCatSystemUpdateInfo {
  final String bsid;
  final String currentVersion;
  final String currentBaseosVersion;
  final List<LazyCatSystemUpdateDownloadEntry> downloadEntries;
  final LazyCatSystemUpdateTask? task;

  const LazyCatSystemUpdateInfo({
    this.bsid = '',
    this.currentVersion = '',
    this.currentBaseosVersion = '',
    this.downloadEntries = const <LazyCatSystemUpdateDownloadEntry>[],
    this.task,
  });

  factory LazyCatSystemUpdateInfo.fromJson(Map<String, dynamic> json) {
    final rawTask = json['task'];
    final rawEntries = json['downloadEntries'] ?? json['download_entries'];
    final entries = rawEntries is List
        ? List<LazyCatSystemUpdateDownloadEntry>.unmodifiable(
            rawEntries.whereType<Map>().map(
              (item) => LazyCatSystemUpdateDownloadEntry.fromJson(
                item.cast<String, dynamic>(),
              ),
            ),
          )
        : const <LazyCatSystemUpdateDownloadEntry>[];

    LazyCatSystemUpdateTask? task;
    if (rawTask is Map) {
      task = LazyCatSystemUpdateTask.fromJson(rawTask.cast<String, dynamic>());
    } else if (json.containsKey('state') ||
        json.containsKey('downloadVersion') ||
        json.containsKey('download_version') ||
        json.containsKey('downloadComplete') ||
        json.containsKey('download_complete') ||
        json.containsKey('error')) {
      final parsedState = LazyCatSystemUpdateState.parse(json['state']);
      final downloadVersion = readUpdateString(
        json,
        'downloadVersion',
        altKey: 'download_version',
      );
      final downloadBaseosVersion = readUpdateString(
        json,
        'downloadBaseosVersion',
        altKey: 'download_baseos_version',
      );
      final downloadComplete = readUpdateInt(
        json,
        'downloadComplete',
        altKey: 'download_complete',
      );
      final downloadTotal = readUpdateInt(
        json,
        'downloadTotal',
        altKey: 'download_total',
      );
      final error = readUpdateString(json, 'error');
      if (parsedState != LazyCatSystemUpdateState.idle ||
          downloadVersion.isNotEmpty ||
          downloadBaseosVersion.isNotEmpty ||
          downloadComplete > 0 ||
          downloadTotal > 0 ||
          error.isNotEmpty) {
        task = LazyCatSystemUpdateTask(
          state: parsedState,
          targetVersion: downloadVersion,
          targetBaseosVersion: downloadBaseosVersion,
          completedBytes: downloadComplete,
          totalBytes: downloadTotal,
          error: error,
        );
      }
    }

    return LazyCatSystemUpdateInfo(
      bsid: readUpdateString(json, 'bsid'),
      currentVersion: readUpdateString(
        json,
        'currentVersion',
        altKey: 'current_version',
      ),
      currentBaseosVersion: readUpdateString(
        json,
        'currentBaseosVersion',
        altKey: 'current_baseos_version',
      ),
      downloadEntries: entries,
      task: task,
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is LazyCatSystemUpdateInfo &&
            other.bsid == bsid &&
            other.currentVersion == currentVersion &&
            other.currentBaseosVersion == currentBaseosVersion &&
            _entryListEquals.equals(other.downloadEntries, downloadEntries) &&
            other.task == task);
  }

  @override
  int get hashCode => Object.hash(
    bsid,
    currentVersion,
    currentBaseosVersion,
    _entryListEquals.hash(downloadEntries),
    task,
  );
}

final class LazyCatAvailableSystemUpdate {
  final String targetVersion;
  final String targetBaseosVersion;
  final bool updateOs;
  final bool updateBaseos;
  final int totalBytes;
  final String changelog;
  final String baseosSuffix;
  final String groupName;
  final List<LazyCatSystemUpdateDownloadEntry> modules;

  const LazyCatAvailableSystemUpdate({
    this.targetVersion = '',
    this.targetBaseosVersion = '',
    this.updateOs = false,
    this.updateBaseos = false,
    this.totalBytes = 0,
    this.changelog = '',
    this.baseosSuffix = '',
    this.groupName = '',
    this.modules = const <LazyCatSystemUpdateDownloadEntry>[],
  });

  factory LazyCatAvailableSystemUpdate.fromJson(Map<String, dynamic> json) {
    final rawModules = json['modules'] ?? json['entries'];
    final modules = rawModules is List
        ? List<LazyCatSystemUpdateDownloadEntry>.unmodifiable(
            rawModules.whereType<Map>().map(
              (item) => LazyCatSystemUpdateDownloadEntry.fromJson(
                item.cast<String, dynamic>(),
              ),
            ),
          )
        : const <LazyCatSystemUpdateDownloadEntry>[];
    final declaredBytes = readUpdateInt(
      json,
      'totalBytes',
      altKey: 'total_bytes',
    );
    final sizeBytes = declaredBytes > 0
        ? declaredBytes
        : readUpdateInt(json, 'size');
    final totalBytes = sizeBytes > 0
        ? sizeBytes
        : modules.fold<int>(0, (sum, entry) => sum + entry.size);
    return LazyCatAvailableSystemUpdate(
      targetVersion: readUpdateString(
        json,
        'targetVersion',
        altKey: 'target_version',
      ),
      targetBaseosVersion: readUpdateString(
        json,
        'targetBaseosVersion',
        altKey: 'target_baseos_version',
      ),
      updateOs: readUpdateBool(json, 'updateOs', altKey: 'update_os'),
      updateBaseos: readUpdateBool(
        json,
        'updateBaseos',
        altKey: 'update_baseos',
      ),
      totalBytes: totalBytes,
      changelog: readUpdateString(json, 'changelog'),
      baseosSuffix: readUpdateString(
        json,
        'baseosSuffix',
        altKey: 'baseos_suffix',
      ),
      groupName: readUpdateString(json, 'groupName', altKey: 'group_name'),
      modules: modules,
    );
  }

  bool get hasUpdate =>
      updateOs ||
      updateBaseos ||
      targetVersion.isNotEmpty ||
      targetBaseosVersion.isNotEmpty;

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is LazyCatAvailableSystemUpdate &&
            other.targetVersion == targetVersion &&
            other.targetBaseosVersion == targetBaseosVersion &&
            other.updateOs == updateOs &&
            other.updateBaseos == updateBaseos &&
            other.totalBytes == totalBytes &&
            other.changelog == changelog &&
            other.baseosSuffix == baseosSuffix &&
            other.groupName == groupName &&
            _entryListEquals.equals(other.modules, modules));
  }

  @override
  int get hashCode => Object.hash(
    targetVersion,
    targetBaseosVersion,
    updateOs,
    updateBaseos,
    totalBytes,
    changelog,
    baseosSuffix,
    groupName,
    _entryListEquals.hash(modules),
  );
}

final class LazyCatSystemUpdateCheckResult {
  final LazyCatSystemUpdateInfo info;
  final LazyCatAvailableSystemUpdate? update;
  final DateTime checkedAt;

  LazyCatSystemUpdateCheckResult({
    required this.info,
    this.update,
    DateTime? checkedAt,
  }) : checkedAt = checkedAt ?? DateTime.now().toUtc();

  factory LazyCatSystemUpdateCheckResult.fromJson(
    Map<String, dynamic> json, {
    DateTime? checkedAt,
  }) {
    final rawInfo = json['info'];
    final rawUpdate = json['update'];
    return LazyCatSystemUpdateCheckResult(
      info: rawInfo is Map
          ? LazyCatSystemUpdateInfo.fromJson(rawInfo.cast<String, dynamic>())
          : LazyCatSystemUpdateInfo.fromJson(json),
      update: rawUpdate is Map
          ? LazyCatAvailableSystemUpdate.fromJson(
              rawUpdate.cast<String, dynamic>(),
            )
          : null,
      checkedAt: checkedAt,
    );
  }

  bool get hasUpdate => update != null && update!.hasUpdate;

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is LazyCatSystemUpdateCheckResult &&
            other.info == info &&
            other.update == update &&
            other.checkedAt == checkedAt);
  }

  @override
  int get hashCode => Object.hash(info, update, checkedAt);
}

String readUpdateString(
  Map<String, dynamic> json,
  String key, {
  String? altKey,
}) {
  final value = json.containsKey(key)
      ? json[key]
      : (altKey != null ? json[altKey] : null);
  return value == null ? '' : value.toString();
}

int readUpdateInt(Map<String, dynamic> json, String key, {String? altKey}) {
  final value = json.containsKey(key)
      ? json[key]
      : (altKey != null ? json[altKey] : null);
  if (value is int) {
    return value;
  }
  if (value is num) {
    return value.toInt();
  }
  if (value is String) {
    return int.tryParse(value) ?? 0;
  }
  return 0;
}

bool readUpdateBool(Map<String, dynamic> json, String key, {String? altKey}) {
  final value = json.containsKey(key)
      ? json[key]
      : (altKey != null ? json[altKey] : null);
  if (value is bool) {
    return value;
  }
  if (value is num) {
    return value != 0;
  }
  if (value is String) {
    final lower = value.trim().toLowerCase();
    return lower == 'true' || lower == '1';
  }
  return false;
}
