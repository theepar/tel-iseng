/// Centralized Bahasa Indonesia UI strings (single l10n file per mobile/README.md).
abstract final class AppStrings {
  static const String appName = 'Tel-Iseng';

  // Bottom navigation
  static const String navHome = 'Beranda';
  static const String navEvacuation = 'Evakuasi';
  static const String navFamily = 'Keluarga';
  static const String navVolunteer = 'Relawan';
  static const String sosSemanticLabel = 'Kirim SOS Darurat';

  // Map controls & attribution
  static const String zoomInLabel = 'Perbesar peta';
  static const String zoomOutLabel = 'Perkecil peta';
  static const String layersLabel = 'Lapisan peta';
  static const String osmAttribution = '© OpenStreetMap contributors';

  // Map layer sheet
  static const String mapLayerTitle = 'Layer Peta Bencana';
  static const String mapLayerSubtitle =
      'Pilih jenis bencana geologi atau aktifkan peta offline.';
  static const String layerAll = 'Semua Bencana';
  static const String layerEarthquake = 'Gempa Bumi';
  static const String layerVolcano = 'Gunung Api';
  static const String layerLandslide = 'Gerakan tanah';

  // Volcano / Hazard info card (mock data matching design)
  static const String merapiName = 'Gunung Merapi';
  static const String merapiLocation = 'Sleman, DIY - Jawa Tengah';
  static const String merapiCoordsUpdated =
      '7.5407° LS, 110.4457° BT · Diperbarui 3 menit lalu';
  static const String merapiNotice =
      'Guguran lava pijar teramati ke arah barat daya sejauh 1.800 m. '
      'Potensi awan panas guguran di sektor selatan-barat daya dalam radius 7 km.';

  // Metric labels & sample values
  static const String metricTimeLabel = 'Waktu';
  static const String metricScaleLabel = 'Skala';
  static const String metricDistanceLabel = 'Jarak';
  static const String sampleTimeValue = '3 mnt lalu';
  static const String sampleScaleValue = 'Level III';
  static const String sampleDistanceValue = '7 km';

  // SOS modal
  static const String sosTitle = 'Sinyal Darurat SOS';
  static const String sosInstruction =
      'Tahan tombol selama 2 detik untuk mengirim SOS melalui jaringan antar-HP (Nearby).';
  static const String sosHoldButton = 'Tahan 2 Detik untuk SOS';
  static const String sosHolding = 'Menahan...';
  static const String sosCountdownTitle = 'SOS akan dikirim dalam';
  static const String sosCancel = 'Batalkan';
  static const String sosSentTitle = 'SOS Terkirim ke Antrean Mesh';
  static const String sosSentDesc =
      'Perangkat di sekitar akan meneruskan sinyal Anda secara otomatis.';
  static const String close = 'Tutup';

  // Evacuation screen
  static const String evacuationTitle = 'Rute Evakuasi';
  static const String evacuationPillRoute = 'Rute Evakuasi';
  static const String evacuationPillSafeDistance = 'Jarak Aman';
  static const String evacuationPillShelter = 'Posko';
  static const String evacuationMetricTimeValue = '8 mnt';
  static const String evacuationMetricTimeLabel = 'Estimasi';
  static const String evacuationMetricDistanceValue = '2.4 km';
  static const String evacuationMetricDistanceLabel = 'Jarak Rute';
  static const String evacuationMetricCapacityValue = '285 slot';
  static const String evacuationMetricCapacityLabel = 'Kapasitas';
  static const String evacuationCardTitle = 'Rute Menuju Posko';
  static const String evacuationShelterCardTitle = 'Posko Evakuasi Terdekat';
  static const String evacuationShelterAddress =
      'Barak Pengungsian Glagaharjo — Jl. Cangkringan KM 4, Sleman';
  static const String evacuationRouteNote =
      'Jalur aspal lebar, bebas guguran & tidak melintasi sungai lahar.';
  static const String evacuationOfficialDisclaimer =
      'Rute resmi — perhatikan kondisi jalan';
  static const String evacuationStartButton = 'Mulai Navigasi Evakuasi';
  static const String safeDistanceTitle = 'Status Jarak Aman (GPS)';
  static const String safeDistanceOutsideStatus =
      'Sudah Aman · Di Luar Radius 7 km';
  static const String safeDistanceInsideStatus =
      'Belum Aman · Di Dalam Radius 7 km';
  static const String safeDistanceLimitLabel = 'Batas aman: 7.0 km dari puncak';
  static const String safeDistanceAutoGps = 'Deteksi GPS otomatis aktif';

