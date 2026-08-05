# BabySense AI — AI Platform Architecture

> **Hedef:** Bebek ağlaması için klinik tanı koymayan, olasılıksal ve privacy-first analiz. Varsayılan yol tamamen cihaz üzerinde çalışır; ham ses inference sonrasında silinir.

> **Mevcut durum:** Repoda demo `AudioAnalysisService`, 8–12 saniyelik `AudioQualityGate` ve model veri-kalitesi kapısı vardır. Mikrofon kaydı, VAD, feature extraction, TFLite model, cloud worker ve gerçek inference henüz uygulanmamıştır. Bu doküman hedef mimaridir; doğrulanmış bir model veya klinik iddia değildir.

## 1. Tasarım kararları

| Karar | Neden |
|---|---|
| **On-device first** | Ham ses varsayılan olarak cihazdan çıkmaz; çevrimdışı kullanım, düşük gecikme ve KVKK açısından en güvenli varsayılandır. |
| **Log-Mel ana girdi** | CNN/CRNN için zaman-frekans yapısını doğrudan korur; mevcut [ML POC kapısı](../ml/README.md) ile uyumludur. |
| **Quality gate ve abstention** | Düşük kaliteli veya belirsiz örnekte tahmin üretmek yerine `uncertain` sonucu güvenlik açısından daha doğrudur. |
| **Tek model ile başlama** | Ensemble, mobil gecikme/batarya maliyeti ve kalibrasyon karmaşıklığı getirir; ölçülebilir kazanım olmadan eklenmez. |
| **Cloud yalnız açık rızayla** | Cloud, model araştırması veya gelecekteki uygun fallback için bir seçenektir; temel kullanımın ön koşulu değildir. |

**Ürün sınırı:** `hunger`, `discomfort`, `fussiness` ve `uncertain` yalnız olasılıksal bakım önerisi kategorileridir. Hastalık, ağrı, kolik, enfeksiyon veya acil durum tespiti iddiası yapılmaz. Güvenlik metni için [SAFETY_AND_CLAIMS.md](./SAFETY_AND_CLAIMS.md) bağlayıcıdır.

---

## 2. Uçtan uca on-device audio processing pipeline

```mermaid
flowchart LR
    Consent["Microphone permission"]
    Capture["16 kHz mono PCM capture"]
    Format["Format validation"]
    VAD["VAD and segment selection"]
    Quality["Audio quality gate"]
    Noise["Conservative noise processing"]
    Features["Versioned feature extraction"]
    Model["TFLite int8 inference"]
    Calibrate["Calibration and quality fusion"]
    Abstain{"Abstain?"}
    Result["CryAnalysis result"]
    Uncertain["uncertain plus safe guidance"]
    Delete["Securely discard raw buffer"]

    Consent --> Capture --> Format --> VAD --> Quality
    Quality -->|"accepted"| Noise --> Features --> Model --> Calibrate --> Abstain
    Quality -->|"rejected"| Uncertain
    Abstain -->|"yes"| Uncertain
    Abstain -->|"no"| Result
    Capture -.-> Delete
    Noise -.-> Delete
    Result --> Delete
    Uncertain --> Delete
```

Tüm ara buffer'lar yalnız cihaz belleğinde tutulur. Debug log, telemetry, domain event ve kullanıcı geçmişine ham PCM, Mel görüntüsü, MFCC vektörü veya token yazılmaz. Kullanıcı geçmişi yalnız şifreli yerel depoda sonuç özeti, model sürümü ve gerekli kalite uyarılarını tutabilir.

### 2.1 Yakalama ve format doğrulama

| Özellik | Hedef | Başarısızlık davranışı |
|---|---|---|
| Format | 16 kHz, mono, signed 16-bit PCM | Desteklenmeyen format dönüştürülür veya kayıt yeniden istenir |
| Süre | 8–12 saniye | Mevcut `AudioQualityGate` ile reddedilir |
| Buffer ömrü | Sadece analiz süresi | Sonuç/başarısızlık sonrası bellekte sıfırlanır |
| İzin | Ayrı mikrofon izni | Ret durumunda analiz başlatılmaz; araştırma rızası ile karıştırılmaz |
| Kaynak bütçesi | UI thread dışında, iptal edilebilir iş | Isınma, bellek veya gecikme limiti aşılırsa `uncertain` döner |

