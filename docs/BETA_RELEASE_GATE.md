# Closed beta release gate

Do not release a public build until every item below has evidence attached.

## Product and clinical safety

- [ ] Turkish disclaimer, red flags, and calming guidance reviewed by a licensed
  paediatric clinician.
- [ ] Low-confidence and abstention experience tested with caregivers.
- [ ] Store listing contains no diagnostic, treatment, or unvalidated accuracy claim.

## Privacy and security

- [ ] Microphone permission rationale and KVKK notice approved.
- [ ] Audio is verified by network inspection to stay on-device unless a separate
  explicit consent is provided.
- [x] Local history is encrypted, user-deletable, and covered by a retention policy.
  Evidence: `LocalAppStore` (secure storage + migration), `test/local_store_privacy_test.dart`,
  `docs/PRIVACY_AND_KVKK.md`. Still needs counsel review of the Turkish wording.
- [ ] Consent withdrawal is independent from basic app operation.

## Model evidence

- [ ] Dataset provenance, licence, and consent manifest pass `ml/validate_manifest.py`.
- [ ] Test split is baby-disjoint from training and validation.
- [x] Class-wise precision/recall/F1, calibration and abstention are recorded in
  a model card: `docs/MODEL_CARD.md`. Device, age and noise breakdowns are still
  missing, and the card's verdict is that the care-need classifier does not
  clear this gate and has been disabled.
- [ ] p95 inference latency and battery impact are tested on the target-device matrix.

## Pilot operations

- [ ] 50–100 consenting caregivers are enrolled with a support and incident path.
- [ ] A misleading-result incident has an owner, triage SLA, and model rollback plan.
- [ ] Go/no-go decision records safety, model, privacy, and retention evidence.
