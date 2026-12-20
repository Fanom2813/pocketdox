// Ported from: tools/auth/auth.go
//
// Not ported: the Context and SetContext methods of Provider; see base_provider.dart.
import 'dart:typed_data';

import '../errors.dart';
import '../http_client.dart';
import '../types/datetime.dart';
import 'apple.dart';
import 'bitbucket.dart';
import 'box.dart';
import 'discord.dart';
import 'facebook.dart';
import 'gitea.dart';
import 'gitee.dart';
import 'github.dart';
import 'gitlab.dart';
import 'google.dart';
import 'instagram.dart';
import 'kakao.dart';
import 'lark.dart';
import 'linear.dart';
import 'livechat.dart';
import 'mailcow.dart';
import 'microsoft.dart';
import 'monday.dart';
import 'notion.dart';
import 'oauth2.dart';
import 'oidc.dart';
import 'patreon.dart';
import 'planningcenter.dart';
import 'spotify.dart';
import 'strava.dart';
import 'trakt.dart';
import 'twitch.dart';
import 'twitter.dart';
import 'vk.dart';
import 'wakatime.dart';
import 'yandex.dart';

export 'apple.dart';
export 'bitbucket.dart';
export 'box.dart';
export 'discord.dart';
export 'facebook.dart';
export 'gitea.dart';
export 'gitee.dart';
export 'github.dart';
export 'gitlab.dart';
export 'google.dart';
export 'instagram.dart';
export 'kakao.dart';
export 'lark.dart';
export 'linear.dart';
export 'livechat.dart';
export 'mailcow.dart';
export 'microsoft.dart';
export 'monday.dart';
export 'notion.dart';
export 'oauth2.dart';
export 'oidc.dart';
export 'patreon.dart';
export 'planningcenter.dart';
export 'spotify.dart';
export 'strava.dart';
export 'trakt.dart';
export 'twitch.dart';
export 'twitter.dart';
export 'vk.dart';
export 'wakatime.dart';
export 'yandex.dart';

/// ProviderFactoryFunc defines a function for initializing a new OAuth2 provider.
typedef ProviderFactoryFunc = Provider Function();

/// Providers defines a map with all of the available OAuth2 providers.
///
/// To register a new provider append a new entry in the map.
final Map<String, ProviderFactoryFunc> providers = <String, ProviderFactoryFunc>{
  nameApple: Apple.new,
  nameBitbucket: Bitbucket.new,
  nameBox: Box.new,
  nameDiscord: Discord.new,
  nameFacebook: Facebook.new,
  nameGitea: Gitea.new,
  nameGitee: Gitee.new,
  nameGithub: Github.new,
  nameGitlab: Gitlab.new,
  nameGoogle: Google.new,
  nameInstagram: Instagram.new,
  nameKakao: Kakao.new,
  nameLark: Lark.new,
  nameLinear: Linear.new,
  nameLivechat: Livechat.new,
  nameMailcow: Mailcow.new,
  nameMicrosoft: Microsoft.new,
  nameMonday: Monday.new,
  nameNotion: Notion.new,
  nameOIDC: OIDC.new,
  '${nameOIDC}2': OIDC.new,
  '${nameOIDC}3': OIDC.new,
  namePatreon: Patreon.new,
  namePlanningcenter: Planningcenter.new,
  nameSpotify: Spotify.new,
  nameStrava: Strava.new,
  nameTrakt: Trakt.new,
  nameTwitch: Twitch.new,
  nameTwitter: Twitter.new,
  nameVK: VK.new,
  nameWakatime: Wakatime.new,
  nameYandex: Yandex.new,
};

/// NewProviderByName returns a new preconfigured provider instance by its name identifier.
Provider newProviderByName(String name) => (providers[name] ?? (throw MessageException('missing provider $name')))();

/// Provider defines a common interface for an OAuth2 client.
abstract interface class Provider {
  /// Logo returns the SVG of the provider logo.
  String logo();

  /// Order returns the sorting order of the provider usually used in the auth methods list response.
  int order();

  /// HTTPClient returns the client that sends the requests of the provider.
  HTTPClient httpClient();

  /// SetHTTPClient assigns another client to the current provider (Go has one in the context).
  void setHTTPClient(HTTPClient client);

  /// PKCE indicates whether the provider can use the PKCE flow.
  bool pkce();