### 2.2 Voice Activity Detection ve segment seçimi

VAD'nin amacı tıbbi risk tespiti değil; sessizliği, baskın arka planı ve yetersiz etkinliği ayırmak, en iyi 8–12 saniyelik bölümü seçmektir.

1. Önce hafif enerji, zero-crossing rate, spectral flatness ve 200–4000 Hz band bilgisine dayalı deterministik bir VAD çalışır.
2. Gerekirse küçük bir on-device VAD modeli, bu ölçümleri destekler; model yalnız `cry-or-activity` yeterliliği üretir, “distress” sınıfı üretmez.
3. `speechOrCryActivityRatio` hesaplanır ve mevcut kalite kapısının `>= 0.20` eşiğine verilir.
4. Birden çok uygun segment varsa, en yüksek activity ve en düşük clipping/noise cezasına sahip ardışık pencere seçilir.

TV, yetişkin sesi veya belirsiz ortam sesi baskınsa pipeline tahmin zorlamaz; kullanıcıya daha sakin ortamda tekrar kayıt önerir.

### 2.3 Noise reduction

Gürültü azaltma, ağlama harmoniklerini bozabileceğinden muhafazakâr kalmalıdır:

- DC offset temizleme ve yaklaşık 80 Hz high-pass filtre uygulanabilir.
- SNR düşükse hafif spectral subtraction veya mobilde çalışabilecek sınırlı bir denoiser uygulanabilir.
- Model eğitimi ile cihaz inference'ında aynı preprocessing sürümü kullanılır; aksi halde training-serving skew oluşur.
- SNR eşiğin altındaysa agresif denoising yerine `qualityWarnings` ve abstention tercih edilir.

---

## 3. Feature extraction

`featureSchemaVersion`, model metadata'sının zorunlu parçasıdır. Model, eğitimde kullanılandan farklı sample rate, window/hop veya normalizasyonla çalıştırılamaz.

| Feature | Önerilen parametrizasyon | Kullanım |
|---|---|---|
| **Log-Mel spectrogram** | 64–128 Mel bandı, 25 ms pencere, 10 ms hop, log enerji | Ana MobileNetV3-small/CRNN model girdisi |
| **MFCC** | Log-Mel'den türetilmiş 13–40 katsayı | Ablation ve küçük klasik model denemeleri; ana CNN girdisi olması zorunlu değil |
| **Pitch / F0** | Median, aralık, voicing ratio; yalnız güvenilir voiced frame'lerde | Kalite/abstention ve iç kalite analizi |
| **Enerji** | RMS, dinamik aralık, temporal envelope | VAD, clipping ve segment seçimi |
| **Spectral features** | Centroid, rolloff, flatness, flux, harmonic ratio, ZCR | Gürültü/kalite değerlendirmesi ve hata analizi |

MFCC, Mel spectrogram'ın yerine varsayılan olarak kullanılmaz. Convolutional model için log-Mel daha fazla spektral yapıyı korur. Pitch ve spectral özetler kullanıcıya tek başına “neden” olarak sunulmaz; yalnız kalite, abstention ve araştırma değerlendirmesi için yardımcı sinyaldir.

```mermaid
flowchart TB
    PCM["PCM window"]
    Preprocess["Normalize and filter"]
    STFT["STFT"]
    Mel["Mel filterbank"]
    LogMel["Log-Mel tensor"]
    MFCC["MFCC optional branch"]
    Pitch["Pitch and voicing"]
    Spectral["Energy and spectral summary"]
    Schema["featureSchemaVersion"]

    PCM --> Preprocess --> STFT --> Mel --> LogMel
    Mel --> MFCC
    Preprocess --> Pitch
    STFT --> Spectral
    LogMel --> Schema
    MFCC --> Schema
    Pitch --> Schema
    Spectral --> Schema
```

---

## 4. Inference, confidence ve abstention

### 4.1 Inference pipeline

İlk üretim adayı, log-Mel girdi alan ve int8 quantized TFLite olarak paketlenen **MobileNetV3-small** veya gecikme bütçesi uygunsa küçük bir **CRNN**'dir. Model paketinde labels, input spec, `featureSchemaVersion`, calibration parametreleri, karar eşikleri, `modelVersion` ve model card referansı bulunur.

