# BabySense AI — MLOps Platform Architecture

> **Hedef:** Bebek ağlaması analiz modelini, veri rızası ve doğrulanabilirlikten üretimde izleme ve kontrollü geri almaya kadar güvenli biçimde yönetmek.

> **Ürün sınırı:** Bu platform klinik tanı üretmez. Her model, [SAFETY_AND_CLAIMS.md](./SAFETY_AND_CLAIMS.md) sınırlarına uyar; yalnız onaylı, ticari kullanıma uygun ve ayrı araştırma rızası bulunan verilerle geliştirilebilir.

> **Mevcut durum:** Bu repo model POC doğrulama araçları ve hedef mimari dokümanları içerir. Kubernetes kümesi, dataset, ML platform servisleri, gerçek model ve üretim telemetry'si henüz kurulmuş değildir. Bu doküman üretim hedef tasarımdır.

---

## 1. Karar özeti

| Karar | Seçim | Gerekçe |
|---|---|---|
| Ana çalışma zamanı | On-device TFLite int8 | Ham ses varsayılan olarak cihazdan çıkmaz; düşük gecikme ve offline kullanım sağlar |
| Eğitim orkestrasyonu | Kubeflow Pipelines | Sürümü sabit pipeline, artifact lineage ve Kubernetes üzerinde tekrar üretilebilir batch işleri |
| Deney ve model kaydı | MLflow Tracking + Model Registry | Parametre/metrik/artifact takibi, model yaşam döngüsü ve denetlenebilir promotion kaydı |
| Dataset ve artifact sürümleme | DVC + S3-uyumlu immutable object storage | Kod, veri manifest'i ve eğitim girdisini birlikte yeniden üretilebilir kılar |
| Etiketleme | Label Studio | Ayrı annotation workspace, reviewer/adjudication akışı ve export edilebilir label snapshot |
| Veri doğrulama | Pandera başlangıçta; Great Expectations büyüme eşiğinde | Manifest ve feature sözleşmeleri için Python-native, küçük başlangıç; merkezi expectation/reporting gerekirse GE |
| Feature store | MVP'de yok; gerekince Feast | Sabit on-device audio transformu için versioned schema yeterlidir; cloud online/offline parity oluşursa Feast eklenir |
| Hiperparametre arama | Optuna, Kubeflow pipeline step'i | Kaynak verimli arama, study/artifact kaydı ve tek-node veya dağıtık çalışmaya uyum |
| Cloud serving | KServe + Argo Rollouts | Yalnız açık-rızalı cloud worker inference için model-revision canary ve hızlı trafik geri alma |
| Gözlemlenebilirlik | OpenTelemetry + Prometheus + Grafana + Evidently | Platform SLO, sürüm/cohort ölçümü, privacy-safe drift raporu ve alarm entegrasyonu |

MLflow ve Kubeflow birbirinin alternatifi değildir: Kubeflow tekrar üretilebilir işleri orkestre eder; MLflow deney, artifact ve model registry'nin sistem kaynağıdır. DVC, eğitim verisinin immutable snapshot'ını kod commit'iyle bağlar. Hiçbir araç parental consent, veri lisansı veya klinik güvenlik incelemesinin yerine geçmez.

### 1.1 Araç alternatifleri

| Alan | Önerilen | Değerlendirilen alternatif | Karar ölçütü |
|---|---|---|---|
| Experiment + registry | MLflow | Weights & Biases, SageMaker/Vertex/Azure registries | Kendi Kubernetes ve object storage ortamında açık standarda yakın, taşınabilir metadata/artifact yönetimi |
| Pipeline | Kubeflow Pipelines | Argo Workflows, Airflow, managed ML pipelines | Çok adımlı ML lineage/UI gereksinimi için Kubeflow; yalnız basit batch işlerinde Argo daha az operasyon yüküyle yeterli olabilir |
| Dataset versioning | DVC | lakeFS, Delta Lake, managed data catalog | Audio manifest + object blob snapshot için Git-benzeri sürümleme; tablo ağırlıklı lakehouse ihtiyacında lakeFS/Delta yeniden değerlendirilir |
| Labeling | Label Studio | CVAT, managed labeling servisleri | Audio task, reviewer iş akışı ve self-hosted erişim kontrolü |
| Feature store | Feast, koşullu | Sadece Parquet/manifest, managed feature store | On-device sabit transform için Feast erken optimizasyondur; cloud serving ile eğitim arasında online feature parity oluşunca eklenir |
| Serving rollout | KServe + Argo Rollouts | Seldon, BentoML, cloud endpoint canary | Kubernetes-native revision/traffic yönetimi; sadece cloud opt-in yolu için |
| Drift | Evidently + Prometheus | WhyLabs, Arize, cloud model monitoring | Privacy-safe aggregate metriklerde self-hosted başlangıç; governance/operasyon kapasitesi yetersizse yönetilen alternatif değerlendirilir |

