# BabySense AI — Referans Yazılım Mimarisi

> **v1.0** — Bebek gözlemi, olay algılama ve ebeveyn bildirimleri için; klinik tanı koymayan, güvenli ve ölçeklenebilir mobil-first platform.

> **Ürün sınırı:** AI çıktısı “risk sinyali”dir; tıbbi teşhis veya acil servis yerine geçmez. Kritik uyarılar açıklanabilirlik, insan doğrulaması ve bölgesel mevzuat değerlendirmesiyle sunulmalıdır.

> **Durum ayrımı:** Bu doküman hedef üretim mimarisidir. Mevcut repo Flutter MVP, demo analiz adaptörü ve ML veri-kalitesi araçlarını içerir; NestJS backend, kalıcı veri katmanı, gerçek inference, OAuth ve dağıtım altyapısı henüz uygulanmış değildir.

| İstemciler | API sınırı | Çekirdek | AI / MLOps / Data |
|---|---|---|---|
| iOS / Android · MVVM | BFF + REST · WebSocket | DDD bounded contexts · Clean Architecture | Feature extraction · inference · model yaşam döngüsü · gizlilik-korumalı analitik |

---

## 1. Sistem bağlamı ve ana akış

Mobil uygulama yalnızca API Gateway/BFF ile konuşur. Video/ses yükleri doğrudan imzalı URL ile obje depolamaya gider; analiz işleri event bus üzerinden ayrıştırılır.

```mermaid
flowchart LR
    Parent["Ebeveyn<br/>iOS / Android"]
    BFF["Mobile BFF<br/>Auth · API composition"]
    Monitoring["Baby Monitoring<br/>gözlem · olay · uyarı"]
    AI["AI Orchestration<br/>iş kuyruğu · model seçimi"]
    AIPlatform["AI Platform<br/>feature extraction · inference · explainability"]
    Notification["Notification<br/>push · kritik eskalasyon"]
    PG["PostgreSQL<br/>işlemsel veri"]
    Storage["Object Storage<br/>şifreli medya"]
    Push["Push Provider<br/>FCM · APNs"]

    Parent -->|"HTTPS / OAuth 2.1"| BFF
    BFF -->|"domain events"| Monitoring
    BFF --> Monitoring
    BFF --> AI
    BFF --> Notification
    Monitoring --> PG
    AI --> AIPlatform
    AIPlatform --> Storage
    Notification --> Push
```

---

## 2. Backend — Clean Architecture + DDD

Her bounded context kendi domain modeline sahiptir. Bağımlılıklar dış katmanlardan içeri doğrudur; Domain hiçbir framework, veritabanı veya HTTP detayı bilmez.

```mermaid
flowchart TB
    subgraph Delivery["Interface / Delivery"]
        D1["REST controllers · WebSocket gateway · background consumers · DTO validation"]
    end

    subgraph Application["Application"]
        A1["Use cases · command/query handlers · transaction boundary · ports · authorization policies"]
    end

    subgraph Domain["Domain"]
        DOM1["Aggregates · entities · value objects · domain services · domain events · repository interfaces"]
    end

    subgraph Infrastructure["Infrastructure"]
        I1["PostgreSQL adapters · Redis · object storage · message broker · AI providers · push adapters"]
    end

    Delivery --> Application
    Application --> Domain
    Infrastructure -.->|"implements ports"| Domain
    Infrastructure -.-> Application
```

### Bounded contexts ve aggregate kökleri

| Context | Aggregate root | İçerik |
|---|---|---|
| **Identity & Family** | `Family` | User, Caregiver, Consent, DeviceAccess |
| **Baby Monitoring** | `MonitoringSession` | Observation, SensorReading, DetectedEvent |
| **Alerting** | `Alert` | Severity, Acknowledgement, EscalationPolicy |
| **AI Analysis** | `AnalysisJob` | ModelVersion, Evidence, Confidence |
| **Device Management** | `BabyDevice` | Pairing, Firmware, Capability |
| **Reporting** | `DailySummary` | Read model; CQRS ile üretilir |

### Fiziksel sınır ve servis çıkarma stratejisi

