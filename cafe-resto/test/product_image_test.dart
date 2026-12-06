import 'package:cafe_resto_caisse/services/product_images.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('une adresse ou une clé d’image est reconnue', () {
    expect(productImageHint({'image_url': 'https://cafe.test/a.jpg'}), 'https://cafe.test/a.jpg');
    expect(productImageHint({'image_key': 'abc'}), 'abc');
    expect(productImageHint({'images': [{'url': '/storage/a.jpg'}]}), '/storage/a.jpg');
    expect(productImageHint({'has_image': true}), 'has_image');
    expect(productImageHint({'name': 'Espresso'}), isNull);
    expect(imageUrlFromBody('{"data":{"image_url":"https://cafe.test/a.jpg"}}'.codeUnits), 'https://cafe.test/a.jpg');
    expect(looksLikeImage([0xFF, 0xD8, 0, 0, 0, 0, 0, 0]), isTrue);
    expect(looksLikeImage([1, 2, 3]), isFalse);
  });

  test('un chemin /storage devient l’adresse du site', () {
    expect(
      absoluteProductImageUrl('https://lo9ma.saadtejda.com', {'image_url': '/storage/products/a.jpg'}),
      'https://lo9ma.saadtejda.com/storage/products/a.jpg',
    );
    expect(
      absoluteProductImageUrl('https://lo9ma.saadtejda.com/', {'image_url': 'https://lo9ma.saadtejda.com/storage/products/a.jpg'}),
      'https://lo9ma.saadtejda.com/storage/products/a.jpg',
    );
    expect(absoluteProductImageUrl('https://lo9ma.saadtejda.com', {'image_key': 'abc'}), isNull);
    expect(absoluteProductImageUrl(null, {'image_url': '/storage/products/a.jpg'}), isNull);
  });

  test('1 PILON garde son image_url https sans la modifier', () {
    const url = 'https://lo9ma.saadtejda.com/storage/products/koed43MAs6VHKYbexbi7c1KOEWXOR8Y782JuTQYv.jpg';
    final product = {'id': 45, 'name': '1 PILON', 'image_url': url, 'image': url};
    expect(displayImageUrl(null, product), url);
    expect(displayImageUrl('https://autre.exemple', product), url);
    expect(displayImageUrl('https://lo9ma.saadtejda.com', {'id': 45, 'name': '1 PILON', 'image_url': ''}), isNull);
    expect(
      displayImageUrl('https://lo9ma.saadtejda.com/', {'image_url': '/storage/products/a.jpg'}),
      'https://lo9ma.saadtejda.com/storage/products/a.jpg',
    );
  });
}
