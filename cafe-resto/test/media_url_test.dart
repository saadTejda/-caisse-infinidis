import 'package:cafe_resto_caisse/api/media_url.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('joins a storage path to the server', () {
    expect(
      absoluteMediaUrl('/storage/products/cafe.jpg', 'https://lo9ma.saadtejda.com/'),
      'https://lo9ma.saadtejda.com/storage/products/cafe.jpg',
    );
  });

  test('keeps an absolute photo address', () {
    expect(
      absoluteMediaUrl('https://cdn.example/a.jpg', 'https://lo9ma.saadtejda.com'),
      'https://cdn.example/a.jpg',
    );
  });

  test('empty photo stays empty', () {
    expect(absoluteMediaUrl(null, 'https://lo9ma.saadtejda.com'), isNull);
    expect(absoluteMediaUrl('   ', 'https://lo9ma.saadtejda.com'), isNull);
  });
}
