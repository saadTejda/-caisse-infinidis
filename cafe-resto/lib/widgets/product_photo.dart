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
  String? _url;

  @override
  void initState() {
    super.initState();
    _url = displayImageUrl(null, widget.product);
    if (_url == null) _resolveHost();
  }

  @override
  void didUpdateWidget(ProductPhoto oldWidget) {
    super.didUpdateWidget(oldWidget);
    final next = displayImageUrl(null, widget.product);
    if (next != null) {
      _url = next;
      return;
    }
    if ('${oldWidget.product['id']}' != '${widget.product['id']}' || oldWidget.product['image_url'] != widget.product['image_url']) {
      _url = null;
      _resolveHost();
    }
  }

  Future<void> _resolveHost() async {
    String? host;
    try {
      host = await SessionStore().getHost();
    } catch (_) {}
    final url = displayImageUrl(host, widget.product);
    if (!mounted || url == null || url == _url) return;
    setState(() => _url = url);
  }

  @override
  Widget build(BuildContext context) {
    final url = _url ?? displayImageUrl(null, widget.product);
    if (url == null) return ColoredBox(color: widget.fallback);
    return Image.network(
      url,
      fit: BoxFit.cover,
      gaplessPlayback: true,
      headers: const {'Accept': '*/*'},
      errorBuilder: (context, error, stack) => ColoredBox(color: widget.fallback),
      loadingBuilder: (context, child, progress) => progress == null ? child : ColoredBox(color: widget.fallback),
    );
  }
}
