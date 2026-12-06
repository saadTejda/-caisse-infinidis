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
}