  // Active evacuation navigation screen
  static const String activeNavTitle = 'Navigasi Evakuasi Aktif';
  static const String activeNavDestName =
      'Stadion Maguwoharjo (Area Terbuka)';
  static const String activeNavDestDesc =
      'Menjauhi zona bahaya Gunung Merapi';
  static const String activeNavRemainingSuffix = 'tersisa';
  static const String activeNavSimulateNext = 'Simulasi Langkah Berikutnya';
  static const String activeNavMarkSafe = 'Tandai Sudah Aman di Posko';
  static const String activeNavMarkedSafeMsg =
      'Status aman di posko tercatat.';
  static const String activeNavAllStepsTitle = 'Panduan Jalur Lengkap';
  static const String activeNavExpandMap = 'Perluas peta';
  static const String activeNavCollapseMap = 'Kecilkan peta';

  // Family screen (Lingkar Keluarga)
  static const String familyTitle = 'Lingkar Keluarga';
  static const String familyInfoSemanticLabel = 'Tentang Lingkar Keluarga';
  static const String familyInfoTitle = 'Apa itu Lingkar Keluarga?';
  static const String familyInfoBody =
      'Lingkar Keluarga membantu Anda memantau status keselamatan anggota keluarga saat darurat, berbagi posisi terakhir, serta menyepakati titik kumpul dan rute evakuasi.\n\n'
      'Anggota terhubung menggunakan kode kelompok 8 karakter yang berganti setiap 30 menit, sehingga tetap aman dan privat.';
  static const String familyAddButton = 'Tambah';
  static const String familyStatusBadge = 'Status Keluarga';
  static const String familyStatusSafe = 'Aman';
  static const String familyStatusEvacuating = 'Evakuasi';
  static const String familyStatusCheckIn = 'Cek-in';
  static const String familyStatusHeadingPosko = 'Menuju Posko';
  static const String familyBroadcastSafe = 'Broadcast "Saya Aman" ke Keluarga';
  static const String familyBroadcastSent =
      'Status "Saya Aman" dikirim ke seluruh anggota keluarga.';
  static const String familyGatherLabel = 'TITIK KUMPUL KELUARGA';
  static const String familyGatherTitle = 'GOR Pakem – Posko Medis Utama';
  static const String familyGatherSubtitle =
      'Zona stabil multi-bencana · 2.9 km dari Anda';
  static const String familyRouteButton = 'Rute';
  static const String familyMembersTitle = 'Anggota Keluarga';
  static const String familyRequestCheck = 'Minta Cek';
  static const String familyRequestCheckSent =
      'Permintaan cek status dikirim.';
  static const String familyMarkSafe = 'Tandai Aman';
  static const String familyCodeSheetTitle = 'Hubungkan Lingkar Keluarga';
  static const String familyCodeSheetSubtitle =
      'Masukkan kode 8 karakter dari anggota keluarga atau bagikan kode Anda.';
  static const String familyCodeTabJoin = 'Gabung Kode';
  static const String familyCodeTabShare = 'Kode Saya';
  static const String familyCodeHint = 'Contoh: K7M2P9QX';
  static const String familyDisplayNameHint = 'Nama tampilan Anda';
  static const String familyJoinButton = 'Gabung dengan Kode';
  static const String familyShareNote =
      'Kode berganti setiap 30 menit. Anggota baru dapat bergabung memakai kode ini.';
  static const String familyCopyCode = 'Salin Kode';
  static const String familyCodeCopied = 'Kode keluarga disalin.';
  static const String familyJoinedSuccess =
      'Terhubung ke Lingkar Keluarga dengan kode.';
  // Volunteer screen (Relawan Lapangan)
  static const String volunteerTitle = 'Relawan Lapangan';
  static const String volunteerNeedLabel = 'Kebutuhan Relawan';
  static const String volunteerLogisticsLabel =
      'Kebutuhan Logistik & Peralatan';
  static const String volunteerSubtitle =
      'Pantau laporan SOS dari perangkat sekitar dan validasi tanda tangan paket.';
}
