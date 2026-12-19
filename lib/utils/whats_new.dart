import 'dart:io';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:liblanis/liblanis.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:lanis/bridge/login_telemetry.dart';
import 'package:lanis/utils/logger.dart';
import 'package:lanis/utils/root_nav.dart';
import 'package:lanis/utils/safe_launch.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:lanis/generated/l10n.dart';

enum UpdateChannel { playStore, izzyOnDroid, appStore, github }

const _fdroidInstallers = {
  'org.fdroid.fdroid',
  'org.fdroid.basic',
  'com.looker.droidify',
  'com.looker.droidify.debug',
  'com.machiav3lli.fdroid',
  'nya.kitsunyan.foxydroid',
  'de.izzysoft.fdroid',
};

final _semverVersionRe = RegExp(
  r'^v?\d+(?:\.\d+)+(?:-[0-9A-Za-z.-]+)?(?:\+\d+)?$',
  caseSensitive: false,
);

UpdateChannel? _resolveUpdateChannel(String? installerStore) {
  if (Platform.isIOS) return UpdateChannel.appStore;
  if (!Platform.isAndroid) return null;
  if (installerStore == 'com.android.vending') return UpdateChannel.playStore;
  if (installerStore != null && _fdroidInstallers.contains(installerStore)) {
    return UpdateChannel.izzyOnDroid;
  }
  return UpdateChannel.github;
}

int compareVersions(String version1, String version2) {
  final cleaned1 = version1.trim().replaceFirst(RegExp(r'^v', caseSensitive: false), '');
  final cleaned2 = version2.trim().replaceFirst(RegExp(r'^v', caseSensitive: false), '');

  final split1 = cleaned1.split('+');
  final split2 = cleaned2.split('+');

  final semver1 = split1[0]
      .split('-')[0]
      .split('.')
      .map((part) => int.tryParse(part) ?? 0)
      .toList();
  final semver2 = split2[0]
      .split('-')[0]
      .split('.')
      .map((part) => int.tryParse(part) ?? 0)
      .toList();

  final maxLen = max(semver1.length, semver2.length);
  for (int i = 0; i < maxLen; i++) {
    final a = i < semver1.length ? semver1[i] : 0;
    final b = i < semver2.length ? semver2[i] : 0;
    if (a != b) return a.compareTo(b);
  }

  if (split1.length > 1 && split2.length > 1) {
    final build1 = int.tryParse(split1[1]);
    final build2 = int.tryParse(split2[1]);
    if (build1 != null && build2 != null && build1 != build2) {
      return build1.compareTo(build2);
    }
  }

  return 0;
}

Future<ReleaseNotesScreen?> showLocalUpdateInfo(
  BuildContext context, {
  bool dialog = true,
}) async {
  if (dialog) {
    showDialog(
      barrierDismissible: false,
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(AppLocalizations.of(context).loading),
        children: [Center(child: CircularProgressIndicator())],
      ),
    );
  }
  final deviceReleaseTag = await getDeviceReleaseTag();
  if (!context.mounted) return null;
  final shared = ProviderScope.containerOf(
    context,
  ).read(sharedOverAccountSettingsProvider);
  shared.setString('last-app-version', deviceReleaseTag);
  final deviceReleaseInfo = await getReleaseInfo(deviceReleaseTag);
  // Loading dialog uses the root navigator; do not pop the settings route.
  if (context.mounted && dialog) popRootDialog(context);
  if (deviceReleaseInfo == null) return null;
  if (context.mounted) {
    if (dialog) {
      showDialog(
        context: context,
        builder: (context) => ReleaseNotesScreen(deviceReleaseInfo),
      );
    } else {
      return ReleaseNotesScreen(deviceReleaseInfo, showBack: dialog);
    }
  }
  return null;
}

