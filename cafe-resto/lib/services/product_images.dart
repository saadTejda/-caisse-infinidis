import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Indice d’image envoyé par le catalogue : adresse, chemin, ou simple présence.
String? productImageHint(Map<String, dynamic> product) {
  for (final key in const ['image_url', 'thumbnail_url', 'photo_url', 'picture_url', 'image_path', 'image', 'image_key']) {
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

  static Future<void> prefetch(Dio dio, List<Map<String, dynamic>> products) async {
    try {
      for (final product in products) {
      await fileFor(dio, product);
    }
    updates.value++;
    } catch (_) {}
  }

  static Future<File?> _load(Dio dio, Map<String, dynamic> product, String key) async {
    final folder = await _dir();
    final file = File(p.join(folder.path, key));
    final missing = File(p.join(folder.path, '$key.none'));
    if (await file.exists() && await file.length() > 32) return file;
    if (await missing.exists()) return null;
    final bytes = await _download(dio, product);
    if (bytes == null) {
      await missing.writeAsBytes(const []);
      return null;
    }
    await file.writeAsBytes(bytes, flush: true);
    if (await missing.exists()) await missing.delete();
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
    if (hint != null && (hint.startsWith('http://') || hint.startsWith('https://'))) {
      final direct = await _plainGet(hint);
      if (direct != null) return direct;
    }
    if (hint != null && hint.startsWith('/')) {
      final stored = await _dioGet(dio, hint);
      if (stored != null) return stored;
    } else if (hint != null && hint.contains('/') && hint != 'has_image') {
      final stored = await _dioGet(dio, '/$hint');
      if (stored != null) return stored;
    }
    final id = product['id'] ?? product['product_id'];
    if (id == null) return null;
    return _dioGet(dio, '/api/v1/products/$id/image');
  }

  static Future<List<int>?> _dioGet(Dio dio, String path) async {
    try {
      final response = await dio.get<List<int>>(
        path,
        options: Options(
          responseType: ResponseType.bytes,
          validateStatus: (code) => code != null && code < 500,
        ),
      );
      final bytes = response.data;
      if (response.statusCode == 200 && bytes != null && looksLikeImage(bytes)) return bytes;
    } catch (_) {}
    return null;
  }

  static Future<List<int>?> _plainGet(String url) async {
    final client = HttpClient();
    try {
      final request = await client.getUrl(Uri.parse(url)).timeout(const Duration(seconds: 20));
      final response = await request.close().timeout(const Duration(seconds: 20));
      if (response.statusCode != 200) return null;
      final bytes = await response.fold<List<int>>(<int>[], (list, chunk) => list..addAll(chunk));
      if (!looksLikeImage(bytes)) return null;
      return bytes;
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }
}
