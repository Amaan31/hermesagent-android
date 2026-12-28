# Changelog

## 2026-12-28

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
