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
  static const String evacuationShelterAddress =
      'Barak Pengungsian Glagaharjo — Jl. Cangkringan KM 4, Sleman';
  static const String evacuationRouteNote =
      'Jalur aspal lebar, bebas guguran & tidak melintasi sungai lahar.';
  static const String evacuationOfficialDisclaimer =
      'Rute resmi — perhatikan kondisi jalan';
  static const String evacuationStartButton = 'Mulai Navigasi Evakuasi';
  static const String evacuationNavStarted =
      'Menampilkan rute resmi ke Barak Pengungsian Glagaharjo.';
  static const String familyTitle = 'Kelompok Keluarga';
  static const String familySubtitle =
      'Bagikan status, lokasi terakhir, dan obrolan terenkripsi dengan keluarga.';
  static const String volunteerTitle = 'Mode Relawan';
  static const String volunteerSubtitle =
      'Pantau laporan SOS dari perangkat sekitar dan validasi tanda tangan paket.';
}
