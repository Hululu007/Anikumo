import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import 'package:anikumo/services/logging/logger.dart';
import 'package:anikumo/services/torrent/torrent_metadata.dart';

/// Batch 306 (#4): a small pure-Dart BitTorrent engine
/// for stream-while-downloading.
///
/// Why hand-rolled: the app has no BT dependency, and
/// adding one (dtorrent_task_v2 is the maintained pure-
/// Dart option) could not be compile-verified in this
/// environment — the package registry is unreachable
/// from the sandbox, and an unverified dependency must
/// not ride into a release build. This engine covers
/// what streaming needs and nothing more:
///
/// - HTTP + UDP tracker announce (compact peers)
/// - BEP 9/10 metadata download for magnet links
/// - Peer wire protocol with sequential piece priority
///   starting at the selected video file, SHA-1 piece
///   verification, and basic uploading (seeding) of
///   completed pieces
/// - A loopback HTTP relay with Range support that
///   waits for pieces, so the shared player can stream
///   while the download continues
/// - Resume: bitfield + metadata persist next to the
///   data file; pausing keeps everything on disk
///
/// Not covered: DHT peer discovery (magnets without
/// trackers fall back to public trackers), uTP, PEX,
/// encryption, v2-only torrents. The UI states the
/// limits instead of faking progress.

enum TorrentTaskState { fetchingMetadata, downloading, seeding, paused, error }

class TorrentProgress {
  const TorrentProgress({
    required this.state,
    this.metadata,
    this.selectedFile,
    this.downloadedBytes = 0,
    this.downloadSpeedBps = 0,
    this.uploadSpeedBps = 0,
    this.connectedPeers = 0,
    this.errorMessage,
  });

  final TorrentTaskState state;
  final TorrentMetadata? metadata;
  final TorrentFileEntry? selectedFile;
  final int downloadedBytes;
  final double downloadSpeedBps;
  final double uploadSpeedBps;
  final int connectedPeers;
  final String? errorMessage;

  double get fraction {
    final total = metadata?.totalLength ?? 0;
    if (total == 0) return 0;
    return (downloadedBytes / total).clamp(0.0, 1.0);
  }

  bool get isComplete =>
      metadata != null && downloadedBytes >= metadata!.totalLength;
}

/// Sequential piece priority: the selected file's
/// pieces in order first (so playback can start), then
/// everything else in order. Pure.
List<int> sequentialPieceOrder({
  required int pieceCount,
  required int firstPiece,
  required int lastPiece,
}) {
  final order = <int>[];
  final seen = <int>{};
  for (var i = firstPiece; i <= lastPiece && i < pieceCount; i++) {
    if (i >= 0 && seen.add(i)) order.add(i);
  }
  for (var i = 0; i < pieceCount; i++) {
    if (seen.add(i)) order.add(i);
  }
  return order;
}

/// Parses compact peer lists (6 bytes per IPv4 peer).
/// Pure.
List<({String host, int port})> parseCompactPeers(Uint8List bytes) {
  final peers = <({String host, int port})>[];
  for (var i = 0; i + 6 <= bytes.length; i += 6) {
    final port = (bytes[i + 4] << 8) | bytes[i + 5];
    if (port == 0) continue;
    peers.add((
      host: '${bytes[i]}.${bytes[i + 1]}.${bytes[i + 2]}.${bytes[i + 3]}',
      port: port,
    ));
  }
  return peers;
}

/// Builds one peer-wire message: 4-byte length, 1-byte
/// id, payload. Pure.
Uint8List torrentPeerMessage(int id, [List<int> payload = const []]) {
  final out = Uint8List(5 + payload.length);
  final view = ByteData.view(out.buffer);
  view.setUint32(0, payload.length + 1);
  out[4] = id;
  out.setRange(5, out.length, payload);
  return out;
}

/// The 68-byte handshake. [extensionProtocol] sets the
/// BEP 10 reserved bit (needed for BEP 9 metadata).
/// Pure.
Uint8List torrentHandshake({
  required Uint8List infoHash,
  required Uint8List peerId,
  bool extensionProtocol = true,
}) {
  final out = Uint8List(68);
  out[0] = 19;
  out.setRange(1, 20, ascii.encode('BitTorrent protocol'));
  if (extensionProtocol) out[25] |= 0x10;
  out.setRange(28, 48, infoHash);
  out.setRange(48, 68, peerId);
  return out;
}

/// Parses an HTTP Range header against [totalLength].
/// Returns inclusive start/end, or null for a plain
/// GET. Pure.
({int start, int end})? parseRangeHeader(String? header, int totalLength) {
  if (header == null || totalLength <= 0) return null;
  final match = RegExp(r'^bytes=(\d*)-(\d*)$').firstMatch(header.trim());
  if (match == null) return null;
  final startText = match.group(1)!;
  final endText = match.group(2)!;
  if (startText.isEmpty && endText.isEmpty) return null;
  if (startText.isEmpty) {
    final suffix = int.parse(endText);
    if (suffix <= 0) return null;
    return (start: max(0, totalLength - suffix), end: totalLength - 1);
  }
  final start = int.parse(startText);
  if (start >= totalLength) return (start: start, end: totalLength - 1);
  final end = endText.isEmpty
      ? totalLength - 1
      : min(int.parse(endText), totalLength - 1);
  return (start: start, end: max(start, end));
}

