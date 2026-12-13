import 'dart:async';
import 'dart:io' show Platform;

import 'package:dartnative/dartnative.dart';
import 'package:dartnative_share/dartnative_share.dart';
import 'package:dartnative_webview/dartnative_webview.dart';
import 'package:youtube_cookies/cookie_export.dart';

const youtubeHome = 'https://www.youtube.com/';

const youtubeSignIn =
    'https://accounts.google.com/ServiceLogin?service=youtube&continue=https%3A%2F%2Fwww.youtube.com%2F&hl=en';

class YoutubeSessionScreen extends StatefulWidget {
  const YoutubeSessionScreen({super.key});

  @override
  State<YoutubeSessionScreen> createState() => _YoutubeSessionScreenState();
}

class _YoutubeSessionScreenState extends State<YoutubeSessionScreen> {
  late final WebViewController _controller;
  String _currentUrl = youtubeHome;
  int _progress = 100;
  String _title = 'YouTube';
  bool _canGoBack = false;
  bool _canGoForward = false;
  bool _exporting = false;
  String? _notice;
  CapturedCookies? _export;
  Completer<void>? _exportWait;

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: _onNavigation,
          onProgress: (progress) {
            if (mounted) setState(() => _progress = progress);
          },
          onPageStarted: (url) {
            if (!mounted || url.isEmpty) return;
            if (classifyNavigation(url) != HarvestDecision.allow) return;
            if (Uri.tryParse(url)?.scheme == 'javascript') return;
            setState(() => _currentUrl = url);
          },
          onPageFinished: _refresh,
        ),
      )
      ..loadRequest(Uri.parse(youtubeHome));
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  NavigationDecision _onNavigation(NavigationRequest request) {
    final decision = classifyNavigation(request.url);
    if (decision == HarvestDecision.take) {
      final captured = captureFromNavigation(
        navigationUrl: request.url,
        pageUrl: _currentUrl,
      );
      final wait = _exportWait;
      if (wait != null && !wait.isCompleted) wait.complete();
      if (mounted) {
        setState(() {
          _exporting = false;
          _export = captured;
          _notice = null;
        });
      }
      return NavigationDecision.prevent;
    }
    if (decision == HarvestDecision.block) {
      return NavigationDecision.prevent;
    }
    return NavigationDecision.navigate;
  }

  Future<void> _refresh(String url) async {
    if (!mounted) return;
    final title = await _controller.getTitle();
    final canBack = await _controller.canGoBack();
    final canForward = await _controller.canGoForward();
    if (!mounted) return;
    setState(() {
      if (url.isNotEmpty && classifyNavigation(url) == HarvestDecision.allow) {
        final scheme = Uri.tryParse(url)?.scheme;
        if (scheme != 'javascript') _currentUrl = url;
      }
      _title = (title == null || title.isEmpty) ? 'YouTube' : title;
      _canGoBack = canBack;
      _canGoForward = canForward;
      _notice = _signInNotice(title);
    });
  }

  String? _signInNotice(String? title) {
    final text = (title ?? '').toLowerCase();
    if (text.contains('couldn\'t sign you in') ||
        text.contains('could not sign you in') ||
        text.contains('may not be secure')) {
      return 'Google blocked this sign-in. Try again from the YouTube page, or use a device browser if it keeps refusing the web view.';
    }
    return null;
  }

  Future<void> _exportCookies() async {
    if (_exporting) return;
    setState(() {
      _exporting = true;
      _export = null;
    });
    final wait = Completer<void>();
    _exportWait = wait;
    // Don't await the load: on iOS the web view reports that load back through
    // onNavigationRequest, and the cookie hand-off is a second navigation.
    // Waiting for the load to finish would miss the timeout entirely.
    unawaited(
      _controller
          .loadRequest(cookieHarvestRequest())
          .then<void>(
            (_) {},
            onError: (Object error, StackTrace _) {
              if (!wait.isCompleted) wait.completeError(error);
            },
          ),
    );
    try {
      await wait.future.timeout(const Duration(seconds: 4));
    } on TimeoutException {
      if (!mounted) return;
      setState(() {
        _exporting = false;
        _notice =
            'The web view did not return cookies. Stay on youtube.com after signing in, then tap Export again.';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _exporting = false;
        _notice = 'Export failed: $error';
      });
    } finally {
      if (identical(_exportWait, wait)) _exportWait = null;
    }
  }

  Future<void> _copy(String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    setState(() => _notice = 'Copied the cookie file.');
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0F0F0F),
      appBar: AppBar(
        title: Text(
          _title,
          style: const TextStyle(color: Color(0xFFFFFFFF), fontSize: 17),
        ),
        centerTitle: false,
        automaticallyImplyLeading: false,
        backgroundColor: const Color(0xFF0F0F0F),
        brightness: Brightness.dark,
      ),
      body: Stack(
        children: [
          Column(
            children: [
              Container(
                height: _progress < 100 ? 2 : 0,
                color: const Color(0xFFFF0033),
              ),
              _statusBar(),
              Expanded(child: WebViewWidget(controller: _controller)),
              _bottomBar(context),
            ],
          ),
          if (_export != null) _exportSheet(context, _export!),
        ],
      ),
    );
  }

  Widget _statusBar() {
    final host = Uri.tryParse(_currentUrl)?.host ?? '';
    final onYouTube = host.endsWith('youtube.com') || host == 'youtu.be';
    final message =
        _notice ??
        (onYouTube
            ? 'Signed-in session stays in this web view. Export copies the cookies this page can read.'
            : 'Sign in with your Google account. The page is the real YouTube site.');
    return Container(
      width: double.infinity,
      color: const Color(0xFF1C1C1E),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Text(
        message,
        maxLines: 3,
        style: const TextStyle(fontSize: 13, color: Color(0xFFE8E8E8)),
      ),
    );
  }

  Widget _bottomBar(BuildContext context) {
    final inset = MediaQuery.of(context).padding.bottom;
    return Container(
      decoration: const BoxDecoration(
        color: Color(0xFF181818),
        border: Border(top: BorderSide(color: Color(0x22FFFFFF), width: 0.5)),
      ),
      child: Padding(
        padding: EdgeInsets.fromLTRB(8, 4, 8, 8 + inset),
        child: Row(
          children: [
            _iconButton(
              icon: Platform.isIOS
                  ? CupertinoIcons.chevron_back
                  : MaterialSymbolsRounded.arrow_back,
              enabled: _canGoBack,
              onTap: () async {
                if (await _controller.canGoBack()) _controller.goBack();
              },
            ),
            _iconButton(
              icon: Platform.isIOS
                  ? CupertinoIcons.chevron_forward
                  : MaterialSymbolsRounded.arrow_forward,
              enabled: _canGoForward,
              onTap: () async {
                if (await _controller.canGoForward()) _controller.goForward();
              },
            ),
            _iconButton(
              icon: Platform.isIOS
                  ? CupertinoIcons.person
                  : MaterialSymbolsRounded.account_circle,
              onTap: () => _controller.loadRequest(Uri.parse(youtubeSignIn)),
            ),
            const Spacer(),
            GestureDetector(
              onTap: _exporting ? null : _exportCookies,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: _exporting
                      ? const Color(0xFF5C1220)
                      : const Color(0xFFFF0033),
                  borderRadius: BorderRadius.circular(18),
                ),
                child: Text(
                  _exporting ? 'Reading…' : 'Export',
                  style: const TextStyle(
                    color: Color(0xFFFFFFFF),
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _iconButton({
    required IconData icon,
    required void Function() onTap,
    bool enabled = true,
  }) {
    return GestureDetector(
      onTap: enabled ? onTap : null,
      child: Opacity(
        opacity: enabled ? 1 : 0.3,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Icon(icon, size: 24, color: const Color(0xFFFFFFFF)),
        ),
      ),
    );
  }

  Widget _exportSheet(BuildContext context, CapturedCookies export) {
    final count = export.cookies.length;
    final heading = count == 1 ? '1 cookie' : '$count cookies';
    return Positioned.fill(
      child: ColoredBox(
        color: const Color(0xF20F0F0F),
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        heading,
                        style: const TextStyle(
                          color: Color(0xFFFFFFFF),
                          fontSize: 22,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    GestureDetector(
                      onTap: () => setState(() => _export = null),
                      child: const Padding(
                        padding: EdgeInsets.all(8),
                        child: Text(
                          'Close',
                          style: TextStyle(
                            color: Color(0xFFFF0033),
                            fontSize: 16,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  export.pageUrl,
                  maxLines: 2,
                  style: const TextStyle(
                    color: Color(0xFFB0B0B0),
                    fontSize: 13,
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  'HttpOnly sign-in cookies stay inside the web view. This file has the cookies the page itself can read, as a Netscape cookie file.',
                  style: TextStyle(color: Color(0xFFE8E8E8), fontSize: 14),
                ),
                const SizedBox(height: 12),
                Expanded(
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    color: const Color(0xFF1C1C1E),
                    child: SingleChildScrollView(
                      child: Text(
                        export.netscape,
                        style: const TextStyle(
                          color: Color(0xFFF2F2F2),
                          fontSize: 12,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: _sheetButton(
                        label: 'Copy',
                        filled: true,
                        onTap: () => _copy(export.netscape),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _sheetButton(
                        label: 'Share',
                        filled: false,
                        onTap: () => Share.share(export.netscape),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _sheetButton({
    required String label,
    required bool filled,
    required void Function() onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(
          color: filled ? const Color(0xFFFF0033) : const Color(0x00000000),
          borderRadius: BorderRadius.circular(12),
          border: filled
              ? null
              : Border.all(color: const Color(0xFFFF0033), width: 1),
        ),
        child: Text(
          label,
          style: const TextStyle(
            color: Color(0xFFFFFFFF),
            fontSize: 16,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}
