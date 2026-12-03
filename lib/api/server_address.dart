/// Validation shared by the login forms, pairing codes and the network client.
enum ServerAddressProblem implements Exception { invalid, insecure }

const _allowDevelopmentHttp = !bool.fromEnvironment('dart.vm.product');

Uri parseServerAddress(String value) =>
    requireServerAddress(Uri.tryParse(value.trim()));

Uri requireServerAddress(
  Uri? address, {
  bool allowLoopbackHttp = _allowDevelopmentHttp,
}) {
  if (address == null ||
      (address.scheme != 'https' && address.scheme != 'http') ||
      address.host.isEmpty ||
      address.authority.contains('@')) {
    throw ServerAddressProblem.invalid;
  }
  if (address.scheme == 'http' &&
      !(allowLoopbackHttp &&
          (address.host == '127.0.0.1' || address.host == '::1'))) {
    throw ServerAddressProblem.insecure;
  }
  return address;
}
