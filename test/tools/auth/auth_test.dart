// Ported from: tools/auth/auth_test.go
import 'package:pocketdox/src/tools/auth/auth.dart';
import 'package:test/test.dart';

void main() {
  test('ProvidersCount', () {
    const int expected = 32;

    expect(providers.length, expected);
  });

  test('NewProviderByName invalid', () {
    expect(() => newProviderByName('invalid'), throwsA(anything));
  });

  final List<(String, String, bool Function(Provider))> scenarios = <(String, String, bool Function(Provider))>[
    ('nameGoogle', nameGoogle, (Provider p) => p is Google),
    ('nameFacebook', nameFacebook, (Provider p) => p is Facebook),
    ('nameGithub', nameGithub, (Provider p) => p is Github),
    ('nameGitlab', nameGitlab, (Provider p) => p is Gitlab),
    ('nameTwitter', nameTwitter, (Provider p) => p is Twitter),
    ('nameDiscord', nameDiscord, (Provider p) => p is Discord),
    ('nameMicrosoft', nameMicrosoft, (Provider p) => p is Microsoft),
    ('nameSpotify', nameSpotify, (Provider p) => p is Spotify),
    ('nameKakao', nameKakao, (Provider p) => p is Kakao),
    ('nameTwitch', nameTwitch, (Provider p) => p is Twitch),
    ('nameStrava', nameStrava, (Provider p) => p is Strava),
    ('nameGitee', nameGitee, (Provider p) => p is Gitee),
    ('nameLivechat', nameLivechat, (Provider p) => p is Livechat),
    ('nameGitea', nameGitea, (Provider p) => p is Gitea),
    ('nameOIDC', nameOIDC, (Provider p) => p is OIDC),
    ('nameApple', nameApple, (Provider p) => p is Apple),
    ('nameInstagram', nameInstagram, (Provider p) => p is Instagram),
    ('nameVK', nameVK, (Provider p) => p is VK),
    ('nameYandex', nameYandex, (Provider p) => p is Yandex),
    ('namePatreon', namePatreon, (Provider p) => p is Patreon),
    ('nameMailcow', nameMailcow, (Provider p) => p is Mailcow),
    ('nameBitbucket', nameBitbucket, (Provider p) => p is Bitbucket),
    ('namePlanningcenter', namePlanningcenter, (Provider p) => p is Planningcenter),
    ('nameNotion', nameNotion, (Provider p) => p is Notion),
    ('nameMonday', nameMonday, (Provider p) => p is Monday),
    ('nameWakatime', nameWakatime, (Provider p) => p is Wakatime),
    ('nameBox', nameBox, (Provider p) => p is Box),
    ('nameLinear', nameLinear, (Provider p) => p is Linear),
    ('nameTrakt', nameTrakt, (Provider p) => p is Trakt),
    ('nameLark', nameLark, (Provider p) => p is Lark),
    ('nameOIDC2', '${nameOIDC}2', (Provider p) => p is OIDC),
    ('nameOIDC3', '${nameOIDC}3', (Provider p) => p is OIDC),
  ];

  for (final (String label, String name, bool Function(Provider) isExpected) in scenarios) {
    test('NewProviderByName $label', () {
      final Provider p = newProviderByName(name);

      expect(isExpected(p), isTrue, reason: 'Expected to be instance of the $label provider, got ${p.runtimeType}');
    });
  }
}