void showUpdateInfoIfRequired(BuildContext context) async {
  final PackageInfo packageInfo = await PackageInfo.fromPlatform();
  final UpdateChannel? channel = _resolveUpdateChannel(
    packageInfo.installerStore,
  );
  if (channel == null) {
    logger.i('Unsupported platform for update checks. Skipping.');
    return;
  }
  if (!context.mounted) return;
  final shared = ProviderScope.containerOf(
    context,
  ).read(sharedOverAccountSettingsProvider);

  final String deviceReleaseTag = await getDeviceReleaseTag();
  final String? storageReleaseTag = shared.getString('last-app-version');

  if (storageReleaseTag != deviceReleaseTag) {
    final deviceReleaseInfo = await getReleaseInfo(deviceReleaseTag);
    if (deviceReleaseInfo != null && context.mounted) {
      shared.setString('last-app-version', deviceReleaseTag);
      await showDialog(
        context: context,
        builder: (context) => ReleaseNotesScreen(deviceReleaseInfo),
      );
    }
  }

  final AvailableVersions? versions = await getAvailableVersions();
  if (versions == null || !context.mounted) return;

  final String? targetVersion = switch (channel) {
    UpdateChannel.appStore => versions.latestIOSVersion,
    UpdateChannel.playStore => versions.playStoreVersion,
    UpdateChannel.izzyOnDroid => versions.izzyOnDroidVersion,
    UpdateChannel.github => versions.githubLatestVersion,
  };

  if (targetVersion == null || !_semverVersionRe.hasMatch(targetVersion.trim())) {
    return;
  }

  final String currentVersion = channel == UpdateChannel.github
      ? deviceReleaseTag
      : packageInfo.version;

  if (compareVersions(targetVersion, currentVersion) > 0 && context.mounted) {
    Map<String, dynamic>? releaseInfo;
    if (versions.githubLatestVersion != null &&
        compareVersions(versions.githubLatestVersion!, targetVersion) == 0) {
      if (versions.githubBody != null) {
        releaseInfo = _formatReleaseInfo(
          versions.githubLatestVersion!,
          versions.githubBody!,
        );
      } else {
        releaseInfo = await getReleaseInfo(versions.githubLatestVersion);
      }
    } else {
      releaseInfo = await getReleaseInfo(targetVersion);
    }

    if (!context.mounted) return;
    await showDialog(
      context: context,
      builder: (context) => NewUpdateAvailableDialog(
        deviceReleaseTag: currentVersion,
        latestReleaseTag: targetVersion,
        releaseInfo: releaseInfo,
        channel: channel,
      ),
    );
  }
}

Future<String> getDeviceReleaseTag() async {
  final packageInfo = await PackageInfo.fromPlatform();

  final String currentVersion = packageInfo.version;
  final String buildNumber = packageInfo.buildNumber;

  return ("v$currentVersion+$buildNumber");
}

Map<String, dynamic> _formatReleaseInfo(String tagName, String body) {
  return {
    'tag_name': tagName,
    'body': body,
    'html_url': 'https://github.com/lanis-mobile/lanis/releases/tag/$tagName',
  };
}

Future<Map<String, dynamic>?> getReleaseInfo(String? releaseTag) async {
  try {
    final String url = releaseTag != null
        ? '$lanisLoggerBaseUrl/api/release-notes/${Uri.encodeComponent(releaseTag)}'
        : '$lanisLoggerBaseUrl/api/release-notes';
    final response = await Dio().get(url);
    final data = response.data;
    if (data is Map && data['latestVersion'] is String) {
      return _formatReleaseInfo(
        data['latestVersion'] as String,
        data['body'] is String ? data['body'] as String : '',
      );
    }
    return null;
  } on Exception {
    return null;
  }
}

class ReleaseNotesScreen extends StatelessWidget {
  final Map releaseInfo;
  final bool showBack;
  const ReleaseNotesScreen(this.releaseInfo, {super.key, this.showBack = true});

