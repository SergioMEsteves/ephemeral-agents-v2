# ADR-0013 — Provider-agnostic LLM access: upstream as configuration

**Status:** ACCEPTED (owner, 2026-12-12) — owner-verified multi-domain
scaling analysis. The privacy rule below is recorded with the same force
as the standing credential rules.
**Date:** 2026-12-12
**Origin:** The design record names OpenRouter as the LLM provider in
several places (issue ledger 15; the CoS credential contract; the
impact-inventory egress table). The provider is an operational choice,
not an architectural one — adopters differ, and the architecture must not
hard-code one. This ADR generifies the claim and records the standing
privacy rule that came with the discussion.

---

## 1. Decisions

| ID | Decision | Rationale |
| :-- | :-- | :-- |
| **D-provider-config** | **The llm-proxy's upstream is configuration**, not architecture. Supported modes: `openrouter` (the current default), `openai-compatible` (any OpenAI-protocol endpoint — self-hosted or hosted), and `anthropic` (native API). The mode and its endpoint/model mapping are declared configuration; no component outside the proxy names a provider. | The one-service-owns-the-provider rule (platform §9.1.2) already concentrates provider knowledge in the proxy; making the choice configurable costs nothing structurally and removes a hard-coded vendor from the record. |
| **D-no-provider-keys** | **PRIVACY RULE (standing, same force as the credential rules): provider API keys are NEVER persisted in the repository.** Provider keys live only in the VM env files and/or the Infisical vault, referenced by `provider_key_path` — path, never value, in any tracked file. This extends the established rules: secrets referenced BY PATH only (the inputs.yaml renderer pattern), the de-identification sweep, and the credential-shaped-content refusal. Every future document, manifest field, and configuration surface follows it. | Tracked files are downloadable artifacts; the decision-log history (2026-11-08) already established that nothing secret-shaped may be retrievable from one. Provider keys are the highest-spend, longest-lived secrets in the system and get the same treatment — stated explicitly because "the key lives in the proxy" had drifted toward "the key is configured in the repo." |

## 2. Consequences

- Documents stating OpenRouter-only claims are generified to
  provider-agnostic language (the sweep list in the decision-log entry
  records which). Historical dated entries keep their original wording —
  dated history stays dated history; live design statements carry the
  general form.
- The CoS credential contract (V2-M1 §5 item 1) is unchanged
  structurally — the CoS routes through llm-proxy — but the
  `OPENROUTER_API_KEY` naming there is now one instance of the general
  `provider_key_path` configuration, superseded-by noted.
- The llm-proxy keeps its spend-cap and logging perimeter regardless of
  upstream; changing a provider is a configuration redeploy, never an
  architecture change, and never a repo change.