/// How far contiguous downloaded data reaches from
/// [fromByte], given the piece bitfield. The relay
/// serves up to this point and waits for more. Pure.
int contiguousAvailableEnd({
  required int fromByte,
  required int pieceLength,
  required List<bool> havePieces,
  required int totalLength,
}) {
  var piece = fromByte ~/ pieceLength;
  while (piece < havePieces.length && havePieces[piece]) {
    piece++;
  }
  return min(piece * pieceLength, totalLength);
}

const int _blockSize = 16 * 1024;
const int _maxPeers = 30;
const int _pipelinePerPeer = 8;

class _PieceBuffer {
  _PieceBuffer(this.size)
    : data = Uint8List(size),
      blocks = List<bool>.filled((size + _blockSize - 1) ~/ _blockSize, false);

  final int size;
  final Uint8List data;
  final List<bool> blocks;

  bool get complete => blocks.every((b) => b);

  void addBlock(int begin, Uint8List block) {
    final end = min(begin + block.length, size);
    if (begin < 0 || begin >= size) return;
    data.setRange(begin, end, block);
    final first = begin ~/ _blockSize;
    final last = (end - 1) ~/ _blockSize;
    for (var i = first; i <= last && i < blocks.length; i++) {
      blocks[i] = true;
    }
  }

  /// Next missing block as (begin, length), or null.
  ({int begin, int length})? nextMissing(Set<int> inFlight) {
    for (var i = 0; i < blocks.length; i++) {
      if (blocks[i] || inFlight.contains(i)) continue;
      final begin = i * _blockSize;
      return (begin: begin, length: min(_blockSize, size - begin));
    }
    return null;
  }
}

class _Peer {
  _Peer(this.host, this.port);

  final String host;
  final int port;
  Socket? socket;
  bool handshakeDone = false;
  bool choked = true;
  bool interestedSent = false;
  bool extensionProtocol = false;
  int? utMetadataId;
  int? metadataSize;
  final Set<int> pieces = {};
  final Map<int, Set<int>> inFlight = {};
  final BytesBuilder buffer = BytesBuilder();
  DateTime lastSeen = DateTime.now();

  int get inFlightCount =>
      inFlight.values.fold(0, (sum, blocks) => sum + blocks.length);

  void destroy() {
    try {
      socket?.destroy();
    } catch (_) {}
    socket = null;
  }
}

/// One torrent download/stream task. Create via
/// [TorrentTask.fromTorrentFile] or
/// [TorrentTask.fromMagnet], then [start].
class TorrentTask {
  TorrentTask._({
    required this.saveDirectory,
    TorrentMetadata? metadata,
    MagnetLink? magnet,
  }) : _metadata = metadata,
       _magnet = magnet,
       _peerId = _makePeerId();

  factory TorrentTask.fromTorrentFile(
    Uint8List torrentBytes, {
    required Directory saveDirectory,
  }) {
    return TorrentTask._(
      saveDirectory: saveDirectory,
      metadata: parseTorrentFile(torrentBytes),
    );
  }

  factory TorrentTask.fromMagnet(
    MagnetLink magnet, {
    required Directory saveDirectory,
  }) {
    return TorrentTask._(saveDirectory: saveDirectory, magnet: magnet);
  }

  /// Restores a task persisted by an earlier session
  /// (metadata + bitfield in [taskDirectory]).
  static Future<TorrentTask?> restore(Directory taskDirectory) async {
    try {
      final metaFile = File('${taskDirectory.path}/meta.json');
      if (!await metaFile.exists()) return null;
      final json = jsonDecode(await metaFile.readAsString());
      if (json is! Map<String, dynamic>) return null;
      final infoBytes = base64Decode(json['infoDict'] as String);
      final decoded = Bencode.decode(
        Uint8List.fromList([...ascii.encode('d4:info'), ...infoBytes, 0x65]),
      );
      final root = decoded.value as Map<String, Object?>;
      final metadata = metadataFromInfoDict(
        root['info'] as Map<String, Object?>,
        infoBytes: infoBytes,
        trackers: [
          for (final t in (json['trackers'] as List? ?? const [])) '$t',
        ],
      );
      final task = TorrentTask._(
        saveDirectory: taskDirectory.parent,
        metadata: metadata,
      );
      task._restoredBitfield = json['bitfield'] as String?;
      task._restoredSelectedPath = json['selectedPath'] as String?;
      return task;
    } catch (e) {
      AnikumoLogger().w('Torrent: restore failed', error: e);
      return null;
    }
  }

  final Directory saveDirectory;
  TorrentMetadata? _metadata;
  final MagnetLink? _magnet;
  final Uint8List _peerId;
  String? _restoredBitfield;
  String? _restoredSelectedPath;

  final ValueNotifier<TorrentProgress> progress = ValueNotifier(
    const TorrentProgress(state: TorrentTaskState.fetchingMetadata),
  );

