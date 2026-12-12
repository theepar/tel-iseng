import 'package:timezone/data/latest_10y.dart' as zones;
import 'package:timezone/timezone.dart' as tz;

enum SimulationSchedule {
  off('Belum dijadwalkan'),
  weekly('Setiap Minggu · 09:00 WIB'),
  monthly('Setiap Bulan · Tanggal 1');

  const SimulationSchedule(this.label);

  // These labels are also the values saved by earlier versions.
  final String label;
  static const storageKey = 'settings.simulation_schedule';

  static SimulationSchedule fromStored(String? value) =>
      values.where((item) => item.label == value).firstOrNull ?? off;

  static final _jakarta = _loadJakarta();

  static tz.Location _loadJakarta() {
    zones.initializeTimeZones();
    return tz.getLocation('Asia/Jakarta');
  }

  tz.TZDateTime? nextAfter(DateTime instant) {
    if (this == off) return null;
    final now = tz.TZDateTime.from(instant, _jakarta);
    if (this == monthly) {
      final first = tz.TZDateTime(_jakarta, now.year, now.month, 1, 9);
      return first.isAfter(now)
          ? first
          : tz.TZDateTime(_jakarta, now.year, now.month + 1, 1, 9);
    }
    final days = (DateTime.sunday - now.weekday) % 7;
    final sunday = tz.TZDateTime(
      _jakarta,
      now.year,
      now.month,
      now.day + days,
      9,
    );
    return sunday.isAfter(now) ? sunday : sunday.add(const Duration(days: 7));
  }
}

enum SimulationIssue {
  permission(
    'Aktifkan notifikasi SIAGA dan kanal Simulasi evakuasi di pengaturan HP.',
  ),
  unsupported('Pengingat simulasi tersedia di aplikasi Android.'),
  failed('Jadwal simulasi gagal diterapkan. Coba lagi.');

  const SimulationIssue(this.message);
  final String message;
}