**Managed platform eşiği:** Küme güvenliği, GPU node yaşam döngüsü, registry erişim kontrolü, yedekleme veya SRE on-call sorumluluğu sürdürülemiyorsa SageMaker, Vertex AI ya da Azure ML değerlendirilir. Bu geçiş data contract, DVC manifest, MLflow model metadata ve promotion gate'lerini değiştirmemelidir. Sağlayıcı seçimi KVKK transfer değerlendirmesi, veri işleyen sözleşmesi ve veri konumu incelemesinden sonra yapılır.

---

## 2. Platform sınırı ve güvenlik

```mermaid
flowchart LR
    subgraph ResearchBoundary["Research data boundary"]
        Consent["Consent and provenance ledger"]
        Dataset["DVC dataset snapshot"]
        Labeling["Label Studio"]
        Validation["Manifest and data validation"]
        Consent --> Dataset --> Validation
        Labeling --> Dataset
    end

    subgraph MlopsCluster["Kubernetes MLOps namespace"]
        Pipeline["Kubeflow Pipelines"]
        Tracking["MLflow tracking and registry"]
        Store["S3-compatible artifact store"]
        Training["Isolated training jobs"]
        Monitoring["Evidently and Prometheus metrics"]
        Pipeline --> Training --> Tracking
        Tracking --> Store
        Training --> Store
        Monitoring --> Tracking
    end

    subgraph Runtime["Production runtime"]
        Device["On-device signed TFLite bundle"]
        Cloud["Consent-gated cloud worker"]
        Device -->|"aggregate telemetry only"| Monitoring
        Cloud -->|"aggregate telemetry only"| Monitoring
    end

    Validation --> Pipeline
    Dataset --> Store
    Tracking -->|"approved signed bundle"| Device
    Tracking -->|"approved cloud revision"| Cloud
```

| Sınır | Zorunlu kural |
|---|---|
| Research data | Ham audio yalnız ayrı araştırma rızası, amaç sınırlaması, lisans ve retention kaydı mevcutsa alınır. Mikrofon izni veya temel analiz izni araştırma rızası değildir. |
| Training | Her job yalnız immutable dataset manifest ve pinned container image digest kullanır. Shared notebook volume veya kişisel bucket üzerinden production training yasaktır. |
| Registry | Bir model sürümü dataset, label taxonomy, feature schema, source commit, environment, calibration ve evaluation raporuna bağlanmadan promote edilemez. |
| Runtime telemetry | Raw audio, PII, `baby_id`, waveform, Mel/MFCC tensor veya bireysel hassas feature gönderilmez. Yalnız cohort düzeyinde, pseudonymous olmayan aggregate sinyaller kullanılır. |
| Cloud inference | Varsayılan yol değildir. Sadece consent scope doğrulandıktan sonra, [AI_ARCHITECTURE.md](./AI_ARCHITECTURE.md) içindeki scoped upload ve retention kurallarıyla çalışabilir. |

### 2.1 Kubernetes izolasyonu

| Katman | Uygulama |
|---|---|
| Namespace | `mlops-dev`, `mlops-staging`, `mlops-prod`; production registry yazma yetkisi yalnız release service account'tadır |
| Kimlik | Workload identity; uzun ömürlü access key pod environment'ına veya Git repository'sine konmaz |
| RBAC | Annotator, data steward, ML engineer, reviewer, release manager ve SRE ayrı en az yetki rolleri alır |
| Network | Default-deny NetworkPolicy; training pod'ları yalnız dataset/artifact endpoint'leri ile gerekli package mirror'a erişir |
| Secret | KMS ile şifreli secret store; rotasyon, erişim audit'i ve secret taraması zorunludur |
| Storage | Bucket versioning, encryption at rest, retention policy, object lock ve ayrı research/training/production prefix'leri |
| Supply chain | Image digest pinleme, SBOM, vulnerability scan, imzalı container/model bundle doğrulaması |
| Audit | Registry transition, dataset erişimi, consent withdrawal, model promotion ve rollback değiştirilemez audit event üretir |

