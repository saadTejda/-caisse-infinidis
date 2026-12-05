/// Photo servie par la caisse : chemin `/storage/...` ou adresse déjà complète.
String? absoluteMediaUrl(String? raw, String host) {
  final value = (raw ?? '').trim();
  if (value.isEmpty || value == 'null') return null;
  if (value.startsWith('http://') || value.startsWith('https://')) return value;
  final base = host.trim().replaceAll(RegExp(r'/+$'), '');
  if (base.isEmpty) return null;
  final path = value.startsWith('/') ? value : '/$value';
  return '$base$path';
}
