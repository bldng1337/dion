import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:awesome_extensions/awesome_extensions.dart';
import 'package:dionysos/service/applinks.dart';
import 'package:dionysos/service/extension.dart'
    hide
        Alignment,
        ContainerType,
        CrossAxisAlignment,
        EdgeInsets,
        MainAxisAlignment,
        MainAxisSize,
        StackFit,
        TextStyle,
        WrapAlignment;
import 'package:dionysos/service/network.dart';
import 'package:dionysos/utils/design_tokens.dart';
import 'package:dionysos/utils/log.dart';
import 'package:dionysos/utils/open_url.dart';
import 'package:dionysos/utils/safe_set_state.dart';
import 'package:dionysos/utils/service.dart';
import 'package:dionysos/widgets/buttons/iconbutton.dart';
import 'package:dionysos/widgets/buttons/textbutton.dart';
import 'package:dionysos/widgets/dialog.dart';
import 'package:dionysos/widgets/dion_textbox.dart';
import 'package:dionysos/widgets/progress.dart';
import 'package:flutter/material.dart'
    show Dialog, FocusNode, Icons, LinearProgressIndicator, TextInputType;
import 'package:flutter/widgets.dart';
import 'package:flutter_dispose_scope/flutter_dispose_scope.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pointycastle/digests/sha256.dart' show SHA256Digest;
import 'package:rdion_runtime/rdion_runtime.dart' as rust;
import 'package:rhttp/rhttp.dart';
import 'package:url_launcher/url_launcher.dart';

/// Stateless router that displays the appropriate authentication dialog
/// based on the account's authentication data type.
class AuthDialog extends StatelessWidget {
  final Account account;
  const AuthDialog({super.key, required this.account});

  @override
  Widget build(BuildContext context) {
    return account.authData.when(
      cookie: (loginpage, logonpage) => CookieAuthDialog(account: account),
      apiKey: () => ApiKeyAuthDialog(account: account),
      userPass: () => UserPassAuthDialog(account: account),
      oAuth: (authorizationUrl, tokenUrl, clientId, clientSecret, scope) =>
          OAuthAuthDialog(account: account),
    );
  }
}

/// Dialog for API key authentication.
class ApiKeyAuthDialog extends StatefulWidget {
  final Account account;
  const ApiKeyAuthDialog({super.key, required this.account});

  @override
  State<ApiKeyAuthDialog> createState() => _ApiKeyAuthDialogState();
}