---

## 3. Dataset, labeling ve feature yaşam döngüsü

### 3.1 Dataset manifest sözleşmesi

Her DVC dataset sürümü, `datasetVersion` ve değişmez bir manifest checksum'ı taşır. Manifest PII veya raw audio içermez; erişim kontrollü object key/reference kullanır. `baby_id` yalnız split-leak denetimi için ayrı, erişimi sınırlı bir pseudonymous lookup'ta tutulur; training artifact'ına yazılmaz.

| Alan | Amaç | Gate |
|---|---|---|
| `sampleId` | Değişmez örnek referansı | Tekil olmalı |
| `mediaRef` | Yetkili object storage referansı | Region, encryption ve retention policy doğrulanır |
| `consentScope` | Araştırma amacı ve geri çekme durumu | Aktif ve amaçla uyumlu olmalı |
| `licenseRef` | Ticari kullanım lisansı/provenance | Geçerli lisans olmadan bloklanır |
| `babyGroupRef` | Baby-disjoint split anahtarı | Train/validation/test arasında kesişim yasak |
| `labelSetVersion` | Etiket taxonomy sürümü | Onaylı label şemasıyla uyumlu olmalı |
| `audioSpec` | Sample rate, kanal, süre, checksum | 16 kHz mono ve 8–12 saniye hedefini doğrular |
| `qualityMetadata` | SNR, clipping, activity ve cihaz/noise grubu | Eksik/uygunsuz örnek karantinaya alınır |
| `retentionUntil` | Silme/yeniden değerlendirme tarihi | Süresi geçmiş örnek eğitim dışında bırakılır |

Rıza geri çekildiğinde data steward ilgili örneği yeni dataset snapshot'larından çıkarır, erişilebilir blob'u silme iş akışına alır ve etkilenen model lineage'ini işaretler. Bu durum eski modelin otomatik silinmesi veya otomatik terfisi anlamına gelmez; hukuk, güvenlik ve ürün sahipleri etki değerlendirmesi yapar.

### 3.2 Validation, labeling ve augmentation

```mermaid
flowchart LR
    Intake["Consented licensed intake"]
    Manifest["Immutable manifest"]
    Schema["Pandera schema validation"]
    AudioCheck["Audio spec and quality validation"]
    Split["Baby-disjoint split check"]
    LabelTask["Double-blind Label Studio task"]
    Review["Adjudication and label QA"]
    Snapshot["DVC labeled dataset version"]
    Augment["Train-only deterministic augmentation"]
    Feature["Versioned feature materialization"]
    Quarantine["Quarantine with reason code"]

    Intake --> Manifest --> Schema --> AudioCheck --> Split --> LabelTask --> Review --> Snapshot --> Augment --> Feature
    Schema -->|"invalid"| Quarantine
    AudioCheck -->|"invalid"| Quarantine
    Split -->|"leakage"| Quarantine
    Review -->|"unresolved"| Quarantine
```

**Data validation:** Pipeline girişinde Pandera manifest şeması, null/range/domain kontrolleri, consent/license durumları, duplicate checksum, split leakage, audio codec/sample rate/channel/duration ve label taxonomy kontrol edilir. Quality gate istatistikleri, sınıf ve subgroup dağılımı ile eksik metadata raporlanır. Başarısız validation training'i durdurur; job düzeltme gerekçesiyle karantinaya alınır, sessizce satır düşürülmez.

**Labeling:** Label Studio task'ları yalnız de-identified sample reference ile açılır. En az iki bağımsız annotator `hunger`, `discomfort`, `fussiness`, `uncertain/not-labelable` taxonomy'sini kullanır. Reviewer uyuşmazlığı adjudicate eder; labeler identity ve karar gerekçesi erişim kontrollü audit kaydıdır. Cohen's kappa veya uygun agreement metriği, sınıf dağılımı ve unresolved oranı release raporunun parçasıdır. Label değişikliği yeni `labelSetVersion` ve yeni DVC snapshot üretir.

