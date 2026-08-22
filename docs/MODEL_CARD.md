# Model card — BabySense AI on-device models

Two models ship in `assets/models/`. They are not equally good, and the
difference matters more than any other fact in this document.

| Model | Task | Verdict |
|---|---|---|
| `cry_gate_v1` | infant cry vs. not a cry | Works. Validated. |
| `mobilenetv3_small_cry_v9` | hunger vs. discomfort vs. fussiness | **Does not work.** At the majority-class baseline. |

Last measured 2026-08-22 against `ml/data/manifests/v1_manifest.csv`.

## How these numbers were produced

Two different measurements appear in this repository and they answer different
questions.

`ml/scripts/verify_tflite.py` scores the exported `.tflite` on the fixed test
split. It answers *"is the export faithful to the checkpoint?"* — nothing more.
The split holds 63 clips, of which 6 are discomfort and 5 are fussiness, so one
reclassified clip moves macro F1 by several points. **Do not quote it as model
quality.**

`ml/training/cross_validate.py` runs 5-fold cross-validation grouped by baby and
stratified by label, with bootstrap confidence intervals resampled over babies
rather than clips. Every clip takes a turn in the holdout, and clips whose
infant identity cannot be established never enter an evaluation fold because
their disjointness from the training data cannot be proven. **This is the number
to quote.**

## `cry_gate_v1` — infant cry detection

Binary open-set gate that runs before the need classifier.

| Metric | Value |
|---|---|
| Accuracy | 0.975 |
| Cry recall | 0.967 (146 / 151) |
| Non-cry rejection | 1.000 (49 / 49) |
| Cry precision | 1.000 |
| Operating threshold | 0.57 |

A second, independent gate runs in front of it: `CryAcousticGate` measures pitch
in Dart and needs no model, which is what catches an adult voice — the learned
gate's non-cry training data is environmental sound with no speech in it.

This capability is real. Both classes have enough data to support the claim.

## `mobilenetv3_small_cry_v9` — care-need classification

Three-class softmax over hunger, discomfort and fussiness. Input is a
128×256×3 log-Mel tensor (`logmel-v2-active-window`), float16 TFLite export,
verified lossless against the Keras checkpoint to three decimal places.

### Cross-validated performance (the number that counts)

398 evaluable clips, 5 folds grouped by baby:

| Representation | Macro F1 | 95% CI (over babies) | Accuracy |
|---|---|---|---|
| YAMNet embeddings + linear head | 0.325 | 0.290 – 0.379 | 78.4% |
| MobileNetV3-Small fine-tune (shipped) | 0.309 | — | 86.2% |
| **Always predict `hunger`** | **~0.317** | — | **90.7%** |

Both models are at or below the majority-class baseline. Out-of-fold confusion
for the shipped architecture:

```
              predicted
truth        hunger  discomfort  fussiness
hunger          343          18          0
discomfort       26           0          0
fussiness        10           1          0
```

`fussiness` is never predicted. `discomfort` is never correct. The model is a
hunger detector with two decorative output units.

### No threshold rescues it

Abstention was the designed mitigation: answer only when confident. It does not
work here, because confidence carries no information about correctness for the
minority classes. Sweeping the threshold across the whole range
(`ml/training/coverage_sweep.py`):

| Coverage | Accuracy | Macro F1 |
|---|---|---|
| 100.0% | 78.4% | 0.325 |
| 92.2% | 81.5% | 0.340 |
| 67.6% | 86.6% | 0.310 |
| 45.2% | 87.8% | 0.312 |
| 30.9% | 88.6% | 0.313 |

Macro F1 is flat. Accuracy climbs only because abstaining discards non-hunger
clips, and it never reaches the 90.7% baseline. Collapsing to a binary
hunger-vs-other task does not help either: macro F1 0.523 (CI 0.472–0.575),
accuracy at 24% coverage 90.5%, still below baseline.

The shipped threshold is 0.3533. A three-class softmax argmax can never fall
below 1/3, so the measured abstention rate is **0.00%** — the "Emin değiliz"
path the safety copy relies on never fires from the classifier.

### Why, and what would change it

The corpus is the constraint, not the architecture, the calibration or the
export. Of the 398 clips with verifiable infant identity, **361 are hunger**.
That leaves 26 discomfort and 11 fussiness clips that can ever be scored. The
remaining minority clips sit in the 111-clip unknown-identity pool, which can
train but can never be evaluated.

No modelling choice fixes a 26- and 11-clip evaluation set. What would:

- Substantially more `discomfort` and `fussiness` audio with recorded infant
  identity — hundreds of clips per class, not dozens.
- Labels with better provenance than parent report for a task where the parent
  is guessing too.

## What this means for the app

The app ships as a cry detector. `CaptureAudioAnalysisService` stops after the
gates and returns `CryNeed.cryDetected` with the ordinary causes listed for the
caregiver to work through, rather than picking one. The classifier stays in the
tree behind `needClassificationEnabled`, off by default, so it can be switched
back on the day a corpus supports it.

`docs/SAFETY_AND_CLAIMS.md` withdraws the three care-need labels accordingly.

## Intended use and limits

- Non-diagnostic. Never a substitute for clinical judgement.
- On-device only; audio is discarded after inference and never leaves the phone.
- The need classifier must not be presented to a caregiver as a confident
  answer while it performs at the majority baseline.

## Data

Donate-a-Cry (ODbL-1.0, commercial use pending legal review) and
`mahmudulhasan01/baby_crying_sound` (licence unverified — resolve before any
public release). Labels are parent-reported. See `ml/README.md` for the label
mapping and the admission boundary that excludes unmapped corpora.

## Reproduce

```bash
cd ml
python training/cross_validate.py                 # 3-class, grouped CV
python training/cross_validate.py --binary        # hunger vs other
python training/coverage_sweep.py                 # threshold operating points
python scripts/verify_tflite.py --config configs/baseline_v9.yaml
```
