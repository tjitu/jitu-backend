# Kalibrasi parameter soal IRT

Mesin skor (`src/modules/irt/irt.engine.ts`) memakai model 3PL dengan estimasi EAP. Sampai 29 Nov 2026 semua soal memakai parameter bawaan (`a=1`, `b=0`), sehingga skor hanya bergantung pada jumlah soal benar. Skrip ini mengisi `Question.irt_a`, `irt_b` dari jawaban peserta sebenarnya.

## Cara kerja

- `a` (daya beda) dari korelasi biserial soal terhadap skor sisa subtes: `a = ρ / sqrt(1-ρ²)`.
- `b` (kesulitan) dari proporsi benar yang dikoreksi tebakan: `b = -Φ⁻¹((p-c)/(1-c)) / ρ`.
- `c` (tebakan) tidak diestimasi: tetap 0,2 untuk pilihan ganda dan 0 untuk isian singkat.
- Sampel kecil dicampur dengan prior dari label penulis soal (EASY -1, MEDIUM 0, HARD +1) dengan bobot `n / (n + prior-weight)`. Soal yang dijawab benar oleh semua atau tidak ada peserta tetap memakai prior.
- Batas: `a` 0,3 sampai 2,5 dan `b` -3 sampai 3.

## Pemakaian

```powershell
cd jitu-backend
npm run build
$env:DATABASE_URL = "postgres://..."          # akses baca cukup untuk laporan
npm run irt:calibrate -- --tryout=to-snbt-2026-02
```

Mode bawaan hanya membaca. Hasilnya di folder `irt-out/`: laporan JSON (sebaran skor sebelum dan sesudah), CSV per soal, dan file SQL yang bisa direview.

Untuk menerapkan (satu transaksi, nilai lama disimpan di `"QuestionIrtBackup"`):

```powershell
npm run irt:calibrate -- --tryout=to-snbt-2026-02 --apply --confirm --rescore
```

`--rescore` menghitung ulang skor hanya untuk tryout yang hasilnya **belum** dipublikasikan. Tryout yang sudah dipublikasikan tidak pernah dihitung ulang.

Rollback parameter: perintah `UPDATE ... FROM "QuestionIrtBackup"` ada di bagian bawah file SQL yang dihasilkan.

## Skala skor mirip UTBK (`--standardize`)

Rumus resmi skor UTBK tidak dipublikasikan. Yang diketahui: rata-rata per subtes sekitar 500 dan sebagian besar peserta di 300-600. Opsi `--standardize` meniru itu:

- Per subtes: `skor = 500 + 100 x (theta - rata-rata theta peserta) / SD theta peserta`, dibatasi 200 sampai 1000. Skor total = rata-rata 7 subtes.
- Rata-rata dan SD dihitung dari peserta yang punya minimal satu jawaban benar; peserta kosong tetap dinilai.
- Skala ini **relatif terhadap peserta**. Jalankan **setelah ujian berakhir dan semua peserta selesai, tepat sebelum Publikasikan**. Dengan kurang dari 100 peserta laporan memberi peringatan.
- Minimal 10 peserta aktif per subtes; di bawah itu skrip menolak.
- Dengan sebaran peserta yang normal, peserta terbaik di kelompok seratusan orang berada sekitar 650-720; skor 800 ke atas baru muncul pada kelompok sangat besar (3 SD di atas rata-rata).

Urutan yang disarankan setelah ujian berakhir:

```powershell
npm run irt:calibrate -- --tryout=to-snbt-2026-02 --standardize
# baca irt-out/irt-report-*.json, lalu:
npm run irt:calibrate -- --tryout=to-snbt-2026-02 --standardize --apply --confirm --rescore
```

Tambahkan `--keep-params` bila parameter soal sudah final dan hanya skalanya yang ingin dihitung ulang.

## Catatan

Kualitas kalibrasi naik seiring jumlah peserta; di bawah 100 peserta hasilnya hanya perkiraan kasar.