  /// SetPKCE toggles the state whether the provider can use the PKCE flow or not.
  void setPKCE(bool enable);

  /// DisplayName usually returns provider name as it is officially written
  /// and it could be used directly in the UI.
  String displayName();

  /// SetDisplayName sets the provider's display name.
  void setDisplayName(String displayName);

  /// Scopes returns the provider access permissions that will be requested.
  List<String> scopes();

  /// SetScopes sets the provider access permissions that will be requested later.
  void setScopes(List<String> scopes);

  /// ClientId returns the provider client's app ID.
  String clientId();

  /// SetClientId sets the provider client's ID.
  void setClientId(String clientId);

  /// ClientSecret returns the provider client's app secret.
  String clientSecret();

  /// SetClientSecret sets the provider client's app secret.
  void setClientSecret(String secret);

  /// RedirectURL returns the end address to redirect the user
  /// going through the OAuth flow.
  String redirectURL();

  /// SetRedirectURL sets the provider's RedirectURL.
  void setRedirectURL(String url);

  /// AuthURL returns the provider's authorization service url.
  String authURL();

  /// SetAuthURL sets the provider's AuthURL.
  void setAuthURL(String url);

  /// TokenURL returns the provider's token exchange service url.
  String tokenURL();

  /// SetTokenURL sets the provider's TokenURL.
  void setTokenURL(String url);

  /// UserInfoURL returns the provider's user info api url.
  String userInfoURL();

  /// SetUserInfoURL sets the provider's UserInfoURL.
  void setUserInfoURL(String url);

  /// Extra returns a shallow copy of any custom config data
  /// that the provider may need.
  Map<String, Object?> extra();

  /// SetExtra updates the provider's custom config data.
  void setExtra(Map<String, Object?> data);

  /// Client returns an http client using the provided token.
  HTTPClient client(Token token);

  /// BuildAuthURL returns a URL to the provider's consent page
  /// that asks for permissions for the required scopes explicitly.
  String buildAuthURL(String state, [List<AuthCodeOption> opts]);

  /// FetchToken converts an authorization code to token.
  Future<Token> fetchToken(String code, [List<AuthCodeOption> opts]);

  /// FetchRawUserInfo requests and marshalizes into `result` the
  /// the OAuth user api response.
  Future<Uint8List> fetchRawUserInfo(Token token);

  /// FetchAuthUser is similar to FetchRawUserInfo, but normalizes and
  /// marshalizes the user api response into a standardized AuthUser struct.
  Future<AuthUser> fetchAuthUser(Token token);
}

/// AuthUser defines a standardized OAuth2 user data structure.
class AuthUser {
  AuthUser({
    DateTimeValue? expiry,
    Map<String, Object?>? rawUser,
    this.id = '',
    this.name = '',
    this.username = '',
    this.avatarURL = '',
    this.accessToken = '',
    this.refreshToken = '',
    this.email = '',
  }) : expiry = expiry ?? DateTimeValue.zero,
       rawUser = rawUser ?? <String, Object?>{};

  /// What all providers do: the user fields, with the values of [token].
  factory AuthUser.fromToken(
    Token token,
    Map<String, Object?> rawUser, {
    required String id,
    String name = '',
    String username = '',
    String avatarURL = '',
    String email = '',
  }) => AuthUser(
    expiry: token.expiry == null ? null : DateTimeValue(token.expiry!),
    rawUser: rawUser,
    id: id,
    name: name,
    username: username,
    avatarURL: avatarURL,
    accessToken: token.accessToken,
    refreshToken: token.refreshToken,
    email: email,
  );

  DateTimeValue expiry;
  Map<String, Object?> rawUser;
  String id;
  String name;
  String username;
  String avatarURL;
  String accessToken;
  String refreshToken;

  /// The VERIFIED OAuth2 account email.
  ///
  /// It must be empty if the provider is not able to verify the email ownership.
  String email;

  /// deprecated: use [avatarURL] instead
  String avatarUrl = '';

  Map<String, Object?> toJson() => <String, Object?>{
    'expiry': expiry,
    'rawUser': rawUser,
    'id': id,
    'name': name,
    'username': username,
    'avatarURL': avatarURL,
    'accessToken': accessToken,
    'refreshToken': refreshToken,
    'email': email,
    'avatarUrl': avatarURL, // ensure that the legacy field is populated
  };
}
