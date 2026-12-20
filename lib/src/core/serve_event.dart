// Partial port of: core/events.go (the ServeEvent)
//
// Go hands out the *http.Server, the listener and the ACME manager. Dox owns these, so the event gives
// the router and the settings that the Dox server starts with.
import 'dart:async';

import 'package:pocketdox/src/serve.dart' show ServeConfig;
import '../tools/router/router.dart';
import 'base.dart';
import 'event_request.dart';
import 'events.dart';
import 'record_model.dart';

class ServeEvent extends AppEvent {
  late Router<RequestEvent> router;

  /// The address (host:port) of the app. The server already has it, so a change does nothing.
  String addr = '';

  /// The options of the server.
  ServeConfig config = const ServeConfig();

  /// InstallerFunc is the "installer" function that is called after
  /// successful server tcp bind but only if there is no explicit
  /// superuser record created yet.
  ///
  /// It runs without holding up the start, and its default value is [defaultInstallerFunc].
  ///
  /// It receives a system superuser record as argument that you can use to generate
  /// a short-lived auth token (e.g. systemSuperuser.newStaticAuthToken(30 * time.Minute))
  /// and concatenate it as query param for your installer page
  /// (if you are using the client-side SDKs, you can then load the
  /// token with pb.authStore.save(token) and perform any Web API request
  /// e.g. creating a new superuser).
  ///
  /// Set it to null if you want to skip the installer.
  FutureOr<void> Function(App app, Record systemSuperuser, String baseURL)? installerFunc;

  /// Directories with extra scripts and styles for the Dashboard.
  List<UIExtension> uiExtensions = <UIExtension>[];

  /// Prints the start message. Null means no message.
  void Function(String baseURL)? startBannerFunc;
}

class UIExtension {
  UIExtension(this.name, this.dir);

  /// Name is the unique name of the extension, it is part of its URL.
  final String name;

  /// The directory with the main.js and main.css files.
  final String dir;
}