**Augmentation:** Sadece training split üzerinde, kaydedilmiş seed ve parametre sınırlarıyla çalışır: düşük seviyeli arka plan gürültüsü, dar SNR aralığı, hafif gain, sınırlı time shift ve eğitimdeki cihaz response simülasyonu. Label anlamını değiştirecek pitch/time stretch, agresif denoise, sentetik cry üretimi veya test/validation augmentation kabul edilmez. Her augmented sample kaynak `sampleId`, transform chain, parameter ve seed ile izlenir; gerçek veri sayısı gibi subgroup raporunda sayılmaz.

### 3.3 Feature schema ve koşullu feature store

Ana model girdisi [AI_ARCHITECTURE.md](./AI_ARCHITECTURE.md) ile uyumlu Log-Mel'dir: 16 kHz mono PCM, 25 ms pencere, 10 ms hop ve 64–128 Mel bandı. Quality/VAD için RMS, clipping, SNR, activity, spectral flatness ve diğer yardımcı özetler ayrı feature family'dir. Her feature artifact aşağıdakileri taşır:

```text
featureSchemaVersion
preprocessingVersion
sampleRateHz
windowMs
hopMs
melBins
normalizationReference
qualityFeatureSetVersion
sourceDatasetVersion
transformImageDigest
```

MVP'de training ve on-device runtime aynı test edilmiş extraction library/spec'i kullanır; immutable Parquet/NPY feature artifact ve manifest yeterlidir. Feast ancak cloud worker'ın online feature'a ihtiyaç duyması veya eğitim/serving transformlarının ayrı altyapılarda materialize edilmesi halinde devreye girer. Bu durumda offline store DVC doğrulanmış feature snapshot'ı, online store ise yalnız consent-gated ve PII'siz kısa ömürlü feature reference olur. Raw audio, Mel tensor veya `baby_id` online feature store'a yazılmaz.

---

## 4. Reproducible training ve experiment tracking

```mermaid
flowchart TB
    Trigger["Approved dataset version trigger"]
    Validate["Data contract and split validation"]
    Extract["Feature extraction and parity tests"]
    Search["Optuna hyperparameter trials"]
    Train["Pinned-image model training"]
    Quantize["TFLite int8 export"]
    Calibrate["Temperature scaling and abstention tuning"]
    Benchmark["Device benchmark"]
    Evaluate["Independent evaluation"]
    Card["Model card generation"]
    Mlflow["MLflow run and candidate model"]
    Reject["Rejected with audit report"]

    Trigger --> Validate --> Extract --> Search --> Train --> Quantize --> Calibrate --> Benchmark --> Evaluate --> Card --> Mlflow
    Validate -->|"fail"| Reject
    Extract -->|"parity fail"| Reject
    Benchmark -->|"budget fail"| Reject
    Evaluate -->|"gate fail"| Reject
```

Kubeflow Pipeline parametreleri `datasetVersion`, `featureSchemaVersion`, `labelSetVersion`, source Git commit, training config digest, container image digest, random seed ve target device profile'dır. Pipeline cache yalnız deterministic, consent-compatible ara çıktılar için aktiftir. Tüm denemeler MLflow parent run altında; her Optuna trial child run olarak kaydedilir.

| Pipeline adımı | Çıktı | Başarısızlık davranışı |
|---|---|---|
| Ingest/validate | Validation report, approved manifest reference | Fail-fast, karantina nedeni kaydedilir |
| Feature extraction | Versioned feature artifact ve parity result | Schema mismatch'te durur |
| Search/train | Checkpoint, config, seed, metrics | Trial fail kaydedilir; yalnız geçici altyapı hatası yeniden denenir |
| Quantize | int8 TFLite candidate, converter log | Float model başarılı olsa da quantized eşdeğerlik yoksa reddedilir |
| Calibration | Temperature, thresholds, calibration report | Held-out baby-disjoint validation yoksa durur |
| Benchmark | p50/p95 latency, RAM, battery proxy, package size | Hedef cihaz bütçesi aşılırsa reddedilir |
| Evaluate | Independent test/subgroup results | Gate fail olursa registry stage'e geçmez |
| Card/register | Model card ve immutable bundle | Eksik lineage/artifact imzasında kayıt reddedilir |

### 4.1 Hyperparameter search

Optuna sampler/pruner, çalışma bütçesi ve objective önceden versioned config ile tanımlanır. Objective tek başına accuracy değildir; kalibre edilmiş macro-F1, expected calibration error, abstention davranışı ve kaynak bütçelerini kapsayan önceden onaylı bir seçim fonksiyonudur. Test seti hiçbir trial seçimi, eşik ayarı veya augmentation kararı için kullanılmaz.

