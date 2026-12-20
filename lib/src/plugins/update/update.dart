// Ported from: plugins/update/update.go
// Ported from: plugins/update/release.go
import 'dart:convert';
import 'dart:io';

import '../../cmd/command.dart';
import '../../core/base.dart';
import '../../core/errors.dart';
import 'updater.dart';

/// Config defines the config options of the update plugin.
class UpdateConfig {
  const UpdateConfig({
    required this.baseURL,
    required this.project,
    required this.repository,
    this.channel = '',
    this.archiveExecutable = '',
    this.httpClient,
    this.program,
  });

  /// BaseURL is the base URL of the BugStage host (or similar compatible)
  /// used to fetch the latest releases information.
  final String baseURL;

  /// Project specifies the project name of the repository.
  final String project;

  /// Repository specifies the name of the repository.
  final String repository;

  /// Channel specifies the name of the release channel to check.
  ///
  /// If not set will look for the latest semver release from any channel.
  final String channel;

  /// ArchiveExecutable specifies the name of the executable file in the release archive
  /// (default to the same value as in [repository]; an additional ".exe" check is also performed as a fallback).
  final String archiveExecutable;

  /// The HTTP client to use when fetching and downloading the latest release.
  final HttpClient? httpClient;

  /// The program to replace (default to the one that runs).
  final String? program;
}

/// Registers a command that replaces the current executable with the one from the latest BugStage release.
///
/// Note that it expects the fetched release to have file(s) with names that end like in [archiveSuffix].
void registerUpdateCmd(BaseApp app, Command rootCmd, UpdateConfig config) {
  if (config.baseURL == '') {
    throw const AppError('update.Config.BaseURL is required and needs to point to a BugStage instance');
  }
  if (config.project == '') throw const AppError('update.Config.Project is required');
  if (config.repository == '') throw const AppError('update.Config.Repository is required');

  final String baseURL = config.baseURL.replaceFirst(RegExp(r'/+$'), '');
  final HttpClient client = config.httpClient ?? HttpClient();
  rootCmd.addCommand(
    newUpdateCommand(
      app,
      currentVersion: rootCmd.version,
      archiveExecutable: config.archiveExecutable == '' ? config.repository : config.archiveExecutable,
      httpClient: client,
      program: config.program,
      fetchLatestRelease: () async {
        final StringBuffer filter = StringBuffer(
          'channel.repository.name=${jsonEncode(config.repository)} && '
          'channel.repository.project.name=${jsonEncode(config.project)}',
        );
        if (config.channel != '') filter.write(' && channel.name=${jsonEncode(config.channel)}');
        final String query = Uri(
          queryParameters: <String, String>{
            'perPage': '1',
            'skipTotal': '1',
            'sort': '-semver',
            'filter': '$filter',
          },
        ).query;
        final Map<String, Object?> data = await fetchReleaseJson(
          client,
          '$baseURL/api/collections/releases/records?$query',
        );
        final Object? items = data['items'];
        if (items is! List<Object?> || items.isEmpty) throw const AppError('no releases found');
        return bugStageRelease(baseURL, items.first! as Map<String, Object?>);
      },
    ),
  );
}

/// The release of a record of the "releases" collection.
Release bugStageRelease(String baseURL, Map<String, Object?> data) => Release(
  tag: '${data['tag'] ?? ''}',
  notes: '${data['content'] ?? ''}',
  file: (String suffix) {
    for (final Object? name in data['files'] as List<Object?>? ?? const <Object?>[]) {
      if (suffix != '' && '$name'.endsWith(suffix)) {
        final String path = <Object?>[data['collectionName'], data['id'], name]
            .map((Object? s) => Uri.encodeComponent('$s'))
            .join('/');
        return ReleaseFile('$name', '$baseURL/api/files/$path');
      }
    }
    throw AppError('failed to find release file ending with "$suffix"');
  },
);
