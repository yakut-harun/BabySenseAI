# BabySense AI Flutter MVVM ekran rehberi

## Katman kuralı

`View -> ViewModel -> Use case -> Repository interface -> Mock repository`

View yalnız kullanıcı etkileşimini ve state render'ını yapar. ViewModel, yükleme/hata/başarı durumlarını taşır. Use case iş akışını; repository ise mock veri kaynağını soyutlar. Gerçek ses kaydı ve ödeme bu sürümde bilinçli olarak yoktur.

## Ekran tasarımı

### Splash
- **UI/UX:** Logo, kısa yükleme göstergesi, bekleme sırasında etkileşim yok.
- **State:** Başlatma hedefi (`onboarding`, `login`, `home`).
- **Navigation:** `splash -> onboarding | login | home`.
- **ViewModel / use case / repository:** `SplashViewModel` sorumluluğu `GetLaunchDestination`; `AppPreferencesRepository` ve `AuthRepository`.

### Onboarding
- **UI/UX:** Gizlilik, tıbbi sınır ve mikrofon iznini açıklayan üç sayfa; ilerleme noktaları, atla/devam et.
- **State:** Aktif sayfa ve tamamlandı durumu.
- **Navigation:** Tamamlandığında `login`.
- **ViewModel / use case / repository:** `OnboardingViewModel`, `CompleteOnboarding`, `AppPreferencesRepository`.

### Login ve Register
- **UI/UX:** E-posta/parola alanları, işlem yüklenirken devre dışı CTA, KVKK ve güvenlik notu.
- **State:** Form değerleri, doğrulama, `loading/error/success`.
- **Navigation:** Login <-> register; başarılı işlemden sonra `home`.
- **ViewModel / use case / repository:** `AuthViewModel`, `SignIn`/`Register`, `AuthRepository`.

### Home
- **UI/UX:** Bebek özeti, hızlı ses analizi CTA'sı, son uyarılar ve alt sekme.
- **State:** Bebek, son bildirimler ve yenilenme durumu.
- **Navigation:** `audio-record`, `notifications`, `baby-profile`, `premium`.
- **ViewModel / use case / repository:** `HomeViewModel`, `GetBabyProfile` ve `GetNotifications`, `BabyProfileRepository` ve `NotificationRepository`.

### Monitoring ve Live Monitoring
- **UI/UX:** Başlat/durdur kartı; canlı ekranda simüle ortam seviyesi ve oturum durumu.
- **State:** `idle/loading/active`, canlı oturum stream'i, ortam seviyesi.
- **Navigation:** `monitoring -> live-monitoring/:sessionId`; durdurmada `monitoring`.
- **ViewModel / use case / repository:** `MonitoringViewModel` ve `LiveMonitoringViewModel`, `StartMonitoring`/`StopMonitoring`/`ObserveMonitoringSession`, `MonitoringRepository`.

### Audio Record ve Prediction
- **UI/UX:** 8–12 saniye rehberi, demo etiketi, kalite/safety notu; sonuçta kategori, güven ve öneriler.
- **State:** `idle/analysing/result/error`, kullanıcı geri bildirimi.
- **Navigation:** `audio-record -> prediction/:analysisId`; geçmişten aynı sonuç rotasına gidilir.
- **ViewModel / use case / repository:** `AudioRecordViewModel` ve `PredictionViewModel`, `AnalyseCry`/`SubmitAnalysisFeedback`, `AnalysisRepository`.

### History
- **UI/UX:** En yeni sonuç üstte, boş durum mesajı ve sonuç ayrıntısına yönlendiren liste.
- **State:** `loading/empty/data/error`.
- **Navigation:** `prediction/:analysisId`.
- **ViewModel / use case / repository:** `HistoryViewModel`, `GetAnalysisHistory`, `HistoryRepository`.

### Baby Profile
- **UI/UX:** Avatar, ad, doğum tarihi, bakım notu ve kaydet eylemi.
- **State:** Profil yükleme, düzenleme ve kaydetme.
- **Navigation:** App bar profil eyleminden açılır, geri ile önceki ekrana döner.
- **ViewModel / use case / repository:** `BabyProfileViewModel`, `GetBabyProfile`/`SaveBabyProfile`, `BabyProfileRepository`.

### Notifications
- **UI/UX:** Okunmamış vurgusu, önem ikonu ve tümünü okundu işareti.
- **State:** Liste, okunmamış sayısı, yükleme/hata.
- **Navigation:** Bildirim hedefi `monitoring` veya ileride ilgili uyarı ayrıntısı.
- **ViewModel / use case / repository:** `NotificationsViewModel`, `GetNotifications`/`MarkAllNotificationsRead`, `NotificationRepository`.

### Settings
- **UI/UX:** Bildirim ve araştırma rızası toggle'ları, gizlilik açıklaması, çıkış eylemi.
- **State:** Tercihlerin kaydedilme durumu.
- **Navigation:** Çıkışta `login`.
- **ViewModel / use case / repository:** `SettingsViewModel`, `GetSettings`/`UpdateSettings`, `SettingsRepository`.

### Premium
- **UI/UX:** Mevcut plan, Premium faydaları, ödeme içermeyen demo etkinleştirme CTA'sı.
- **State:** Abonelik yükleme/etkinleştirme.
- **Navigation:** App bar Premium eyleminden açılır, geri ile çağıran ekrana döner.
- **ViewModel / use case / repository:** `PremiumViewModel`, `GetSubscription`/`ActivateMockPremium`, `PremiumRepository`.

## Uygulanan dosya yapısı

```text
lib/
  app/                         # uygulama kabuğu, router ve providers
  data/repositories/           # mock repository implementasyonları
  domain/entities/             # UI'dan bağımsız domain modelleri
  domain/repositories/         # repository sözleşmeleri
  domain/usecases/             # iş akışı use case'leri
  presentation/features/       # 14 ekranın Flutter view'ları
  presentation/shared/         # safety, demo ve loading bileşenleri
  services/                    # mevcut demo audio service / quality gate
```
