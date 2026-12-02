/// Accept only absolute HTTP(S) addresses without user information.
Uri? messageLinkUri(String? destination) {
  final uri = destination == null ? null : Uri.tryParse(destination);
  if (uri == null ||
      (uri.scheme != 'https' && uri.scheme != 'http') ||
      uri.host.isEmpty ||
      uri.authority.contains('@')) {
    return null;
  }
  return uri;
}
