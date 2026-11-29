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

## Skala skor (mesin skor, 29 Nov 2026)

Skor tiap subtes memakai skala berjangkar (`irt.engine.ts`): kertas tanpa satu pun benar = **200**, kemampuan rata-rata (theta 0) = **500**, kertas sempurna = **900**. Jangkar atas dan bawah dihitung dari soal-soal subtes itu sendiri, jadi subtes yang berbeda panjang dan kesulitannya sama-sama bisa mencapai 900 bila sempurna. Peserta yang salah satu soal saja berada di atas 800. Skala ini tidak bergantung pada peserta lain, sehingga langsung berlaku untuk siapa pun yang selesai, kapan pun.

Rumus resmi UTBK tidak dipublikasikan; angka jangkar (200/500/900) adalah pilihan kami dan ada di `SCORE_BOTTOM_ANCHOR`, `SCORE_CENTER_ANCHOR`, `SCORE_TOP_ANCHOR` pada `irt.engine.ts`.

Setelah deploy mesin skor, hitung ulang peserta yang selesai sebelum deploy (parameter soal tidak diubah):

```powershell
npm run build
npm run irt:calibrate -- --tryout=to-snbt-2026-02 --keep-params --apply --confirm --rescore
```

### Alternatif: standarisasi terhadap peserta (`--standardize=cohort`)

Menjadikan rata-rata peserta 500 dan SD 100 per subtes. Tidak dipakai secara bawaan karena peserta terbaik hanya mencapai sekitar +2 SD (sekitar 700) dan skalanya bergantung pada kelompok peserta.

## Catatan

Kualitas kalibrasi naik seiring jumlah peserta; di bawah 100 peserta hasilnya hanya perkiraan kasar.
