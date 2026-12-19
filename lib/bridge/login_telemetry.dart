import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:liblanis/liblanis.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../utils/logger.dart';

/// Base URL for school-monitor-backend.
const lanisLoggerBaseUrl = 'https://lanis-logger.orion.alessioc42.dev';

/// Exact User-Agent required by school-monitor-backend `/api/log-login`.
///
/// The session Dio interceptor overwrites this with a versioned agent and also
/// rejects HTTP 201 via [validateStatus], so telemetry uses a dedicated client.
const _lanisLoggerUserAgent = 'Lanis-Mobile';

const _versionsCacheTtl = Duration(minutes: 10);

class AvailableVersions {
  const AvailableVersions({
    required this.latestIOSVersion,
    required this.playStoreVersion,
    required this.izzyOnDroidVersion,
    this.githubLatestVersion,
    this.githubBody,
    this.timestamp,
  });

  final String latestIOSVersion;
  final String playStoreVersion;
  final String izzyOnDroidVersion;
  final String? githubLatestVersion;
  final String? githubBody;
  final DateTime? timestamp;

  bool get hasAnyVersion =>
      latestIOSVersion != 'unknown' ||
      playStoreVersion != 'unknown' ||
      izzyOnDroidVersion != 'unknown' ||
      githubLatestVersion != null;

  static AvailableVersions? fromJson(dynamic data) {
    if (data is! Map) return null;

    String izzyVersion = 'unknown';
    final rawIzzy = data['izzyOnDroidVersion'];
    if (rawIzzy is Map && rawIzzy['versionName'] is String) {
      izzyVersion = rawIzzy['versionName'] as String;
    } else if (rawIzzy is String) {
      izzyVersion = rawIzzy;
    }

    final rawGithub = data['github'];
    final githubLatest = rawGithub is Map && rawGithub['latestVersion'] is String
        ? rawGithub['latestVersion'] as String
        : null;
    final githubBody = rawGithub is Map && rawGithub['body'] is String
        ? rawGithub['body'] as String
        : null;
    final timestamp = data['timestamp'] is String
        ? DateTime.tryParse(data['timestamp'] as String)
        : null;

    return AvailableVersions(
      latestIOSVersion: data['latestIOSVersion'] is String
          ? data['latestIOSVersion'] as String
          : 'unknown',
      playStoreVersion: data['playStoreVersion'] is String
          ? data['playStoreVersion'] as String
          : 'unknown',
      izzyOnDroidVersion: izzyVersion,
      githubLatestVersion: githubLatest,
      githubBody: githubBody,
      timestamp: timestamp,
    );
  }
}

AvailableVersions? _cachedAvailableVersions;
DateTime? _cachedAvailableVersionsAt;

void _cacheAvailableVersions(AvailableVersions versions) {
  if (!versions.hasAnyVersion) return;
  final existingTimestamp = _cachedAvailableVersions?.timestamp;
  if (existingTimestamp != null &&
      versions.timestamp != null &&
      versions.timestamp!.isBefore(existingTimestamp)) {
    return;
  }
  _cachedAvailableVersions = versions;
  _cachedAvailableVersionsAt = DateTime.now();
}

/// Returns cached store versions from `/api/log-login` if fresh, otherwise
/// fetches them from `GET /api/versions`.
Future<AvailableVersions?> getAvailableVersions() async {
  final cached = _cachedAvailableVersions;
  final cachedAt = _cachedAvailableVersionsAt;
  if (cached != null &&
      cachedAt != null &&
      DateTime.now().difference(cachedAt) < _versionsCacheTtl) {
    return cached;
  }

  try {
    final response = await Dio().get('$lanisLoggerBaseUrl/api/versions');
    final parsed = AvailableVersions.fromJson(response.data);
    if (parsed != null) {
      _cacheAvailableVersions(parsed);
    }
    return _cachedAvailableVersions ?? parsed;
  } on Exception catch (e) {
    logger.w('Failed to fetch available versions from orion: $e');
    return cached;
  }
}

/// Authenticate, then fire-and-forget lanis-logger login telemetry when
/// [withoutData] is false and the app is in release mode (pre-v4 Session
/// behavior).
Future<LanisSession> authenticateWithLoginTelemetry(
  Session sessionController, {
  bool withoutData = false,
}) async {
  final session = await sessionController.authenticate(
    withoutData: withoutData,
  );
  if (!withoutData && kReleaseMode) {
    asyncLogLoginRequest(session);
  }
  return session;
}

/// Logs the login by schoolID and version code to the orion server.
///
/// server repo: https://github.com/lanis-mobile/school-monitor-backend
void asyncLogLoginRequest(LanisSession session) async {
  PackageInfo packageInfo = await PackageInfo.fromPlatform();
  try {
    String platform = Platform.isAndroid
        ? 'android'
        : Platform.isIOS
        ? 'ios'
        : 'unknown';
    final response = await Dio().post(
      "$lanisLoggerBaseUrl/api/log-login?schoolid=${session.account.schoolID}&versioncode=${packageInfo.buildNumber}&platform=$platform",
      options: Options(headers: {'User-Agent': _lanisLoggerUserAgent}),
    );
    final parsed = AvailableVersions.fromJson(response.data);
    if (parsed != null) {
      _cacheAvailableVersions(parsed);
    }
    logger.i(
      'Logged account login to orion. (${session.account.schoolID}, ${packageInfo.buildNumber})',
    );
  } catch (e) {
    logger.w(
      'Failed to log account login to orion. (${session.account.schoolID}, ${packageInfo.buildNumber}) Likely the user in in a private network which only allows for school portal access.',
    );
  }
}