```mermaid
sequenceDiagram
    participant App as Flutter app
    participant Gate as Quality gate
    participant Extractor as Feature extractor
    participant Runtime as TFLite runtime
    participant Calibrator
    participant Safety as Abstention policy

    App->>Gate: PCM measurements
    Gate-->>App: accepted or quality warning
    App->>Extractor: accepted PCM buffer
    Extractor->>Runtime: versioned Log-Mel tensor
    Runtime-->>Calibrator: class logits
    Calibrator->>Safety: calibrated probability plus quality score
    Safety-->>App: result or uncertain
    App->>App: discard raw audio
```

### 4.2 Confidence score

Softmax maksimum olasılığı doğrudan “güven” olarak gösterilmez. Eğitimden bağımsız, baby-disjoint validation set üzerinde temperature scaling ile kalibre edilir. Son kullanıcıya gösterilecek confidence; kalibre edilmiş sınıf olasılığı, entropy/margin ve kalite sinyallerinin birleştirilmiş kararından çıkar.

| Durum | Sonuç |
|---|---|
| Quality gate reddi veya SNR çok düşük | `CryNeed.uncertain`, düşük güven, yeniden kayıt önerisi |
| Kalibre olasılık abstention eşiğinin altında | `CryNeed.uncertain`, düşük güven |
| Sınıflar arası margin küçük veya entropy yüksek | `CryNeed.uncertain`, düşük güven |
| Kalite kabul, kalibre sonuç ve margin yeterli | Olasılıksal label + düşük/orta/yüksek confidence |

Eşikler eğitim setinden değil, baby-disjoint validation/test sonuçlarından seçilir. Kalibrasyon hatası, abstention oranı ve sınıf başına precision/recall/F1; yaş, cihaz ve gürültü alt gruplarında raporlanır.

### 4.3 Explainability

| Hedef kitle | Gösterilecek | Gösterilmeyecek |
|---|---|---|
| Ebeveyn | Güven bandı, ses kalitesi uyarısı, model sürümü, güvenli rutin bakım önerisi | “Kesin neden”, hastalık/pain çıkarımı, ham ses, Mel/MFCC grafiği |
| Destek/operasyon | Model sürümü, hata kodu, quality/abstention nedeni, correlation ID | Ham ses ve PII |
| Araştırma (onaylı) | Model card, subgroup metrikleri, aggregate hata analizi, Mel üzerinde Grad-CAM | Kullanıcıya ait bireysel açıklama veya kimlikli ses |

Explainability, modelin nedensel doğruluk garantisi değildir. `evidenceSummary`, “ses kalitesi yetersiz” veya “sınıflar arası ayrım belirsiz” gibi güvenli ve non-diagnostic bir açıklama kodudur.

---

## 5. Model selection ve ensemble

| Aday | Avantaj | Risk / koşul | Karar |
|---|---|---|---|
| MobileNetV3-small + Log-Mel | Küçük, hızlı, TFLite int8 için uygun | Yeterli temsil gücüne sahip veri gerekir | İlk aday |
| Small CRNN + Log-Mel | Temporal dinamikleri modelleyebilir | Daha yüksek latency/batarya | MobileNet hedeflerini kaçırırsa benchmark edilir |
| Cry/non-cry quality model + sınıflandırıcı | VAD'den daha güçlü giriş kontrolü | Ek model bakım maliyeti | VAD/quality gate yetersiz kanıtlanırsa |
| Late-fusion ensemble | Farklı hata modlarını azaltabilir | Model boyutu, gecikme, kalibrasyon ve monitoring maliyeti | MVP'de kapalı |

Model seçimi yalnız doğruluğa göre yapılmaz: p95 on-device latency, RAM, paket boyutu, batarya etkisi, calibration error, abstention oranı, cihaz/yaş/gürültü alt grup metrikleri ve bağımsız test sonuçları birlikte değerlendirilir. [ML POC kapısı](../ml/README.md) geçmeden hiçbir model `assets/models/` altında ürün modeli olarak yer alamaz.

