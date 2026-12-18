import 'dart:async';
import 'dart:io';

import 'package:anikumo/services/local_media/nas_video_library.dart';

/// Range-preserving local bridge. Native playback only sees a disposable
/// loopback URL; authentication headers never reach mpv, logs or hand-offs.
/// A request can only select a known playlist file, not an arbitrary URL.
class NasVideoRelay {
  NasVideoRelay._(this._server, this._client, this._entries, this._onFailure) {
    _server.listen(_serve);
  }
  final HttpServer _server;
  final NasWebDavClient _client;
  final List<NasVideoEntry> _entries;
  final void Function(NasFailure)? _onFailure;
  final _token = newNasId();
  bool _closed = false;

  static Future<NasVideoRelay> start(
    NasVideoServer server,
    NasCredentials credentials,
    List<NasVideoEntry> entries, {
    void Function(NasFailure)? onFailure,
  }) async {
    final listener = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    return NasVideoRelay._(
      listener,
      NasWebDavClient(server.root, credentials),
      List.unmodifiable(entries),
      onFailure,
    );
  }

  Uri urlFor(int index) => Uri(
    scheme: 'http',
    host: '127.0.0.1',
    port: _server.port,
    pathSegments: [_token, '$index', _entries[index].name],
  );

  Future<void> _serve(HttpRequest request) async {
    final response = request.response;
    final path = request.uri.pathSegments;
    final index = path.length == 3 && path.first == _token
        ? int.tryParse(path[1])
        : null;
    if (index == null ||
        index < 0 ||
        index >= _entries.length ||
        path.last != _entries[index].name ||
        (request.method != 'GET' && request.method != 'HEAD')) {
      response.statusCode = HttpStatus.notFound;
      await response.close();
      return;
    }
    var headersSent = false;
    try {
      final upstream = await _client.openVideo(
        _entries[index].uri,
        request.method,
        range: request.headers.value(HttpHeaders.rangeHeader),
      );
      final code = upstream.statusCode;
      if (code != 200 && code != 206 && code != 416) {
        await upstream.listen(null).cancel();
        if (!_closed) _onFailure?.call(classifyNasStatus(code));
        response.statusCode = code >= 400 && code < 600
            ? code
            : HttpStatus.badGateway;
        return;
      }
      response.statusCode = code;
      for (final header in [
        HttpHeaders.contentTypeHeader,
        HttpHeaders.contentRangeHeader,
        HttpHeaders.acceptRangesHeader,
      ]) {
        final value = upstream.headers.value(header);
        if (value != null) response.headers.set(header, value);
      }
      if (upstream.contentLength >= 0 &&
          upstream.compressionState !=
              HttpClientResponseCompressionState.decompressed) {
        response.contentLength = upstream.contentLength;
      }
      headersSent = true;
      await response.addStream(upstream.timeout(const Duration(seconds: 30)));
    } catch (_) {
      if (!headersSent) {
        if (!_closed) _onFailure?.call(NasFailure.unreachable);
        response.statusCode = HttpStatus.badGateway;
      }
    } finally {
      try {
        await response.close();
      } catch (_) {
        /* A seek may cancel a read. */
      }
    }
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _client.close();
    await _server.close(force: true);
  }
}