Başlangıçta tüm context'ler tek NestJS deployable içinde, ancak ayrı modül, uygulama portu, schema/migration sahipliği ve test sınırıyla çalışır. Context'ler birbirlerinin tablolarına, ORM modellerine veya domain nesnelerine doğrudan erişmez. Senkron iletişim yalnızca yayınlanmış application portlarıyla; asenkron iletişim yalnızca sürümlü integration event'leriyle yapılır.

```mermaid
flowchart LR
    subgraph Monolith["NestJS modular monolith"]
        Identity["Identity and Family"]
        Monitoring["Baby Monitoring"]
        Analysis["AI Analysis"]
        Alerting["Alerting"]
        Device["Device Management"]
        Reporting["Reporting"]
        Shared["Shared Kernel<br/>IDs · Result · Clock · event envelope"]
    end
    DB[(PostgreSQL)]
    Broker[(Message Broker)]
    AIWorker["AI Worker"]

    Monitoring -->|"ObservationCaptured v1"| Broker
    Broker --> Analysis
    Analysis -->|"RiskDetected v1"| Broker
    Broker --> Alerting
    Reporting -->|"projection events"| Broker
    Identity --> DB
    Monitoring --> DB
    Analysis --> DB
    Alerting --> DB
    Device --> DB
    Reporting --> DB
    Analysis --> AIWorker
    Shared --- Identity
    Shared --- Monitoring
    Shared --- Analysis
    Shared --- Alerting
    Shared --- Device
    Shared --- Reporting
```

| Context | Veri sahipliği | Yayınlanan integration event | İlk çıkarılma eşiği |
|---|---|---|---|
| Identity & Family | Aile, bakım veren, rıza, cihaz erişimi | `ConsentChanged`, `CaregiverGrantedAccess` | Ayrı kimlik sağlayıcı/tenant izolasyonu gereksinimi |
| Baby Monitoring | Oturum, gözlem, sensör okuması | `ObservationCaptured`, `MonitoringSessionEnded` | Sürekli yüksek hacimli ingest veya edge bağlantıları |
| AI Analysis | Analiz işi, model sürümü, kanıt özeti | `AnalysisCompleted`, `RiskDetected` | GPU/CPU bağımsız ölçekleme veya model güvenlik izolasyonu |
| Alerting | Alert, acknowledgement, escalation | `AlertRaised`, `AlertAcknowledged` | Ayrı operasyon ekibi veya kritik bildirim SLO'su |
| Device Management | Pairing, firmware, capability | `DevicePaired`, `FirmwareUpdateRequested` | IoT protokolü/firmware yaşam döngüsü |
| Reporting | Projeksiyonlar ve günlük özetler | — | Analitik sorgu hacmi veya bağımsız veri saklama gereksinimi |

**Modüler monolith kararı:** Microservice'e şimdi geçmek; dağıtık transaction, ağ hatası, observability ve deployment maliyetini erken getirir. AI Analysis, bağımsız kaynak ihtiyacı nedeniyle ilk olası çıkarılacak context'tir. Bir modül ancak kendi veri deposu, API/event sözleşmesi, ekip sahipliği veya bağımsız ölçekleme ihtiyacı olduğunda servis olur.

---

## 3. Mobil uygulama — MVVM, Repository ve DI

ViewModel platform UI durumunu yönetir; use case'ler iş kuralı orkestrasyonunu, repository ise veri kaynağı seçimini kapsüller. Offline-first için local cache “tekil okunabilir kaynak” olabilir; yazma işlemleri idempotent outbox ile senkronize edilir.

```mermaid
flowchart LR
    View["View<br/>Compose / SwiftUI"]
    VM["ViewModel<br/>state · intents"]
    UC["Use Case<br/>ObserveBaby"]
    Repo["Repository<br/>domain interface"]
    Remote["Remote DS<br/>REST · WS"]
    Local["Local DS<br/>encrypted cache"]

    View --> VM
    VM --> UC
    UC --> Repo
    Repo --> Remote
    Repo --> Local
```

> DI container tüm bağımlılıkları composition root'ta bağlar.

---

## 4. Mobil ↔ Backend iletişim sözleşmesi

