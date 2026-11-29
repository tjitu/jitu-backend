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

## Hal yang perlu diputuskan

Laporan menampilkan `proposedParamsStandardized`: skor bila θ distandarkan terhadap peserta (rata-rata 500, SD 100). Ini yang membuat rentang skor tidak terkompresi, tetapi mengubah arti skor, jadi belum diterapkan di mesin. Tentukan dulu sebelum hasil dipublikasikan.

Kualitas kalibrasi naik seiring jumlah peserta; di bawah 100 peserta hasilnya hanya perkiraan kasar.
