import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';

import '../api/api_client.dart';
import '../services/product_images.dart';

class ProductPhoto extends StatefulWidget {
  const ProductPhoto({super.key, required this.product, required this.dio, required this.fallback});

  final Map<String, dynamic> product;
  final Dio dio;
  final Color fallback;

  @override
  State<ProductPhoto> createState() => _ProductPhotoState();
}

class _ProductPhotoState extends State<ProductPhoto> {
  File? _file;
  String? _url;

  @override
  void initState() {
    super.initState();
    ProductImages.updates.addListener(_load);
    _load();
  }

  @override
  void dispose() {
    ProductImages.updates.removeListener(_load);
    super.dispose();
  }

  @override
  void didUpdateWidget(ProductPhoto oldWidget) {
    super.didUpdateWidget(oldWidget);
    if ('${oldWidget.product['id']}' != '${widget.product['id']}' || productImageHint(oldWidget.product) != productImageHint(widget.product)) {
      _file = null;
      _url = null;
      _load();
    }
  }

  Future<void> _load() async {
    String? host;
    try {
      host = await SessionStore().getHost();
    } catch (_) {}
    final url = absoluteProductImageUrl(host, widget.product);
    final file = await ProductImages.fileFor(widget.dio, widget.product);
    if (!mounted) return;
    setState(() {
      _url = url;
      _file = file;
    });
  }

  Widget _cachedOrColor() {
    final file = _file;
    if (file == null) return ColoredBox(color: widget.fallback);
    return Image.file(
      file,
      fit: BoxFit.cover,
      errorBuilder: (context, error, stack) => ColoredBox(color: widget.fallback),
    );
  }

  @override
  Widget build(BuildContext context) {
    final url = _url;
    if (url == null) return _cachedOrColor();
    return Image.network(
      url,
      fit: BoxFit.cover,
      gaplessPlayback: true,
      errorBuilder: (context, error, stack) => _cachedOrColor(),
      loadingBuilder: (context, child, progress) => progress == null ? child : _cachedOrColor(),
    );
  }
}
