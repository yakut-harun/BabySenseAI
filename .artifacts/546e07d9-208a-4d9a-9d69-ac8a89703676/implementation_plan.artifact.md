# Model Doğruluğunu Artırma ve Güvenli Veri Senkronizasyonu Planı

Bu plan, BabySense AI projesinin güvenliğini artırmayı ve ağlama analizi modelinin başarısını yükseltmeyi hedefler. Hem mobil uygulama tarafında (Flutter) hem de ML boru hattında (Python) değişiklikler içerir.

## Kullanıcı İncelemesi Gerekenler

> [!IMPORTANT]
> - **Veri Taşıma:** `LocalAppStore` üzerinde yapılan değişiklikler, mevcut kullanıcı verilerinin (eğer varsa) yeni güvenli depolama alanına taşınmasını gerektirecektir. Bu plan, basit bir taşıma mantığı içerecektir.
> - **ML Donanımı:** ML eğitimindeki iyileştirmeler (SpecAugment) eğitim süresini bir miktar artırabilir.

## Önerilen Değişiklikler

### 1. Güvenlik ve Senkronizasyon (Flutter)

#### [MODIFY] [local_store.dart](file:///C:/Users/HARUN/Desktop/kod/BabySenseAI/lib/data/local/local_store.dart)
`AppUser` ve `BabyProfile` gibi hassas verileri `FlutterSecureStorage` kullanarak şifreli bir şekilde saklayacak şekilde güncellenecek.

#### [NEW] [sync_service.dart](file:///C:/Users/HARUN/Desktop/kod/BabySenseAI/lib/services/sync_service.dart)
Ağ bağlantısı olmadığında analiz sonuçlarını yerelde kuyruğa alıp, bağlantı geldiğinde otomatik olarak backend'e gönderen bir servis eklenecek.

#### [MODIFY] [providers.dart](file:///C:/Users/HARUN/Desktop/kod/BabySenseAI/lib/app/providers.dart)
Yeni `SyncService` ve güncellenen `LocalAppStore` için gerekli Provider tanımlamaları yapılacak.

---

### 2. Model Doğruluğu (ML Pipeline)

#### [MODIFY] [augmentation.py](file:///C:/Users/HARUN/Desktop/kod/BabySenseAI/ml/training/augmentation.py)
Ses spektrogramları için yaygın olarak kullanılan ve modelin genel başarısını artıran **SpecAugment** (frekans ve zaman maskeleme) eklenecek.

#### [MODIFY] [train.py](file:///C:/Users/HARUN/Desktop/kod/BabySenseAI/ml/training/train.py)
Yeni augmentasyon parametrelerini destekleyecek ve eğitim metriklerini daha detaylı raporlayacak şekilde güncellenecek.

#### [NEW] [baseline_v6.yaml](file:///C:/Users/HARUN/Desktop/kod/BabySenseAI/ml/configs/baseline_v6.yaml)
SpecAugment aktif edilmiş, daha optimize edilmiş hiperparametrelerle yeni bir konfigürasyon dosyası oluşturulacak.

## Doğrulama Planı

### Otomatik Testler
- `LocalAppStore` için birim testleri (Secure Storage okuma/yazma).
- `augmentation.py` için SpecAugment maskelerinin doğru uygulandığını kontrol eden testler.

### Manuel Doğrulama
- Uygulama üzerinden profil bilgilerinin kaydedilmesi ve uygulamanın kapatılıp açıldığında verilerin hala orada olduğunun teyidi.
- Uçak modunda bir analiz yapıp, internet geldiğinde verinin backend'e ulaşıp ulaşmadığının (loglar üzerinden) kontrolü.
