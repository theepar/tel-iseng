import 'package:flutter/material.dart';

import '../../../core/app_data.dart';
import '../../../core/motion/motion.dart';
import '../../../core/strings/app_strings.dart';
import '../../../core/theme/app_theme.dart';

typedef _Topic = ({
  IconData icon,
  Color color,
  String title,
  List<String> steps,
});

const _topics = <_Topic>[
  (
    icon: Icons.map_outlined,
    color: Color(0xFF0067CC),
    title: 'Peta dan kartu informasi',
    steps: [
      'Di Beranda, ketuk ikon lapisan untuk memilih jenis bencana yang ingin ditampilkan.',
      'Ketuk pin bencana, lalu geser kartu ke atas untuk melihat detail dan waktu pembaruan data.',
      'Geser ke bawah untuk memperkecil kartu. Geser lagi atau ketuk area kosong di peta untuk menutupnya.',
    ],
  ),
  (
    icon: Icons.explore_outlined,
    color: Color(0xFF0F766E),
    title: 'Lokasi dan kompas',
    steps: [
      'Aktifkan GPS dan izinkan akses lokasi. Ketuk ikon bidik untuk memusatkan peta pada titik biru.',
      'Di Android, ketuk kompas untuk mengikuti arah HP. Panah tetap menghadap atas, sementara peta dan huruf arah berputar.',
      'Ketuk kompas lagi untuk mengembalikan utara ke atas.',
    ],
  ),
  (
    icon: Icons.alt_route_rounded,
    color: Color(0xFF15803D),
    title: 'Rute evakuasi',
    steps: [
      'Buka Evakuasi dan ketuk “${AppStrings.routeButton}”. Aktifkan lokasi agar aplikasi dapat menghitung rute.',
      'Pilih cara bepergian, lalu periksa jarak, waktu tempuh, dan keterangan rute ke tiap tujuan.',
      'Ketuk “${AppStrings.tripStart}” pada tujuan yang dipilih. Buka “${AppStrings.tripActiveButton}” untuk melihat progres.',
    ],
  ),
  (
    icon: Icons.forum_outlined,
    color: Color(0xFF7C3AED),
    title: 'Posko dan forum',
    steps: [
      'Buka Posko dan ketuk nama posko di sekitar untuk membaca atau mengirim pesan di forum.',
      'Untuk menambahkan posko, ketuk “${AppStrings.poskoCreate}”. Isi nama dan pilih titik di peta.',
      'Tambahkan kebutuhan jika ada. Periksa kembali lokasi sebelum mengetuk “${AppStrings.editorSubmit}”.',
      'Di dalam forum, geser pesan ke kanan untuk membalas. Ketuk ikon pin di samping pesan untuk membuka lokasi pengirim di Maps.',
    ],
  ),
  (
    icon: Icons.volcano_outlined,
    color: Color(0xFFDC2626),
    title: AppStrings.magmaInfo,
    steps: [
      'Di Beranda, ketuk “${AppStrings.magmaInfo}”.',
      'Pilih tab: status gunung, VONA, aktivitas, siaran pers, CCTV, atau seismogram.',
      'Ketuk kartu untuk detail. Buka “Semua data” untuk melihat seluruh isian asli dari MAGMA.',
    ],
  ),
  (
    icon: Icons.history_rounded,
    color: Color(0xFFB45309),
    title: 'Riwayat bencana',
    steps: [
      'Ketuk tombol bulat di tengah bilah navigasi bawah untuk membuka Riwayat Bencana.',
      'Pilih filter waktu, jarak, atau jenis bencana. Ketuk kejadian untuk melihat lokasinya di peta.',
      'Untuk mengubah jarak filter Terdekat, buka Pengaturan dan pilih “${AppStrings.settingsNearestRadiusTitle}”.',
    ],
  ),
  (
    icon: Icons.event_repeat_rounded,
    color: Color(0xFF0369A1),
    title: 'Jadwal simulasi dan uji alarm',
    steps: [
      'Di Pengaturan, buka “Jadwal Simulasi Evakuasi Berkala”. Pilih satu opsi, lalu ketuk “Simpan jadwal”.',
      'Izinkan notifikasi SIAGA di Android. Pengingat latihan muncul setiap hari Minggu atau tanggal 1 tiap bulan sekitar pukul 09.00 WIB.',
      'Untuk menghentikan pengingat, pilih “Belum dijadwalkan” lalu simpan.',
      'Untuk mencoba alarm sekarang, ketuk “${AppStrings.settingsTestAlarm}” dan konfirmasi. Izinkan notifikasi jika diminta.',
      'Sirine asli berbunyi otomatis bila Anda berada di dalam radius bahaya gunung api berstatus Awas. Tidak ada sakelar yang perlu dinyalakan, cukup izinkan notifikasi dan lokasi.',
    ],
  ),
  (
    icon: Icons.checklist_rounded,
    color: Color(0xFF4D7C0F),
    title: 'Checklist tas siaga',
    steps: [
      'Di Pengaturan, pilih tab Checklist. Centang perlengkapan yang sudah siap untuk memperbarui progres.',
      'Ketik nama perlengkapan pada kolom di atas daftar, lalu ketuk tombol tambah.',
    ],
  ),
  (
    icon: Icons.support_agent_rounded,
    color: Color(0xFFBE123C),
    title: 'Kontak darurat',
    steps: [
      'Buka Pengaturan dan gulir ke “${AppStrings.settingsEmergencyContactsTitle}” di bagian bawah tab pertama.',
      'Ketuk kontak dan pilih “Salin Nomor”. Untuk menelepon, tempel nomor di aplikasi Telepon dan tekan tombol panggil.',
    ],
  ),
];

