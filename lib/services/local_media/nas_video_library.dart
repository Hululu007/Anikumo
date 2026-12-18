import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:anikumo/services/local_media/local_video_library.dart';
import 'package:anikumo/services/storage/storage.dart';
import 'package:anikumo/utils/async_serial_queue.dart';
// Reuse webdav_client's locked XML dependency without editing pubspec.
// ignore: depend_on_referenced_packages
import 'package:xml/xml.dart';

final _random = Random.secure();
String newNasId() => List.generate(
  20,
  (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
).join();

enum NasFailure {
  auth,
  unreachable,
  notFound,
  invalidResponse,
  credentials,
  storage,
}

class NasException implements Exception {
  const NasException(this.failure);
  final NasFailure failure;

  @override
  String toString() => 'NasException(${failure.name})';
}

NasFailure classifyNasStatus(int status) => switch (status) {
  401 || 403 => NasFailure.auth,
  404 || 410 => NasFailure.notFound,
  502 || 503 || 504 => NasFailure.unreachable,
  _ => NasFailure.invalidResponse,
};

Uri? parseNasAddress(String raw) {
  final uri = Uri.tryParse(raw.trim());
  if (uri == null ||
      (uri.scheme != 'http' && uri.scheme != 'https') ||
      uri.host.isEmpty ||
      uri.authority.contains('@') ||
      uri.hasQuery ||
      uri.hasFragment ||
      uri.pathSegments.any(_unsafeSegment)) {
    return null;
  }
  return _asDirectory(uri);
}

bool _unsafeSegment(String segment) =>
    segment == '.' ||
    segment == '..' ||
    segment.contains(RegExp(r'[/\\\x00-\x1f\x7f]'));
Uri _asDirectory(Uri uri) => uri.path.endsWith('/')
    ? uri
    : uri.path.isEmpty
    ? uri.replace(path: '/')
    : uri.replace(path: '${uri.path}/');

List<String> _segments(Uri uri) {
  final segments = uri.pathSegments;
  return segments.isNotEmpty && segments.last.isEmpty
      ? segments.sublist(0, segments.length - 1)
      : segments;
}

bool _startsWith(List<String> path, List<String> prefix) =>
    path.length >= prefix.length &&
    List.generate(
      prefix.length,
      (index) => path[index] == prefix[index],
    ).every((same) => same);

bool _within(Uri root, Uri uri) =>
    uri.scheme == root.scheme &&
    uri.host == root.host &&
    uri.port == root.port &&
    !uri.authority.contains('@') &&
    !uri.hasQuery &&
    !uri.hasFragment &&
    !uri.pathSegments.any(_unsafeSegment) &&
    _startsWith(_segments(uri), _segments(root));

class NasCredentials {
  const NasCredentials(this.username, this.password);
  final String username;
  final String password;
  bool get isAnonymous => username.isEmpty && password.isEmpty;
  String? get authorization => isAnonymous
      ? null
      : 'Basic ${base64.encode(utf8.encode('$username:$password'))}';
}

abstract interface class NasCredentialVault {
  Future<NasCredentials?> read(String id);
  Future<void> write(String id, NasCredentials credentials);
  Future<void> delete(String id);
}

class NasVideoServer {
  const NasVideoServer({
    required this.id,
    required this.name,
    required this.root,
    this.lastDirectory,
    this.hasCredentials = false,
  });
  final String id;
  final String name;
  final Uri root;
  final Uri? lastDirectory;
  final bool hasCredentials;

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'root': root.toString(),
    if (lastDirectory != null) 'lastDirectory': lastDirectory.toString(),
    'hasCredentials': hasCredentials,
  };

  static NasVideoServer? fromJson(Object? data) {
    if (data is! Map ||
        data['id'] is! String ||
        data['name'] is! String ||
        data['root'] is! String) {
      return null;
    }
    final String id = data['id'];
    if (!RegExp(r'^[0-9a-f]{40}$').hasMatch(id)) return null;
    final root = parseNasAddress(data['root']);
    if (root == null) return null;
    final last = Uri.tryParse('${data['lastDirectory'] ?? ''}');
    return NasVideoServer(
      id: id,
      name: data['name'],
      root: root,
      lastDirectory: last != null && _within(root, last)
          ? _asDirectory(last)
          : null,
      hasCredentials: data['hasCredentials'] == true,
    );
  }
}

class NasVideoServerStore {
  NasVideoServerStore(
    this.vault, {
    String Function()? read,
    Future<void> Function(String)? write,
  }) : _read =
           read ??
           (() => GStorage.getSetting(SettingsKeys.nasVideoServersJson)),
       _write =
           write ??
           ((value) =>
               GStorage.putSetting(SettingsKeys.nasVideoServersJson, value));

