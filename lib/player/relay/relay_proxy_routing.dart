typedef RelayProxyDirectiveProvider = String Function(Uri uri);

RelayProxyDirectiveProvider? _provider;

/// Installs the live app settings without coupling relay IO to Get/Hive.
/// Only upstream requests use this callback; FFmpeg's loopback stays direct.
void configureRelayProxyRouting(RelayProxyDirectiveProvider? provider) {
  _provider = provider;
}

String resolveRelayProxyDirective(Uri uri) => _provider?.call(uri) ?? 'DIRECT';
