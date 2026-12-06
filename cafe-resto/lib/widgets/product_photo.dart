import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';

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
      _load();
    }
  }

  Future<void> _load() async {
    final file = await ProductImages.fileFor(widget.dio, widget.product);
    if (!mounted || file == null) return;
    setState(() => _file = file);
  }

  @override
  Widget build(BuildContext context) {
    final file = _file;
    if (file == null) return ColoredBox(color: widget.fallback);
    return Image.file(
      file,
      fit: BoxFit.cover,
      errorBuilder: (context, error, stack) => ColoredBox(color: widget.fallback),
    );
  }
}
