# Changelog

## 2026-12-28

- **Banner disesuaikan portrait HP.** Banner blok HERMES di skin
  dipersempit jadi 47 kolom (sebelumnya 72) supaya muat dan tampil besar
  di Termux portrait (~59 kolom), bukan jatuh ke header ringkas. Panel
  sesi tampil satu kolom di portrait. Warna tetap cokelat hitam, krem,
  oranye dari web landing.

- **Identitas hermes-agent-android live.** Tampilan baru tanpa
  meninggalkan ciri khas Hermes Agent, dengan identitas sendiri: warna
  web landing-nya (cokelat hitam, krem, oranye) diadaptasi ke susunan
  khas Termux — bukan layout atau kalimat web persis — tagline "utusan
  digital, tinggal di HP-mu · dibuat oleh Amaan31". Installer memasangnya sebagai skin resmi Hermes
  (`~/.hermes/skins/hermes-agent-android.yaml`, sumber di
  `assets/hermes-agent-android-skin.yaml`) dan mengaktifkannya lewat
  `display.skin`, jadi tampil saat `hermes` jalan. Ganti skin kapan saja
  dengan `/skin`; lewati dengan `HERMES_SKIN_SKIP=1`. Landing APT tetap
  memakai tampilan web yang sama warnanya.

- **Setup awal user baru di installer.** Config segar hasil install bersih
  sebelumnya belum punya endpoint/model/API key, jadi user baru belum bisa
  chat dan harus mencari sendiri cara konfigurasinya. Installer sekarang
  menanyakan konfigurasi pertama sekalian di akhir install, sama seperti
  Hermes asli: endpoint, API key, dan model wajib; Telegram (token + ID
  yang diizinkan) dan persona `SOUL.md` opsional. API key dan token tampil
  di layar pas diketik dan hanya disimpan di HP itu sendiri
  (`~/.hermes/.env`, mode 600). Config yang sudah terkonfigurasi tidak
  ditanya lagi; install non-interaktif bisa memakai
  `HERMES_SETUP_ENDPOINT`/`HERMES_SETUP_API_KEY`/`HERMES_SETUP_MODEL` atau
  `HERMES_SETUP_SKIP=1`. Bootstrap `curl | bash` sekarang membaca jawaban
  dari terminal (`/dev/tty`), dengan deteksi terminal yang benar-benar bisa
  dibuka — tanpa terminal pengendali installer tetap jalan non-interaktif.

- **Urutan installer diperbaiki.** Konsolidasi sumber APT duplikat sekarang
  jalan di `install.sh` sebelum `apt-get` pertama, bukan hanya di
  `setup_apt_repo.sh` yang baru dipanggil belakangan — entri lama repo yang
  sama tidak lagi membuat `apt-get update` pertama gagal konflik
  `Signed-By`.

- **Bug jalur root/su diperbaiki di installer.** Installer lewat su/root
  bisa gagal DNS total karena resolver Android menolak konteks su, dan apt
  Termux menolak jalan sebagai root. Installer sekarang memperbaiki
  resolver di paling awal (nameserver publik ke `resolv.conf` Termux,
  backup dulu, hanya bila DNS gagal) lalu turun sendiri ke user aplikasi
  Termux sebelum menyentuh apt. Install normal tanpa root tidak berubah.

- **Bug sumber APT duplikat diperbaiki.** `scripts/setup_apt_repo.sh`
  sebelumnya menulis `amaan31-hermes.list` tanpa membersihkan entri lama
  yang menunjuk repo yang sama (misalnya `hermes-agent.list` dari instalasi
  manual), sehingga APT konflik `Signed-By` dan installer gagal. Setup
  sekarang mengonsolidasikan semua entri lama repo ini — di `sources.list`,
  `sources.list.d/*.list`, dan `*.sources` — sebelum `apt-get update`
  pertama, menyisakan tepat satu entri: yang ditulis setup sendiri. Entri
  repo lain di file yang sama tetap dipertahankan.
- **Bug jaringan endpoint publik diperbaiki di installer.** Hermes di Termux
  bisa gagal me-resolve alamat publik endpoint-nya sendiri ("Waiting for
  network", "No address associated with hostname") padahal server modelnya
  jalan di HP yang sama. Installer sekarang mengonfigurasi endpoint sekalian
  di awal install: menguji `base_url` dari Termux, dan bila tidak terjangkau
  mengarahkan otomatis ke endpoint lokal yang hidup, dengan backup config.
  Idempoten — endpoint yang sudah terjangkau tidak diubah, dan menjalankan
  installer lagi tidak mengubah config yang sudah benar.
- `scripts/hermes-endpoint-fix.sh` ditambahkan untuk deteksi/perbaikan manual
  yang sama (`--check` untuk memeriksa tanpa mengubah).
