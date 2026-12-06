import 'package:cafe_resto_caisse/widgets/product_photo.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('1 PILON affiche image_url dès le premier frame', (tester) async {
    const url = 'https://lo9ma.saadtejda.com/storage/products/koed43MAs6VHKYbexbi7c1KOEWXOR8Y782JuTQYv.jpg';
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 160,
          height: 160,
          child: ProductPhoto(
            product: {'id': 45, 'name': '1 PILON', 'image_url': url},
            dio: Dio(),
            fallback: const Color(0xFF112233),
          ),
        ),
      ),
    );
    final image = tester.widget<Image>(find.byType(Image));
    expect(image.image, isA<NetworkImage>());
    expect((image.image as NetworkImage).url, url);
    expect((image.image as NetworkImage).headers?['Authorization'], isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
