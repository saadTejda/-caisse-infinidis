import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../api/api_client.dart';

/// Indice d’image envoyé par le catalogue : adresse, chemin, ou simple présence.
String? productImageHint(Map<String, dynamic> product) {
  for (final key in const ['image_url', 'thumbnail_url', 'photo_url', 'picture_url', 'image_path', 'image', 'url', 'image_key']) {
    final value = product[key];
    if (value is Map) {
      final nested = value['url'] ?? value['path'] ?? value['image_url'];
      final nestedText = '$nested'.trim();
      if (nestedText.isNotEmpty && nestedText != 'null') return nestedText;
      continue;
    }
    if (value == true) return 'has_image';
    final text = '$value'.trim();
    if (text.isEmpty || text == 'null' || text == 'false') continue;
    return text;
  }
  final flag = product['has_image'];
  if (flag == true || flag == 1 || flag == '1') return 'has_image';
  for (final key in const ['media', 'images']) {
    final nested = _hintFrom(product[key]);
    if (nested != null) return nested;
  }
  return null;
}

String? _hintFrom(dynamic value) {
  if (value is String && value.trim().isNotEmpty && value.trim() != 'null') return value.trim();
  if (value is Map) {
    return productImageHint(Map<String, dynamic>.from(value));
  }
  if (value is List && value.isNotEmpty) return _hintFrom(value.first);
  return null;
}

/// Adresse d’image cachée dans un JSON (`image_url`, `url` ou `data.url`).
String? imageUrlFromBody(List<int> bytes) {
  try {
    final decoded = jsonDecode(utf8.decode(bytes));
    return _urlFrom(decoded);
  } catch (_) {
    return null;
  }
}

String? _urlFrom(dynamic value) {
  if (value is String) {
    final text = value.trim();
    if (text.startsWith('http://') || text.startsWith('https://') || text.startsWith('/')) return text;
  }
  if (value is Map) {
    for (final key in const ['image_url', 'url', 'path']) {
      final found = _urlFrom(value[key]);
      if (found != null) return found;
    }
    return _urlFrom(value['data']);
  }
  return null;
}

/// Adresse affichable : une URL déjà absolue, ou le chemin `/storage/...` collé à l’hôte.
String? absoluteProductImageUrl(String? host, Map<String, dynamic> product) {
  final hint = productImageHint(product);
  if (hint == null || hint == 'has_image') return null;
  if (hint.startsWith('http://') || hint.startsWith('https://')) return hint;
  var path = hint;
  if (!path.startsWith('/')) {
    if (!path.contains('/')) return null;
    path = '/$path';
  }
  final base = (host ?? '').trim().replaceAll(RegExp(r'/+$'), '');
  if (base.isEmpty) return null;
  return '$base$path';
}

bool looksLikeImage(List<int> bytes) {
  if (bytes.length < 8) return false;
  if (bytes[0] == 0xFF && bytes[1] == 0xD8) return true;
  if (bytes[0] == 0x89 && bytes[1] == 0x50) return true;
  if (bytes[0] == 0x47 && bytes[1] == 0x49) return true;
  if (bytes[0] == 0x52 && bytes[1] == 0x49 && bytes.length > 12) return true;
  return false;
}

class ProductImages {
  static final updates = ValueNotifier<int>(0);
  static final _pending = <String, Future<File?>>{};

  static String _token(Map<String, dynamic> product) {
    final hint = productImageHint(product);
    if (hint == null) return 'auto';
    return hint.hashCode.abs().toString();
  }

  static Future<Directory> _dir() async {
    final root = await getApplicationSupportDirectory();
    final folder = Directory(p.join(root.path, 'product_images'));
    if (!await folder.exists()) await folder.create(recursive: true);
    return folder;
  }

  static Future<File?> fileFor(Dio dio, Map<String, dynamic> product) {
    final id = '${product['id'] ?? product['product_id'] ?? ''}';
    if (id.isEmpty) return Future.value(null);
    final key = '${id}_${_token(product)}';
    return _pending[key] ??= _safe(product, key).whenComplete(() => _pending.remove(key));
  }