  TorrentFileEntry? _selectedFile;
  List<bool> _havePieces = [];
  List<int> _pieceOrder = [];
  final Map<int, _PieceBuffer> _buffers = {};
  final Map<String, _Peer> _peers = {};
  final Set<String> _knownPeers = {};
  RandomAccessFile? _dataFile;
  HttpServer? _relay;
  Timer? _announceTimer;
  Timer? _speedTimer;
  bool _running = false;
  bool _disposed = false;
  int _downloadedBytes = 0;
  int _uploadedBytes = 0;
  final List<({DateTime at, int down, int up})> _speedSamples = [];

  // BEP 9 metadata assembly.
  final Map<int, Uint8List> _metadataPieces = {};
  int? _metadataSize;
  final Set<int> _metadataRequested = {};

  Uint8List get _infoHash => _metadata?.infoHash ?? _magnet!.infoHash;

  Directory get taskDirectory =>
      Directory('${saveDirectory.path}/${_hex(_infoHash)}');

  File get _dataPath => File('${taskDirectory.path}/data.bin');

  static String _hex(Uint8List bytes) =>
      bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

  static Uint8List _makePeerId() {
    final random = Random.secure();
    final id = Uint8List(20);
    id.setRange(0, 8, ascii.encode('-AK3060-'));
    for (var i = 8; i < 20; i++) {
      id[i] = 0x30 + random.nextInt(10);
    }
    return id;
  }

  List<String> get _trackers {
    final own = _metadata?.trackers ?? _magnet?.trackers ?? const [];
    return own.isNotEmpty ? own : kFallbackTrackers;
  }

  Future<void> start() async {
    if (_running || _disposed) return;
    _running = true;
    try {
      await taskDirectory.create(recursive: true);
      if (_metadata != null) {
        await _prepareDataFile();
        _selectDefaultFile();
      }
      _emit(TorrentTaskState.fetchingMetadata);
      await _announce();
      _announceTimer = Timer.periodic(
        const Duration(seconds: 60),
        (_) => unawaited(_announce()),
      );
      _speedTimer = Timer.periodic(
        const Duration(seconds: 1),
        (_) => _emitCurrent(),
      );
      if (_metadata != null) {
        _emit(TorrentTaskState.downloading);
      }
    } catch (e) {
      AnikumoLogger().e('Torrent: start failed', error: e);
      _emit(TorrentTaskState.error, error: '$e');
    }
  }

  Future<void> pause() async {
    _running = false;
    _announceTimer?.cancel();
    _speedTimer?.cancel();
    for (final peer in _peers.values) {
      peer.destroy();
    }
    _peers.clear();
    await _persist();
    _emit(TorrentTaskState.paused);
  }

  Future<void> resume() async {
    if (_disposed) return;
    await start();
  }

  Future<void> dispose({bool deleteFiles = false}) async {
    _disposed = true;
    _running = false;
    _announceTimer?.cancel();
    _speedTimer?.cancel();
    for (final peer in _peers.values) {
      peer.destroy();
    }
    _peers.clear();
    await _relay?.close(force: true);
    _relay = null;
    try {
      await _dataFile?.close();
    } catch (_) {}
    _dataFile = null;
    if (deleteFiles) {
      try {
        await taskDirectory.delete(recursive: true);
      } catch (_) {}
    } else {
      await _persist();
    }
  }

  /// Picks the file to stream first; piece priority
  /// re-orders around it.
  void selectFile(TorrentFileEntry file) {
    _selectedFile = file;
    _rebuildPieceOrder();
    unawaited(_persist());
    _emitCurrent();
    _pumpRequests();
  }

  void _selectDefaultFile() {
    final metadata = _metadata!;
    TorrentFileEntry? restored;
    for (final file in metadata.files) {
      if (file.path == _restoredSelectedPath) restored = file;
    }
    _selectedFile = restored ?? metadata.mainVideoFile ?? metadata.files.first;
    _rebuildPieceOrder();
  }

  void _rebuildPieceOrder() {
    final metadata = _metadata;
    final selected = _selectedFile;
    if (metadata == null || selected == null) return;
    final range = metadata.piecesForFile(selected);
    _pieceOrder = sequentialPieceOrder(
      pieceCount: metadata.pieceCount,
      firstPiece: range.first,
      lastPiece: range.last,
    );
  }

  Future<void> _prepareDataFile() async {
    final metadata = _metadata!;
    _havePieces = List<bool>.filled(metadata.pieceCount, false);
    final restored = _restoredBitfield;
    if (restored != null) {
      try {
        final bytes = base64Decode(restored);
        for (var i = 0; i < metadata.pieceCount; i++) {
          final byte = i ~/ 8 < bytes.length ? bytes[i ~/ 8] : 0;
          _havePieces[i] = (byte >> (7 - i % 8)) & 1 == 1;
        }
      } catch (_) {
        _havePieces = List<bool>.filled(metadata.pieceCount, false);
      }
    }
    final file = _dataPath;
    if (!await file.exists()) {
      await file.create(recursive: true);
      // Sparse preallocation to the full logical size.
      final raf = await file.open(mode: FileMode.write);
      await raf.truncate(metadata.totalLength);
      await raf.close();
      _havePieces = List<bool>.filled(metadata.pieceCount, false);
    }
    _dataFile = await file.open(mode: FileMode.append);
    _downloadedBytes = 0;
    for (var i = 0; i < metadata.pieceCount; i++) {
      if (_havePieces[i]) _downloadedBytes += metadata.pieceSize(i);
    }
    await _persist();
  }