### Komut ve sorgular

| Konu | Karar |
|---|---|
| **REST/JSON** | Sürümlü `/v1` endpoint'leri; OpenAPI ile contract-first üretim |
| **Kimlik** | OAuth 2.1 + PKCE, kısa ömürlü access token, güvenli refresh token rotasyonu |
| **Dayanıklılık** | POST/PATCH için `Idempotency-Key`, pagination cursor, ETag / optimistic concurrency |
| **Medya** | BFF'den scoped pre-signed upload URL; istemci medya byte'ını API sunucusundan geçirmez |

### Canlı olaylar

| Konu | Karar |
|---|---|
| **WebSocket** | Aktif izleme oturumu, analiz ilerlemesi ve alert acknowledgement senkronizasyonu |
| **Push** | Uygulama arka plandaysa FCM/APNs; push sadece olay kimliği taşır, ayrıntı API'den çekilir |
| **Event envelope** | `eventId`, `type`, `occurredAt`, `aggregateId`, `schemaVersion`, `correlationId` |
| **Geri kazanım** | Bağlantı sonrası `lastEventId` ile replay; server sequence numarası ile sıralama |

### “Olay algılandı” sıralama diyagramı

```mermaid
sequenceDiagram
    participant Mobile
    participant BFF
    participant Monitoring
    participant EventBus as Event Bus
    participant AIWorker as AI Worker
    participant Alerting
    participant Push

    Mobile->>BFF: start session
    BFF->>Monitoring: create observation
    Monitoring->>EventBus: ObservationCaptured
    EventBus->>AIWorker: analysis job
    AIWorker->>Alerting: RiskDetected
    Alerting->>Push: alert push
    Push-->>Mobile: push → app opens → GET /alerts/{id}
    Note over Mobile,BFF: WebSocket confirms state
```

---

## 5. Tutarlılık, CQRS ve Event-Driven Architecture

### CQRS gerekli mi?

**Evet, ancak seçici olarak.** Command ve query handler'ları her context'te ayrılır; bu, yetkilendirme, transaction ve iş kuralını okuma ihtiyaçlarından ayırır. Ayrı command/query veritabanı yalnız Reporting için ve Alert/Monitoring dashboard'larında sorgu yükü veya şekli bunu gerektirdiğinde eklenir. Aggregate okumalarını her ekran için event stream'den üretmek veya her modüle iki veri deposu kurmak erken optimizasyondur.

| Alan | Yazma modeli | Okuma modeli |
|---|---|---|
| Monitoring | `MonitoringSession` aggregate | Aktif oturum özeti |
| Alerting | `Alert` aggregate | Ebeveyn alert inbox / operatör görünümü |
| Reporting | Kaynak aggregate'lere yazmaz | Event'lerden üretilen `DailySummary` projection |

### Domain event ve integration event

Domain event aggregate içinde gerçekleşen gerçeği (`ObservationCaptured`) ifade eder ve aynı transaction içinde işlenir. Context sınırını aşması gerektiğinde, versiyonlanmış integration event'e dönüştürülür ve outbox'a yazılır. Event envelope en az `eventId`, `eventType`, `schemaVersion`, `aggregateId`, `occurredAt`, `correlationId`, `causationId` ve veri sınıflandırması içerir. Ham ses, erişim token'ı veya gereksiz PII event payload'ına konmaz.

### Command, transaction ve outbox akışı

```mermaid
sequenceDiagram
    participant Client
    participant API as NestJS API
    participant Guard as IdempotencyGuard
    participant UseCase
    participant Aggregate
    participant DB as PostgreSQL
    participant Publisher as OutboxPublisher
    participant Broker
    participant Consumer

    Client->>API: POST command + IdempotencyKey
    API->>Guard: claim request fingerprint
    Guard->>DB: load or reserve idempotency record
    API->>UseCase: validated command
    UseCase->>Aggregate: execute business rule
    Aggregate-->>UseCase: domain events
    UseCase->>DB: commit aggregate, outbox and response atomically
    DB-->>API: committed result
    API-->>Client: response cached by idempotency key
    Publisher->>DB: claim unpublished outbox batch
    Publisher->>Broker: publish integration event
    Broker->>Consumer: deliver at least once
    Consumer->>DB: inbox dedupe plus local update
```