class _ApiKeyAuthDialogState extends State<ApiKeyAuthDialog>
    with StateDisposeScopeMixin {
  late final TextEditingController _apiKeyController = TextEditingController()
    ..disposedBy(scope);
  String? _error;

  void _handleSubmit() {
    final key = _apiKeyController.text.trim();
    if (key.isEmpty) {
      setState(() => _error = 'API Key cannot be empty');
      return;
    }
    Navigator.of(context).pop(rust.AuthCreds.apiKey(key: key));
  }

  @override
  Widget build(BuildContext context) {
    return DionAlertDialog(
      title: Text('API Key Authentication', style: context.titleLarge),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Enter your API key for ${widget.account.extension.name}',
              style: context.bodyMedium,
            ),
            const SizedBox(height: DionSpacing.sm),
            Text('Domain: ${widget.account.domain}', style: context.bodyMedium),
            const SizedBox(height: DionSpacing.lg),
            DionTextbox(
              controller: _apiKeyController,
              autofocus: true,
              keyboardType: TextInputType.visiblePassword,
              onSubmitted: (_) => _handleSubmit(),
            ),
            if (_error != null) ...[
              const SizedBox(height: DionSpacing.sm),
              Text(
                _error!,
                style: context.bodySmall?.copyWith(
                  color: context.theme.colorScheme.error,
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        DionTextbutton(
          child: const Text('Cancel'),
          onPressed: () => Navigator.of(context).pop(),
        ),
        DionTextbutton(
          onPressed: _handleSubmit,
          child: const Text('Authenticate'),
        ),
      ],
    );
  }
}

/// Dialog for username/password authentication.
class UserPassAuthDialog extends StatefulWidget {
  final Account account;
  const UserPassAuthDialog({super.key, required this.account});

  @override
  State<UserPassAuthDialog> createState() => _UserPassAuthDialogState();
}

class _UserPassAuthDialogState extends State<UserPassAuthDialog>
    with StateDisposeScopeMixin {
  late final TextEditingController _usernameController = TextEditingController()
    ..disposedBy(scope);
  late final TextEditingController _passwordController = TextEditingController()
    ..disposedBy(scope);
  late final FocusNode _passwordFocusNode = FocusNode()..disposedBy(scope);
  String? _error;

  void _handleSubmit() {
    final username = _usernameController.text.trim();
    final password = _passwordController.text;

    if (username.isEmpty || password.isEmpty) {
      setState(() => _error = 'Username and password cannot be empty');
      return;
    }

    Navigator.of(context)
        .pop(rust.AuthCreds.userPass(username: username, password: password));
  }

  @override
  Widget build(BuildContext context) {
    return DionAlertDialog(
      title: Text('Login', style: context.titleLarge),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Login to ${widget.account.extension.name}',
              style: context.bodyMedium,
            ),
            const SizedBox(height: DionSpacing.sm),
            Text('Domain: ${widget.account.domain}', style: context.bodyMedium),
            const SizedBox(height: DionSpacing.lg),
            Text('Username', style: context.bodySmall),
            const SizedBox(height: DionSpacing.xs),
            DionTextbox(
              controller: _usernameController,
              autofocus: true,
              keyboardType: TextInputType.emailAddress,
              onSubmitted: (_) => _passwordFocusNode.requestFocus(),
            ),
            const SizedBox(height: DionSpacing.md),
            Text('Password', style: context.bodySmall),
            const SizedBox(height: DionSpacing.xs),
            DionTextbox(
              controller: _passwordController,
              focusNode: _passwordFocusNode,
              obscureText: true,
              onSubmitted: (_) => _handleSubmit(),
            ),
            if (_error != null) ...[
              const SizedBox(height: DionSpacing.sm),
              Text(
                _error!,
                style: context.bodySmall?.copyWith(
                  color: context.theme.colorScheme.error,
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        DionTextbutton(
          child: const Text('Cancel'),
          onPressed: () => Navigator.of(context).pop(),
        ),
        DionTextbutton(onPressed: _handleSubmit, child: const Text('Login')),
      ],
    );
  }
}

/// Dialog for OAuth authentication.
class OAuthAuthDialog extends StatefulWidget {
  final Account account;
  const OAuthAuthDialog({super.key, required this.account});

  @override
  State<OAuthAuthDialog> createState() => _OAuthAuthDialogState();
}

class _OAuthAuthDialogState extends State<OAuthAuthDialog>
    with StateDisposeScopeMixin {
  bool _loading = false;
  String? _error;
  StreamSubscription<Uri>? _callbackSub;

  Future<void> _handleOAuth() async {
    final authData = widget.account.authData;
    if (authData is! rust.AuthData_OAuth) return;

    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final appLinks = locate<AppLinksService>();

      // Build callback URL
      final callbackUrl = Uri(
        scheme: AppLinksService.customScheme,
        host: widget.account.domain,
        path: '/oauth',
      );

      // Binds the callback to this attempt: a dion:// link anyone can open
      // must not be able to sign the account in to someone else's grant.
      final state = _randomToken();
      final codeVerifier = _randomToken();
      final codeChallenge = _base64UrlNoPad(
        SHA256Digest().process(utf8.encode(codeVerifier)),
      );
      final usesCode = authData.tokenUrl != null;

      // A retry must not leave the previous attempt's listener around, or
      // one callback would complete (and pop) the dialog twice.
      await _callbackSub?.cancel();
      // Cancelled on retry and by the dispose scope.
      // ignore: cancel_subscriptions
      final sub = appLinks.linkStream.listen((uri) async {
        if (uri.scheme != AppLinksService.customScheme ||
            uri.host != widget.account.domain ||
            uri.path != '/oauth') {
          return;
        }
        try {
          await _handleCallback(
            authData,
            uri,
            callbackUrl,
            state,
            codeVerifier,
          );
        } catch (e) {
          safeSetState(() {
            _error = 'OAuth error: $e';
            _loading = false;
          });
        }
      });
      _callbackSub = sub..disposedBy(scope);

      final authUri = Uri.parse(authData.authorizationUrl);
      final authUriWithCallback = authUri.replace(
        queryParameters: {
          ...authUri.queryParameters,
          if (usesCode) 'redirect_uri': callbackUrl.toString(),
          'client_id': authData.clientId,
          'response_type': usesCode ? 'code' : 'token',
          'state': state,
          if (authData.scope case final scope?) 'scope': scope,
          if (usesCode) ...{
            'code_challenge': codeChallenge,
            'code_challenge_method': 'S256',
          },
        },
      );
      final success = await openExternalUrl(
        authUriWithCallback.toString(),
        mode: LaunchMode.externalApplication,
      );

      if (!success) {
        safeSetState(() {
          _error = 'Failed to launch OAuth URL';
          _loading = false;
        });
      }
    } catch (e) {
      safeSetState(() {
        _error = 'OAuth error: $e';
        _loading = false;
      });
    }
  }

  Future<void> _handleCallback(
    rust.AuthData_OAuth authData,
    Uri uri,
    Uri callbackUrl,
    String state,
    String codeVerifier,
  ) async {
    final fragment = uri.fragment.isNotEmpty
        ? Uri.splitQueryString(uri.fragment)
        : const <String, String>{};
    String? param(String name) => uri.queryParameters[name] ?? fragment[name];

    final returned = param('state');
    final implicit = authData.tokenUrl == null;
    if (returned != state && !(implicit && returned == null)) {
      logger.w('Ignoring an OAuth callback that does not match the request');
      return;
    }

    final error = param('error');
    if (error != null) {
      safeSetState(() {
        _error = 'Authorization failed: ${param('error_description') ?? error}';
        _loading = false;
      });
      return;
    }

    if (authData.tokenUrl != null) {
      final code = param('code');
      if (code == null) {
        safeSetState(() {
          _error = 'Authorization code not found in callback';
          _loading = false;
        });
        return;
      }
      final response = await locate<NetworkService>().client.post(
        authData.tokenUrl!,
        body: HttpBody.form({
          'grant_type': 'authorization_code',
          'client_id': authData.clientId,
          if (authData.clientSecret != null)
            'client_secret': authData.clientSecret!,
          'redirect_uri': callbackUrl.toString(),
          'code': code,
          'code_verifier': codeVerifier,
        }),
        headers: const HttpHeaders.map({
          HttpHeaderName.accept: 'application/json',
        }),
      );
      final json = response.bodyToJson;
      _complete(
        json['access_token']?.toString(),
        json['refresh_token']?.toString(),
        json['expires_in']?.toString(),
        'Failed to obtain access token from token endpoint',
      );
      return;
    }
    _complete(
      param('access_token'),
      param('refresh_token'),
      param('expires_in'),
      'Failed to extract access token from callback',
    );
  }

  static String _base64UrlNoPad(List<int> bytes) =>
      base64Url.encode(bytes).replaceAll('=', '');

  static String _randomToken() {
    final random = Random.secure();
    return _base64UrlNoPad(List<int>.generate(32, (_) => random.nextInt(256)));
  }

  void _complete(
    String? accessToken,
    String? refreshToken,
    String? expiresIn,
    String missingTokenError,
  ) {
    if (!mounted) return;
    if (accessToken == null) {
      setState(() {
        _error = missingTokenError;
        _loading = false;
      });
      return;
    }
    // expires_in is relative seconds; the runtime stores an absolute unix
    // timestamp in seconds.
    final seconds = expiresIn != null ? num.tryParse(expiresIn)?.toInt() : null;
    final expiresAt = seconds != null
        ? DateTime.now().millisecondsSinceEpoch ~/ 1000 + seconds
        : null;
    Navigator.of(context).pop(
      rust.AuthCreds.oAuth(
        accessToken: accessToken,
        refreshToken: refreshToken,
        expiresAt: expiresAt,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return DionAlertDialog(
      title: Text('OAuth Authentication', style: context.titleLarge),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Authorize ${widget.account.extension.name}',
              style: context.bodyMedium,
            ),
            const SizedBox(height: DionSpacing.sm),
            Text('Domain: ${widget.account.domain}', style: context.bodyMedium),
            const SizedBox(height: DionSpacing.lg),
            if (_loading)
              const Center(
                child: Padding(
                  padding: EdgeInsets.all(DionSpacing.xl),
                  child: DionProgressBar(),
                ),
              )
            else if (_error != null)
              Container(
                padding: const EdgeInsets.all(DionSpacing.md),
                decoration: BoxDecoration(
                  color: context.theme.colorScheme.errorContainer,
                  borderRadius: BorderRadius.circular(DionRadius.sm),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.error_outline,
                      color: context.theme.colorScheme.error,
                      size: 20,
                    ),
                    const SizedBox(width: DionSpacing.sm),
                    Expanded(
                      child: Text(
                        _error!,
                        style: context.bodyMedium?.copyWith(
                          color: context.theme.colorScheme.onErrorContainer,
                        ),
                      ),
                    ),
                  ],
                ),
              )
            else
              Text(
                "Click below to authorize this app via OAuth. You will be redirected to the provider's website.",
                style: context.bodyMedium,
              ),
          ],
        ),
      ),
      // Cancel stays available while waiting: the browser flow may never
      // call back (closed tab, denied consent without a redirect).
      actions: [
        DionTextbutton(
          child: const Text('Cancel'),
          onPressed: () => Navigator.of(context).pop(),
        ),
        if (!_loading)
          DionTextbutton(
            onPressed: _handleOAuth,
            child: Text(_error == null ? 'Authorize' : 'Retry'),
          ),
      ],
    );
  }
}