  static Future<File?> _safe(Map<String, dynamic> product, String key) async {
    try {
      return await _load(product, key);
    } catch (_) {
      return null;
    }
  }

  static Future<void> keepOnly(Iterable<Object?> ids) async {
    final keep = ids.map((id) => '$id').toSet();
    try {
      final folder = await _dir();
      await for (final entry in folder.list()) {
        if (entry is! File) continue;
        final name = p.basename(entry.path);
        final id = name.split('_').first.split('.').first;
        if (keep.contains(id)) continue;
        try {
          await entry.delete();
        } catch (_) {}
      }
    } catch (_) {}
  }
  static Future<void> forget(Object id) async {
    final folder = await _dir();
    await for (final entry in folder.list()) {
      final name = p.basename(entry.path);
      if (entry is File && (name.startsWith('${id}_') || name.startsWith('$id.'))) {
        try {
          await entry.delete();
        } catch (_) {}
      }
    }
  }

  static Future<int> prefetch(Dio dio, List<Map<String, dynamic>> products) async {
    var count = 0;
    try {
      await clearMisses();
      for (final product in products) {
        final file = await fileFor(dio, product);
        if (file != null) count++;
      }
      updates.value++;
    } catch (_) {}
    return count;
  }

  static Future<File?> _load(Map<String, dynamic> product, String key) async {
    final folder = await _dir();
    final file = File(p.join(folder.path, key));
    if (await _fileIsImage(file)) return file;
    if (await file.exists()) {
      try {
        await file.delete();
      } catch (_) {}
    }
    final bytes = await _download(product);
    if (bytes == null || !looksLikeImage(bytes)) return null;
    await file.writeAsBytes(bytes, flush: true);
    updates.value++;
    return file;
  }

  static Future<bool> _fileIsImage(File file) async {
    try {
      if (!await file.exists() || await file.length() <= 32) return false;
      final head = await file.openRead(0, 16).fold<List<int>>(<int>[], (bytes, chunk) => bytes..addAll(chunk));
      return looksLikeImage(head);
    } catch (_) {
      return false;
    }
  }

  static Future<void> clearMisses() async {
    try {
      final folder = await _dir();
      await for (final entry in folder.list()) {
        if (entry is File && entry.path.endsWith('.none')) {
          try {
            await entry.delete();
          } catch (_) {}
        }
      }
    } catch (_) {}
  }

  static Future<List<int>?> _download(Map<String, dynamic> product) async {
    final store = SessionStore();
    final host = (await store.getHost())?.trim().replaceAll(RegExp(r'/+$'), '');
    final url = absoluteProductImageUrl(host, product);
    if (url != null) {
      final fromFile = await _plainGet(Uri.parse(url));
      if (fromFile != null && looksLikeImage(fromFile)) return fromFile;
    }
    final id = product['id'] ?? product['product_id'];
    if (id == null || host == null || host.isEmpty) return null;
    final token = await store.getToken();
    return _plainGet(Uri.parse('$host/api/v1/products/$id/image'), token: token, asApi: true);
  }

  /// Fichier public sans jeton ni cookie. L’API image garde `Accept: application/json`.
  static Future<List<int>?> _plainGet(Uri uri, {String? token, bool asApi = false}) async {
    final client = HttpClient();
    try {
      client.connectionTimeout = const Duration(seconds: 8);
      final request = await client.getUrl(uri).timeout(const Duration(seconds: 8));
      request.followRedirects = true;
      request.headers.set(HttpHeaders.acceptHeader, asApi ? 'application/json' : '*/*');
      if (asApi && token != null && token.isNotEmpty) {
        request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      }
      final response = await request.close().timeout(const Duration(seconds: 12));
      if (response.statusCode != 200) {
        await response.drain<void>();
        return null;
      }
      final builder = BytesBuilder(copy: false);
      await for (final chunk in response.timeout(const Duration(seconds: 12))) {
        builder.add(chunk);
      }
      final bytes = builder.takeBytes();
      return looksLikeImage(bytes) ? bytes : null;
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }
}