### Transaction, retry ve idempotency kuralları

| Konu | Karar | Neden |
|---|---|---|
| **Transaction sınırı** | Bir command, tek aggregate ve onun outbox kaydı için kısa PostgreSQL transaction açar | Aggregate invariant'larını korur, uzun kilitleri önler |
| **Eşzamanlılık** | Aggregate version ile optimistic locking; conflict cevabı retry edilebilir | Son yazanın sessizce kazanmasını engeller |
| **Transactional outbox** | İş verisi, outbox satırı ve audit özeti aynı commit'te yazılır | DB commit olup event yayınlanmaması sorununu önler |
| **Publisher** | Lease/claim, artan bekleme, jitter ve izlenebilir hata sayacı kullanır | Broker geçici hatalarında güvenilir yayın |
| **Consumer** | `eventId` inbox/deduplication, idempotent projection ve aggregate sıralaması | At-least-once teslimatta çift yan etkiyi önler |
| **Retry** | Sadece timeout, rate limit ve geçici altyapı hataları; exponential backoff + jitter | Kalıcı doğrulama/izin hataları gereksiz tekrar edilmez |
| **DLQ** | Maksimum deneme sonrası DLQ; yeniden oynatma yalnız düzeltme ve audit sonrası | Poison message kaybını ve sessiz tekrarları önler |
| **HTTP idempotency** | `Idempotency-Key` kullanıcı/aile kapsamı ve request fingerprint ile 24 saat tutulur | Mobil ağ tekrarlarında aynı command iki kez uygulanmaz |

Medya yüklemesi transaction içinde taşınmaz: API scoped pre-signed URL üretir, istemci yükler, ardından `RegisterMedia` command'i object key/checksum ile çağrılır. Süresi geçen veya bağlanmamış yüklemeler retention worker tarafından temizlenir.

### Saga gerekli mi?

Mevcut `ObservationCaptured → AnalysisJob → RiskDetected → AlertRaised` zincirinde **Saga gerekli değildir**: her adım kendi local transaction'ında idempotent event handler ile ilerler; başarısız analiz yeniden denenebilir ve alert oluşmaması telafi edilmesi gereken bir para transferi değildir. Ödeme, çok-adımlı cihaz provisioning veya birden çok context'te geri alınabilir taahhüt oluşursa process manager tabanlı orchestration Saga eklenir. Saga state'i, timeout ve compensating command'ler kendi context'inde kalıcı tutulur; distributed two-phase commit kullanılmaz.

---

## 6. AI Platform, MLOps ve Data Platform

Bu üç alan, modelin güvenli biçimde geliştirildiği ve işletildiği sınırı oluşturur. Mevcut MVP’de yalnızca sürümlenmiş bir yerel/uzak inference adaptörü yeterlidir. Feature store, ayrı training platformu ve kapsamlı analitik; yalnızca onaylı veri, birden çok model veya çevrimiçi özellik tutarlılığı ihtiyacı oluştuğunda devreye alınmalıdır.

```mermaid
flowchart LR
    subgraph Product["Ürün çalışma zamanı"]
        Obs["ObservationCaptured"]
        AIPlatform["AI Platform"]
        Alert["RiskDetected + evidence"]
    end

    subgraph AI["AI Platform"]
        Extract["Feature Extraction<br/>ses kalite kontrolü · sürümlü feature schema"]
        Infer["Inference<br/>on-device veya worker"]
        Explain["Explainability<br/>confidence · evidence · model version"]
        Extract --> Infer --> Explain
    end

    subgraph MLOps["MLOps — onaylı sürüm yaşam döngüsü"]
        Train["Training + evaluation"]
        Registry["Model Registry<br/>model · veri · metrik lineage"]
        Deploy["Staged deployment<br/>canary / rollback"]
        Monitor["Model monitoring<br/>drift · kalite · gecikme"]
        Train --> Registry --> Deploy --> Monitor
        Monitor -.->|"retraining adayı"| Train
    end

    subgraph Data["Data Platform — açık rıza ve amaç sınırlaması"]
        Dataset["Dataset<br/>consented · de-identified · versioned"]
        Features["Feature Store<br/>yalnız online/offline feature parity gerekirse"]
        Telemetry["Telemetry<br/>privacy-preserving operational signals"]
        Analytics["Analytics<br/>aggregate product metrics"]
        Dataset --> Train
        Dataset --> Features
        Features -.-> Extract
        Telemetry --> Monitor
        Telemetry --> Analytics
    end

    Obs --> Extract
    Explain --> Alert
    Registry -->|"onaylı model sürümü"| Infer
```

