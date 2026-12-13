abstract final class AppStrings {
  static const String appName = 'SIAGA';

  static const String navHome = 'Beranda';
  static const String navEvacuation = 'Evakuasi';
  static const String navPosko = 'Posko';
  static const String navSettings = 'Pengaturan';
  static const String centerHistorySemanticLabel = 'Riwayat Bencana';

  static const String zoomInLabel = 'Perbesar peta';
  static const String zoomOutLabel = 'Perkecil peta';
  static const String layersLabel = 'Lapisan peta';
  static const String mapNorthUp = 'Utara di atas';
  static const String mapFollowHeading = 'Ikuti arah HP';
  static const String mapCompassUnavailable = 'Kompas tidak tersedia';
  static const String mapCompassWaiting = 'Menunggu arah kompas';
  static const String osmAttribution = '© OpenStreetMap contributors';

  static const String mapLayerTitle = 'Layer Peta Bencana';
  static const String mapLayerSubtitle =
      'Pilih satu jenis bencana. Ketuk lagi untuk menampilkan semua jenis.';
  static const String layerPeriodTitle = 'Waktu Kejadian';
  static const String layerPeriodSubtitle = 'Status gunung api selalu tampil.';
  static const String periodAll = 'Semua waktu';
  static const String periodToday = '24 jam';
  static const String periodWeek = 'Minggu ini';
  static const String periodMonth = 'Bulan ini';
  static const String layerEarthquake = 'Gempa Bumi';
  static const String layerVolcano = 'Gunung Api';
  static const String layerLandslide = 'Gerakan Tanah';
  static const String layerTsunami = 'Tsunami';

  static const String metricTimeLabel = 'Waktu';
  static const String metricScaleLabel = 'Skala';
  static const String metricDistanceLabel = 'Jarak';

  static const String sosTitle = 'Sinyal Darurat SOS';
  static const String sosInstruction =
      'Tahan tombol selama 2 detik untuk menyiapkan SMS darurat ke kontak Anda. '
      'SOS ini tidak memanggil petugas. Dalam bahaya, telepon 115.';
  static const String sosHoldButton = 'Tahan 2 Detik untuk SOS';
  static const String sosHolding = 'Menahan...';
  static const String sosCountdownTitle = 'SOS disiapkan dalam';
  static const String sosCancel = 'Batalkan';
  static const String sosSentTitle = 'Bantuan Belum Dipanggil';
  static const String sosSentDesc =
      'Pesan baru terkirim setelah Anda menekan kirim di aplikasi SMS. '
      'Segera telepon Basarnas 115 atau PSC 119.';
  static const String sosPreparing = 'Menyiapkan pesan dan lokasi...';
  static const String sosSendSms = 'Kirim SMS ke semua kontak';
  static const String sosShare = 'Bagikan lewat aplikasi lain';
  static const String sosOpenFailed = 'Aplikasi tidak bisa dibuka.';
  static const String sosWhatsApp = 'WhatsApp';
  static const String sosNoContacts =
      'Belum ada kontak darurat. Tambahkan agar SOS bisa dikirim sekaligus.';
  static const String sosManageContacts = 'Kelola kontak';
  static String sosContactCount(int n) => '$n kontak darurat';
  static const String sosContactsTitle = 'Kontak Darurat SOS';
  static const String sosContactsRecipients = 'Penerima pesan SOS';
  static String sosContactsCapacity(int count, int limit) =>
      '$count dari $limit';
  static const String sosContactsEmpty = 'Belum ada kontak darurat.';
  static const String sosContactsFull = 'Paling banyak 10 kontak.';
  static const String sosContactsPrivacy =
      'Kontak dan pesan hanya tersimpan di HP ini, tidak dikirim ke server.';
  static const String sosMyName = 'Nama pengirim (opsional)';
  static const String sosContactSenderHint = 'Ditampilkan di pesan SOS.';
  static const String sosContactPick = 'Pilih dari kontak HP';
  static const String sosContactPicking = 'Membuka kontak HP…';
  static const String sosContactPickFailed = 'Kontak HP gagal dibuka.';
  static const String sosContactAdded = 'Kontak ditambahkan.';
  static const String sosContactUpdated = 'Kontak diperbarui.';
  static const String sosContactRemoved = 'Kontak dihapus.';
  static const String sosContactSaveFailed = 'Kontak gagal disimpan.';
  static const String sosContactRemoveFailed = 'Kontak gagal dihapus.';
  static const String sosContactAdd = 'Tambah nomor';
  static const String sosContactEdit = 'Ubah kontak';
  static const String sosContactName = 'Nama';
  static const String sosContactPhone = 'Nomor HP';
  static const String sosContactSave = 'Simpan';
  static const String sosContactRemove = 'Hapus kontak';
  static const String sosContactRemoveConfirm = 'Hapus';
  static const String sosContactBadPhone = 'Nomor tidak valid. Contoh: 0812...';
  static const String sosButton = 'SOS';
  static const String close = 'Tutup';

  static const String evacuationTitle = 'Rute Evakuasi';
  static const String evacuationPillRoute = 'Rute Evakuasi';
  static const String evacuationPillSafeDistance = 'Jarak Aman';
  static const String evacuationPillShelter = 'Posko';
  static const String evacuationMetricTimeLabel = 'Estimasi';
  static const String evacuationMetricDistanceLabel = 'Jarak Rute';
  static const String evacuationMetricCapacityLabel = 'Kapasitas';
  static const String evacuationCardTitle = 'Rute Menuju Posko';
  static const String evacuationShelterCardTitle = 'Posko dan Titik Evakuasi';
  static const String evacuationOfficialDisclaimer =
      'Rute resmi - perhatikan kondisi jalan';
  static const String evacuationStartButton = 'Mulai Navigasi Evakuasi';
  static const String safeDistanceTitle = 'Status Jarak Aman (GPS)';
  static const String safeDistanceOutsideStatus =
      'Sudah Aman · Di Luar Radius 7 km';
  static const String safeDistanceInsideStatus =
      'Belum Aman · Di Dalam Radius 7 km';
  static const String safeDistanceAutoGps = 'Deteksi GPS otomatis aktif';

  static const String activeNavTitle = 'Navigasi Evakuasi Aktif';
  static const String activeNavDestUnknown = 'Titik aman terdekat';
  static const String activeNavRemainingSuffix = 'tersisa';
  static const String activeNavNoTurns =
      'Petunjuk belok belum tersedia untuk jalur ini. Ikuti garis biru.';
  static const String activeNavNoRoute = 'Belum ada rute jalan ke titik aman.';
  static const String activeNavWaitingGps = 'Menunggu sinyal GPS...';
  static const String activeNavOffRoute = 'Anda keluar dari jalur';
  static const String activeNavArrived = 'Anda sudah sampai di titik aman';
  static const String activeNavAhead = 'lagi';
  static const String activeNavRecenter = 'Ikuti posisi saya';
  static const String activeNavShowRoute = 'Lihat jalur';
  static const String hazardAdviceTitle = 'Informasi dan rekomendasi';
  static const String activeNavMarkSafe = 'Tandai Sudah Aman di Posko';
  static const String activeNavMarkedSafeMsg = 'Status aman di posko tercatat.';
  static const String activeNavAllStepsTitle = 'Panduan Jalur Lengkap';
  static const String activeNavExpandMap = 'Perluas peta';
  static const String activeNavCollapseMap = 'Kecilkan peta';

  static const String poskoTitle = 'Posko';
  static const String poskoIntro =
      'Posko adalah tempat berkumpul, tempat aman, dan tempat mengobrol. '
      'Ketuk posko untuk membuka forumnya. Siapa pun boleh ikut tanpa mendaftar.';
  static const String poskoCreate = 'Buat posko';
  static const String poskoMineTitle = 'Posko saya';
  static const String poskoInherited =
      'Diserahkan kepada Anda karena pembuat lama menghapus akunnya.';
  static const String poskoNearbyTitle = 'Posko di sekitar';
  static const String poskoEmpty = 'Belum ada posko di wilayah ini.';
  static const String poskoEmptyHint =
      'Buat posko pertama agar warga tahu ke mana harus berkumpul.';
  static const String poskoOpenLabel = 'Buka';
  static const String poskoClosedLabel = 'Ditutup';
  static const String poskoNeedsLabel = 'Kebutuhan';
  static const String closureBlocked = 'Jalan tertutup';
  static const String closureFlood = 'Banjir';
  static const String closureLandslide = 'Longsor';
  static const String closureLahar = 'Lahar';
  static const String closureDebris = 'Puing atau pohon tumbang';
  static const String closureReport = 'Lapor jalan';
  static const String closureReportTitle = 'Apa yang menutup jalan?';
  static const String closureReportHint =
      'Langsung tampil di peta selama 24 jam. Makin banyak yang setuju, makin dipercaya.';
  static const String closurePick = 'Ketuk titik jalannya';
  static const String closureShown =
      'Laporan tampil di peta dan berlaku 24 jam.';
  static const String closureVoted = 'Terima kasih, suara Anda tercatat.';
  static const String closureAgree = 'Setuju';
  static const String closureDisagree = 'Tidak setuju';
  static const String closureAsk =
      'Apakah jalan ini tertutup? Suara Anda anonim.';
  static const String closureUnconfirmed =
      'Belum dikonfirmasi, rute belum menghindarinya.';
  static const String closureConfirmed =
      'Dikonfirmasi warga, rute menghindarinya.';
  static const String closureStrong =
      'Dibenarkan banyak warga, rute menghindarinya.';
  static const String closureUntil = 'Berlaku sampai';
  static const String shelterCapacity = 'orang';
  static const String shelterDirections = 'Petunjuk arah';
  static const String shelterUnverified =
      'Titik usulan OpenStreetMap, belum diverifikasi petugas.';
  static const String shelterOpenFailed = 'Tidak bisa membuka peta.';
  static const String poskoInfoHint = 'Ketuk untuk info posko';
  static const String poskoDescription = 'Deskripsi';
  static const String poskoNoDescription = 'Belum ada deskripsi.';
  static const String poskoEditShort = 'Ubah';
  static const String poskoNeedsDone = 'terpenuhi';
  static const String poskoNeedAdd = 'Tambah kebutuhan';
  static const String poskoNeedAddShort = 'Tambah';
  static const String poskoNoNeeds = 'Belum ada kebutuhan.';
  static const String poskoNeedsHint = 'Centang yang sudah terpenuhi.';
  static const String poskoNeedRemove = 'Hapus kebutuhan';
  static const String poskoNeedsTooLong = 'Daftar kebutuhan terlalu panjang.';
  static const String magmaInfo = 'Info Geologi';
  static const String magmaSummaryTab = 'Ringkasan';
  static const String magmaVonaTab = 'VONA';
  static const String magmaReportsTab = 'Aktivitas';
  static const String magmaPressTab = 'Siaran pers';
  static const String magmaCctvTab = 'CCTV';
  static const String magmaSeismogramTab = 'Seismogram';
  static const String magmaEmpty = 'Belum ada data.';
  static const String magmaOpenSource = 'Buka sumber';
  static const String magmaRead = 'Baca';
  static const String magmaViewDetail = 'Lihat detail';
  static const String magmaDetailMessage = 'Isi laporan';
  static const String magmaImageHint = 'Ketuk dua kali untuk memperbesar';
  static const String magmaLinkCopied = 'Tautan disalin.';
  static const String poskoOpenForum = 'Buka forum';
  static const String poskoMessagesSuffix = 'pesan';
  static const String poskoEditNeeds = 'Ubah kebutuhan';
  static const String poskoClose = 'Tutup posko';
  static const String poskoCloseConfirmTitle = 'Tutup posko ini?';
  static const String poskoCloseConfirmBody =
      'Posko hilang dari peta dan forumnya ditutup. Pesan lama tetap bisa dibaca sementara.';
  static const String poskoCloseConfirmYes = 'Ya, tutup';
  static const String poskoSaved = 'Perubahan disimpan.';
  static const String poskoClosedDone = 'Posko ditutup.';
  static const String poskoOfflineNote =
      'Perlu internet untuk melihat dan membuat posko.';
  static const String poskoTypePosko = 'Posko';
  static const String poskoTypeShelter = 'Tempat pengungsian';
  static const String poskoTypeAssembly = 'Titik kumpul';
  static const String poskoTypeSafePoint = 'Titik aman';

  static const String editorTitle = 'Buat Posko';
  static const String editorNameLabel = 'Nama posko';
  static const String editorNameHint = 'Contoh: Balai Dusun Kaliurang';
  static const String editorAddressLabel = 'Alamat singkat (opsional)';
  static const String editorNeedsLabel = 'Kebutuhan saat ini (opsional)';
  static const String editorNeedsHint =
      'Contoh: air minum, selimut, popok bayi';
  static const String editorDescriptionLabel = 'Keterangan (opsional)';
  static const String editorCapacityLabel = 'Perkiraan daya tampung (orang)';
  static const String editorLocationTitle = 'Lokasi posko';
  static const String editorLocationHint =
      'Ketuk peta untuk memindahkan titik, atau pakai lokasi saya.';
  static const String editorUseMyLocation = 'Lokasi saya';
  static const String deviceLocationLabel = 'Posisi perangkat';
  static const String deviceLocationUnavailable =
      'Lokasi belum tersedia. Periksa izin dan layanan lokasi.';
  static const String editorPickPoint =
      'Ketuk peta untuk memilih lokasi posko.';
  static const String editorShowCoverage = 'Lihat wilayah cakupan';
  static const String editorHazardUnavailable =
      'Peta zona bahaya belum tersedia. Status titik ini belum diketahui.';
  static const String editorChecking = 'Memeriksa zona bahaya...';
  static const String editorSafeHere = 'Titik ini di luar zona bahaya.';
  static const String editorDangerHere =
      'Titik ini masih di dalam zona bahaya. Pilih titik yang lebih aman bila bisa.';
  static const String editorSubmit = 'Terbitkan posko';
  static const String editorNameRequired = 'Nama posko wajib diisi.';
  static const String editorNameTooLong = 'Nama posko terlalu panjang.';
  static const String editorCapacityInvalid =
      'Daya tampung harus berupa angka.';
  static const String editorCreated = 'Posko diterbitkan.';
  static const String editorDangerDialogTitle = 'Yakin buat posko di sini?';
  static const String editorDangerDialogChange = 'Pilih lokasi lain';
  static const String editorDangerDialogConfirm = 'Tetap buat di sini';

  static const String forumHint = 'Tulis pesan...';
  static const String forumSend = 'Kirim';
  static const String forumEmpty =
      'Belum ada pesan. Jadilah yang pertama menulis.';
  static const String forumPublicNote =
      'Forum terbuka dan tidak dienkripsi. Jangan menulis data pribadi.';
  static const String forumClosedBanner =
      'Posko ini sudah ditutup. Pesan lama masih bisa dibaca.';
  static const String forumQueued = 'Menunggu sinyal';
  static const String forumFailed = 'Gagal terkirim';
  static const String forumRename = 'Ubah nama tampilan';
  static const String forumRenameHint = 'Nama yang tampil di pesan';
  static const String forumRenameSave = 'Simpan';
  static const String forumLoadFailed =
      'Gagal memuat pesan. Tarik untuk mencoba lagi.';
  static const String forumRetry = 'Coba lagi';
  static const String forumReply = 'Balas';
  static const String forumReplyCancel = 'Batal membalas';
  static const String forumChangeName = 'Ganti nama saya';
  static const String forumMembers = 'Orang di forum ini';
  static const String forumNoMembers = 'Belum ada yang menulis di forum ini.';
  static const String forumShareLocation = 'Bagikan lokasi saya';
  static const String forumShareWarning =
      'Forum ini publik: siapa pun yang ikut bisa melihat lokasimu. Hilang 6 jam setelah diperbarui.';
  static const String forumLocationsHidden =
      'Kirim pesan atau bagikan lokasimu untuk melihat lokasi anggota lain.';
  static const String forumNoPosition =
      'Lokasi belum didapat. Aktifkan GPS dan izin lokasi.';
  static const String forumYou = 'Anda';
  static const String forumLastSeen = 'Aktif';
  static const String forumLocatedAt = 'Lokasi';
  static const String forumFromYou = 'dari Anda';
  static const String forumOpenMaps = 'Lihat lokasi di Google Maps';
  static const String forumNoLocation = 'Lokasi tidak dibagikan';
  static const String forumMapsFailed = 'Google Maps tidak bisa dibuka.';

  static const String cancel = 'Batal';
  static const String save = 'Simpan';
  static const String errNoSignal =
      'Tidak ada sinyal. Coba lagi saat tersambung.';
  static const String errRateLimited =
      'Terlalu sering. Tunggu sebentar lalu coba lagi.';
  static const String errPoskoLimit =
      'Batas posko aktif tercapai. Tutup posko lama dulu.';
  static const String errForumClosed = 'Forum posko ini sudah ditutup.';
  static const String errDuplicateText = 'Pesan yang sama baru saja dikirim.';
  static const String errNotFound = 'Data tidak ditemukan.';
  static const String errGeneric = 'Terjadi kendala. Coba lagi sebentar.';
  static const String errOutsideRegion =
      'Titik di luar Indonesia. Pilih titik di dalam wilayah Indonesia.';

  static const String routeProfileTitle = 'Kebutuhan rombongan';
  static const String routeProfilePeople = 'Jumlah orang';
  static const String routeProfileHint = 'Tersimpan di perangkat ini saja.';
  static const String needAccessible = 'Ramah disabilitas';
  static const String needWater = 'Air bersih';
  static const String needToilet = 'Toilet';
  static const String needKitchen = 'Dapur umum';
  static const String needPower = 'Listrik';
  static const String needMedical = 'Medis';

  static const String tripStart = 'Mulai menuju sini';
  static const String tripActiveTitle = 'Perjalanan aktif';
  static const String tripActiveButton = 'Perjalanan aktif';
  static const String tripStop = 'Berhenti';
  static const String tripPip = 'Buka peta mini';
  static const String tripPipUnavailable =
      'Peta mini belum tersedia di perangkat ini.';
  static const String tripEndTitle = 'Akhiri navigasi?';
  static const String tripEnd = 'Akhiri navigasi';
  static const String tripEnded = 'Navigasi selesai';
  static const String tripStopFailed =
      'Navigasi belum bisa dihentikan. Coba lagi.';
  static const String tripReplaceTitle = 'Ganti rute yang sedang berjalan?';
  static const String tripReplace = 'Ganti rute';
  static const String tripDirectPreview = 'Mulai rute langsung?';
  static const String tripArrivedTitle = 'Anda sudah tiba';
  static const String tripArrivedBody =
      'Tetap di lokasi aman dan ikuti arahan petugas.';
  static const String tripDismiss = 'Tutup';
  static const String tripOpenForum = 'Buka forum';
  static const String tripStageStart = 'Berangkat';
  static const String tripStageEnRoute = 'Dalam perjalanan';
  static const String tripStageHalf = 'Setengah jalan';
  static const String tripStageNear = 'Hampir tiba';
  static const String tripStageArrived = 'Tiba';
  static const String tripSearchingGps = 'Mencari lokasi Anda...';
  static const String tripGpsOff = 'Aktifkan GPS agar posisi diperbarui.';
  static const String tripRerouting = 'Mencari rute baru...';
  static const String tripLiveHint =
      'Progres juga tampil di notifikasi dan layar kunci.';
  static const String tripNeedLocation =
      'Izinkan akses lokasi agar perjalanan bisa dilacak.';
  static const String tripNeedNotifications =
      'Aktifkan notifikasi SIAGA agar progres perjalanan tampil.';
  static const String tripOpenSettings = 'Pengaturan';
  static const String tripPromotedHint =
      'Aktifkan "Pembaruan langsung" agar progres tampil di layar kunci dan bilah status.';
  static const String tripStartFailed =
      'Perjalanan tidak bisa dimulai. Coba lagi.';
  static const String tripUnsupported =
      'Pelacakan perjalanan hanya tersedia di Android.';
  static const String tripStarted =
      'Perjalanan dimulai. Ikuti progres di notifikasi.';
  static const String tripRerouteNote =
      'Jika Anda keluar jalur, posisi dikirim ke server SIAGA hanya untuk menghitung rute baru.';
  static const String tripEtaUnderMinute = '< 1 mnt';
  static const String tripUnitMinute = 'mnt';
  static const String tripUnitHour = 'j';
  static const String tripRemainingEta = 'lagi · sekitar';

  static const String routeSheetTitle = 'Posko tujuan';
  static const String routeSheetSubtitle =
      'Posko terdekat didahulukan. Rute menghindari zona bahaya dan jalan yang dilaporkan tertutup.';
  static const String routeModeWalk = 'Jalan kaki';
  static const String routeModeBike = 'Motor';
  static const String routeModeCar = 'Mobil';
  static const String routeButton = 'Pilihan posko';
  static const String routeNearestPosko = 'Posko terdekat';
  static const String routeAvoids = 'Menghindari zona bahaya';
  static const String routeCrossesHazard = 'Melewati zona bahaya';
  static const String routeOpenForum = 'Forum';
  static const String routeLoading = 'Menghitung rute...';
  static const String routeOfflineCached =
      'Tidak ada sinyal. Menampilkan saran terakhir.';
  static const String routeUnavailable =
      'Saran rute belum bisa dihitung. Coba lagi sebentar.';
  static const String routeEmpty = 'Belum ada tujuan yang bisa dijangkau.';
  static const String routeSuggestTitle = 'Belum ada posko yang terjangkau';
  static const String routeSuggestBody =
      'Titik aman terdekat bisa dijadikan posko baru agar warga punya tempat berkumpul.';
  static const String routeSuggestAction = 'Buat posko di sini';
  static const String routeRetry = 'Hitung ulang';

  static const String historyTitle = 'Riwayat Bencana';
  static const String historyFilterRecent = 'Terkini (24 Jam)';
  static String historyFilterNearestKm(int km) => 'Terdekat (≤ $km km)';
  static const String historyFilterAll = 'Semua';
  static const String historyFilterVolcano = 'Gunung Api';
  static const String historyFilterEarthquake = 'Gempa Bumi';
  static const String historyFilterLandslide = 'Gerakan Tanah';
  static const String historyFilterTsunami = 'Tsunami';
  static const String settingsAnimationsTitle = 'Animasi antarmuka';
  static const String settingsNearestRadiusTitle = 'Radius Bencana Terdekat';
  static String settingsNearestRadiusSubtitle(int km) =>
      'Tampilkan bencana dalam radius ≤ $km km';
  static const String settingsNearestRadiusSheetDesc =
      'Atur batas jarak untuk filter Terdekat di tab Riwayat Bencana.';
  static const String settingsAnimationsOn =
      'Transisi halaman, panel, dan gerak kartu aktif.';
  static const String settingsAnimationsOff =
      'Semua animasi dimatikan. Perpindahan langsung tanpa gerak.';
  static const String settingsAnimationsSystemOff =
      'Dimatikan oleh pengaturan aksesibilitas HP.';
  static const String settingsPageTitle = 'Pengaturan';
  static const String settingsTabAlarm = 'Alarm & Modal';
  static const String settingsTabChecklist = 'Checklist';
  static const String settingsAlarmTitle = 'Alarm Notifikasi Darurat';
  static const String settingsAlarmDesc =
      'Peringatan dini Gunung Api, Gempa Bumi, Tsunami & Gerakan Tanah';
  static const String settingsSirenAuto = 'Sirine otomatis di area bahaya';
  static const String settingsSirenAutoDesc =
      'Berbunyi sendiri dengan getar SOS, juga saat HP senyap, bila lokasi terakhir Anda berada di dalam radius bahaya gunung api berstatus Awas. Di luar radius hanya notifikasi biasa.';
  static const String settingsSirenLimits =
      'Gempa belum membunyikan sirine karena data MAGMA tidak memuat area terdampaknya. Senyap penuh bisa mematikan getar, dan Jangan Ganggu yang memblokir alarm ikut membisukan sirine.';
  static const String settingsTestAlarm = 'Uji Simulasi Alarm Darurat';
  static const String settingsTestAlarmMsg =
      'Sirine uji dibunyikan. Buka panel notifikasi untuk menghentikannya.';
  static const String settingsTestAlarmDenied =
      'Izin notifikasi belum diberikan, jadi sirine tidak bisa berbunyi.';
  static const String settingsQuickSection = 'Pengaturan & Dialog Cepat';
  static const String settingsChecklistTitle = 'Checklist Tas Siaga Bencana';
  static const String settingsChecklistHint = 'Tambah perlengkapan siaga...';
  static const String settingsChecklistAddLabel = 'Tambah item checklist';
  static const String settingsChecklistEmpty =
      'Checklist kosong. Tambahkan perlengkapan yang dibutuhkan.';
  static const String settingsChecklistUndo = 'Urungkan';
  static String settingsChecklistAdded(String label) => '$label ditambahkan';
  static String settingsChecklistRemove(String label) => 'Hapus $label';
  static String settingsChecklistRemoved(String label) => '$label dihapus';
  static const String settingsPurgeMagma = 'Hapus data MAGMA';
  static const String settingsPurgeMagmaDesc =
      'Hapus cache status gunung api, VAR, dan peringatan lokal.';
  static const String settingsPurgeMagmaDone = 'Data MAGMA lokal dihapus.';
  static const String settingsDeleteAccount = 'Hapus akun';
  static const String settingsDeleteAccountDesc =
      'Serahkan posko Anda dan hapus identitas perangkat ini.';
  static const String settingsDeleteAccountConfirm =
      'Posko aktif Anda diserahkan ke peserta forum paling awal, atau ditutup '
      'bila tidak ada. Pesan forum tetap ada dengan nama "Akun dihapus". '
      'Profil dan kontak darurat di HP ini ikut dihapus. Tidak bisa dibatalkan.';
  static const String settingsDeleteAccountFailed =
      'Gagal menghapus akun. Periksa internet lalu coba lagi.';
  static String settingsDeleteAccountDone(int transferred, int closed) =>
      'Akun dihapus. Posko diserahkan: $transferred, ditutup: $closed.';
  static const String settingsEmergencyContactsTitle = 'Call Center Darurat';
  static const String settingsEmergencyContactsSubtitle =
      'Ketuk nomor untuk menyalin';
  static const String settingsConfirmCancel = 'Batal';
  static const String settingsConfirmContinue = 'Ya, Lanjutkan';
  static const String settingsConfirmDelete = 'Ya, Hapus';

  static const String magmaAttribution = 'Sumber: PVMBG / MAGMA Indonesia';
  static const String freshnessUnknown = 'Waktu data tidak diketahui';
  static const String freshnessPrefix = 'Data terakhir';
}