Ensemble ancak iki modelin hata korelasyonu düşükse, baby-disjoint testte anlamlı güvenlik/kalibrasyon iyileşmesi sağlıyorsa ve mobil kaynak bütçesini karşılıyorsa değerlendirilir. Kullanılırsa class probability'leri kalibre edilmiş late fusion ile birleştirilir; tek bir model düşerse sistem tahmin yerine abstain eder.

---

## 6. On-device ve cloud AI sınırı

```mermaid
flowchart LR
    subgraph Device["On-device default"]
        Audio["Raw audio in memory"]
        LocalAI["VAD, features, TFLite and abstention"]
        LocalResult["Encrypted local result"]
        Audio --> LocalAI --> LocalResult
    end

    Consent["Separate research or cloud consent"]
    Request["Cloud analysis request"]
    SignedUrl["Scoped pre-signed upload URL"]
    CloudWorker["Cloud AI worker"]
    CloudResult["Result summary and model version"]
    Registry["Approved model registry"]

    LocalResult -->|"optional metadata only"| Request
    Consent --> Request
    Request --> SignedUrl --> CloudWorker --> CloudResult
    Registry --> CloudWorker
    CloudResult --> LocalResult
```

| Konu | On-device varsayılan | Cloud opt-in |
|---|---|---|
| Ham ses | Bellekte işlenir ve silinir | Ayrı açık rıza, şifreli object storage, scoped URL ve retention ile |
| Inference | TFLite int8 | Aynı feature contract ile worker inference |
| Sonuç geçmişi | Şifreli yerel depolama | Sonuç/metadata; ham audio varsayılan değildir |
| Model güncellemesi | Uygulama sürümü veya imzalı model paketi | Registry, staged deployment ve rollback |
| Telemetry | Audio/PII olmadan aggregate sinyaller | Operasyonel metrikler; audio ve kimliksizleştirme politikası ihlal edilmez |

Cloud fallback hiçbir zaman zorunlu değildir. Rıza yoksa, bağlantı yoksa veya consent kapsamı uygun değilse on-device sonuç kullanılır. Cloud'a gönderilecek ham ses için araştırma rızası; normal mikrofon izninden, analytics izninden ve temel kullanım rızasından bağımsızdır.

---

## 7. AI Platform iletişimi ve event akışı

```mermaid
flowchart TB
    Mobile["Mobile AI adapter"]
    Monitoring["Baby Monitoring"]
    Consent["Identity and Family consent"]
    AIAnalysis["AI Analysis context"]
    Registry["MLOps model registry"]
    Data["Data Platform"]
    Alerting["Alerting"]
    Notification["Notification"]
    Broker["Event broker and outbox"]

    Mobile -->|"AnalysisCompleted v1 - no raw audio"| Monitoring
    Monitoring -->|"ObservationCaptured v1"| Broker
    Broker --> AIAnalysis
    Consent -->|"ConsentChanged v1"| AIAnalysis
    Registry -->|"approved model metadata"| AIAnalysis
    AIAnalysis -->|"AnalysisCompleted v1"| Broker
    AIAnalysis -->|"RiskDetected v1 - policy gated"| Broker
    Broker --> Alerting --> Notification
    AIAnalysis -->|"aggregate telemetry only"| Data
    Data -->|"drift signals"| Registry
```

`AI Analysis` context'i, ham ses yerine referans, checksum, `modelVersion`, `featureSchemaVersion`, confidence, abstention/quality kodları ve evidence summary ile çalışır. Her event versioned envelope içinde `eventId`, `aggregateId`, `correlationId`, `causationId`, `occurredAt` ve `schemaVersion` taşır. Consumer'lar inbox/deduplication ile idempotenttir; event tekrar teslim edilirse ikinci alert veya ikinci kayıt üretmez.

### Event sözleşmeleri

| Event | Üreten | Tüketen | Sınır |
|---|---|---|---|
| `ObservationCaptured.v1` | Baby Monitoring | AI Analysis | Ham ses yok; observation/media reference ve consent scope |
| `AnalysisCompleted.v1` | AI Analysis | Monitoring, Reporting | Label, calibrated confidence, quality/abstention, model sürümü |
| `RiskDetected.v1` | AI Analysis | Alerting | Yalnız policy threshold ve onaylı model koşulu sağlanırsa |
| `ConsentChanged.v1` | Identity & Family | AI Analysis, Data Platform | Cloud/research akışını durdurur veya başlatır |
| `ModelApproved.v1` | MLOps | AI Analysis | Model metadata, feature schema, rollout cohort |

