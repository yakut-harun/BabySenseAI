# Safety and claims boundary

## Intended use

BabySense AI is a consumer wellness tool that tells a caregiver whether a
recording sounds like an infant cry. It is not intended to detect, diagnose,
treat, or triage any medical condition.

## Permitted labels

The app ships as a cry detector, so only these may be shown:

- Bebek ağlaması algılandı
- Bebek ağlaması algılanmadı
- Emin değiliz

Each label must be accompanied by a confidence level. Low-confidence results
must not be presented as a finding and should encourage routine care checks or
professional advice.

## Care-need labels are withdrawn

`Açlık`, `Rahatsızlık / ağrı` and `Huzursuzluk` were permitted while the
three-class classifier was believed to work. Grouped cross-validation puts it at
macro F1 0.325 against a 0.907 majority-class baseline — it never predicts
fussiness and never gets discomfort right, and no abstention threshold changes
that (`docs/MODEL_CARD.md`). Naming a care need on that evidence falls under the
prohibited claims below.

They may be shown again only when a model clears the release gate in
`ml/README.md` on a corpus with enough `discomfort` and `fussiness` clips to
support the claim. The labels remain in `CryNeed` so history written by earlier
builds still parses, and the classifier stays behind
`CaptureAudioAnalysisService.needClassificationEnabled`, off by default.

## Prohibited claims

- “Bebeğinizin neden ağladığını kesin olarak bilir.”
- “Kolik, enfeksiyon veya hastalığı tespit eder.”
- “Acil değerlendirmeye gerek yok.”
- Naming a care need — hunger, discomfort, fussiness — while the classifier
  performs at the majority-class baseline.
- Any published accuracy figure without an independent, representative test.
- Presenting the gate's 1.000 non-cry rejection as a false-alarm rate. It is
  49 clips from one source; the 95% interval is [0.927, 1.000], which at the ~3.6%
  cry prevalence of continuous home audio spans precision 1.000 down to 0.332.
  See `docs/MODEL_CARD.md`.
- Describing the app as a baby monitor, or shipping an always-listening alert.
  The app analyses a recording the caregiver starts. A monitoring mode is blocked
  on the measurement above, not on engineering: the corpus has 49 negatives and no
  household speech, so the false-alarm rate a parent would wake up to is unknown.
  It is unblocked by more negatives, not by more cries.

## Escalation content

The app must show an urgent-care prompt if a caregiver reports breathing
difficulty, blue/pale skin, fever, poor feeding, repeated vomiting, unusual
lethargy, injury concern, or persistent inconsolable crying.

## Required review before release

A licensed paediatric clinician must review all Turkish advice and escalation
copy. This repository contains product safeguards, not medical approval.
