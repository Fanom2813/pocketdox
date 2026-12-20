// Ported from: apis/internal/systemui/systemui.go
//
// Special system UI pages (currently mostly for the "All-in-one" OAuth2 redirect handler)
// that are always available, also without the Dashboard files.
//
// Go renders its html/template files. These pages have only a few plain values, so they are Dart strings.
import 'dart:io';

import 'package:pocketdox/src/tools/template/escape.dart' show goHtmlEscape;
import 'package:pocketdox/src/ui/ui.dart';

/// The stylesheet of the Dashboard, or an empty string without one. It is looked up once.
final Future<String> _indexCSS = () async {
  try {
    final List<String> names = await dashboard?.names('assets') ?? const <String>[];
    final List<String> matches = names.where(_indexCSSName.hasMatch).toList();
    return matches.length == 1 ? '/_/assets/${matches.single}' : '';
  } on FileSystemException {
    return '';
  }
}();

final RegExp _indexCSSName = RegExp(r'^index.*\.css$');

Future<String> _layout(String pageTitle, String body) async {
  final String css = await _indexCSS;
  final String link = css == ''
      ? ''
      : '\n    <link rel="stylesheet" type="text/css" href="${goHtmlEscape(css)}">\n    ';
  return '''
<!DOCTYPE html>
<html>
<head>
    <meta charset="utf-8">
    <meta name="viewport" content="width=device-width, initial-scale=1">
    <title>${goHtmlEscape(pageTitle)}</title>

    
    $link
</head>
<body>
    $body
</body>
</html>
''';
}

Future<String> renderOAuth2RedirectConfirm({
  required String pageTitle,
  required String state,
  required String key,
  required String redirectIP,
  required String connectionIP,
}) => _layout(pageTitle, '''

<div class="wrapper p-base txt-center">
    <h3>${goHtmlEscape(pageTitle)}</h3>

    <main class="m-t-base txt-lg">
        <p>We need an extra confirmation to ensure that it was you who initiated the request.</p>
        <p>The client IP (<strong>${goHtmlEscape(connectionIP)}</strong>) that started the authentication is different from the one that was just authorized (<strong>${goHtmlEscape(redirectIP)}</strong>).</p>
        <p><strong>If you don't recognize the above IP addresses, please cancel the authentication.</strong></p>
    </main>

    <form action="/api/oauth2-redirect/confirm" method="POST" class="wrapper sm m-t-base">
        <input type="hidden" name="state" value="${goHtmlEscape(state)}">
        <div><button type="submit" name="key" value="${goHtmlEscape(key)}" class="btn lg block">Confirm authentication</button></div>
        <br>
        <div><button type="submit" class="btn lg block transparent danger">Cancel authentication</button></div>
    </nav>
</div>
''');

Future<String> renderOAuth2RedirectSuccess({required String pageTitle}) =>
    _closePage(pageTitle, 'You can close this window and go back to the app.');

Future<String> renderOAuth2RedirectFailure({required String pageTitle}) =>
    _closePage(pageTitle, 'You can close this window and go back to the app to try again.');

Future<String> _closePage(String pageTitle, String text) => _layout(pageTitle, '''

<div class="wrapper p-base txt-center">
    <h3>${goHtmlEscape(pageTitle)}</h3>
    <main class="m-t-base txt-lg">
        <p>$text</p>
    </main>
    <script>window.close()</script>
</div>
''');
