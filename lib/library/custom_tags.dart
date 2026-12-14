/// Custom tags (owner, 2026-12-09: "There should be a custom tag option that you can create categories for in
/// settings ... This custom tagging should be toggleable on the mobile app and if turned on it should be listed as a
/// filter"). The categories are made on the computer (desktop flacmn's Settings › Custom tags) and chosen per album in
/// its Edit tags; /phone/albums sends them as `custom_tags`, and each album's choices as `custom`
/// (docs/receive-from-desktop.md, "Custom tags"). The phone keeps the categories in `custom-tags.json` in Application
/// Support, with whether they're shown, and each received album's choices in its `.flacmn.json` (labels.dart).
library;

import 'dart:convert';
import 'dart:io';

class CustomTag {
  const CustomTag({required this.name, required this.key, this.options = const []});
  final String name;              // as typed on the computer: "BPM", "Mood"
  final String key;               // the tag's name in the files, and in each album's `custom`: "BPM", "MOOD"
  final List<String> options;     // the choices, in the order made

  static CustomTag? fromJson(Object? j) {
    if (j is! Map) return null;
    final name = '${j['name'] ?? ''}'.trim();
    final key = '${j['key'] ?? name}'.trim().toUpperCase();
    if (name.isEmpty || key.isEmpty) return null;
    return CustomTag(name: name, key: key,
        options: [for (final o in j['options'] as List? ?? const []) if ('$o'.trim().isNotEmpty) '$o'.trim()]);
  }

  Map<String, Object?> toJson() => {'name': name, 'key': key, 'options': options};

  static List<CustomTag> list(Object? j) =>
      [for (final x in j is List ? j : const []) ?CustomTag.fromJson(x)];
}

/// The categories and whether Albums lists them, kept in [path].
class CustomTagsFile {
  CustomTagsFile(this.path);
  final String path;

  ({bool on, List<CustomTag> tags}) read() {
    try {
      final j = jsonDecode(File(path).readAsStringSync());
      if (j is Map) return (on: j['on'] == true, tags: CustomTag.list(j['tags']));
    } on FileSystemException {
      // none yet
    } on FormatException {
      // unreadable: none
    }
    return (on: false, tags: const []);
  }

  void write(bool on, List<CustomTag> tags) {
    try {
      File(path).writeAsStringSync(jsonEncode({'on': on, 'tags': [for (final t in tags) t.toJson()]}));
    } on FileSystemException {
      // not kept this time
    }
  }
}