String _doneKey(_Topic topic, int step) => 'guide.done.${topic.title}.$step';

bool _isDone(_Topic topic, int step) =>
    AppData.instance.store.getBool(_doneKey(topic, step), false);

int _doneIn(_Topic topic) => [
  for (var i = 0; i < topic.steps.length; i++)
    if (_isDone(topic, i)) i,
].length;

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

  Future<void> _setDone(_Topic topic, int step, bool done) async {
    await AppData.instance.store.setBool(_doneKey(topic, step), done);
    if (mounted) setState(() {});
  }

  Future<void> _walk(_Topic topic) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _Walkthrough(topic: topic, onDone: _setDone),
      ),
    );
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final query = _search.text.trim().toLowerCase();
    final topics = _topics.where((topic) {
      final text = [topic.title, ...topic.steps].join(' ').toLowerCase();
      return text.contains(query);
    }).toList();
    final total = _topics.fold<int>(0, (sum, t) => sum + t.steps.length);
    final done = _topics.fold<int>(0, (sum, t) => sum + _doneIn(t));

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
              children: Reveal.list([
                _Progress(done: done, total: total),
                const SizedBox(height: 12),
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
                const SizedBox(height: 12),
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
                  for (final (index, topic) in topics.indexed)
                    _TopicCard(
                      key: ValueKey((topic.title, query.isNotEmpty)),
                      topic: topic,
                      expanded: query.isNotEmpty || index == 0,
                      onDone: _setDone,
                      onWalk: () => _walk(topic),
                    ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

class _Progress extends StatelessWidget {
  const _Progress({required this.done, required this.total});

  final int done;
  final int total;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.primaryBlue,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            done == total
                ? 'Semua langkah sudah dipahami'
                : '$done dari $total langkah dipahami',
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w800,
              fontSize: 15,
            ),
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: TweenAnimationBuilder<double>(
              tween: Tween(end: total == 0 ? 0 : done / total),
              duration: Motion.d(const Duration(milliseconds: 350)),
              curve: Curves.easeOutCubic,
              builder: (context, value, _) => MotionProgressBar(
                value: value,
                minHeight: 8,
                color: Colors.white,
                backgroundColor: Colors.white24,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TopicCard extends StatelessWidget {
  const _TopicCard({
    super.key,
    required this.topic,
    required this.expanded,
    required this.onDone,
    required this.onWalk,
  });

  final _Topic topic;
  final bool expanded;
  final Future<void> Function(_Topic topic, int step, bool done) onDone;
  final VoidCallback onWalk;

  @override
  Widget build(BuildContext context) {
    final done = _doneIn(topic);
    final complete = done == topic.steps.length;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: AppColors.surfaceWhite,
        borderRadius: BorderRadius.circular(18),
        clipBehavior: Clip.antiAlias,
        child: ExpansionTile(
          initiallyExpanded: expanded,
          expansionAnimationStyle: Motion.instance.overlayStyle,
          shape: const Border(),
          collapsedShape: const Border(),
          textColor: topic.color,
          iconColor: topic.color,
          leading: Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: topic.color.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(topic.icon, size: 22, color: topic.color),
          ),
          title: Text(
            topic.title,
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
          ),
          subtitle: Text(
            complete ? 'Selesai' : '$done/${topic.steps.length} langkah',
            style: TextStyle(
              fontSize: 12,
              color: complete ? const Color(0xFF15803D) : AppColors.textMuted,
            ),
          ),
          childrenPadding: const EdgeInsets.fromLTRB(8, 0, 12, 10),
          children: [
            for (final (index, step) in topic.steps.indexed)
              _StepRow(
                number: index + 1,
                text: step,
                color: topic.color,
                done: _isDone(topic, index),
                onTap: () => onDone(topic, index, !_isDone(topic, index)),
              ),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton.tonalIcon(
                onPressed: onWalk,
                icon: const Icon(Icons.play_arrow_rounded),
                label: const Text('Ikuti langkah demi langkah'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StepRow extends StatelessWidget {
  const _StepRow({
    required this.number,
    required this.text,
    required this.color,
    required this.done,
    required this.onTap,
  });

  final int number;
  final String text;
  final Color color;
  final bool done;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      checked: done,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AnimatedContainer(
                duration: Motion.selectionDuration,
                width: 26,
                height: 26,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: done ? color : color.withValues(alpha: 0.12),
                ),
                child: done
                    ? const Icon(Icons.check, size: 16, color: Colors.white)
                    : Text(
                        '$number',
                        textScaler: TextScaler.noScaling,
                        style: TextStyle(
                          color: color,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  text,
                  style: const TextStyle(
                    color: AppColors.textSecondary,
                    height: 1.45,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Walkthrough extends StatefulWidget {
  const _Walkthrough({required this.topic, required this.onDone});

  final _Topic topic;
  final Future<void> Function(_Topic topic, int step, bool done) onDone;

  @override
  State<_Walkthrough> createState() => _WalkthroughState();
}

class _WalkthroughState extends State<_Walkthrough> {
  final _pages = PageController();
  int _page = 0;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _go(int page) {
    if (!Motion.instance.enabled) {
      _pages.jumpToPage(page);
      return;
    }
    _pages.animateToPage(
      page,
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOutCubic,
    );
  }

  Future<void> _next() async {
    await widget.onDone(widget.topic, _page, true);
    if (!mounted) return;
    if (_page == widget.topic.steps.length - 1) {
      Navigator.of(context).pop();
    } else {
      _go(_page + 1);
    }
  }

  @override
  Widget build(BuildContext context) {
    final topic = widget.topic;
    final last = _page == topic.steps.length - 1;
    return Scaffold(
      backgroundColor: AppColors.surfaceWhite,
      appBar: AppBar(
        backgroundColor: AppColors.surfaceWhite,
        surfaceTintColor: Colors.transparent,
        title: Text(
          topic.title,
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
        ),
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: PageView.builder(
                controller: _pages,
                onPageChanged: (page) => setState(() => _page = page),
                itemCount: topic.steps.length,
                itemBuilder: (context, i) => SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(28, 24, 28, 24),
                  child: Column(
                    children: Reveal.list([
                      Container(
                        padding: const EdgeInsets.all(28),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: topic.color.withValues(alpha: 0.12),
                        ),
                        child: Icon(topic.icon, size: 64, color: topic.color),
                      ),
                      const SizedBox(height: 24),
                      Text(
                        'Langkah ${i + 1} dari ${topic.steps.length}',
                        style: TextStyle(
                          color: topic.color,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        topic.steps[i],
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 18,
                          height: 1.5,
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ]),
                  ),
                ),
              ),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (var i = 0; i < topic.steps.length; i++)
                  AnimatedContainer(
                    duration: Motion.selectionDuration,
                    margin: const EdgeInsets.symmetric(horizontal: 3),
                    width: i == _page ? 22 : 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: i == _page
                          ? topic.color
                          : topic.color.withValues(alpha: 0.25),
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
              child: Row(
                children: [
                  if (_page > 0)
                    TextButton(
                      onPressed: () => _go(_page - 1),
                      child: const Text('Kembali'),
                    ),
                  const Spacer(),
                  FilledButton(
                    onPressed: _next,
                    child: Text(last ? 'Selesai' : 'Lanjut'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