### Platform sorumlulukları

| Alan | Sorumluluk | BabySense için sınır |
|---|---|---|
| **AI Platform** | Ses kalite kapısı, feature extraction, inference, confidence/evidence üretimi | Sonuçla birlikte `modelVersion`, feature schema ve açıklama özeti saklanır; sonuç klinik tanı değildir |
| **MLOps** | Eğitim, değerlendirme, model registry, kademeli dağıtım, drift/performans izleme | Model terfisi otomatik yapılmaz; veri, metrik ve güvenlik değerlendirmesiyle insan onayı gerekir |
| **Data Platform** | Dataset sürümleme, gerekirse feature store, telemetry ve toplulaştırılmış analitik | Ham ses/PII analitik hattına varsayılan olarak girmez; araştırma kullanımı ayrı ve geri alınabilir açık rıza ister |

**Feature store kararı:** Bu bileşen erken aşamada zorunlu değildir. On-device çıkarılan sabit audio feature'ları için sürümlü dosya şeması yeterlidir. Eğitim ve gerçek zamanlı inference aynı feature transformasyonunu farklı altyapılarda çalıştırmaya başladığında feature store, training-serving skew riskini azaltır.

**Explainability kararı:** Uygulama yalnızca “neden ağlıyor” gibi kesin iddialar göstermemelidir. Arayüze güven aralığı, yeterli ses kalitesi/kalitesizlik uyarısı, model sürümü ve güvenli yönlendirme sunulur; hassas feature değerleri veya ham ses açıklama amacıyla paylaşılmaz.

---

## 7. Dağıtım, güvenlik ve operasyon

### Dağıtım topolojisi

API/BFF ve context servisleri stateless container olarak autoscale edilir. PostgreSQL yüksek erişilebilirlik modunda; Redis yalnız cache/rate limiting; broker dayanıklı event akışı için kullanılır.

Transactional outbox, veritabanı yazısı ile domain event yayınını atomik olarak bağlar. AI worker kuyruktan ölçeklenir; model inference sürümü sonuçla birlikte saklanır.

```mermaid
flowchart TB
    subgraph Clients
        App["Mobile App"]
    end

    subgraph Edge["Edge / Gateway"]
        GW["API Gateway / BFF"]
    end

    subgraph Services["Stateless NestJS modules"]
        Mon["Baby Monitoring"]
        AIOrch["AI Orchestration"]
        Notif["Notification"]
    end

    subgraph Data["Data Layer"]
        PG[(PostgreSQL HA)]
        Redis[(Redis cache)]
        S3[(Object Storage)]
        Broker[(Message Broker)]
    end

    subgraph Workers["Async Workers"]
        AIW["AI Platform Worker Pool<br/>feature extraction · inference"]
    end

    App --> GW
    GW --> Mon
    GW --> AIOrch
    GW --> Notif
    Mon --> PG
    Mon --> Broker
    AIOrch --> Broker
    AIOrch --> S3
    Broker --> AIW
    AIW --> PG
    AIW --> S3
    Notif --> Redis
```

### Güvenlik temelleri

- RBAC + aile/çocuk bazlı ABAC, TLS, at-rest KMS şifreleme, imzalı medya erişimi, audit trail ve veri saklama politikası zorunludur.
- PII ve medya için en az ayrı erişim katmanı; loglarda token/medya/sağlık verisi maskeleme; cihaz pairing sırasında kısa ömürlü tek kullanımlık kod önerilir.
- Açık rıza, amaç sınırlaması, saklama süresi ve silme/anonimleştirme isteği `Identity & Family` context'inde denetlenir. Rıza geri çekildiğinde yeni araştırma kullanımı durur; yasal saklama kuralına göre silme iş akışı audit trail ile yürütülür.

