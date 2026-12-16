import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:pure_live/common/index.dart';
import 'package:pure_live/modules/account/site_web_login/site_web_login_controller.dart';
import 'package:remixicon/remixicon.dart';

/// Official web login for Douyin / Kuaishou / Douyu / Huya.
///
/// A desktop user agent is deliberate: these sites serve their QR + SMS login
/// to desktop browsers, while a mobile agent is bounced to "open the app"
/// pages that never produce a web session cookie.
const String siteWebLoginUserAgent =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/128.0.0.0 Safari/537.36';

class SiteWebLoginPage extends GetView<SiteWebLoginController> {
  const SiteWebLoginPage({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final config = controller.config;
    final siteName = i18n(config.siteNameKey);

    return Scaffold(
      appBar: AppBar(
        title: Text(i18n('site_web_login_title', args: {'name': siteName})),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: TextButton.icon(
              key: const ValueKey('site-web-login-manual-action'),
              onPressed: controller.openManualCookie,
              style: TextButton.styleFrom(
                foregroundColor: theme.colorScheme.primary,
                textStyle: const TextStyle(fontWeight: FontWeight.w600),
              ),
              icon: const Icon(Remix.clipboard_line, size: 16),
              label: Text(i18n('manual_cookie')),
            ),
          ),
        ],
      ),
      body: Obx(() {
        return Stack(
          fit: StackFit.expand,
          children: [
            if (controller.showWebView.value)
              InAppWebView(
                key: ValueKey('site-web-login-webview-${config.siteId}'),
                initialUrlRequest: URLRequest(url: WebUri(config.loginUrl)),
                onWebViewCreated: controller.onWebViewCreated,
                onLoadStop: controller.onLoadStop,
                initialSettings: InAppWebViewSettings(
                  userAgent: siteWebLoginUserAgent,
                  javaScriptEnabled: true,
                  domStorageEnabled: true,
                  thirdPartyCookiesEnabled: true,
                ),
              )
            else
              const Center(child: CircularProgressIndicator()),
            if (controller.isSaving.value)
              ColoredBox(
                key: const ValueKey('site-web-login-saving'),
                color: theme.colorScheme.surface.withValues(alpha: 0.94),
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const SizedBox.square(dimension: 28, child: CircularProgressIndicator(strokeWidth: 3)),
                      const SizedBox(height: 20),
                      Text(i18n('site_web_login_saving'), style: AppTextStyles.t14),
                    ],
                  ),
                ),
              ),
            if (!controller.isSaving.value && controller.errorMessageKey.value.isNotEmpty)
              _buildErrorBanner(theme, i18n(controller.errorMessageKey.value)),
            if (!controller.isSaving.value && controller.errorMessageKey.value.isEmpty)
              _buildHintBanner(theme, i18n('site_web_login_hint', args: {'name': siteName})),
          ],
        );
      }),
    );
  }

  Widget _buildHintBanner(ThemeData theme, String message) {
    return Align(
      alignment: Alignment.bottomCenter,
      child: SafeArea(
        minimum: const EdgeInsets.all(12),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Material(
            key: const ValueKey('site-web-login-hint'),
            color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.95),
            borderRadius: BorderRadius.circular(16),
            elevation: 2,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Text(message, style: AppTextStyles.t13.copyWith(height: 1.35)),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildErrorBanner(ThemeData theme, String message) {
    return Align(
      alignment: Alignment.bottomCenter,
      child: SafeArea(
        minimum: const EdgeInsets.all(12),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Material(
            key: const ValueKey('site-web-login-error'),
            color: theme.colorScheme.errorContainer,
            borderRadius: BorderRadius.circular(16),
            elevation: 2,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Icon(Remix.error_warning_line, color: theme.colorScheme.onErrorContainer, size: 20),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      message,
                      style: AppTextStyles.t13.copyWith(color: theme.colorScheme.onErrorContainer, height: 1.35),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
