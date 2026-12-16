import 'package:cafe_resto_caisse/printing/ticket_builder.dart';
import 'package:cafe_resto_caisse/printing/ticket_printer.dart';
import 'package:cafe_resto_caisse/screens/pos_screen.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('la Tab A11 garde un panier étroit et des tuiles plus petites', () {
    expect(posCartWidth(800), 256);
    expect(posTileWidth(800), 112);
    expect(posCartWidth(1200), 380);
    expect(posTileWidth(1200), 168);
    expect(posCartWidth(700), 240);
  });

  test('le ticket caisse laisse une marge puis coupe', () {
    final printer = TicketPrinter.fromServer({
      'pos.receipt_printer_enabled': true,
      'pos.receipt_printer_paper_width': '58',
    }, 'receipt');
    expect(printer.cut, isFalse);
    final ticket = TicketBuilder(printer)..init();
    ticket.hr();
    ticket.feed(1);
    ticket.text('Merci de votre visite', alignTo: 'center');
    ticket.feed(5);
    ticket.forceCut();
    final bytes = ticket.bytes;
    expect(bytes.sublist(bytes.length - 4), [0x1D, 0x56, 0x42, 0x00]);
    var fed = false;
    for (var i = 0; i < bytes.length - 2; i++) {
      if (bytes[i] == 0x1B && bytes[i + 1] == 0x64 && bytes[i + 2] == 5) fed = true;
    }
    expect(fed, isTrue);
  });

  test('l’adresse et le téléphone passent sous le nom', () {
    final printer = TicketPrinter.fromServer({
      'pos.receipt_printer_enabled': true,
      'pos.receipt_printer_paper_width': '58',
    }, 'receipt');
    final ticket = TicketBuilder(printer)..init();
    ticket.text('Bienvenue chez nous LO9MA', alignTo: 'center', strong: true);
    ticket.wrap('Hay el ghofran , jardin ghofran', alignTo: 'center');
    ticket.text('0720636430', alignTo: 'center');
    expect(_containsText(ticket.bytes, 'Hay el ghofran , jardin'), isTrue);
    expect(_containsText(ticket.bytes, '0720636430'), isTrue);
  });

  test('un pixel noir devient un point imprimé', () {
    final rgba = List<int>.filled(8 * 4, 255);
    rgba[0] = 0;
    rgba[1] = 0;
    rgba[2] = 0;
    rgba[3] = 255;
    expect(escPosRaster(8, 1, rgba), [0x80]);
    final ticket = TicketBuilder(TicketPrinter.fromPreset(presetById('generic_58'), role: 'receipt'))..init();
    ticket.image(1, 1, [0x80]);
    expect(ticket.bytes.contains(0x76), isTrue);
  });
}

bool _containsText(List<int> bytes, String value) {
  final needle = value.codeUnits;
  for (var i = 0; i <= bytes.length - needle.length; i++) {
    var same = true;
    for (var j = 0; j < needle.length; j++) {
      if (bytes[i + j] != needle[j]) {
        same = false;
        break;
      }
    }
    if (same) return true;
  }
  return false;
}