  final NasCredentialVault vault;
  final String Function() _read;
  final Future<void> Function(String) _write;
  final _mutations = AsyncSerialQueue();

  List<NasVideoServer> load() {
    try {
      final data = jsonDecode(_read());
      if (data is List) {
        return data
            .map(NasVideoServer.fromJson)
            .whereType<NasVideoServer>()
            .toList();
      }
    } catch (_) {
      /* Missing or damaged settings. */
    }
    return [];
  }

  Future<NasCredentials> credentialsFor(NasVideoServer server) async {
    if (!server.hasCredentials) return const NasCredentials('', '');
    try {
      final credentials = await vault.read(server.id);
      if (credentials != null) return credentials;
    } catch (_) {
      /* Do not surface native exception text. */
    }
    throw const NasException(NasFailure.credentials);
  }

  /// Both vault and settings writes are serialized. If settings cannot be
  /// saved, roll the credential update back rather than split the config.
  Future<void> save({
    NasVideoServer? previous,
    required String name,
    required Uri root,
    required NasCredentials credentials,
  }) => _mutations.run(() async {
    final valid = parseNasAddress(root.toString());
    if (valid == null) throw const NasException(NasFailure.invalidResponse);
    final servers = load();
    final index = servers.indexWhere((s) => s.id == previous?.id);
    final old = index < 0 ? null : servers[index];
    final server = NasVideoServer(
      id: old?.id ?? newNasId(),
      name: name,
      root: valid,
      lastDirectory: old?.root == valid ? old?.lastDirectory : null,
      hasCredentials: !credentials.isAnonymous,
    );
    final stored = await _storedCredentials(old);
    final changesVault = stored != null || server.hasCredentials;
    if (changesVault) {
      await _putCredentials(
        server.id,
        server.hasCredentials ? credentials : null,
      );
    }
    if (index < 0) {
      servers.add(server);
    } else {
      servers[index] = server;
    }
    try {
      await _persist(servers);
    } catch (_) {
      if (changesVault) await _putCredentials(server.id, stored);
      rethrow;
    }
  });

  Future<void> remove(String id) => _mutations.run(() async {
    final servers = load();
    final index = servers.indexWhere((s) => s.id == id);
    if (index < 0) return;
    final old = servers.removeAt(index);
    final stored = await _storedCredentials(old);
    if (stored != null) await _putCredentials(id, null);
    try {
      await _persist(servers);
    } catch (_) {
      if (stored != null) await _putCredentials(id, stored);
      rethrow;
    }
  });

  Future<void> rememberDirectory(NasVideoServer server, Uri directory) =>
      _mutations.run(() async {
        final servers = load();
        final index = servers.indexWhere(
          (s) => s.id == server.id && s.root == server.root,
        );
        if (index < 0 || !_within(servers[index].root, directory)) return;
        final old = servers[index];
        servers[index] = NasVideoServer(
          id: old.id,
          name: old.name,
          root: old.root,
          lastDirectory: _asDirectory(directory),
          hasCredentials: old.hasCredentials,
        );
        await _persist(servers);
      });

  Future<NasCredentials?> _storedCredentials(NasVideoServer? server) async {
    if (server?.hasCredentials != true) return null;
    try {
      return await vault.read(server!.id);
    } catch (_) {
      throw const NasException(NasFailure.credentials);
    }
  }

  Future<void> _putCredentials(String id, NasCredentials? credentials) async {
    try {
      if (credentials == null) {
        await vault.delete(id);
      } else {
        await vault.write(id, credentials);
      }
    } catch (_) {
      throw const NasException(NasFailure.credentials);
    }
  }

  Future<void> _persist(List<NasVideoServer> servers) async {
    try {
      await _write(jsonEncode(servers.map((s) => s.toJson()).toList()));
    } catch (_) {
      throw const NasException(NasFailure.storage);
    }
  }
}

class NasVideoEntry {
  const NasVideoEntry(
    this.uri,
    this.name, {
    required this.isDirectory,
    this.size = 0,
  });
  final Uri uri;
  final String name;
  final bool isDirectory;
  final int size;
  bool get isVideo => !isDirectory && isLocalVideoFile(name);
}

const _dav = 'DAV:';
XmlElement? _child(XmlElement element, String name) =>
    element.getElement(name, namespace: _dav);
int? _status(XmlElement? element) => int.tryParse(
  RegExp(
        r'^HTTP/\S+\s+(\d{3})(?:\s|$)',
      ).firstMatch(element?.innerText.trim() ?? '')?.group(1) ??
      '',
);
bool _ok(int? code) => code != null && code >= 200 && code < 300;

