import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/strings/app_strings.dart';

/// Badge umur data MAGMA: hijau < 30 menit, kuning < 6 jam, merah >= 6 jam.
class FreshnessBadge extends StatefulWidget {
  const FreshnessBadge({super.key, required this.fetchedAt, this.stale = false});

  final DateTime? fetchedAt;

  /// Ditandai basi oleh backend: tidak boleh berwarna hijau.
  final bool stale;

  @override
  State<FreshnessBadge> createState() => _FreshnessBadgeState();
}

class _FreshnessBadgeState extends State<FreshnessBadge> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    // Gambar ulang tiap menit supaya warna tidak basi
    _timer = Timer.periodic(const Duration(minutes: 1), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  String _dua(int n) => n.toString().padLeft(2, '0');

  @override
  Widget build(BuildContext context) {
    final waktu = widget.fetchedAt?.toLocal();
    var warna = Colors.grey.shade700;
    var teks = AppStrings.freshnessUnknown;

    if (waktu != null) {
      final sekarang = DateTime.now();
      final umur = sekarang.difference(waktu);
      if (!widget.stale && umur < const Duration(minutes: 30)) {
        warna = Colors.green.shade800;
      } else if (umur < const Duration(hours: 6)) {
        warna = Colors.amber.shade900;
      } else {
        warna = Colors.red.shade800;
      }

      final hariIni = DateUtils.isSameDay(waktu, sekarang);
      final tanggal = hariIni ? '' : '${_dua(waktu.day)}/${_dua(waktu.month)} ';
      teks = '${AppStrings.freshnessPrefix} $tanggal${_dua(waktu.hour)}:${_dua(waktu.minute)}';
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.schedule, size: 14, color: warna),
        const SizedBox(width: 4),
        Flexible(
          child: Text(teks, style: TextStyle(fontSize: 12, color: warna)),
        ),
      ],
    );
  }
}
