import 'package:flutter/material.dart';

import '../storage/local_store.dart';

enum TextSize {
  normal(1.0, 'Normal'),
  large(1.2, 'Besar'),
  extraLarge(1.4, 'Sangat besar');

  const TextSize(this.factor, this.label);

  final double factor;
  final String label;
}

class Accessibility extends ChangeNotifier {
  Accessibility._();

  static final Accessibility instance = Accessibility._();

  static const _sizeKey = 'settings.a11y.text_size';
  static const _boldKey = 'settings.a11y.bold';
  static const _contrastKey = 'settings.a11y.contrast';
  static const _colorKey = 'settings.a11y.color_safe';
  static const _targetKey = 'settings.a11y.large_targets';

  LocalStore? _store;
  TextSize _textSize = TextSize.normal;
  bool _boldText = false;
  bool _highContrast = false;
  bool _colorSafe = false;
  bool _largeTargets = false;

  TextSize get textSize => _textSize;
  bool get boldText => _boldText;
  bool get highContrast => _highContrast;
  bool get colorSafe => _colorSafe;
  bool get largeTargets => _largeTargets;

  void load(LocalStore store) {
    _store = store;
    final size = store.getInt(_sizeKey);
    _textSize = TextSize.values[size.clamp(0, TextSize.values.length - 1)];
    _boldText = store.getBool(_boldKey, false);
    _highContrast = store.getBool(_contrastKey, false);
    _colorSafe = store.getBool(_colorKey, false);
    _largeTargets = store.getBool(_targetKey, false);
    notifyListeners();
  }

  Future<void> setTextSize(TextSize value) async {
    _textSize = value;
    _changed();
    await _store?.setInt(_sizeKey, value.index);
  }

  Future<void> setBoldText(bool value) async {
    _boldText = value;
    _changed();
    await _store?.setBool(_boldKey, value);
  }

  Future<void> setHighContrast(bool value) async {
    _highContrast = value;
    _changed();
    await _store?.setBool(_contrastKey, value);
  }

  Future<void> setColorSafe(bool value) async {
    _colorSafe = value;
    _changed();
    await _store?.setBool(_colorKey, value);
  }

  Future<void> setLargeTargets(bool value) async {
    _largeTargets = value;
    _changed();
    await _store?.setBool(_targetKey, value);
  }

  void _changed() {
    notifyListeners();
    void visit(Element element) {
      element.markNeedsBuild();
      element.visitChildren(visit);
    }

    WidgetsBinding.instance.rootElement?.visitChildren(visit);
  }

  ThemeData theme(ThemeData base) => !_largeTargets
      ? base
      : base.copyWith(
          materialTapTargetSize: MaterialTapTargetSize.padded,
          visualDensity: const VisualDensity(horizontal: 2, vertical: 2),
        );

  Widget apply(BuildContext context, Widget child) {
    final media = MediaQuery.of(context);
    final scaled = _textSize == TextSize.normal
        ? media.textScaler
        : TextScaler.linear(
            (media.textScaler.scale(100) / 100 * _textSize.factor).clamp(
              0.8,
              2.0,
            ),
          );
    Widget result = MediaQuery(
      data: media.copyWith(
        textScaler: scaled,
        boldText: media.boldText || _boldText,
        highContrast: media.highContrast || _highContrast,
      ),
      child: child,
    );
    if (_highContrast) {
      const gain = 1.3;
      const shift = 128 * (1 - gain);
      result = ColorFiltered(
        colorFilter: const ColorFilter.matrix([
          gain, 0, 0, 0, shift, //
          0, gain, 0, 0, shift, //
          0, 0, gain, 0, shift, //
          0, 0, 0, 1, 0,
        ]),
        child: result,
      );
    }
    return result;
  }
}
