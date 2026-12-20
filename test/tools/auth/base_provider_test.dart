// Partial port of: tools/auth/base_provider_test.go (missing: TestContext)
//
// Dart futures have no context (Context/SetContext are not ported, see base_provider.dart), so TestContext
// does not apply. Go sets the private fields directly (b.order = 123), here they are constructor arguments.
import 'package:pocketdox/src/tools/auth/auth.dart';
import 'package:pocketdox/src/tools/auth/base_provider.dart';
import 'package:test/test.dart';

void main() {
  test('DisplayName', () {
    final BaseProvider b = BaseProvider();

    expect(b.displayName(), '');

    b.setDisplayName('test');

    expect(b.displayName(), 'test');
  });

  test('Order', () {
    expect(BaseProvider().order(), 0);

    expect(BaseProvider(order: 123).order(), 123);
  });

  test('Logo', () {
    expect(BaseProvider().logo(), '');

    expect(BaseProvider(logo: 'test').logo(), 'test');
  });

  test('PKCE', () {
    final BaseProvider b = BaseProvider();

    expect(b.pkce(), isFalse);

    b.setPKCE(true);

    expect(b.pkce(), isTrue);
  });

  test('Scopes', () {
    final BaseProvider b = BaseProvider();

    expect(b.scopes(), isEmpty);

    b.setScopes(<String>['test1', 'test2']);

    expect(b.scopes().length, 2);
  });

  test('ClientId', () {
    final BaseProvider b = BaseProvider();

    expect(b.clientId(), '');

    b.setClientId('test');

    expect(b.clientId(), 'test');
  });

  test('ClientSecret', () {
    final BaseProvider b = BaseProvider();

    expect(b.clientSecret(), '');

    b.setClientSecret('test');

    expect(b.clientSecret(), 'test');
  });

  test('RedirectURL', () {
    final BaseProvider b = BaseProvider();

    expect(b.redirectURL(), '');

    b.setRedirectURL('test');

    expect(b.redirectURL(), 'test');
  });

  test('AuthURL', () {
    final BaseProvider b = BaseProvider();

    expect(b.authURL(), '');

    b.setAuthURL('test');

    expect(b.authURL(), 'test');
  });

  test('TokenURL', () {
    final BaseProvider b = BaseProvider();

    expect(b.tokenURL(), '');

    b.setTokenURL('test');

    expect(b.tokenURL(), 'test');
  });

  test('UserInfoURL', () {
    final BaseProvider b = BaseProvider();

    expect(b.userInfoURL(), '');

    b.setUserInfoURL('test');

    expect(b.userInfoURL(), 'test');
  });

  test('Extra', () {
    final BaseProvider b = BaseProvider();

    // (Go has a nil map here, the Dart one is empty)
    expect(b.extra(), isEmpty);

    final Map<String, Object?> extra = <String, Object?>{'a': 1, 'b': 2};

    b.setExtra(extra);

    final Map<String, Object?> after = b.extra();

    expect(after, extra);

    // ensure that it was shallow copied
    after['b'] = 3;
    expect(b.extra()['b'], 2, reason: 'Expected extra to remain unchanged');
  });

  test('BuildAuthURL', () {
    final BaseProvider b = BaseProvider(
      authURL: 'authURL_test',
      tokenURL: 'tokenURL_test',
      redirectURL: 'redirectURL_test',
      clientId: 'clientId_test',
      clientSecret: 'clientSecret_test',
      scopes: <String>['test_scope'],
    );

    const String expected =
        'authURL_test?access_type=offline&client_id=clientId_test&prompt=consent&redirect_uri=redirectURL_test&response_type=code&scope=test_scope&state=state_test';
    final String result = b.buildAuthURL('state_test', <AuthCodeOption>[accessTypeOffline, approvalForce]);

    expect(result, expected);
  });

  test('Client', () {
    expect(BaseProvider().client(Token()), isNotNull);
  });

  test('Oauth2Config', () {
    final BaseProvider b = BaseProvider(
      authURL: 'authURL_test',
      tokenURL: 'tokenURL_test',
      redirectURL: 'redirectURL_test',
      clientId: 'clientId_test',
      clientSecret: 'clientSecret_test',
      scopes: <String>['test'],
    );

    final Config result = b.oauth2Config();

    expect(result.redirectURL, b.redirectURL());
    expect(result.clientID, b.clientId());
    expect(result.clientSecret, b.clientSecret());
    expect(result.authURL, b.authURL());
    expect(result.tokenURL, b.tokenURL());
    expect(result.scopes.length, b.scopes().length);
    expect(result.scopes[0], b.scopes()[0]);
  });
}