/// Parse RFC 4918 depth-1 multistatus, retaining only immediate children
/// within this directory. href is the identity; displayname is optional.
List<NasVideoEntry> parseNasDirectory(String xml, Uri directory) {
  final root = XmlDocument.parse(xml).rootElement;
  if (root.name.local != 'multistatus' || root.name.namespaceUri != _dav) {
    throw const NasException(NasFailure.invalidResponse);
  }
  final base = _asDirectory(directory);
  final prefix = _segments(base);
  final entries = <String, NasVideoEntry>{};
  for (final response in root.findElements('response', namespace: _dav)) {
    final href = _child(response, 'href')?.innerText.trim();
    if (href == null || href.isEmpty) continue;
    final uri = base.resolveUri(Uri.tryParse(href) ?? base);
    if (!_within(base, uri)) continue;
    final segments = _segments(uri);
    final ownStatus = _status(_child(response, 'status'));
    if (ownStatus != null && !_ok(ownStatus)) {
      if (segments.length == prefix.length) {
        throw NasException(classifyNasStatus(ownStatus));
      }
      continue;
    }
    if (segments.length != prefix.length + 1 || segments.last.isEmpty) continue;
    final properties = [
      for (final stat in response.findElements('propstat', namespace: _dav))
        if (_ok(_status(_child(stat, 'status'))))
          if (_child(stat, 'prop') case final XmlElement prop) prop,
    ];
    if (properties.isEmpty && !_ok(ownStatus)) continue;
    XmlElement? property(String name) =>
        properties.map((p) => _child(p, name)).nonNulls.firstOrNull;
    final type = property('resourcetype');
    final collection = type == null
        ? uri.path.endsWith('/')
        : _child(type, 'collection') != null;
    final size =
        int.tryParse(property('getcontentlength')?.innerText.trim() ?? '') ?? 0;
    entries[segments.last] = NasVideoEntry(
      collection ? _asDirectory(uri) : uri,
      segments.last,
      isDirectory: collection,
      size: max(0, size),
    );
  }
  return entries.values.toList()..sort((a, b) {
    if (a.isDirectory != b.isDirectory) return a.isDirectory ? -1 : 1;
    return compareNaturalNames(a.name, b.name);
  });
}

class NasWebDavClient {
  NasWebDavClient(this.root, NasCredentials credentials, {HttpClient? http})
    : _http = (http ?? HttpClient())
        ..connectionTimeout = const Duration(seconds: 10)
        ..findProxy = ((_) => 'DIRECT'),
      _authorization = credentials.authorization;

  final Uri root;
  final HttpClient _http;
  final String? _authorization;
  static const _timeout = Duration(seconds: 12);

  Future<HttpClientRequest> _open(String method, Uri url) async {
    if (!_within(root, url)) {
      throw const NasException(NasFailure.invalidResponse);
    }
    final request = await _http.openUrl(method, url).timeout(_timeout);
    request.followRedirects = false;
    if (_authorization case final auth?) {
      request.headers.set(HttpHeaders.authorizationHeader, auth);
    }
    return request;
  }

  Future<List<NasVideoEntry>> list(Uri directory) async {
    final target = _asDirectory(directory);
    try {
      final request = await _open('PROPFIND', target);
      request.headers.set('Depth', '1');
      request.headers.contentType = ContentType(
        'application',
        'xml',
        charset: 'utf-8',
      );
      request.write(
        '''<?xml version="1.0" encoding="utf-8"?>
<D:propfind xmlns:D="DAV:"><D:prop><D:resourcetype/><D:getcontentlength/></D:prop></D:propfind>''',
      );
      final response = await _response(request);
      if (response.statusCode != 207) {
        await response.listen(null).cancel();
        throw NasException(classifyNasStatus(response.statusCode));
      }
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in response.timeout(_timeout)) {
        if (bytes.length + chunk.length > 16 * 1024 * 1024) {
          throw const NasException(NasFailure.invalidResponse);
        }
        bytes.add(chunk);
      }
      return parseNasDirectory(utf8.decode(bytes.takeBytes()), target);
    } on NasException {
      rethrow;
    } on TimeoutException {
      throw const NasException(NasFailure.unreachable);
    } on IOException {
      throw const NasException(NasFailure.unreachable);
    } catch (_) {
      throw const NasException(NasFailure.invalidResponse);
    }
  }

  static Future<HttpClientResponse> _response(HttpClientRequest request) =>
      request.close().timeout(
        _timeout,
        onTimeout: () {
          request.abort();
          throw const NasException(NasFailure.unreachable);
        },
      );

  Future<HttpClientResponse> openVideo(
    Uri uri,
    String method, {
    String? range,
  }) async {
    final request = await _open(method, uri);
    request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
    if (range != null) request.headers.set(HttpHeaders.rangeHeader, range);
    return _response(request);
  }

  void close() => _http.close(force: true);
}
