enum DeepLinkChange { settings, install }

bool deepLinkIsUpdateAll(Uri uri) {
  final path = uri.path.toLowerCase();
  return path == '/all' || path == '/update';
}

bool deepLinkAutoInstall(Uri uri) {
  final autoInstall = uri.queryParameters['autoInstall'];
  return autoInstall == 'true' ||
      (deepLinkIsUpdateAll(uri) && autoInstall != 'false');
}

DeepLinkChange? deepLinkChange(Uri uri) {
  if (uri.host == 'settings') {
    return DeepLinkChange.settings;
  }
  if (uri.host == 'update' && deepLinkAutoInstall(uri)) {
    return DeepLinkChange.install;
  }
  return null;
}