---

## 8. AI API ve TypeScript adaptörleri

Mobil uygulama normal on-device yol için API'ye ses byte'ı göndermez. Backend API, yalnız sonuç kaydı, model metadata sorgusu ve açık-rızalı cloud job orkestrasyonu sağlar.

```typescript
export type AnalysisOutcome =
  | {
      status: "completed";
      label: "hunger" | "discomfort" | "fussiness";
      confidence: "low" | "medium" | "high";
      calibratedProbability: number;
      modelVersion: string;
      featureSchemaVersion: string;
      evidenceSummary: string[];
    }
  | {
      status: "abstained";
      reason: "quality_rejected" | "low_confidence" | "resource_limited";
      qualityWarnings: string[];
      modelVersion: string;
    };

export interface InferencePort {
  analyse(input: {
    pcm16kMono: Int16Array;
    correlationId: string;
  }): Promise<AnalysisOutcome>;
}
```

| Yüzey | Sözleşme | Kural |
|---|---|---|
| On-device port | `InferencePort.analyse()` | Raw buffer yalnız Flutter platform adapter'ı ile TFLite runtime arasında kalır |
| Sonuç kaydı | `POST /v1/observations/{id}/analysis-results` | `Idempotency-Key`; raw audio/feature tensor kabul edilmez |
| Model metadata | `GET /v1/models/active` | Model sürümü, feature schema, rollout ve minimum app version döner |
| Cloud job | `POST /v1/analysis-jobs` | Sadece consent scope doğrulanınca, media byte yerine scoped upload URL döner |
| Job sonucu | `GET /v1/analysis-jobs/{id}` veya WebSocket event | Result, abstention ve model version döner; ham audio döndürmez |

Cloud worker, `InferencePort`un ayrı infrastructure adaptörüdür. API controller ve NestJS application layer yalnız portlara bağımlıdır; TFLite/Python runtime, object storage ve model registry somutları infrastructure'da kalır.

---

## 9. Model yaşam döngüsü ve yayın kapısı

```mermaid
flowchart LR
    ConsentData["Licensed and consented dataset"]
    Manifest["Manifest validation"]
    Train["Reproducible training"]
    Evaluate["Baby-disjoint evaluation"]
    Review["Model card and clinical copy review"]
    Quantize["TFLite int8 export"]
    Stage["Staged rollout"]
    Monitor["Calibration, drift and latency monitoring"]
    Rollback["Rollback to approved version"]

    ConsentData --> Manifest --> Train --> Evaluate --> Review --> Quantize --> Stage --> Monitor
    Monitor -->|"safety or quality regression"| Rollback
```

Model terfisi için lisans/provenance, rıza kaydı, baby-disjoint split, bağımsız metrikler, calibration/abstention raporu, subgroup değerlendirmesi, model card ve Türkçe kullanıcı metni için klinik güvenlik incelemesi gerekir. Drift veya güvenlik regresyonunda otomatik retraining/terfi yapılmaz; son onaylı sürüme geri dönülür.

## İlgili dokümanlar

- [SOFTWARE_ARCHITECTURE.md](./SOFTWARE_ARCHITECTURE.md) — Platform, event, outbox ve MLOps bağlamı
- [MLOPS_ARCHITECTURE.md](./MLOPS_ARCHITECTURE.md) — Dataset, training, model terfisi, rollout ve izleme yaşam döngüsü
- [PRIVACY_AND_KVKK.md](./PRIVACY_AND_KVKK.md) — On-device varsayılan ve açık rıza kuralları
- [SAFETY_AND_CLAIMS.md](./SAFETY_AND_CLAIMS.md) — Klinik olmayan ürün sınırı
- [BETA_RELEASE_GATE.md](./BETA_RELEASE_GATE.md) — Public beta kalite kapısı
- [../ml/README.md](../ml/README.md) — Dataset ve model POC gereksinimleri
