// Ported from: plugins/ghupdate/ghupdate.go
// Ported from: plugins/ghupdate/release.go
import 'dart:io';

import '../../cmd/command.dart';
import '../../core/base.dart';
import '../../core/errors.dart';
import '../update/updater.dart';

/// Config defines the config options of the ghupdate plugin.
///
/// NB! This plugin is considered experimental and its config options may change in the future.
class GithubUpdateConfig {
  const GithubUpdateConfig({
    required this.owner,
    required this.repo,
    this.archiveExecutable = 'pocketdox',
    this.baseURL = 'https://api.github.com',
    this.httpClient,
    this.program,
  });

  /// Owner specifies the account owner of the repository.
  ///
  /// (Go has "pocketbase" as the default for it and for [repo]. That would replace this program with the Go one.)
  final String owner;

  /// Repo specifies the name of the repository.
  final String repo;

  /// ArchiveExecutable specifies the name of the executable file in the release archive
  /// (an additional ".exe" check is also performed as a fallback).
  final String archiveExecutable;

  /// BaseURL is the base URL of the GitHub API (or similar compatible)
  /// used to fetch the latest releases information.
  final String baseURL;

  /// The HTTP client to use when fetching and downloading the latest release.
  final HttpClient? httpClient;

  /// The program to replace (default to the one that runs).
  final String? program;
}

/// Registers a command that replaces the current executable with the one from the latest GitHub release.
void registerGithubUpdateCmd(BaseApp app, Command rootCmd, GithubUpdateConfig config) {
  if (config.owner == '' || config.repo == '') throw const AppError('ghupdate needs the owner and the repo');

  final String baseURL = config.baseURL.replaceFirst(RegExp(r'/+$'), '');
  final HttpClient client = config.httpClient ?? HttpClient();
  rootCmd.addCommand(
    newUpdateCommand(
      app,
      currentVersion: rootCmd.version,
      archiveExecutable: config.archiveExecutable,
      httpClient: client,
      program: config.program,
      fetchLatestRelease: () async {
        final Map<String, Object?> data = await fetchReleaseJson(
          client,
          '$baseURL/repos/${config.owner}/${config.repo}/releases/latest',
        );
        return githubRelease(data, config.archiveExecutable);
      },
    ),
  );
}

/// The release of an answer of the GitHub API.
Release githubRelease(Map<String, Object?> data, String archiveExecutable) => Release(
  tag: '${data['tag_name'] ?? ''}',
  // remove the update command note to avoid "stuttering"
  notes: '${data['body'] ?? ''}'.replaceFirst(
    '> _To update the prebuilt executable you can run `./$archiveExecutable update`._',
    '',
  ),
  file: (String suffix) {
    for (final Object? asset in data['assets'] as List<Object?>? ?? const <Object?>[]) {
      if (asset is! Map<String, Object?> || suffix == '' || !'${asset['name']}'.endsWith(suffix)) continue;
      // (the checksum is not in Go's version)
      final String digest = '${asset['digest'] ?? ''}';
      return ReleaseFile(
        '${asset['name']}',
        '${asset['browser_download_url']}',
        sha256: digest.startsWith('sha256:') ? digest.substring(7) : '',
      );
    }
    throw AppError('missing asset containing $suffix');
  },
);
