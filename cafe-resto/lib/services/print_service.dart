import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:print_bluetooth_thermal/print_bluetooth_thermal.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api/api_client.dart';
import '../printing/ticket_builder.dart';
import '../printing/ticket_printer.dart';
import '../printing/ticket_printer_store.dart';

class PrinterConfig {
  PrinterConfig({
    required this.enabled,
    required this.name,
    required this.transport,
    required this.profile,
    required this.host,
    required this.port,
    required this.btAddress,
    required this.paperWidth,
  });

  final bool enabled;
  final String name;
  final String transport; // wifi | bluetooth
  final String profile;
  final String host;
  final int port;
  final String btAddress;
  final String paperWidth; // 58 | 80

  factory PrinterConfig.fromSettings(Map<String, dynamic> settings, String slot) {
    bool asBool(dynamic v) => v == true || v == 1 || v == '1' || v == 'true';
    int asInt(dynamic v, int fallback) {
      if (v is int) return v;
      return int.tryParse('$v') ?? fallback;
    }

    return PrinterConfig(
      enabled: asBool(settings['pos.${slot}_enabled']),
      name: '${settings['pos.${slot}_name'] ?? slot}',
      transport: '${settings['pos.${slot}_transport'] ?? 'wifi'}',
      profile: '${settings['pos.${slot}_profile'] ?? 'generic_escpos'}',
      host: '${settings['pos.${slot}_host'] ?? ''}',
      port: asInt(settings['pos.${slot}_port'], 9100),
      btAddress: '${settings['pos.${slot}_bt_address'] ?? ''}',
      paperWidth: '${settings['pos.${slot}_paper_width'] ?? settings['pos.ticket_width'] ?? '80'}',
    );
  }
}

enum PrinterLink { none, connecting, connected, offline }

String printerLinkLabel(PrinterLink value) {
  switch (value) {
    case PrinterLink.none:
      return 'Aucune imprimante';
    case PrinterLink.connecting:
      return 'Connexion…';
    case PrinterLink.connected:
      return 'Connectée';
    case PrinterLink.offline:
      return 'Hors ligne. Allumez l’imprimante et vérifiez l’appairage.';
  }
}

class PrintService with WidgetsBindingObserver {
  final link = ValueNotifier<PrinterLink>(PrinterLink.none);
  Timer? _watch;
  String? _linkedAddress;
  bool _observing = false;
  bool _connecting = false;
  bool _sending = false;
  TicketPrinter? _watched;

  /// Builds simple ESC/POS bytes (generic profile).
  Uint8List buildTicket({
    required String title,
    required List<String> lines,
    required String paperWidth,
    String? footer,
  }) {
    final cols = paperWidth == '58' ? 32 : 42;
    final out = BytesBuilder();

    void raw(List<int> bytes) => out.add(bytes);
    void text(String value) {
      raw(latin1.encode('$value\n'));
    }

    void rule() => text('-' * cols);

    // Init + code page
    raw([0x1B, 0x40]);
    raw([0x1B, 0x74, 0x00]);

    // Center bold title
    raw([0x1B, 0x61, 0x01]);
    raw([0x1B, 0x45, 0x01]);
    text(title);
    raw([0x1B, 0x45, 0x00]);
    raw([0x1B, 0x61, 0x00]);
    rule();
    for (final line in lines) {
      text(_wrap(line, cols));
    }
    rule();
    if (footer != null && footer.trim().isNotEmpty) {
      raw([0x1B, 0x61, 0x01]);
      text(footer.trim());
      raw([0x1B, 0x61, 0x00]);
    }
    text('');
    // Feed + cut
    raw([0x1B, 0x64, 0x04]);
    raw([0x1D, 0x56, 0x00]);
    return out.toBytes();
  }

  Future<void> send(PrinterConfig printer, Uint8List bytes) async {
    if (!printer.enabled) {
      return;
    }
    if (printer.transport == 'bluetooth') {
      await _sendBluetooth(printer.btAddress, bytes);
      return;
    }
    await _sendWifi(printer.host, printer.port, bytes);
  }

