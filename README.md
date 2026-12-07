# Finance Database — kod yedeği

Supabase "Finance Database" (`vbarrmxzeqsldzboxvwb`) projesinin kodu. **Veri ve API anahtarı içermez.**

Bu repo elle düzenlenmez: `.github/workflows/sema-yedek.yml` her gece veritabanından okuyup yazar. Değişiklik geçmişi = commit geçmişi.

- `sema/public.sql` — `public` şemasının tamamı (`pg_dump --schema-only`): tablolar, indeksler, view'lar, fonksiyonlar, RLS politikaları
- `fonksiyonlar/` — her fonksiyon ayrı dosya (`pg_get_functiondef`)
- `cron/isler.csv` — pg_cron işleri (ad, zamanlama UTC, açık/kapalı, komut)

Anahtar koruması: `runner_settings` değerleri (12 karakter ve üstü) dosyalarda aranır, bulunursa `<GIZLI>` yazılır.

Kurulum:
1. `kurulum/sema-yedek.yml` dosyasını `.github/workflows/sema-yedek.yml` yoluna taşı (GitHub'da dosyayı düzenle → ad kutusuna yolu yaz → Commit). Claude'un bağlantısında "Workflows" yazma izni yok, bu yüzden o yola yazamadı.
2. Settings → Secrets and variables → Actions → `DB_URL` = Supabase → Connect → **Session pooler** bağlantı adresi (şifre dahil).
3. Actions → "Şema yedeği" → Run workflow.

Kurallar ve işler: efecetinel/tradelab issue'ları (`veritabani` etiketi, kurallar #9) ve @Finance Database tahtası.