/// Dialog for unsupported authentication types.
class UnsupportedAuthDialog extends StatelessWidget {
  final Account account;
  final String authType;
  const UnsupportedAuthDialog({
    super.key,
    required this.account,
    required this.authType,
  });

  @override
  Widget build(BuildContext context) {
    return DionAlertDialog(
      title: Text('Authentication Required', style: context.titleLarge),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Extension: ${account.extension.name}',
              style: context.bodyMedium,
            ),
            const SizedBox(height: DionSpacing.sm),
            Text('Domain: ${account.domain}', style: context.bodyMedium),
            const SizedBox(height: DionSpacing.lg),
            Container(
              padding: const EdgeInsets.all(DionSpacing.md),
              decoration: BoxDecoration(
                color: context.theme.colorScheme.errorContainer,
                borderRadius: BorderRadius.circular(DionRadius.sm),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.warning_amber_rounded,
                    color: context.theme.colorScheme.error,
                    size: 20,
                  ),
                  const SizedBox(width: DionSpacing.sm),
                  Expanded(
                    child: Text(
                      '$authType authentication is not yet supported.',
                      style: context.bodyMedium?.copyWith(
                        color: context.theme.colorScheme.onErrorContainer,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [
        DionTextbutton(
          child: const Text('Close'),
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }
}

class CookieAuthDialog extends StatefulWidget {
  final Account account;
  const CookieAuthDialog({super.key, required this.account});

  @override
  State<CookieAuthDialog> createState() => _CookieAuthDialogState();
}

class _CookieAuthDialogState extends State<CookieAuthDialog> {
  static const String _androidChromeUserAgent =
      'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) '
      'Chrome/138.0.0.0 Mobile Safari/537.36';

  static const _signInChecks = 6;
  static const _signInRetryDelay = Duration(seconds: 1);

  late final rust.AuthData_Cookie _authData;
  WebViewEnvironment? _webViewEnvironment;
  bool _environmentReady = false;
  bool _processing = false;
  bool _done = false;
  int _checkGeneration = 0;
  int _progress = 0;
  String? _error;

  @override
  void initState() {
    super.initState();
    final authData = widget.account.authData;
    _authData = authData is rust.AuthData_Cookie
        ? authData
        : const rust.AuthData_Cookie(loginpage: '', logonpage: '');
    _initEnvironment();
  }

  Future<void> _initEnvironment() async {
    // Only Windows (WebView2) needs an environment. Its default data folder
    // sits next to the executable, which is read-only under Program Files and
    // fails the webview, so it gets one in the app's support directory.
    if (Platform.isWindows) {
      try {
        final support = await getApplicationSupportDirectory();
        _webViewEnvironment = await WebViewEnvironment.create(
          settings: WebViewEnvironmentSettings(
            userDataFolder:
                '${support.absolute.path}${Platform.pathSeparator}'
                'webview',
          ),
        );
      } catch (e, stack) {
        logger.e(
          'Failed to create the webview environment',
          error: e,
          stackTrace: stack,
        );
        safeSetState(() => _error = 'The browser could not be started: $e');
      }
    }
    safeSetState(() => _environmentReady = true);
  }

  @override
  void dispose() {
    _webViewEnvironment?.dispose();
    super.dispose();
  }

  bool _isLogonPage(WebUri url) {
    final current = Uri.tryParse(url.toString());
    final target = Uri.tryParse(_authData.logonpage);
    if (current == null || target == null) {
      return url.toString().startsWith(_authData.logonpage);
    }
    return current.host == target.host && current.path == target.path;
  }

  Future<void> _checkSignedIn(WebUri? url) async {
    if (_done || url == null || !_isLogonPage(url)) return;
    final generation = ++_checkGeneration;
    safeSetState(() {
      _processing = true;
      _error = null;
    });
    String? error;
    for (var attempt = 0; attempt < _signInChecks; attempt++) {
      if (attempt > 0) await Future<void>.delayed(_signInRetryDelay);
      if (!mounted || _done || generation != _checkGeneration) return;
      try {
        final creds = await _collectCookies();
        if (creds == null) {
          error = 'No cookies were set after signing in.';
          continue;
        }
        if (await widget.account.validate(creds) == null) {
          error = 'Not signed in yet.';
          continue;
        }
        if (!mounted || _done) return;
        _done = true;
        Navigator.of(context).pop(creds);
        return;
      } catch (e) {
        error = 'Failed to retrieve cookies: $e';
      }
    }
    if (generation != _checkGeneration) return;
    safeSetState(() {
      _error = error;
      _processing = false;
    });
  }

  Future<rust.AuthCreds?> _collectCookies() async {
    final cookieManager = CookieManager.instance(
      webViewEnvironment: _webViewEnvironment,
    );
    final Map<String, List<String>> cookies = {};
    for (final page in [_authData.loginpage, _authData.logonpage]) {
      if (page.isEmpty) continue;
      final pageCookies = await cookieManager.getCookies(url: WebUri(page));
      for (final cookie in pageCookies) {
        final value = cookie.value;
        final valueStr = value == null ? '' : value.toString();
        final list = cookies.putIfAbsent(cookie.name, () => <String>[]);
        if (!list.contains(valueStr)) list.add(valueStr);
      }
    }
    return cookies.isEmpty ? null : rust.AuthCreds.cookies(cookies: cookies);
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.of(context).size;
    return Dialog(
      insetPadding: EdgeInsets.zero,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(DionRadius.sm)),
      ),
      child: SizedBox(
        width: size.width * 0.85,
        height: size.height * 0.85,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                DionSpacing.lg,
                DionSpacing.md,
                DionSpacing.xs,
                DionSpacing.xs,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('Sign in', style: context.titleLarge),
                        Text(widget.account.domain, style: context.bodySmall),
                      ],
                    ),
                  ),
                  DionIconbutton(
                    tooltip: 'Close',
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            if (_environmentReady && _progress > 0 && _progress < 100)
              LinearProgressIndicator(value: _progress / 100),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: DionSpacing.lg),
                child: Text(
                  _error!,
                  style: context.bodySmall?.copyWith(
                    color: context.theme.colorScheme.error,
                  ),
                ),
              ),
            Expanded(
              child: !_environmentReady
                  ? const Center(child: DionProgressBar())
                  : Stack(
                      children: [
                        InAppWebView(
                          webViewEnvironment: _webViewEnvironment,
                          initialSettings: InAppWebViewSettings(
                            userAgent: Platform.isAndroid
                                ? _androidChromeUserAgent
                                : null,
                          ),
                          initialUrlRequest: URLRequest(
                            url: WebUri(_authData.loginpage),
                          ),
                          onProgressChanged: (controller, progress) =>
                              safeSetState(() => _progress = progress),
                          onLoadStop: (controller, url) => _checkSignedIn(url),
                          onUpdateVisitedHistory: (controller, url, isReload) =>
                              _checkSignedIn(url),
                          onReceivedError: (controller, request, error) {
                            if (request.isForMainFrame == true) {
                              safeSetState(() => _error = error.description);
                            }
                          },
                        ),
                        if (_processing) const Center(child: DionProgressBar()),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
