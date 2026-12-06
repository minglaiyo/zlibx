// Send-to-Kindle: email a downloaded book to the user's Kindle address.
//
// Ported in spirit from heartleo/zlib's `send-to-kindle` feature, but
// implemented purely in-app (no CLI). The SMTP credentials are secrets
// and live in [SecureStorage] (Android Keystore), never in Hive; the
// rest of the connection settings ride along in the same store so a
// single load()/save() pair owns the whole config.
//
// Gmail and most providers require an app-specific password for SMTP;
// the settings page spells that out. Kindle only accepts attachments
// from addresses the user has approved in Amazon's "Personal Document
// Settings".
import 'dart:io';

import 'package:mailer/mailer.dart';
import 'package:mailer/smtp_server.dart';

import 'secure_storage.dart';

/// The full SMTP + destination configuration.
class KindleConfig {
  final String host;
  final int port;
  final bool ssl;
  final String username;
  final String password;
  final String fromAddress;
  final String kindleEmail;

  const KindleConfig({
    required this.host,
    required this.port,
    required this.ssl,
    required this.username,
    required this.password,
    required this.fromAddress,
    required this.kindleEmail,
  });

  bool get isComplete =>
      host.trim().isNotEmpty &&
      username.trim().isNotEmpty &&
      password.isNotEmpty &&
      kindleEmail.trim().isNotEmpty;

  KindleConfig copyWith({
    String? host,
    int? port,
    bool? ssl,
    String? username,
    String? password,
    String? fromAddress,
    String? kindleEmail,
  }) {
    return KindleConfig(
      host: host ?? this.host,
      port: port ?? this.port,
      ssl: ssl ?? this.ssl,
      username: username ?? this.username,
      password: password ?? this.password,
      fromAddress: fromAddress ?? this.fromAddress,
      kindleEmail: kindleEmail ?? this.kindleEmail,
    );
  }
}

/// Thrown when the user tries to send before the config is complete.
class KindleNotConfigured implements Exception {
  const KindleNotConfigured();
}

/// A send failed; [message] is already user-presentable.
class KindleSendException implements Exception {
  final String message;
  const KindleSendException(this.message);
  @override
  String toString() => message;
}

class KindleSender {
  static const _kHost = 'kindle_smtp_host';
  static const _kPort = 'kindle_smtp_port';
  static const _kSsl = 'kindle_smtp_ssl';
  static const _kUser = 'kindle_smtp_user';
  static const _kPass = 'kindle_smtp_pass';
  static const _kFrom = 'kindle_from';
  static const _kTo = 'kindle_email';

  static const KindleConfig empty = KindleConfig(
    host: '',
    port: 465,
    ssl: true,
    username: '',
    password: '',
    fromAddress: '',
    kindleEmail: '',
  );

  /// Load the saved config, or [empty] when nothing is stored yet.
  static Future<KindleConfig> load() async {
    final host = await SecureStorage.read(_kHost) ?? '';
    final port = int.tryParse(await SecureStorage.read(_kPort) ?? '') ?? 465;
    final ssl = (await SecureStorage.read(_kSsl) ?? 'true') == 'true';
    final user = await SecureStorage.read(_kUser) ?? '';
    final pass = await SecureStorage.read(_kPass) ?? '';
    final from = await SecureStorage.read(_kFrom) ?? '';
    final to = await SecureStorage.read(_kTo) ?? '';
    return KindleConfig(
      host: host,
      port: port,
      ssl: ssl,
      username: user,
      password: pass,
      fromAddress: from,
      kindleEmail: to,
    );
  }

  static Future<void> save(KindleConfig c) async {
    await SecureStorage.write(_kHost, c.host.trim());
    await SecureStorage.write(_kPort, c.port.toString());
    await SecureStorage.write(_kSsl, c.ssl ? 'true' : 'false');
    await SecureStorage.write(_kUser, c.username.trim());
    await SecureStorage.write(_kPass, c.password);
    await SecureStorage.write(_kFrom, c.fromAddress.trim());
    await SecureStorage.write(_kTo, c.kindleEmail.trim());
  }

  static Future<void> clear() async {
    for (final key in <String>[
      _kHost,
      _kPort,
      _kSsl,
      _kUser,
      _kPass,
      _kFrom,
      _kTo,
    ]) {
      await SecureStorage.delete(key);
    }
  }

  /// Email [file] to the configured Kindle address. Throws
  /// [KindleNotConfigured] or [KindleSendException].
  static Future<void> sendBook(
    File file, {
    required String title,
    KindleConfig? config,
  }) async {
    final c = config ?? await load();
    if (!c.isComplete) throw const KindleNotConfigured();
    if (!await file.exists()) {
      throw const KindleSendException('File not found');
    }
    final message = Message()
      ..from = Address(
        c.fromAddress.trim().isEmpty ? c.username.trim() : c.fromAddress.trim(),
        'zlibx',
      )
      ..recipients.add(c.kindleEmail.trim())
      ..subject = title.isEmpty ? 'Book' : title
      ..text = 'Sent from zlibx'
      ..attachments.add(FileAttachment(file));
    try {
      await send(message, _server(c));
    } catch (error) {
      throw KindleSendException(error.toString());
    }
  }

  /// Send a short mail with no attachment, to verify the SMTP settings.
  static Future<void> sendTest({KindleConfig? config}) async {
    final c = config ?? await load();
    if (!c.isComplete) throw const KindleNotConfigured();
    final message = Message()
      ..from = Address(
        c.fromAddress.trim().isEmpty ? c.username.trim() : c.fromAddress.trim(),
        'zlibx',
      )
      ..recipients.add(c.kindleEmail.trim())
      ..subject = 'zlibx test'
      ..text = 'This is a test message from zlibx.';
    try {
      await send(message, _server(c));
    } catch (error) {
      throw KindleSendException(error.toString());
    }
  }

  static SmtpServer _server(KindleConfig c) => SmtpServer(
        c.host.trim(),
        port: c.port,
        ssl: c.ssl,
        username: c.username.trim(),
        password: c.password,
        allowInsecure: false,
      );
}