### Cache stratejisi

Redis otoriter veri kaynağı değildir; PostgreSQL ve object storage sistem kaynağıdır. Kimlik/izin kararları kısa TTL ile cache edilse bile rıza veya erişim değişikliğinde event tabanlı invalidation uygulanır. Aile ve çocuk kapsamı cache anahtarında zorunludur; cross-tenant cache paylaşımı yasaktır.

| Veri | Strateji | TTL / invalidation |
|---|---|---|
| Aile, cihaz ve alert sorguları | Cache-aside | Kısa TTL; ilgili context event'iyle invalidate |
| Dashboard / günlük özet | Önceden üretilmiş read model + cache-aside | Projection güncellenince invalidate |
| Rate limiting, idempotency, WebSocket presence | Redis ephemeral state | İş kuralına göre kısa TTL |
| Aggregate, rıza, audit trail | Cache'lenebilir kopya olsa da DB kaynağı | Yalnız güçlü invalidation garantisi varsa |

### Sürümleme ve geriye uyumluluk

| Yüzey | Kural |
|---|---|
| REST API | `/v1` contract-first OpenAPI; breaking değişiklik yeni major sürüm veya yeni endpoint ile |
| Integration event | Event adı ve `schemaVersion`; yalnız additive alanlar minor sürümde eklenir |
| Mobile istemci | Minimum desteklenen uygulama sürümü sunucuda policy olarak tutulur; zorunlu güncelleme güvenlik olayıyla sınırlandırılır |
| Model ve feature | `modelVersion`, feature schema, dataset/evaluation lineage; staged rollout ve hızlı rollback |
| Veritabanı | Expand–migrate–contract migration; eski ve yeni uygulama sürümleri birlikte çalışırken destructive migration yok |

### Gözlemlenebilirlik ve incident yönetimi

Her HTTP command, event ve AI job `correlationId` ile izlenir. Yapılandırılmış loglar, trace'ler ve metrikler PII/ham ses/token içermeyecek şekilde redact edilir. Audit log, uygulama logundan ayrı, değiştirilemezlik ve erişim denetimi gereksinimleriyle saklanır.

| Sinyal | Örnek ölçüm / alarm |
|---|---|
| API | Hata oranı, p95 gecikme, idempotency conflict oranı |
| Event pipeline | Outbox gecikmesi, retry sayısı, DLQ derinliği, consumer lag |
| AI | Model bazında abstention oranı, ses kalite red oranı, drift, inference gecikmesi |
| Güvenlik | Yetkisiz erişim denemesi, anormal aile kapsamı erişimi, secret kullanım hatası |
| Ürün güvenliği | Kritik alert teslimat gecikmesi, acknowledgement oranı, yanlış yönlendirme bildirimi |

SLO ihlali, DLQ mesajı veya güvenlik olayı için runbook; sahip ekip, etki değerlendirmesi, geri alma ve ilgili klinik/güvenlik eskalasyonunu tanımlar. Model kalite düşüşünde model otomatik terfi etmez; gerekirse son onaylı sürüme rollback yapılır.

---

## 8. SOLID kararları, DI ve Repository Pattern

| Prensip | Uygulama |
|---|---|
| **SRP** | AlertPolicy, RiskScorer ve NotificationDispatcher ayrı sorumluluklardır |
| **OCP** | Yeni model sağlayıcısı `InferencePort` adaptörüyle eklenir |
| **LSP** | Repository kontratı, tutarlılık ve hata semantiğini tüm adaptörlerde korur |
| **ISP** | `AlertReadRepository` ve `AlertWriteRepository` ayrılır; istemci gereksiz yetki almaz |
| **DIP** | Use case'ler `Clock`, `EventPublisher`, `Repository` ve `InferencePort` soyutlamalarına bağlıdır |

### Dependency Injection

