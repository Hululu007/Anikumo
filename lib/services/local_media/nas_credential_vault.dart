import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';
import 'package:win32/win32.dart';

import 'package:anikumo/services/local_media/nas_video_library.dart';

/// No preference/file fallback, including when the desktop vault is locked.
class SystemNasCredentialVault implements NasCredentialVault {
  const SystemNasCredentialVault();
  static const _channel = MethodChannel('com.anikumo.app/nas_vault');
  static const _failure = NasException(NasFailure.credentials);

  @override
  Future<NasCredentials?> read(String id) async {
    final value = await _invoke('read', id);
    if (value == null) return null;
    final data = jsonDecode(value) as List;
    return NasCredentials(data[0] as String, data[1] as String);
  }

  @override
  Future<void> write(String id, NasCredentials credentials) async {
    await _invoke(
      'write',
      id,
      jsonEncode([credentials.username, credentials.password]),
    );
  }

  @override
  Future<void> delete(String id) async => _invoke('delete', id);

  Future<String?> _invoke(String method, String id, [String? value]) async {
    try {
      if (Platform.isWindows) return _windows(method, id, value);
      if (Platform.isLinux) return await _linux(method, id, value);
      return await _channel.invokeMethod<String>(method, {
        'id': id,
        'value': ?value,
      });
    } catch (_) {
      throw _failure;
    }
  }

  String? _windows(String method, String id, String? value) => using((arena) {
    final target = 'Anikumo.NAS.$id'.toNativeUtf16(allocator: arena);
    switch (method) {
      case 'read':
        final out = arena<Pointer<CREDENTIAL>>();
        if (CredRead(target, CRED_TYPE_GENERIC, 0, out) == 0) {
          if (GetLastError() == ERROR_NOT_FOUND) return null;
          throw _failure;
        }
        try {
          final credential = out.value.ref;
          return utf8.decode(
            credential.CredentialBlob.asTypedList(
              credential.CredentialBlobSize,
            ),
          );
        } finally {
          CredFree(out.value);
        }
      case 'write':
        final bytes = utf8.encode(value!);
        final blob = arena<Uint8>(bytes.length);
        blob.asTypedList(bytes.length).setAll(0, bytes);
        final credential = arena<CREDENTIAL>();
        credential.ref
          ..TargetName = target
          ..Type = CRED_TYPE_GENERIC
          ..CredentialBlob = blob
          ..CredentialBlobSize = bytes.length
          ..Persist = CRED_PERSIST_LOCAL_MACHINE;
        if (CredWrite(credential, 0) == 0) throw _failure;
      case 'delete':
        if (CredDelete(target, CRED_TYPE_GENERIC, 0) == 0 &&
            GetLastError() != ERROR_NOT_FOUND) {
          throw _failure;
        }
    }
    return null;
  });

  Future<String?> _linux(String method, String id, String? value) async {
    final action = switch (method) {
      'read' => 'lookup',
      'write' => 'store',
      _ => 'clear',
    };
    final process = await Process.start('secret-tool', [
      action,
      if (method == 'write') '--label=Anikumo WebDAV',
      'application',
      'com.anikumo.app',
      'nas-server',
      id,
    ]);
    final streams = Future.wait([
      process.stdout.transform(utf8.decoder).join(),
      process.stderr.drain<void>(),
    ]);
    try {
      // The secret is never a command-line argument or environment variable.
      if (value != null) process.stdin.write(value);
      await process.stdin.close();
      final code = await process.exitCode.timeout(const Duration(seconds: 20));
      final output = (await streams).first as String;
      if (code == 1 && method != 'write') return null;
      if (code != 0) throw _failure;
      return method == 'read' ? output.trimRight() : null;
    } finally {
      process.kill();
    }
  }
}