  ///load contributors from markdown by searching for @username patterns
  List<String> getContributors(String markdownString) {
    final RegExp regExp = RegExp(r'@([a-zA-Z0-9_]+)');
    final Iterable<RegExpMatch> matches = regExp.allMatches(markdownString);
    final List<String> contributors = [];
    for (final match in matches) {
      final String contributor = match.group(1)!;
      if (!contributors.contains(contributor)) {
        contributors.add(contributor);
      }
    }
    return contributors;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text("Update ${releaseInfo['tag_name']}"),
        actions: [
          IconButton(
            icon: const Icon(Icons.open_in_browser),
            onPressed: () {
              safeLaunchUrl(
                Uri.parse(releaseInfo['html_url']),
                context: context,
              );
            },
          ),
        ],
        automaticallyImplyLeading: showBack,
      ),
      body: Column(
        children: [
          Expanded(
            child: Markdown(
              data: releaseInfo['body'] ?? AppLocalizations.of(context).error,
              padding: const EdgeInsets.all(16),
              onTapLink: (text, href, title) {
                if (href == null) return;
                safeLaunchUrl(Uri.parse(href), context: context);
              },
            ),
          ),
          Card(
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 4.0),
                  child: Text(
                    AppLocalizations.of(context).contributors,
                    style: Theme.of(context).textTheme.labelLarge,
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(
                    bottom: 8.0,
                    top: 4.0,
                    left: 8.0,
                    right: 8.0,
                  ),
                  child: Wrap(
                    children: getContributors(releaseInfo['body'] ?? '').map((
                      contributor,
                    ) {
                      return Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8.0),
                        child: GestureDetector(
                          onTap: () {
                            safeLaunchUrl(
                              Uri.parse('https://github.com/$contributor'),
                              context: context,
                            );
                          },
                          child: ClipOval(
                            clipBehavior: Clip.antiAliasWithSaveLayer,
                            child: Image.network(
                              'https://github.com/$contributor.png?size=60',
                              fit: BoxFit.cover,
                              width: 60,
                              height: 60,
                            ),
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                ),
              ],
            ),
          ),
          Text(
            AppLocalizations.of(context).becomeContributor,
            style: Theme.of(context).textTheme.labelMedium,
          ),
          const SizedBox(height: 32),
        ],
      ),
      floatingActionButton: showBack
          ? FloatingActionButton.extended(
              heroTag: null,
              onPressed: () => popRootDialog(context),
              icon: const Icon(Icons.done),
              label: Text(AppLocalizations.of(context).done),
            )
          : null,
    );
  }
}

class NewUpdateAvailableDialog extends StatelessWidget {
  const NewUpdateAvailableDialog({
    super.key,
    required this.deviceReleaseTag,
    required this.latestReleaseTag,
    this.releaseInfo,
    this.channel,
  });
  final String deviceReleaseTag;
  final String latestReleaseTag;
  final Map? releaseInfo;
  final UpdateChannel? channel;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      icon: const Icon(Icons.update, size: 56),
      title: Text(AppLocalizations.of(context).updateAvailable),
      content: Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          Text(deviceReleaseTag, style: Theme.of(context).textTheme.bodyLarge),
          const Icon(Icons.arrow_forward),
          Text(latestReleaseTag, style: Theme.of(context).textTheme.bodyLarge),
        ],
      ),
      actions: [
        if (releaseInfo != null)
          TextButton(
            child: Text(AppLocalizations.of(context).info),
            onPressed: () => showDialog(
              context: context,
              builder: (context) => ReleaseNotesScreen(releaseInfo!),
            ),
          ),
        FilledButton(
          onPressed: () {
            Navigator.of(context).pop();
            launchStore(context: context, channel: channel);
          },
          child: Text(AppLocalizations.of(context).install),
        ),
      ],
    );
  }
}

Future<void> launchStore({
  BuildContext? context,
  UpdateChannel? channel,
}) async {
  if (!(Platform.isAndroid || Platform.isIOS)) return;

  final effectiveChannel =
      channel ??
      (Platform.isIOS ? UpdateChannel.appStore : UpdateChannel.playStore);

  if (effectiveChannel == UpdateChannel.izzyOnDroid) {
    await safeLaunchUrl(
      Uri.parse('https://apt.izzysoft.de/fdroid/index/apk/io.github.alessioc42.sph'),
      context: context,
      mode: LaunchMode.externalApplication,
    );
    return;
  }

  if (effectiveChannel == UpdateChannel.github) {
    await safeLaunchUrl(
      Uri.parse('https://github.com/lanis-mobile/lanis/releases/latest'),
      context: context,
      mode: LaunchMode.externalApplication,
    );
    return;
  }

  final storeUri = Uri.parse(
    Platform.isAndroid
        ? "market://details?id=io.github.alessioc42.sph"
        : "https://apps.apple.com/app/id6511247743",
  );
  final opened = await safeLaunchUrl(
    storeUri,
    context: context,
    mode: LaunchMode.externalApplication,
  );
  if (opened) return;
  await safeLaunchUrl(
    Uri.parse(
      Platform.isAndroid
          ? "https://play.google.com/store/apps/details?id=io.github.alessioc42.sph"
          : "https://apps.apple.com/app/id6511247743",
    ),
  );
}
