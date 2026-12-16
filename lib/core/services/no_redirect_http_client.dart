import 'dart:io';

/// WebSocket.connect only uses openUrl; disable redirects before it adds secrets.
class NoRedirectHttpClient implements HttpClient {
  final HttpClient _client;

  NoRedirectHttpClient([HttpClient? client]) : _client = client ?? HttpClient();

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async {
    final request = await _client.openUrl(method, url);
    request.followRedirects = false;
    return request;
  }

  @override
  void close({bool force = false}) => _client.close(force: force);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
