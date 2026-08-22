# Privacy-first and KVKK design

## Data flow

| Data | Default location | Purpose | Retention | Sharing |
|---|---|---|---|---|
| Raw cry audio | Device memory only | Local inference | Deleted immediately after inference | Never by default |
| Analysis result | Encrypted local store | User-visible history | Retention window, default 30 days | Never by default |
| Parent feedback | Encrypted local store | Improve local experience | Deleted with its analysis | Never by default |
| Pending sync queue | Encrypted local store | Retry a failed upload | Deleted with its analysis | Only when backend sync is enabled |
| Research sample | Disabled by default | Validated model research | Explicitly stated at consent time | Only after separate opt-in |
| Operational telemetry | Not implemented in MVP | Reliability | Define before enabling | No audio or identifiers |

## Consent rules

1. Show an in-app privacy notice before microphone permission.
2. Do not preselect research sharing, analytics, or marketing permissions.
3. Keep microphone access separate from optional research consent.
4. A refusal to share research data must not block cry analysis.
5. Provide a settings path to withdraw consent and erase local data.
6. Before a server is enabled, add a data controller identity, transfer
   assessment, processor agreements, retention period, and an access/deletion
   request channel.

## Current MVP privacy posture

Audio is captured, analysed and discarded in memory; no clip is written to disk
or sent anywhere. Everything derived from a recording — analysis history, parent
feedback and the pending sync queue — is stored through `FlutterSecureStorage`,
which is Keystore-backed `EncryptedSharedPreferences` on Android and the
Keychain on iOS. Only the onboarding flag and the settings themselves stay in
plain `SharedPreferences`, because neither says anything about the baby.

Builds before this change kept history in plain `SharedPreferences`.
`LocalAppStore` migrates those entries into the encrypted store on first launch
and deletes the plaintext copy.

### Retention

Settings offers a 7, 30 or 90 day window and defaults to 30. There is no
"keep forever" option: KVKK expects a stated, bounded retention period, and an
unbounded local history is the one setting a parent cannot undo after the fact.
Pruning runs at startup and again whenever the window is shortened, and it takes
the analysis, its feedback and any queued sync record together — a record that
outlived its analysis would be exactly the orphaned personal data the policy is
meant to prevent.

### Erasure

Settings → *Tüm verilerimi sil* clears both stores, including onboarding and
settings, behind a confirmation dialog. Withdrawal of research consent is a
separate switch and never blocks analysis.

## Release gate

Obtain counsel review of the Turkish notice, explicit-consent wording, retention
policy, and cross-border transfer posture before a public beta.