  Future<void> printSale({
    required Map<String, dynamic> settings,
    required String publicRef,
    required List<Map<String, dynamic>> cartLines,
    required String total,
    required String orderType,
    String? kitchenNote,
    String? taxLine,
    String? address,
    String? phone,
    String? logoUrl,
    bool openDrawer = false,
    bool kitchen = true,
  }) async {
    final businessName = '${settings['business.name'] ?? 'Caisse'}';
    final footer = '${settings['business.ticket_footer'] ?? ''}';
    final shopAddress = _shopLine(address, settings, 'address');
    final shopPhone = _shopLine(phone, settings, 'phone');
    final receiptLines = <String>[
      'Ref: $publicRef',
      'Type: $orderType',
      ...cartLines.map((line) {
        final qty = line['quantity'];
        final name = line['name'];
        final lineTotal = line['line_total'];
        return '$qty x $name  $lineTotal';
      }),
      if (taxLine != null && taxLine.isNotEmpty) taxLine,
      'TOTAL: $total',
    ];

    final receipt = await _printerFor('receipt', settings);
    final autoPrint = receipt?.autoPrint ??
        (settings['pos.auto_print'] == true ||
            settings['pos.auto_print'] == 1 ||
            settings['pos.auto_print'] == '1' ||
            settings['pos.auto_print'] == 'true');
    if (receipt != null && receipt.enabled && autoPrint) {
      final logo = await _logoRaster(settings, receipt.paper, logoUrl: logoUrl);
      await _sendQuiet(() => _sendLocal(receipt, _localTicket(receipt, title: businessName, lines: receiptLines, footer: footer, reference: publicRef, logo: logo, receiptCut: true, address: shopAddress, phone: shopPhone)));
    }
    if (openDrawer && receipt != null && receipt.enabled && receipt.drawer) {
      await _sendQuiet(() => _pulseDrawer(receipt));
    }

    final kitchenLines = <String>[
      'CUISINE',
      'Ref: $publicRef',
      'Type: $orderType',
      ...cartLines.map((line) => '${line['quantity']} x ${line['name']}'),
      if (kitchenNote != null && kitchenNote.trim().isNotEmpty) 'Note: $kitchenNote',
    ];

    if (!kitchen) return;
    final count = int.tryParse('${settings['pos.kitchen_printers_count'] ?? '1'}') ?? 1;
    final roles = <String>['kitchen1'];
    if (count >= 2) roles.add('kitchen2');
    for (final role in roles) {
      final printer = await _printerFor(role, settings);
      if (printer == null || !printer.enabled) continue;
      await _sendQuiet(
        () => _sendLocal(
          printer,
          _localTicket(
            printer,
            title: 'Cuisine',
            lines: kitchenLines,
          ),
        ),
      );
    }
  }

  Future<void> printMovement({
    required Map<String, dynamic> settings,
    required String label,
    required String amount,
    required String reason,
    bool openDrawer = true,
  }) async {
    final receipt = await _printerFor('receipt', settings);
    if (receipt == null || !receipt.enabled) return;
    final ticket = TicketBuilder(receipt)..init();
    ticket.text(label, alignTo: 'center', strong: true);
    ticket.hr();
    ticket.pair('Montant', amount);
    ticket.wrap(reason);
    ticket.feed(3);
    if (receipt.cut) ticket.cut();
    await _sendQuiet(() => _sendLocal(receipt, Uint8List.fromList(ticket.bytes)));
    if (openDrawer && receipt.drawer) await _sendQuiet(() => _pulseDrawer(receipt));
  }

  Future<TicketPrinter?> _printerFor(String role, Map<String, dynamic> settings) async {
    final local = await _localPrinters();
    if (local != null) return local[role];
    final seeded = TicketPrinter.fromServer(settings, role);
    if (!seeded.enabled || !seeded.ready) return null;
    return seeded;
  }