Aranabilecek parametreler MobileNetV3-small/CRNN genişliği, learning rate, batch size, weight decay, spec augmentation sınırları, class weighting ve abstention threshold adaylarıdır. Her trial MLflow'a parametreler, seed, dataset/feature sürümleri, checkpoint checksum, device benchmark ve subgroup validation metrikleriyle kaydedilir.

---

## 5. Evaluation, model registry ve promotion

### 5.1 Zorunlu değerlendirme kapıları

| Gate | Kanıt | Geçmezse |
|---|---|---|
| Data governance | Consent, license, provenance, retention ve DVC manifest | Model kaydedilmez |
| Leakage | Baby-disjoint train/validation/test doğrulaması | Split yeniden üretilir |
| Accuracy | Class-wise precision, recall, F1 ve confusion matrix | Candidate rejected |
| Calibration | Held-out ECE, reliability curve, temperature scaling raporu | Confidence/threshold yeniden çalışılır |
| Abstention | Coverage, selective risk, quality-reject ve low-confidence oranı | UX/güvenlik değerlendirmesi gerekir |
| Subgroups | Yaş, cihaz, ortam gürültüsü ve sınıf kırılımı | Temsiliyet/bias incelemesi gerekir |
| Edge runtime | TFLite int8 parity, p95 latency, RAM, paket boyutu, battery proxy | On-device rollout yasak |
| Safety | Model card, evidence wording ve Türkçe kullanıcı metni için klinik güvenlik incelemesi | Human approval olmadan promotion yasak |

Eşik değerleri model geliştirme sırasında rastgele değiştirilmez; release policy'de versiyonlanır. Yetersiz subgroup örnekleminde “başarılı” sonucu çıkarılamaz; sonuç `insufficient_evidence` olarak raporlanır. Bağımsız test seti, model ve karar eşiği kesinleştikten sonra bir kez değerlendirilir.

### 5.2 Registry lineage ve durum geçişi

```mermaid
stateDiagram-v2
    [*] --> Candidate
    Candidate --> Rejected: Evaluation or safety gate fails
    Candidate --> Staging: ML review approval
    Staging --> Production: Release and clinical safety approvals
    Staging --> Rejected: Canary readiness fails
    Production --> Archived: Superseded or retired
    Production --> RolledBack: Safety or operational regression
    RolledBack --> Archived: Prior approved version restored
    Rejected --> [*]
    Archived --> [*]
```

MLflow registry kaydı, en az aşağıdakileri immutable artifact/reference olarak bağlar:

- `modelVersion`, model binary checksum ve signed TFLite bundle.
- `datasetVersion`, DVC manifest checksum, `labelSetVersion`, `featureSchemaVersion`.
- Source Git SHA, pipeline run ID, container image digest, config ve random seed.
- Calibration temperature, abstention/quality thresholds ve desteklenen device profile.
- Evaluation, subgroup, benchmark ve canary raporları.
- Model card, data card, güvenlik review reference ve onay audit event'i.

`Candidate → Staging → Production → Archived` transition'ları ML engineer, data steward ve release/safety reviewer ayrılığı ile onaylanır. Registry API'si doğrudan manuel artifact upload kabul etmez; sadece tamamlanmış pipeline artifact'ını ve zorunlu gate kanıtını referanslayabilir. Otomatik retraining yalnız candidate oluşturabilir, production promotion yapamaz.

---

## 6. Deployment, canary ve rollback

On-device model paketi imzalı manifest, model checksum, `featureSchemaVersion`, calibration/abstention policy, minimum app version, rollout cohort ve expiry/revocation bilgisi içerir. Uygulama paketi doğrulamazsa model çalıştırmaz; son bilinen iyi sürümü korur ve güvenli `uncertain` davranışına döner. Cloud KServe canary yalnız ayrı açık rızalı cloud worker inference için kullanılır; normal on-device kullanıcısını cloud'a yönlendirmez.

```mermaid
flowchart LR
    Approved["Approved registry model"]
    Bundle["Signed on-device bundle"]
    Staging["Staging verification"]
    Cohort["Small eligible cohort"]
    Observe["Observe rollout metrics"]
    Expand["Controlled cohort expansion"]
    Stable["Production stable version"]
    Stop["Stop rollout and disable revision"]
    Restore["Restore last known good version"]

    Approved --> Bundle --> Staging --> Cohort --> Observe
    Observe -->|"within policy"| Expand --> Stable
    Observe -->|"safety or SLO breach"| Stop --> Restore
```