  Future<void> _persist() async {
    final metadata = _metadata;
    if (metadata == null || _disposed && _dataFile == null) return;
    try {
      await taskDirectory.create(recursive: true);
      final bitfield = Uint8List((metadata.pieceCount + 7) ~/ 8);
      for (var i = 0; i < metadata.pieceCount; i++) {
        if (_havePieces[i]) bitfield[i ~/ 8] |= 1 << (7 - i % 8);
      }
      await File('${taskDirectory.path}/meta.json').writeAsString(
        jsonEncode({
          'infoDict': base64Encode(metadata.infoDictBytes),
          'trackers': metadata.trackers,
          'bitfield': base64Encode(bitfield),
          'selectedPath': _selectedFile?.path,
          'name': metadata.name,
        }),
      );
    } catch (e) {
      AnikumoLogger().w('Torrent: persist failed', error: e);
    }
  }

  // ---- tracker announce ----

  Future<void> _announce() async {
    if (!_running) return;
    for (final tracker in _trackers.take(6)) {
      unawaited(_announceOne(tracker));
    }
  }

  Future<void> _announceOne(String tracker) async {
    try {
      final peers = tracker.startsWith('udp://')
          ? await _announceUdp(Uri.parse(tracker))
          : await _announceHttp(Uri.parse(tracker));
      for (final peer in peers) {
        final key = '${peer.host}:${peer.port}';
        if (_knownPeers.add(key)) {
          unawaited(_connectPeer(peer.host, peer.port));
        }
      }
    } catch (e) {
      AnikumoLogger().w('Torrent: announce $tracker failed', error: e);
    }
  }

  int get _leftBytes {
    final metadata = _metadata;
    if (metadata == null) return 0;
    return max(0, metadata.totalLength - _downloadedBytes);
  }

