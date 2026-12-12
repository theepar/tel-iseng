import 'error_text.dart';

const maxNeedsLength = 500;

class NeedItem {
  const NeedItem(this.label, {this.done = false});

  final String label;
  final bool done;

  static final _mark = RegExp(r'^\[\s*([xX]?)\s*\]\s*');

  factory NeedItem.parse(String raw) {
    final match = _mark.firstMatch(raw);
    if (match == null) return NeedItem(raw);
    return NeedItem(raw.substring(match.end), done: match.group(1)!.isNotEmpty);
  }

  NeedItem toggled(bool value) => NeedItem(label, done: value);
}

List<NeedItem> parseNeeds(String needs) =>
    splitNeeds(needs)
        .map(NeedItem.parse)
        .where((n) => n.label.isNotEmpty)
        .toList();

String encodeNeeds(List<NeedItem> items) =>
    items.map((n) => n.done ? '- [x] ${n.label}' : '- ${n.label}').join('\n');

String cleanNeedLabel(String raw) =>
    raw.replaceAll(RegExp(r'[,;\n\s]+'), ' ').trim();
