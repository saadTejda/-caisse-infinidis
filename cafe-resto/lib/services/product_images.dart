import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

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
    return _pending[key] ??= _safe(dio, product, key).whenComplete(() => _pending.remove(key));
  }

  static Future<File?> _safe(Dio dio, Map<String, dynamic> product, String key) async {
    try {
      return await _load(dio, product, key);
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

  static Future<File?> _load(Dio dio, Map<String, dynamic> product, String key) async {
    final folder = await _dir();
    final file = File(p.join(folder.path, key));
    if (await file.exists() && await file.length() > 32) return file;
    final bytes = await _download(dio, product);
    if (bytes == null) return null;
    await file.writeAsBytes(bytes, flush: true);
    updates.value++;
    return file;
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

  static Future<List<int>?> _download(Dio dio, Map<String, dynamic> product) async {
    final hint = productImageHint(product);
    if (hint != null && hint != 'has_image') {
      var location = hint;
      if (!location.startsWith('http://') && !location.startsWith('https://') && !location.startsWith('/')) {
        if (location.contains('/')) location = '/$location';
      }
      final fromHint = await _readLocation(dio, location, publicFile: _isPublicFile(location));
      if (fromHint != null) return fromHint;
    }
    final id = product['id'] ?? product['product_id'];
    if (id == null) return null;
    return _readLocation(dio, '/api/v1/products/$id/image');
  }

  static bool _isPublicFile(String location) {
    return location.contains('/storage/') || location.startsWith('http://') || location.startsWith('https://');
  }

  static Future<List<int>?> _readLocation(Dio dio, String location, {int depth = 0, bool publicFile = false}) async {
    if (depth > 2) return null;
    final bytes = await _dioGet(dio, location, skipAuth: publicFile || _isPublicFile(location));
    if (bytes == null) return null;
    if (looksLikeImage(bytes)) return bytes;
    final next = imageUrlFromBody(bytes);
    if (next == null || next == location) return null;
    return _readLocation(dio, next, depth: depth + 1);
  }

  static Future<List<int>?> _dioGet(Dio dio, String path, {bool skipAuth = false}) async {
    try {
      final response = await dio.get<List<int>>(
        path,
        options: Options(
          responseType: ResponseType.bytes,
          sendTimeout: const Duration(seconds: 8),
          receiveTimeout: const Duration(seconds: 8),
          extra: {'skipAuth': skipAuth},
          headers: const {
            'Accept': 'image/*,*/*',
            'Content-Type': '',
          },
          validateStatus: (code) => code != null && code < 500,
        ),
      );
      if (response.statusCode != 200 || response.data == null) return null;
      return response.data;
    } catch (_) {}
    return null;
  }
}
