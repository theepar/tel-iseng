import 'package:flutter/material.dart';

import '../../../core/motion/motion.dart';
import '../../../core/strings/app_strings.dart';
import '../../../core/theme/app_theme.dart';

typedef _Topic = ({IconData icon, String title, List<String> steps});

const _topics = <_Topic>[
  (
    icon: Icons.map_outlined,
    title: 'Peta dan kartu informasi',
    steps: [
      'Di Beranda, ketuk ikon lapisan untuk memilih jenis bencana yang ingin ditampilkan.',
      'Ketuk pin bencana, lalu geser kartu ke atas untuk melihat detail dan waktu pembaruan data.',
      'Geser ke bawah untuk memperkecil kartu. Geser lagi atau ketuk area kosong di peta untuk menutupnya.',
    ],
  ),
  (
    icon: Icons.explore_outlined,
    title: 'Lokasi dan kompas',
    steps: [
      'Aktifkan GPS dan izinkan akses lokasi. Ketuk ikon bidik untuk memusatkan peta pada titik biru.',
      'Di Android, ketuk kompas untuk mengikuti arah HP. Panah tetap menghadap atas, sementara peta dan huruf arah berputar.',
      'Ketuk kompas lagi untuk mengembalikan utara ke atas.',
    ],
  ),
  (
    icon: Icons.alt_route_rounded,
    title: 'Rute evakuasi',
    steps: [
      'Buka Evakuasi dan ketuk “${AppStrings.routeButton}”. Aktifkan lokasi agar aplikasi dapat menghitung rute.',
      'Pilih cara bepergian, lalu periksa jarak, waktu tempuh, dan keterangan rute ke tiap tujuan.',
      'Ketuk “${AppStrings.tripStart}” pada tujuan yang dipilih. Buka “${AppStrings.tripActiveButton}” untuk melihat progres.',
    ],
  ),
  (
    icon: Icons.forum_outlined,
    title: 'Posko dan forum',
    steps: [
      'Buka Posko dan ketuk nama posko di sekitar untuk membaca atau mengirim pesan di forum.',
      'Untuk menambahkan posko, ketuk “${AppStrings.poskoCreate}”. Isi nama dan pilih titik di peta.',
      'Tambahkan kebutuhan jika ada. Periksa kembali lokasi sebelum mengetuk “${AppStrings.editorSubmit}”.',
    ],
  ),
  (
    icon: Icons.history_rounded,
    title: 'Riwayat bencana',
    steps: [
      'Ketuk tombol bulat di tengah bilah navigasi bawah untuk membuka Riwayat Bencana.',
      'Pilih filter waktu, jarak, atau jenis bencana. Ketuk kejadian untuk melihat lokasinya di peta.',
      'Untuk mengubah jarak filter Terdekat, buka Pengaturan dan pilih “${AppStrings.settingsNearestRadiusTitle}”.',
    ],
  ),
  (
    icon: Icons.event_repeat_rounded,
    title: 'Jadwal simulasi dan uji alarm',
    steps: [
      'Di Pengaturan, buka “Jadwal Simulasi Evakuasi Berkala”. Pilih satu opsi, lalu ketuk “Simpan jadwal”.',
      'Izinkan notifikasi SIAGA di Android. Pengingat latihan muncul setiap hari Minggu atau tanggal 1 tiap bulan sekitar pukul 09.00 WIB.',
      'Untuk menghentikan pengingat, pilih “Belum dijadwalkan” lalu simpan.',
      'Untuk mencoba alarm sekarang, ketuk “${AppStrings.settingsTestAlarm}” dan konfirmasi. Izinkan notifikasi jika diminta.',
    ],
  ),
  (
    icon: Icons.checklist_rounded,
    title: 'Checklist tas siaga',
    steps: [
      'Di Pengaturan, pilih tab Checklist. Centang perlengkapan yang sudah siap untuk memperbarui progres.',
      'Ketik nama perlengkapan pada kolom di atas daftar, lalu ketuk tombol tambah.',
    ],
  ),
  (
    icon: Icons.support_agent_rounded,
    title: 'Kontak darurat',
    steps: [
      'Buka Pengaturan dan gulir ke “${AppStrings.settingsEmergencyContactsTitle}” di bagian bawah tab pertama.',
      'Ketuk kontak dan pilih “Salin Nomor”. Untuk menelepon, tempel nomor di aplikasi Telepon dan tekan tombol panggil.',
    ],
  ),
];

class UsageGuideScreen extends StatefulWidget {
  const UsageGuideScreen({super.key});

  static const title = 'Panduan Penggunaan';

  @override
  State<UsageGuideScreen> createState() => _UsageGuideScreenState();
}

class _UsageGuideScreenState extends State<UsageGuideScreen> {
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final query = _search.text.trim().toLowerCase();
    final topics = _topics.where((topic) {
      final text = [topic.title, ...topic.steps].join(' ').toLowerCase();
      return text.contains(query);
    }).toList();

    return Scaffold(
      backgroundColor: const Color(0xFFF4F6F9),
      appBar: AppBar(
        backgroundColor: AppColors.surfaceWhite,
        surfaceTintColor: Colors.transparent,
        titleSpacing: 0,
        title: const Text(
          UsageGuideScreen.title,
          style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
        ),
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              children: [
                TextField(
                  controller: _search,
                  onChanged: (_) => setState(() {}),
                  textInputAction: TextInputAction.search,
                  decoration: InputDecoration(
                    hintText: 'Cari topik atau fitur',
                    prefixIcon: const Icon(Icons.search_rounded),
                    suffixIcon: _search.text.isEmpty
                        ? null
                        : IconButton(
                            tooltip: 'Hapus pencarian',
                            icon: const Icon(Icons.close_rounded),
                            onPressed: () => setState(_search.clear),
                          ),
                    filled: true,
                    fillColor: AppColors.surfaceWhite,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(16),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                if (topics.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 32),
                    child: Text(
                      'Topik tidak ditemukan. Coba kata lain, seperti “kompas” atau “alarm”.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: AppColors.textSecondary),
                    ),
                  )
                else
                  Material(
                    color: AppColors.surfaceWhite,
                    borderRadius: BorderRadius.circular(18),
                    clipBehavior: Clip.antiAlias,
                    child: Column(
                      children: [
                        for (final (index, topic) in topics.indexed) ...[
                          if (index > 0) const Divider(height: 1, indent: 56),
                          _TopicTile(
                            key: ValueKey((topic.title, query.isNotEmpty)),
                            topic: topic,
                            expanded: query.isNotEmpty || index == 0,
                          ),
                        ],
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TopicTile extends StatelessWidget {
  const _TopicTile({super.key, required this.topic, required this.expanded});

  final _Topic topic;
  final bool expanded;

  @override
  Widget build(BuildContext context) {
    const accent = Color(0xFF0067CC);
    return ExpansionTile(
      initiallyExpanded: expanded,
      expansionAnimationStyle: Motion.instance.overlayStyle,
      shape: const Border(),
      collapsedShape: const Border(),
      textColor: accent,
      leading: Icon(topic.icon, size: 22),
      title: Text(
        topic.title,
        style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
      ),
      childrenPadding: const EdgeInsets.fromLTRB(16, 0, 18, 6),
      children: [
        for (final (index, step) in topic.steps.indexed)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 40,
                  child: Text(
                    '${index + 1}.',
                    style: const TextStyle(
                      color: accent,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                Expanded(
                  child: Text(
                    step,
                    style: const TextStyle(
                      color: AppColors.textSecondary,
                      height: 1.45,
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