  Future<void> _pulseDrawer(TicketPrinter printer) async {
    final ticket = TicketBuilder(printer)..init();
    ticket.drawer();
    if (printer.connection == 'bluetooth') {
      await _sendBluetooth(printer.address, Uint8List.fromList(ticket.bytes), useOverride: false);
    } else {
      await _sendWifi(printer.host, printer.port, Uint8List.fromList(ticket.bytes));
    }
  }

  Future<Map<String, TicketPrinter>?> _localPrinters() async {
    try {
      return await TicketPrinterStore().read();
    } catch (_) {
      return null;
    }
  }

  Uint8List _localTicket(
    TicketPrinter printer, {
    required String title,
    required List<String> lines,
    String? footer,
    String? reference,
    String? address,
    String? phone,
    ({int widthBytes, int height, List<int> data})? logo,
    bool receiptCut = false,
  }) {
    final ticket = TicketBuilder(printer)..init();
    if (logo != null) ticket.image(logo.widthBytes, logo.height, logo.data);
    ticket.text(title, alignTo: 'center', strong: true);
    if (address != null && address.trim().isNotEmpty) ticket.wrap(address.trim(), alignTo: 'center');
    if (phone != null && phone.trim().isNotEmpty) ticket.text(phone.trim(), alignTo: 'center');
    ticket.hr();
    for (final line in lines) {
      ticket.wrap(line);
    }
    if (reference != null && printer.barcode) {
      ticket.barcode(reference);
    }
    ticket.hr();
    if (footer != null && footer.trim().isNotEmpty) {
      if (receiptCut) ticket.feed(1);
      ticket.text(footer.trim(), alignTo: 'center');
    }
    if (receiptCut) {
      ticket.feed(2);
      ticket.forceCut();
    } else {
      ticket.feed(3);
      if (printer.cut) ticket.cut();
    }
    return Uint8List.fromList(ticket.bytes);
  }

  String _shopLine(String? explicit, Map<String, dynamic> settings, String field) {
    final given = '${explicit ?? ''}'.trim();
    if (given.isNotEmpty && given != 'null') return given;
    final stored = '${settings['business.$field'] ?? ''}'.trim();
    if (stored.isNotEmpty && stored != 'null') return stored;
    return '';
  }

  Future<({int widthBytes, int height, List<int> data})?> _logoRaster(Map<String, dynamic> settings, int paper, {String? logoUrl}) async {
    final raw = await _downloadLogo(settings, logoUrl: logoUrl);
    if (raw == null) return null;
    try {
      final paperDots = paper >= 80 ? 576 : 384;
      const maxWidth = 200;
      var codec = await ui.instantiateImageCodec(raw, targetWidth: maxWidth);
      var frame = await codec.getNextFrame();
      var image = frame.image;
      if (image.height > 140) {
        final height = image.height;
        image.dispose();
        final width = (maxWidth * 140 / height).round().clamp(48, maxWidth);
        codec = await ui.instantiateImageCodec(raw, targetWidth: width);
        frame = await codec.getNextFrame();
        image = frame.image;
      }
      final pixels = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      final width = image.width;
      final height = image.height;
      image.dispose();
      if (pixels == null || width == 0 || height == 0) return null;
      final rgba = pixels.buffer.asUint8List(pixels.offsetInBytes, pixels.lengthInBytes);
      return _centerOnPaper(paperDots, width, height, escPosRaster(width, height, rgba));
    } catch (_) {
      return null;
    }
  }

  ({int widthBytes, int height, List<int> data}) _centerOnPaper(int paperDots, int width, int height, List<int> rows) {
    final srcBytes = (width + 7) ~/ 8;
    final paperBytes = paperDots ~/ 8;
    if (srcBytes >= paperBytes) {
      return (widthBytes: srcBytes, height: height, data: rows);
    }
    final left = (paperBytes - srcBytes) ~/ 2;
    final data = List<int>.filled(paperBytes * height, 0);
    for (var y = 0; y < height; y++) {
      for (var x = 0; x < srcBytes; x++) {
        data[y * paperBytes + left + x] = rows[y * srcBytes + x];
      }
    }
    return (widthBytes: paperBytes, height: height, data: data);
  }