| Aşama | On-device mekanizması | Cloud worker mekanizması |
|---|---|---|
| Eligibility | Minimum app version, capability ve model manifest uyumu | Consent scope, request schema ve KServe revision uyumu |
| Canary | Feature flag ile küçük, önceden tanımlı uygun cohort | Argo Rollouts weighted traffic ve KServe revision |
| Kontrol | Son kararlı model cohort'u | Önceki KServe revision |
| Duraklatma | Flag kapatılır; yeni indirme engellenir | Traffic 0'a indirilir ve rollout abort edilir |
| Rollback | Atomik olarak son imzalı iyi bundle'a dönülür | Önceki revision'a trafik geri verilir |

### 6.1 Canary karar kuralı

Release policy ölçüm penceresi, minimum cohort büyüklüğü, kontrol karşılaştırması ve kabul kriterlerini modelden bağımsız tanımlar. İzlenen sinyaller: inference failure, crash/ANR, p95 latency, resource-limit abstention, quality-reject/abstention oranı, telemetry schema error ve yalnız yeterli gecikmeli feedback olduğunda label-performance proxy'si. Ses kalitesi ya da abstention artışı tek başına klinik doğruluk kanıtı değildir; olası ürün/cihaz/ortam değişimini inceleme tetikleyicisidir.

SLO veya güvenlik eşiği aşılırsa sistem otomatik olarak rollout'u durdurabilir, fakat geri alma kaydı release owner tarafından onaylanır ve incident runbook'a bağlanır. Kritik safety event'te emergency kill switch yetkili on-call tarafından kullanılır; ardından audit, kullanıcı iletişimi ve safety review zorunludur.

---

## 7. Monitoring, drift ve controlled retraining

```mermaid
flowchart TB
    Telemetry["Privacy-safe aggregate telemetry"]
    Quality["Input and quality distributions"]
    Runtime["Latency, error and resource metrics"]
    Feedback["Optional delayed feedback"]
    Drift["Evidently drift report"]
    Alert["Alert and triage"]
    Review["Data, ML and safety review"]
    CandidateData["Approved candidate dataset snapshot"]
    Retrain["Kubeflow retraining pipeline"]
    Gates["Independent evaluation and approvals"]
    Registry["MLflow candidate registration"]

    Telemetry --> Quality --> Drift
    Runtime --> Drift
    Feedback --> Drift
    Drift -->|"threshold breach"| Alert --> Review
    Review -->|"approved"| CandidateData --> Retrain --> Gates --> Registry
    Review -->|"not actionable"| Alert
```

### 7.1 Monitoring sözleşmesi

| Alan | Metrikler | Alarm / sahip |
|---|---|---|
| Platform | Pipeline başarısızlığı, queue lag, GPU/CPU/memory, artifact erişim hatası | SRE/ML platform |
| Data quality | Input schema reject, sample-rate/feature schema mismatch, quality-gate dağılımı | Data steward + ML owner |
| Model runtime | Model version/cohort, p50/p95 latency, inference error, resource-limit abstention | AI platform |
| Model behavior | Class mix, calibrated confidence band, entropy/margin, abstention ve quality-reject oranı | ML owner |
| Deployment | Download/verify failure, active cohort, canary vs control farkı, rollback sayısı | Release owner |
| Governance | Consent scope error, unauthorized data access, retention deletion backlog | Privacy/security owner |
| Product safety | Kullanıcı safety feedback trendi ve escalation copy gösterim oranı | Safety/product owner |

OpenTelemetry trace/log/metric alanlarında `correlationId`, model/feature schema sürümü ve non-identifying cohort bilgisi kullanılabilir. Ham ses, media URL, auth token, aile/bebek kimliği, raw feature vector ve hassas annotation metni yasaktır. Metrics cardinality'si sınırlı tutulur; `sampleId` veya kullanıcı kimliği label olarak kullanılmaz.

### 7.2 Drift detection

Drift, kesin bir doğruluk düşüşü sinyali değildir. Üç ayrı sinyal olarak değerlendirilir:

1. **Input/quality drift:** sample rate, cihaz sınıfı, SNR, clipping, activity ve quality gate oranlarındaki aggregate değişim.
2. **Feature drift:** on-device/cloud runtime'da güvenli biçimde özetlenen Log-Mel ve quality feature dağılımlarının eğitim referansına uzaklığı. Bireysel tensor saklanmaz.
3. **Outcome drift:** Ayrı rızalı, gecikmeli ve doğrulanmış feedback mevcutsa calibration/label proxy değişimi. Self-reported feedback ground truth değildir.

Evidently raporu referans dataset version, zaman penceresi, cohort tanımı ve test sonucunu kaydeder. PSI/KS benzeri istatistiksel eşikler, minimum örneklem ve ardışık pencere kuralı release policy'de belirlenir; tek kısa dönem anomalisi production modelini otomatik değiştirmez.

### 7.3 Retraining policy

Drift alarmı şu sırayla yürütülür: telemetry doğruluğunu incele → cihaz/app sürümü veya dağıtım değişikliğini ayır → consent ve provenance uygun yeni data adayını onayla → yeni DVC snapshot oluştur → Kubeflow pipeline ile candidate eğit → bağımsız evaluation/safety gates → insan onaylı staging/canary. Mevcut Production model, yeni candidate bütün kapıları geçip rollout tamamlanana kadar kalır.

Raw telemetry'den dataset oluşturulmaz. Yeni training data yalnız uygun araştırma rızası, lisans, labeling ve manifest validation sonrası dataset'e alınabilir. Gece çalışan schedule yalnız drift raporu ve candidate pipeline isteği üretebilir; promotion veya aktif model değişikliği yapamaz.

---

## 8. Runbook ve sorumluluklar

| Olay | İlk hareket | Karar sahibi | Kayıt |
|---|---|---|---|
| Dataset validation fail | Pipeline'ı durdur, karantina nedenini incele | Data steward | Validation report + dataset issue |
| Registry promotion talebi | Lineage, gates, model card ve approvals kontrolü | Release manager + safety reviewer | Immutable promotion audit |
| Canary SLO ihlali | Rollout'u durdur, önceki sürümü koru/geri yükle | On-call release owner | Incident + rollback event |
| Drift alarmı | Telemetry ve deployment değişimini doğrula | ML owner + data steward | Drift report + triage |
| Consent withdrawal | Yeni kullanım erişimini kes, silme workflow'u başlat | Privacy owner | Consent/deletion audit |
| Kritik güvenlik olayı | Kill switch, escalation ve safety review | Authorized on-call + safety owner | Safety incident record |

Runbook'lar on-call ownership, erişim yetkisi, rollback doğrulama sorgusu, kullanıcı etkisi, iletişim yolu ve post-incident review şablonunu içerir. İlgili alert'in kapatılması, modelin yeniden promotion için otomatik uygun olduğu anlamına gelmez.

---

## 9. Uygulama sırası

1. Araştırma consent/provenance ledger, dataset manifest ve DVC + encrypted object storage sınırını kur.
2. Pandera validation, Label Studio QA/adjudication ve versioned Log-Mel extraction testlerini oluştur.
3. MLflow tracking/registry ve Kubeflow training/evaluation pipeline'ını staging ortamında kur.
4. Int8 TFLite benchmark, model card, human approval ve signed bundle mekanizmasını tamamla.
5. Privacy-safe telemetry, Prometheus/Grafana/Evidently ve drift triage runbook'unu üretime almadan önce test et.
6. On-device feature-flag canary/rollback'i uygula; cloud KServe yolunu yalnız consent-gated kullanım gerektirirse ekle.

## İlgili dokümanlar

- [AI_ARCHITECTURE.md](./AI_ARCHITECTURE.md) — On-device audio pipeline, feature schema ve cloud consent sınırı
- [SOFTWARE_ARCHITECTURE.md](./SOFTWARE_ARCHITECTURE.md) — Platform sınırları, event sözleşmeleri ve operasyonel altyapı
- [PRIVACY_AND_KVKK.md](./PRIVACY_AND_KVKK.md) — Rıza, retention ve veri transferi ön koşulları
- [SAFETY_AND_CLAIMS.md](./SAFETY_AND_CLAIMS.md) — Klinik olmayan iddia ve safety review sınırları
- [../ml/README.md](../ml/README.md) — Dataset, split, model POC ve ölçüm kapıları