NestJS provider'ları yalnız composition root/module wiring seviyesinde bağlanır. Application katmanı `MonitoringSessionRepository`, `UnitOfWork`, `EventPublisher`, `Clock`, `InferencePort` gibi portlara bağımlıdır; Prisma/TypeORM, Redis, broker veya FCM somutları infrastructure katmanında kalır. Request scope yalnız kullanıcı bağlamı gibi gerçekten gerekli bağımlılıklar içindir; domain entity'lerine container enjekte edilmez.

### Repository Pattern

Repository, aggregate'i yükleme ve saklama sınırıdır; genel CRUD/ORM wrapper değildir. Bir repository yalnız kendi context'inin aggregate'lerini döndürür, ORM entity'lerini dışarı sızdırmaz ve transaction `UnitOfWork` ile application katmanında yönetilir. Reporting projection'ları için ayrı query repository/read model kullanılabilir.

---

## 9. TypeScript / NestJS paket ve klasör yapısı

```text
backend/
  apps/
    api/                         # REST, WebSocket, auth middleware
    worker/                      # outbox publisher, consumers, AI jobs
  libs/
    shared-kernel/               # IDs, Result, Clock, event envelope
    contracts/                   # versioned OpenAPI, AsyncAPI, integration events
    modules/
      identity-family/
        domain/ application/ infrastructure/ delivery/
        migrations/ outbox/
      baby-monitoring/
        domain/ application/ infrastructure/ delivery/
        migrations/ outbox/
      ai-analysis/
        domain/ application/ infrastructure/ delivery/
        migrations/ outbox/
      alerting/
        domain/ application/ infrastructure/ delivery/
        migrations/ outbox/
      device-management/
        domain/ application/ infrastructure/ delivery/
        migrations/ outbox/
      reporting/
        application/ read-model/ infrastructure/ delivery/
        migrations/
  infrastructure/
    database/ broker/ cache/ object-storage/ observability/ secrets/
  deploy/                        # IaC, environment manifests, runbooks
  test/
    unit/ integration/ contract/ architecture/
```

Her context yalnız `application` API'sini ve `contracts` altındaki integration event sözleşmelerini dışarı açar. `domain` framework bağımsızdır; `delivery` controller/consumer/DTO doğrulamasını, `infrastructure` adapter ve ORM mapping'ini içerir. `shared-kernel` yalnız gerçekten paylaşılan stabil kavramlarla sınırlı tutulur; business entity veya context içi kural burada paylaşılmaz.

```mermaid
flowchart TB
    Delivery["delivery<br/>controller · consumer · DTO"]
    Application["application<br/>command · query · use case · ports"]
    Domain["domain<br/>aggregate · value object · domain event"]
    Infrastructure["infrastructure<br/>ORM · broker · cache · external adapters"]
    Contracts["contracts<br/>versioned API and event schemas"]

    Delivery --> Application
    Application --> Domain
    Infrastructure --> Application
    Infrastructure --> Domain
    Delivery --> Contracts
    Infrastructure --> Contracts
```

**Mikroservise geçiş:** Bir context çıkarıldığında önce integration event ve API sözleşmeleri değişmeden kalır; ardından sahip olduğu schema/veri taşınır, doğrudan DB erişimleri kaldırılır ve bağımsız deployment/observability eklenir. Bu sırayla geçiş, modüler monolith içindeki iyi sınırların gerçek servis sınırına dönüşmesini sağlar.

---

## İlgili dokümanlar

- [AI_ARCHITECTURE.md](./AI_ARCHITECTURE.md) — On-device audio pipeline, inference ve AI Platform sınırları
- [MLOPS_ARCHITECTURE.md](./MLOPS_ARCHITECTURE.md) — Dataset, training, model registry, rollout ve monitoring mimarisi
- [BETA_RELEASE_GATE.md](./BETA_RELEASE_GATE.md) — Public beta öncesi kontrol listesi
- [PRIVACY_AND_KVKK.md](./PRIVACY_AND_KVKK.md) — KVKK ve veri akışı
- [SAFETY_AND_CLAIMS.md](./SAFETY_AND_CLAIMS.md) — Ürün iddiaları ve güvenlik sınırları
- [../ml/README.md](../ml/README.md) — Model/dataset kalite kapısı
