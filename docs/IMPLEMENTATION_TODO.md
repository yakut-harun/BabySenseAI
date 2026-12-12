# Günlük kullanıma geçiş

## Tamamlanan işler

- [x] Hesap gerektirmeyen yerel profil kurulumu; boş ad ve doğum tarihi doğrulama.
- [x] Ana akıştan örnek hesap, sahte ortam ölçümü, demo bildirim ve Premium kaldırma.
- [x] Şifreli beslenme, bez, uyku ve not günlüğü.
- [x] Uygulama kapanınca korunan uyku başlangıcı ve gece yarısını doğru hesaplayan günlük özet.
- [x] Geriye dönük bakım kaydı, filtreleme ve tek kayıt silme.
- [x] Bakım günlüğünü saklama süresi ve tüm verileri silme işlemine dahil etme.
- [x] Analizde doğru kayıt/işleme aşamaları, canlı ses seviyesi ve iptal.
- [x] Akustik kontrolün arayüzü kilitlememesi için ayrı işlemde çalışması.
- [x] PCM belleğini temizleme ve çakışan analizleri engelleme.
- [x] Sonuçlarda süre ve ses kalitesi; eksik kayıt ekranında sonsuz yüklemeyi kaldırma.
- [x] İnternetsiz kullanımda arka uca sonuç gönderimini varsayılan kapatma.
- [x] Emülatörde gerçek TFLite ve şifreli depolama için entegrasyon testi ekleme.

## Sonraki sürüm

- [ ] Gerçek cihazda mikrofon, kesintiler, güç tüketimi ve farklı ortam seslerini ölçme.
- [ ] Kullanıcının seçtiği aralıkta bakım hatırlatmaları ve gerçek işletim sistemi bildirimleri.
- [ ] Günlük kayıtlarını düzenleme ve kullanıcı isteğiyle dosya olarak dışa aktarma.
- [ ] Birden fazla bebek; kayıtları bebek kimliğiyle ayırma ve eski kayıtları taşıma.
- [ ] İsteğe bağlı bakım veren paylaşımı için gerçek aile/bebek kaydı ve sunucu senkronizasyonu.
- [ ] İmzalı Android dağıtım paketi ve mağaza yayımlama hazırlığı.

## Doğrulama durumu (6 Ekim 2026)

- 67 Flutter birim/widget testi geçti; son mikrofon zamanlayıcısı düzeltmesi
  bu test turundan sonra yapıldı. Son kaynakta Dart analizi temiz.
- Android debug paketi derlendi ve emülatöre kuruldu; gerçek TFLite yükleme
  ve çıkarım kontrolü çalıştı.
- İlk emülatör turu bütünüyle geçmedi: mikrofon açılışı kayıt süresini tüketti;
  zamanlayıcı düzeltildi. Günlük ekranı testi için asenkron kayıt beklemesi eklendi.
  Bu iki kontrolün düzeltme sonrası başarılı tekrar koşusu henüz doğrulanmadı.
- Emülatör debug paketi mağaza dağıtımı veya gerçek cihaz doğrulaması yerine geçmez.

## Ürün kararı

Mevcut veriyle ağlama nedeni tahmini varsayılan olarak kapalıdır. Bu sürüm
ses kontrolünü günlük bakım takibiyle tamamlar. Sentetik emülatör sesleri modelin
yüklenmesini ve çıkarım hattını sınar; gerçek bebek sesindeki doğruluk ölçümü değildir.

Önceki piyasa araştırmasında Huckleberry ve Baby Daybook'un bakım takibi,
ChatterBaby'nin ağlama analizi incelendi. Bu sürüm hızlı kayıt ve gün özeti
özelliklerini kendi yerel, Türkçe bakım akışına uyarlıyor:

- https://huckleberrycare.com/product/tracking
- https://babydaybook.app/
- https://chatterbaby.org/pages/faq