  Future<Uint8List?> _downloadLogo(Map<String, dynamic> settings, {String? logoUrl}) async {
    var url = _shopLine(logoUrl, settings, 'logo_url');
    if (url.isEmpty || url == 'null') return null;
    if (url.startsWith('/')) {
      String? host;
      try {
        host = (await SessionStore().getHost())?.trim().replaceAll(RegExp(r'/+$'), '');
      } catch (_) {}
      if (host == null || host.isEmpty) return null;
      url = '$host$url';
    }
    if (!url.startsWith('http://') && !url.startsWith('https://')) return null;
    final client = HttpClient();
    try {
      client.connectionTimeout = const Duration(seconds: 6);
      final request = await client.getUrl(Uri.parse(url)).timeout(const Duration(seconds: 6));
      request.headers.set(HttpHeaders.acceptHeader, '*/*');
      final response = await request.close().timeout(const Duration(seconds: 8));
      if (response.statusCode != 200) {
        await response.drain<void>();
        return null;
      }
      final builder = BytesBuilder(copy: false);
      await for (final chunk in response.timeout(const Duration(seconds: 8))) {
        builder.add(chunk);
      }
      final bytes = builder.takeBytes();
      return bytes.isEmpty ? null : bytes;
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  Future<void> printTest(TicketPrinter printer) async {
    if (printer.connection == 'network' && printer.host.trim().isEmpty) {
      throw PrintFailure('Saisissez l’adresse IP de l’imprimante.');
    }
    if (printer.connection == 'bluetooth' && printer.address.trim().isEmpty) {
      throw PrintFailure('Choisissez d’abord l’imprimante Bluetooth.');
    }
    final ticket = TicketBuilder(printer)..init();
    ticket.text('Café Resto', alignTo: 'center', strong: true);
    ticket.text('Ticket test', alignTo: 'center');
    ticket.hr();
    ticket.wrap(presetById(printer.presetId).label);
    ticket.pair('Papier', '${printer.paper} mm');
    ticket.pair('Caractères / ligne', '${printer.columns}');
    ticket.hr();
    ticket.text('1. Accents : é è ê à â ç ô û É À Ç');
    ticket.text('2. Cette ligne doit tenir sur une seule ligne :');
    ticket.text(List.generate(printer.columns, (index) => '${(index + 1) % 10}').join());
    ticket.text('3. Code-barres :');
    ticket.barcode('TEST-123456');
    ticket.pair('4. Total', '123,45', strong: true);
    ticket.feed(3);
    if (printer.cut) ticket.cut();
    try {
      if (printer.connection == 'bluetooth') {
        await _sendBluetooth(printer.address, Uint8List.fromList(ticket.bytes), useOverride: false);
      } else {
        await _sendWifi(printer.host, printer.port, Uint8List.fromList(ticket.bytes));
      }
      link.value = PrinterLink.connected;
    } on SocketException {
      link.value = PrinterLink.offline;
      throw PrintFailure('Imprimante injoignable. Allumez-la, rapprochez-la, et vérifiez l’adresse ou l’appairage.');
    } catch (error) {
      link.value = PrinterLink.offline;
      final message = '$error';
      if (message.contains('Bluetooth') || message.contains('IP')) {
        throw PrintFailure('Imprimante injoignable. Allumez-la, rapprochez-la, et vérifiez l’adresse ou l’appairage.');
      }
      rethrow;
    }
  }

  Future<void> _sendLocal(TicketPrinter printer, Uint8List bytes) async {
    final copies = printer.copies.clamp(1, 3);
    for (var copy = 0; copy < copies; copy++) {
      if (printer.connection == 'bluetooth') {
        await _sendBluetooth(printer.address, bytes, useOverride: false);
      } else {
        await _sendWifi(printer.host, printer.port, bytes);
      }
    }
  }

  Future<void> _sendWifi(String host, int port, Uint8List bytes) async {
    if (host.trim().isEmpty) {
      throw StateError('IP imprimante manquante');
    }
    final socket = await Socket.connect(host, port, timeout: const Duration(seconds: 5));
    try {
      socket.add(bytes);
      await socket.flush();
    } finally {
      await socket.close();
    }
  }

  Future<void> _sendBluetooth(String address, Uint8List bytes, {bool useOverride = true}) async {
    final prefs = await SharedPreferences.getInstance();
    final override = useOverride ? prefs.getString('bt_override') : null;
    final target = (override != null && override.isNotEmpty) ? override : address;
    if (target.trim().isEmpty) {
      throw StateError('Adresse Bluetooth manquante');
    }
    final connected = await PrintBluetoothThermal.connectionStatus;
    if (!connected) {
      final ok = await PrintBluetoothThermal.connect(macPrinterAddress: target);
      if (!ok) {
        throw StateError('Connexion Bluetooth impossible');
      }
    }
    final written = await PrintBluetoothThermal.writeBytes(bytes);
    if (!written) {
      throw StateError('Écriture Bluetooth échouée');
    }
  }

  Future<void> startWatch() async {
    _watch?.cancel();
    if (!_observing) {
      WidgetsBinding.instance.addObserver(this);
      _observing = true;
    }
    final local = await _localPrinters();
    _watched = _primary(local);
    final printer = _watched;
    if (printer == null || !printer.enabled || !printer.ready) {
      link.value = PrinterLink.none;
      return;
    }
    if (printer.connection == 'network') {
      link.value = PrinterLink.connected;
      return;
    }
    if (!printer.keepAlive) {
      link.value = PrinterLink.offline;
      return;
    }
    _watch = Timer.periodic(const Duration(seconds: 15), (_) => check());
    await check();
  }

  TicketPrinter? _primary(Map<String, TicketPrinter>? local) {
    if (local == null) return null;
    for (final role in const ['receipt', 'kitchen1', 'kitchen2']) {
      final printer = local[role];
      if (printer != null && printer.enabled && printer.ready && printer.connection == 'bluetooth') return printer;
    }
    for (final role in const ['receipt', 'kitchen1', 'kitchen2']) {
      final printer = local[role];
      if (printer != null && printer.enabled && printer.ready) return printer;
    }
    return null;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) check();
  }

  Future<void> check() async {
    final printer = _watched;
    if (printer == null || !printer.keepAlive || printer.connection != 'bluetooth' || _connecting || _sending) return;
    try {
      if (!await PrintBluetoothThermal.bluetoothEnabled) {
        link.value = PrinterLink.offline;
        return;
      }
      if (await PrintBluetoothThermal.connectionStatus && _linkedAddress == printer.address) {
        link.value = PrinterLink.connected;
        return;
      }
      await _connectQuiet(printer.address);
    } catch (_) {
      link.value = PrinterLink.offline;
    }
  }

  Future<void> _connectQuiet(String address) async {
    _connecting = true;
    link.value = PrinterLink.connecting;
    try {
      if (await PrintBluetoothThermal.connectionStatus) {
        await PrintBluetoothThermal.disconnect;
      }
      final ok = await PrintBluetoothThermal.connect(macPrinterAddress: address);
      _linkedAddress = ok ? address : null;
      link.value = ok ? PrinterLink.connected : PrinterLink.offline;
    } catch (_) {
      link.value = PrinterLink.offline;
    } finally {
      _connecting = false;
    }
  }

  Future<void> _sendQuiet(Future<void> Function() job) async {
    _sending = true;
    try {
      await job();
      if (link.value != PrinterLink.none) link.value = PrinterLink.connected;
    } catch (_) {
      if (link.value != PrinterLink.none) link.value = PrinterLink.offline;
    } finally {
      _sending = false;
    }
  }

  String _wrap(String input, int cols) {
    if (input.length <= cols) {
      return input;
    }
    return '${input.substring(0, cols - 1)}…';
  }
}

class PrintFailure implements Exception {
  PrintFailure(this.message);

  final String message;

  @override
  String toString() => message;
}