  Future<List<({String host, int port})>> _announceHttp(Uri tracker) async {
    String encodeBytes(Uint8List bytes) =>
        bytes.map((b) => '%${b.toRadixString(16).padLeft(2, '0')}').join();
    final uri = tracker.replace(
      queryParameters: {
        ...tracker.queryParameters,
        'peer_id': ascii.decode(_peerId),
        'port': '6881',
        'uploaded': '$_uploadedBytes',
        'downloaded': '$_downloadedBytes',
        'left': '$_leftBytes',
        'compact': '1',
        'event': 'started',
      },
    );
    // info_hash must be raw bytes percent-encoded; build
    // the final URL by hand so Uri does not re-encode.
    final url = '$uri&info_hash=${encodeBytes(_infoHash)}';
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final request = await client.getUrl(Uri.parse(url));
      final response = await request.close().timeout(
        const Duration(seconds: 15),
      );
      final body = await response.fold<BytesBuilder>(
        BytesBuilder(),
        (builder, chunk) => builder..add(chunk),
      );
      final decoded = Bencode.decode(body.toBytes()).value;
      if (decoded is! Map<String, Object?>) return const [];
      final peers = decoded['peers'];
      if (peers is Uint8List) return parseCompactPeers(peers);
      if (peers is List) {
        return [
          for (final peer in peers)
            if (peer is Map<String, Object?>)
              (
                host: peer['ip'] is Uint8List
                    ? utf8.decode(peer['ip'] as Uint8List)
                    : '${peer['ip']}',
                port: peer['port'] is int ? peer['port'] as int : 0,
              ),
        ].where((p) => p.port > 0 && p.host.isNotEmpty).toList();
      }
      return const [];
    } finally {
      client.close(force: true);
    }
  }

  Future<List<({String host, int port})>> _announceUdp(Uri tracker) async {
    final addresses = await InternetAddress.lookup(
      tracker.host,
    ).timeout(const Duration(seconds: 10));
    if (addresses.isEmpty) return const [];
    final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    final completer = Completer<List<({String host, int port})>>();
    final random = Random.secure();
    final connectTransaction = random.nextInt(1 << 31);
    final announceTransaction = random.nextInt(1 << 31);
    var connectionId = 0;
    Timer? timeout;
    void finish(List<({String host, int port})> peers) {
      if (!completer.isCompleted) completer.complete(peers);
    }

    timeout = Timer(const Duration(seconds: 15), () => finish(const []));
    socket.listen((event) {
      if (event != RawSocketEvent.read) return;
      final datagram = socket.receive();
      if (datagram == null || datagram.data.length < 8) return;
      final view = ByteData.sublistView(datagram.data);
      final action = view.getUint32(0);
      final transaction = view.getUint32(4);
      if (action == 0 && transaction == connectTransaction) {
        if (datagram.data.length < 16) return;
        connectionId = view.getUint64(8);
        final request = Uint8List(98);
        final reqView = ByteData.view(request.buffer);
        reqView.setUint64(0, connectionId);
        reqView.setUint32(8, 1); // announce
        reqView.setUint32(12, announceTransaction);
        request.setRange(16, 36, _infoHash);
        request.setRange(36, 56, _peerId);
        reqView.setUint64(56, _downloadedBytes);
        reqView.setUint64(64, _leftBytes);
        reqView.setUint64(72, _uploadedBytes);
        reqView.setUint32(80, 2); // event started
        reqView.setUint32(84, 0); // IP default
        reqView.setUint32(88, random.nextInt(1 << 31)); // key
        reqView.setInt32(92, -1); // num_want
        reqView.setUint16(96, 6881);
        socket.send(request, addresses.first, tracker.port);
      } else if (action == 1 && transaction == announceTransaction) {
        if (datagram.data.length <= 20) {
          finish(const []);
          return;
        }
        finish(parseCompactPeers(Uint8List.sublistView(datagram.data, 20)));
      }
    });
    final connect = Uint8List(16);
    final connectView = ByteData.view(connect.buffer);
    connectView.setUint64(0, 0x41727101980);
    connectView.setUint32(8, 0);
    connectView.setUint32(12, connectTransaction);
    socket.send(connect, addresses.first, tracker.port);
    try {
      return await completer.future;
    } finally {
      timeout.cancel();
      socket.close();
    }
  }

  // ---- peer wire ----

  Future<void> _connectPeer(String host, int port) async {
    if (!_running || _disposed) return;
    final key = '$host:$port';
    if (_peers.containsKey(key) || _peers.length >= _maxPeers) return;
    final peer = _Peer(host, port);
    _peers[key] = peer;
    try {
      final socket = await Socket.connect(
        host,
        port,
        timeout: const Duration(seconds: 10),
      );
      if (!_running) {
        socket.destroy();
        _peers.remove(key);
        return;
      }
      peer.socket = socket;
      socket.add(torrentHandshake(infoHash: _infoHash, peerId: _peerId));
      socket.listen(
        (chunk) => _onPeerData(peer, chunk),
        onError: (_) => _dropPeer(peer),
        onDone: () => _dropPeer(peer),
        cancelOnError: true,
      );
    } catch (_) {
      _peers.remove(key);
    }
  }

  void _dropPeer(_Peer peer) {
    peer.destroy();
    _peers.remove('${peer.host}:${peer.port}');
    // Its in-flight blocks become requestable again.
    _pumpRequests();
  }

  void _send(_Peer peer, Uint8List message) {
    try {
      peer.socket?.add(message);
    } catch (_) {
      _dropPeer(peer);
    }
  }

  void _onPeerData(_Peer peer, Uint8List chunk) {
    peer.lastSeen = DateTime.now();
    peer.buffer.add(chunk);
    var bytes = peer.buffer.toBytes();
    peer.buffer.clear();
    var offset = 0;
    if (!peer.handshakeDone) {
      if (bytes.length < 68) {
        peer.buffer.add(bytes);
        return;
      }
      if (bytes[0] != 19 ||
          ascii.decode(bytes.sublist(1, 20), allowInvalid: true) !=
              'BitTorrent protocol') {
        _dropPeer(peer);
        return;
      }
      peer.extensionProtocol = bytes[25] & 0x10 != 0;
      peer.handshakeDone = true;
      offset = 68;
      if (peer.extensionProtocol) {
        _sendExtendedHandshake(peer);
      }
      if (_metadata != null && _havePieces.any((h) => h)) {
        _send(peer, torrentPeerMessage(5, _bitfieldBytes()));
      }
      _send(peer, torrentPeerMessage(2)); // interested
      peer.interestedSent = true;
      _emitCurrent();
    }
    while (bytes.length - offset >= 4) {
      final length = ByteData.sublistView(bytes, offset).getUint32(0);
      if (length > 2 * 1024 * 1024) {
        _dropPeer(peer);
        return;
      }
      if (bytes.length - offset < 4 + length) break;
      if (length == 0) {
        offset += 4;
        continue; // keep-alive
      }
      final id = bytes[offset + 4];
      final payload = Uint8List.sublistView(
        bytes,
        offset + 5,
        offset + 4 + length,
      );
      offset += 4 + length;
      _onPeerMessage(peer, id, payload);
      if (peer.socket == null) return;
    }
    if (offset < bytes.length) {
      peer.buffer.add(Uint8List.sublistView(bytes, offset));
    }
  }

  Uint8List _bitfieldBytes() {
    final bytes = Uint8List((_havePieces.length + 7) ~/ 8);
    for (var i = 0; i < _havePieces.length; i++) {
      if (_havePieces[i]) bytes[i ~/ 8] |= 1 << (7 - i % 8);
    }
    return bytes;
  }

  void _sendExtendedHandshake(_Peer peer) {
    final payload = Bencode.encode({
      'm': {'ut_metadata': 1},
    });
    _send(peer, torrentPeerMessage(20, [0, ...payload]));
  }

  void _onPeerMessage(_Peer peer, int id, Uint8List payload) {
    switch (id) {
      case 0: // choke
        peer.choked = true;
        peer.inFlight.clear();
      case 1: // unchoke
        peer.choked = false;
        _pumpRequests();
      case 2: // interested → unchoke them (we seed)
        _send(peer, torrentPeerMessage(1));
      case 4: // have
        if (payload.length >= 4) {
          peer.pieces.add(ByteData.sublistView(payload).getUint32(0));
          _pumpRequests();
        }
      case 5: // bitfield
        for (var i = 0; i < payload.length * 8; i++) {
          if ((payload[i ~/ 8] >> (7 - i % 8)) & 1 == 1) {
            peer.pieces.add(i);
          }
        }
        _pumpRequests();
      case 6: // request (upload)
        unawaited(_serveBlock(peer, payload));
      case 7: // piece
        unawaited(_onPieceBlock(peer, payload));
      case 20: // extended
        _onExtendedMessage(peer, payload);
    }
  }

  void _onExtendedMessage(_Peer peer, Uint8List payload) {
    if (payload.isEmpty) return;
    final extendedId = payload[0];
    if (extendedId == 0) {
      // Their handshake: learn ut_metadata id + size.
      try {
        final decoded = Bencode.decode(Uint8List.sublistView(payload, 1)).value;
        if (decoded is Map<String, Object?>) {
          final m = decoded['m'];
          if (m is Map<String, Object?> && m['ut_metadata'] is int) {
            peer.utMetadataId = m['ut_metadata'] as int;
          }
          if (decoded['metadata_size'] is int) {
            peer.metadataSize = decoded['metadata_size'] as int;
            _metadataSize ??= peer.metadataSize;
          }
        }
      } catch (_) {}
      _pumpMetadataRequests();
      return;
    }
    // ut_metadata data/reject for us (we advertised id 1).
    if (_metadata != null) return;
    try {
      // The dict is followed by raw metadata bytes; find
      // where the dict ends by decoding progressively.
      final body = Uint8List.sublistView(payload, 1);
      Map<String, Object?>? header;
      var headerLength = 0;
      for (var end = 1; end <= body.length; end++) {
        try {
          final decoded = Bencode.decode(Uint8List.sublistView(body, 0, end));
          if (decoded.value is Map<String, Object?>) {
            header = decoded.value as Map<String, Object?>;
            headerLength = end;
            break;
          }
        } catch (_) {
          continue;
        }
      }
      if (header == null) return;
      final msgType = header['msg_type'];
      final piece = header['piece'];
      if (msgType == 1 && piece is int) {
        _metadataPieces[piece] = Uint8List.sublistView(body, headerLength);
        _metadataRequested.remove(piece);
        unawaited(_tryAssembleMetadata());
      } else if (msgType == 2 && piece is int) {
        _metadataRequested.remove(piece);
      }
    } catch (_) {}
  }

  void _pumpMetadataRequests() {
    if (_metadata != null || !_running) return;
    final size = _metadataSize;
    if (size == null || size <= 0) return;
    final pieceCount = (size + _blockSize - 1) ~/ _blockSize;
    for (final peer in _peers.values) {
      if (peer.utMetadataId == null || !peer.handshakeDone) continue;
      for (var piece = 0; piece < pieceCount; piece++) {
        if (_metadataPieces.containsKey(piece) ||
            _metadataRequested.contains(piece)) {
          continue;
        }
        _metadataRequested.add(piece);
        final request = Bencode.encode({'msg_type': 0, 'piece': piece});
        _send(peer, torrentPeerMessage(20, [peer.utMetadataId!, ...request]));
        break; // one outstanding per peer
      }
    }
  }

  Future<void> _tryAssembleMetadata() async {
    final size = _metadataSize;
    if (size == null || _metadata != null) return;
    final pieceCount = (size + _blockSize - 1) ~/ _blockSize;
    if (_metadataPieces.length < pieceCount) {
      _pumpMetadataRequests();
      return;
    }
    final builder = BytesBuilder();
    for (var i = 0; i < pieceCount; i++) {
      builder.add(_metadataPieces[i]!);
    }
    final infoBytes = Uint8List.sublistView(builder.toBytes(), 0, size);
    if (!_bytesEqual(sha1.convert(infoBytes).bytes, _infoHash)) {
      // Bad metadata from a peer: start over.
      _metadataPieces.clear();
      _metadataRequested.clear();
      _pumpMetadataRequests();
      return;
    }
    try {
      final decoded = Bencode.decode(
        Uint8List.fromList([...ascii.encode('d4:info'), ...infoBytes, 0x65]),
      );
      final root = decoded.value as Map<String, Object?>;
      _metadata = metadataFromInfoDict(
        root['info'] as Map<String, Object?>,
        infoBytes: infoBytes,
        trackers: _magnet?.trackers ?? const [],
      );
    } catch (e) {
      _emit(TorrentTaskState.error, error: '$e');
      return;
    }
    await _prepareDataFile();
    _selectDefaultFile();
    // Announce our bitfield + interest to everyone.
    for (final peer in _peers.values) {
      if (!peer.handshakeDone) continue;
      _send(peer, torrentPeerMessage(2));
    }
    _emit(TorrentTaskState.downloading);
    _pumpRequests();
  }

  static bool _bytesEqual(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  // ---- piece download ----

  void _pumpRequests() {
    if (!_running || _metadata == null) {
      _pumpMetadataRequests();
      return;
    }
    final metadata = _metadata!;
    for (final peer in _peers.values) {
      if (!peer.handshakeDone || peer.choked) continue;
      while (peer.inFlightCount < _pipelinePerPeer) {
        final request = _nextRequest(peer, metadata);
        if (request == null) break;
        final payload = Uint8List(12);
        final view = ByteData.view(payload.buffer);
        view.setUint32(0, request.piece);
        view.setUint32(4, request.begin);
        view.setUint32(8, request.length);
        peer.inFlight
            .putIfAbsent(request.piece, () => {})
            .add(request.begin ~/ _blockSize);
        _send(peer, torrentPeerMessage(6, payload));
      }
    }
  }

  ({int piece, int begin, int length})? _nextRequest(
    _Peer peer,
    TorrentMetadata metadata,
  ) {
    for (final piece in _pieceOrder) {
      if (_havePieces[piece] || !peer.pieces.contains(piece)) continue;
      final buffer = _buffers.putIfAbsent(
        piece,
        () => _PieceBuffer(metadata.pieceSize(piece)),
      );
      final inFlight = <int>{
        for (final other in _peers.values)
          ...(other.inFlight[piece] ?? const <int>{}),
      };
      final missing = buffer.nextMissing(inFlight);
      if (missing != null) {
        return (piece: piece, begin: missing.begin, length: missing.length);
      }
    }
    return null;
  }

  Future<void> _onPieceBlock(_Peer peer, Uint8List payload) async {
    final metadata = _metadata;
    if (metadata == null || payload.length < 8) return;
    final view = ByteData.sublistView(payload);
    final piece = view.getUint32(0);
    final begin = view.getUint32(4);
    if (piece >= metadata.pieceCount || _havePieces[piece]) return;
    final block = Uint8List.sublistView(payload, 8);
    peer.inFlight[piece]?.remove(begin ~/ _blockSize);
    final buffer = _buffers.putIfAbsent(
      piece,
      () => _PieceBuffer(metadata.pieceSize(piece)),
    );
    buffer.addBlock(begin, block);
    if (!buffer.complete) {
      _pumpRequests();
      return;
    }
    _buffers.remove(piece);
    final digest = sha1.convert(buffer.data).bytes;
    if (!_bytesEqual(digest, metadata.pieceHashes[piece])) {
      // Corrupt piece: drop and re-request.
      _pumpRequests();
      return;
    }
    _havePieces[piece] = true;
    _downloadedBytes += metadata.pieceSize(piece);
    final raf = _dataFile;
    if (raf != null) {
      await raf.setPosition(piece * metadata.pieceLength);
      await raf.writeFrom(buffer.data);
      await raf.flush();
    }
    final havePayload = Uint8List(4);
    ByteData.view(havePayload.buffer).setUint32(0, piece);
    for (final other in _peers.values) {
      if (other.handshakeDone) _send(other, torrentPeerMessage(4, havePayload));
    }
    if (piece % 16 == 0 || progress.value.isComplete) {
      unawaited(_persist());
    }
    if (_downloadedBytes >= metadata.totalLength) {
      await _persist();
      await _materializeSelectedFile();
      _emit(TorrentTaskState.seeding);
    } else {
      _emitCurrent();
    }
    _pumpRequests();
  }

  Future<void> _serveBlock(_Peer peer, Uint8List payload) async {
    final metadata = _metadata;
    final raf = _dataFile;
    if (metadata == null || raf == null || payload.length < 12) return;
    final view = ByteData.sublistView(payload);
    final piece = view.getUint32(0);
    final begin = view.getUint32(4);
    final length = view.getUint32(8);
    if (piece >= metadata.pieceCount ||
        !_havePieces[piece] ||
        length <= 0 ||
        length > 128 * 1024 ||
        begin + length > metadata.pieceSize(piece)) {
      return;
    }
    await raf.setPosition(piece * metadata.pieceLength + begin);
    final data = await raf.read(length);
    final message = Uint8List(8 + data.length);
    final messageView = ByteData.view(message.buffer);
    messageView.setUint32(0, piece);
    messageView.setUint32(4, begin);
    message.setRange(8, message.length, data);
    _uploadedBytes += data.length;
    _send(peer, torrentPeerMessage(7, message));
  }

  /// Copies the completed selected file out of the
  /// logical stream into `<save>/<name>/<path>` so it
  /// shows up as a plain local video file.
  Future<File?> _materializeSelectedFile() async {
    final metadata = _metadata;
    final selected = _selectedFile;
    if (metadata == null || selected == null) return null;
    try {
      final target = File(
        '${saveDirectory.path}/${metadata.name}/${selected.path}',
      );
      await target.parent.create(recursive: true);
      final source = await _dataPath.open();
      final sink = target.openWrite();
      await source.setPosition(selected.offset);
      var remaining = selected.length;
      while (remaining > 0) {
        final chunk = await source.read(min(1024 * 1024, remaining));
        if (chunk.isEmpty) break;
        sink.add(chunk);
        remaining -= chunk.length;
      }
      await sink.close();
      await source.close();
      return target;
    } catch (e) {
      AnikumoLogger().w('Torrent: materialize failed', error: e);
      return null;
    }
  }

  // ---- loopback relay for the player ----

  /// Starts (once) the loopback relay and returns the
  /// stream URL for [file]. The relay waits for pieces
  /// as the player reads, so playback starts long
  /// before the download finishes.
  Future<Uri> streamUrlFor(TorrentFileEntry file) async {
    if (_relay == null) {
      _relay = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      _relay!.listen(_handleRelayRequest);
    }
    return Uri.parse(
      'http://127.0.0.1:${_relay!.port}/stream/${Uri.encodeComponent(file.path)}',
    );
  }

  Future<void> _handleRelayRequest(HttpRequest request) async {
    final metadata = _metadata;
    final selected = _selectedFile;
    if (metadata == null || selected == null) {
      request.response.statusCode = HttpStatus.serviceUnavailable;
      await request.response.close();
      return;
    }
    final range = parseRangeHeader(
      request.headers.value(HttpHeaders.rangeHeader),
      selected.length,
    );
    final start = range?.start ?? 0;
    final end = range?.end ?? selected.length - 1;
    final response = request.response;
    response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
    response.headers.contentType = ContentType.parse(
      _contentTypeFor(selected.name),
    );
    if (range != null) {
      response.statusCode = HttpStatus.partialContent;
      response.headers.set(
        HttpHeaders.contentRangeHeader,
        'bytes $start-$end/${selected.length}',
      );
    }
    response.contentLength = end - start + 1;
    var cursor = start;
    try {
      while (cursor <= end) {
        final availableEnd = contiguousAvailableEnd(
          fromByte: selected.offset + cursor,
          pieceLength: metadata.pieceLength,
          havePieces: _havePieces,
          totalLength: metadata.totalLength,
        );
        final serveUntil = min(end + 1, availableEnd - selected.offset);
        if (serveUntil <= cursor) {
          if (!_running && !_havePieces.any((h) => h)) break;
          // Wait for the next piece (bounded so a dead
          // swarm surfaces as a player error, not a hang).
          final waited = await _waitForPiece(
            (selected.offset + cursor) ~/ metadata.pieceLength,
          );
          if (!waited) break;
          continue;
        }
        final raf = await _dataPath.open();
        await raf.setPosition(selected.offset + cursor);
        final chunk = await raf.read(min(256 * 1024, serveUntil - cursor));
        await raf.close();
        if (chunk.isEmpty) break;
        response.add(chunk);
        cursor += chunk.length;
        await response.flush();
      }
    } catch (_) {
      // Player went away mid-stream; nothing to do.
    } finally {
      try {
        await response.close();
      } catch (_) {}
    }
  }

  Future<bool> _waitForPiece(int piece) async {
    final deadline = DateTime.now().add(const Duration(seconds: 45));
    while (DateTime.now().isBefore(deadline)) {
      if (piece < _havePieces.length && _havePieces[piece]) return true;
      if (_disposed) return false;
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    return piece < _havePieces.length && _havePieces[piece];
  }

  static String _contentTypeFor(String name) {
    final lower = name.toLowerCase();
    if (lower.endsWith('.mp4') || lower.endsWith('.m4v')) return 'video/mp4';
    if (lower.endsWith('.webm')) return 'video/webm';
    if (lower.endsWith('.mov')) return 'video/quicktime';
    if (lower.endsWith('.mkv')) return 'video/x-matroska';
    if (lower.endsWith('.ts')) return 'video/mp2t';
    return 'application/octet-stream';
  }

  // ---- progress ----

  void _emit(TorrentTaskState state, {String? error}) {
    progress.value = TorrentProgress(
      state: state,
      metadata: _metadata,
      selectedFile: _selectedFile,
      downloadedBytes: _downloadedBytes,
      connectedPeers: _peers.values.where((p) => p.handshakeDone).length,
      errorMessage: error,
    );
  }

  void _emitCurrent() {
    if (_disposed) return;
    final now = DateTime.now();
    _speedSamples.add((at: now, down: _downloadedBytes, up: _uploadedBytes));
    _speedSamples.removeWhere(
      (s) => now.difference(s.at) > const Duration(seconds: 5),
    );
    var downSpeed = 0.0;
    var upSpeed = 0.0;
    if (_speedSamples.length >= 2) {
      final first = _speedSamples.first;
      final seconds = now.difference(first.at).inMilliseconds / 1000;
      if (seconds > 0) {
        downSpeed = (_downloadedBytes - first.down) / seconds;
        upSpeed = (_uploadedBytes - first.up) / seconds;
      }
    }
    final complete =
        _metadata != null && _downloadedBytes >= _metadata!.totalLength;
    progress.value = TorrentProgress(
      state: !_running
          ? TorrentTaskState.paused
          : _metadata == null
          ? TorrentTaskState.fetchingMetadata
          : complete
          ? TorrentTaskState.seeding
          : TorrentTaskState.downloading,
      metadata: _metadata,
      selectedFile: _selectedFile,
      downloadedBytes: _downloadedBytes,
      downloadSpeedBps: downSpeed,
      uploadSpeedBps: upSpeed,
      connectedPeers: _peers.values.where((p) => p.handshakeDone).length,
    );
  }
}
