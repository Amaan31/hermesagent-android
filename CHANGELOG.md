# Changelog

## 2026-12-28

- **Bug jalur root/su diperbaiki di installer.** Installer yang dijalankan
  lewat su/root bisa gagal DNS total di `apt-get update` karena resolver
  Android menolak konteks su, padahal di aplikasi Termux asli sehat.
  Installer sekarang menguji resolusi nama di awal install, dan bila gagal
  menulis nameserver publik ke `resolv.conf` Termux (backup dulu) supaya
  apt/curl proses install bisa resolve. Idempoten — DNS yang sudah sehat,
  termasuk install normal tanpa root, tidak diubah.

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
