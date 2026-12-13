// Copyright 2026 A&R Visual Development Inc (arvisdev)
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//     https://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.

package main

// Pure message-composition and response-filtering logic for the M5 manager
// (M5 install doc §1 "Manager behavior (Note 1, made concrete)").
//
// The manager is the ONLY writer of ttl_s (M5 delivery plan WP-5.1):
//	ttl_s = max(3 × B1 boot-time p50, brief estimate)
// The B1 p50 is configurable via BOOT_P50_S (sane default below); the brief
// estimate arrives in the gateway request (ttl_s) or falls back to
// BRIEF_ESTIMATE_S. Absent ttl_s ⇒ M2 applies POC_TTL_DEFAULT (900s); the
// reaper is authoritative either way.

import (
	"encoding/json"
	"fmt"
	"regexp"
	"strings"
	"time"
)

// Env var names (M5 compose block + TTL sizing).
const (
	EnvRabbitMQURL     = "RABBITMQ_URL"
	EnvAgentListRepo   = "AGENT_LIST_REPO"
	EnvGitHubReadToken = "GITHUB_READ_TOKEN"
	EnvTasksExchange   = "TASKS_EXCHANGE"   // agent.tasks (topic)
	EnvTasksQueue      = "EA_TASKS_QUEUE"   // queue-direct publish target (default ea-tasks)
	EnvResponseQueue   = "RESPONSE_QUEUE"   // ea-tasks.response (default exchange)
	EnvReportsDir      = "REPORTS_DIR"      // /reports
	EnvBootP50S        = "BOOT_P50_S"       // M3 B1 boot-time p50, seconds
	EnvBriefEstimateS  = "BRIEF_ESTIMATE_S" // default brief estimate, seconds
	EnvRepoTarget      = "REPO_TARGET"      // project repo the coder writes to
	// EnvRepoTargetAllowlist: comma-separated allow-list of repos a request may
	// target via its optional per-request repo_target. Empty (default) = only
	// the static REPO_TARGET is permitted.
	EnvRepoTargetAllowlist = "REPO_TARGET_ALLOWLIST"
	// EnvManagerID: per-domain manager identity; when RESPONSE_QUEUE is not
	// explicitly set, the response queue derives from it so each domain
	// manager consumes its own queue instead of sharing ea-tasks.response.
	EnvManagerID = "MANAGER_ID"
	// EnvDefaultExecutor mirrors the lifecycle's EA_EXECUTOR_DEFAULT config
	// (M5 §2'): the executor class this deployment routes to. Only the
	// "coder" class gates the executor-hydration check (checkExecutorHydration);
	// "" and unrecognized values are hermes-class for enforcement purposes
	// (the M5 install pins hermes; the M3-era stub pin is a rollback config,
	// not a routing class).
	EnvDefaultExecutor = "EA_EXECUTOR_DEFAULT"
	// Executor classes, same vocabulary as the lifecycle's Spawn switch
	// (services/lifecycle/internal/service/service.go) and its imageFor map:
	// hermes-ephemeral hydrates the agent definition at boot; claude-coder
	// is brief-only.
	ExecutorHermes = "hermes"
	ExecutorCoder  = "coder"

	EnvRequester     = "REQUESTER"          // who asked (response path)
	EnvListen        = "LISTEN"             // manager API, default 0.0.0.0:8086
	EnvStrictCatalog = "EA_STRICT_CATALOG" // "true": entries without a consumption classification are rejected, not warned (catalog-consumption contract)
)

// Sane defaults for the configurable TTL inputs.
const (
	DefaultBootP50S   = 45  // placeholder p50 until M3's B1 evidence is measured; override via BOOT_P50_S
	DefaultBriefEstS  = 900 // matches M2's POC_TTL_DEFAULT as the default estimate
	TTLBootMultiplier = 3   // max(3 × B1 p50, estimate)
)

// TaskMessage mirrors schemas/message-v1.json (required: task_id UUID,
// agent_ref, behavioral_spec, repo_target, requester; optional: ttl_s,
// manager-only). additionalProperties=false: nothing else may be sent.
type TaskMessage struct {
	TaskID         string `json:"task_id"`
	AgentRef       string `json:"agent_ref"`
	BehavioralSpec string `json:"behavioral_spec"`
	RepoTarget     string `json:"repo_target"`
	Requester      string `json:"requester"`
	TTLS           *int64 `json:"ttl_s,omitempty"`
	// M1 additive fields (field+consumer land in the same gated change):
	Priority     string `json:"priority,omitempty"`      // OQ1 coarse enum high|normal|low
	ApprovalHash string `json:"approval_hash,omitempty"` // SHA-256 over behavioral_spec, whitespace-exact (§7.10)
	// ReplyTo is the publishing manager's own response queue name (multi-domain
	// routing): the lifecycle's publisher routes the response to it on the
	// default exchange. Absent = the shared ea-tasks.response queue (backward
	// compatible with mixed-version fleets).
	ReplyTo string `json:"reply_to,omitempty"`
	// ToolchainGate is the ADR-0014 binding: the project's declared
	// toolchain blocks, bound ONLY when the executor class is coder
	// (D-tool-boundary). Optional additive field — absent = pre-toolchain
	// behavior; hermes-class tasks never carry it.
	ToolchainGate ToolchainGate `json:"toolchain_gate,omitempty"`
}

// AgentIndexEntry is one row of the agent roster's index.json
// (M3 doc §1a: [{ref, name, role, folder, skills[], spec_ref}]).
type AgentIndexEntry struct {
	Ref     string   `json:"ref"`
	Name    string   `json:"name"`
	Role    string   `json:"role"`
	Folder  string   `json:"folder"`
	Skills  []string `json:"skills"`
	SpecRef string   `json:"spec_ref"`
	// Catalog-consumption classification (agent-roster index.json, additive
	// since 2026-12): runtime = definition drives an executable work package
	// in the orchestration layer (manager-validatable); persona = hydrated
	// into executor images and role-played by the HITL layer, not directly
	// manager-routed. Lifecycle mirrors the roster: standing | ephemeral.
	Consumption string `json:"consumption,omitempty"`
	Lifecycle   string `json:"lifecycle,omitempty"`
}

// catalogConsumption classifies an entry's consumption field for the
// catalog-consumption contract: a work package may only target a
// consumption:"runtime" entry.
type catalogConsumption int

const (
	consumptionRuntime catalogConsumption = iota
	consumptionPersona
	consumptionUnset // field absent (older roster clones) — fail-open unless strict
)

// classifyConsumption maps the raw field to the enforcement classification.
func classifyConsumption(a AgentIndexEntry) catalogConsumption {
	switch a.Consumption {
	case "runtime":
		return consumptionRuntime
	case "persona":
		return consumptionPersona
	default:
		return consumptionUnset
	}
}

// checkConsumption returns an error unless the entry is a valid package
// target. An explicit "persona" classification is always rejected (the
// manager enforces the roster's routing contract deterministically).
// An ABSENT classification is rejected only under strict mode — older
// roster clones without the field keep working, with a warning logged by
// the caller — so the live estate's signed evidence chain is not
// retroactively invalidated; strict flips on at the next signed milestone.
func checkConsumption(a AgentIndexEntry) (cls catalogConsumption, err error) {
	switch cls = classifyConsumption(a); cls {
	case consumptionRuntime:
		return cls, nil
	case consumptionPersona:
		return cls, fmt.Errorf("catalog-consumption: agent %q is consumption:%q — persona definitions are not directly manager-routed", a.Ref, a.Consumption)
	default:
		return cls, fmt.Errorf("catalog-consumption: agent %q has no consumption classification", a.Ref)
	}
}

// checkExecutorHydration enforces the executor/definition contract at
// proposal acceptance (companion to the catalog-consumption contract,
// ADR-0008): the claude-coder executor is brief-only — it receives
// TASK_PROMPT + BEHAVIORAL_SPEC and never hydrates the agent definition
// (no roster/persona/wiki/memory hydration) — so a hydration-dependent
// definition routed to the coder executor would fail silently at runtime.
// The check rejects deterministically instead, naming the agent_ref and
// the reason.
//
// hydrationDependent is evidence from the resolved catalog clone
// (hydrationDependent in main.go: the agent's folder carries the
// hermes-ephemeral hydration profile). Strictness mirrors the
// catalog-consumption contract: an explicitly classified entry is always
// enforced; a pre-classification clone (consumption absent) warns and
// proceeds unless EA_STRICT_CATALOG=true, so the signed evidence chain is
// not retroactively invalidated (ADR-0008 §3). The returned warn is true
// when the caller should log that compatibility warning.
func checkExecutorHydration(executor string, a AgentIndexEntry, hydrationDependent bool) (warn bool, err error) {
	if executor != ExecutorCoder {
		return false, nil // hermes-class executors hydrate: any definition runs
	}
	if !hydrationDependent {
		return false, nil // brief-appropriate definition: the coder spec is the whole contract
	}
	if classifyConsumption(a) == consumptionUnset && getenv(EnvStrictCatalog, "false") != "true" {
		return true, nil
	}
	return false, fmt.Errorf("executor-hydration: agent %q requires definition hydration; coder executor is brief-only", a.Ref)
}

// TaskRequest is what the gateway forwards: {title, agent_capability,
// task_brief} plus an optional ttl_s the engineer supplies as the brief
// estimate (M5 install.sh F4 exercises the short-estimate path this way).
type TaskRequest struct {
	Title           string `json:"title"`
	AgentCapability string `json:"agent_capability"`
	TaskBrief       string `json:"task_brief"`
	TTLS            int64  `json:"ttl_s,omitempty"`    // brief estimate only; manager owns the final value
	Priority        string `json:"priority,omitempty"` // OQ1 coarse enum, pass-through with M1
	// RepoTarget: OPTIONAL per-request override of the manager's static
	// REPO_TARGET. When present it must be allow-listed (REPO_TARGET_ALLOWLIST;
	// an empty allow-list permits only the static target) — rejected with 400
	// otherwise. Absent = the static REPO_TARGET (backward compatible).
	RepoTarget string `json:"repo_target,omitempty"`
}

// TaskResponse is what the M2 worker publishes to ea-tasks.response
// (M2 doc: {task_id, status, artifact}); correlated on task_id.
type TaskResponse struct {
	TaskID   string `json:"task_id"`
	Status   string `json:"status"`
	Artifact string `json:"artifact"`
}

// HumanReport is the /reports/<task_id>.json shape (M5 §2 report contract:
// outcome + artifact pointer, e.g. task/<id> branch / commit; failure
// reports carry a human-visible reason).
type HumanReport struct {
	TaskID      string `json:"task_id"`
	Status      string `json:"status"` // success | failure
	Outcome     string `json:"outcome"`
	Artifact    string `json:"artifact,omitempty"`
	Reason      string `json:"reason,omitempty"`
	CompletedAt string `json:"completed_at"`
}

var uuidRe = regexp.MustCompile(`^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$`)

// ComputeTTLS applies the manager-only ttl_s rule:
// max(TTLBootMultiplier × bootP50S, briefEstimate), floored at 1 (schema minimum).
func ComputeTTLS(bootP50S, briefEstimate int64) int64 {
	if bootP50S < 0 {
		bootP50S = 0
	}
	ttl := TTLBootMultiplier * bootP50S
	if briefEstimate > ttl {
		ttl = briefEstimate
	}
	if ttl < 1 {
		ttl = 1
	}
	return ttl
}

// ComposeTaskMessage builds the M1 task message per schemas/message-v1.json:
// a fresh task_id (UUID, the single idempotency key), the agent_ref built
// from the repo location + the agent's folder (Note 1), the behavioral spec,
// the project repo target, the requester, and the manager-owned ttl_s.
// replyTo is the publishing manager's own response queue name, stamped as
// reply_to (multi-domain routing; empty omits the field — backward compat).
// behaviorSpec is the spec the manager located in the clone (the
// behavioral-spec.md content, or the index's spec_ref when unreadable).
func ComposeTaskMessage(req TaskRequest, agent AgentIndexEntry, catalogRepoURL, repoTarget, requester, replyTo string, bootP50S, briefEstimate int64) (TaskMessage, error) {
	if agent.Folder == "" {
		return TaskMessage{}, fmt.Errorf("agent index entry has no folder")
	}
	if catalogRepoURL == "" {
		return TaskMessage{}, fmt.Errorf("catalog repo URL empty — cannot build agent_ref")
	}
	if repoTarget == "" {
		return TaskMessage{}, fmt.Errorf("repo_target empty — set REPO_TARGET")
	}
	if requester == "" {
		return TaskMessage{}, fmt.Errorf("requester empty — set REQUESTER")
	}
	ttl := ComputeTTLS(bootP50S, briefEstimate)
	if err := ValidatePriority(req.Priority); err != nil {
		return TaskMessage{}, err
	}
	msg := TaskMessage{
		TaskID:         newUUID(),
		AgentRef:       fmt.Sprintf("%s#%s", catalogRepoURL, agent.Folder),
		BehavioralSpec: agent.SpecRef,
		RepoTarget:     repoTarget,
		Requester:      requester,
		TTLS:           &ttl,
		Priority:       req.Priority,
		ReplyTo:        replyTo,
	}
	return msg, msg.Validate()
}

// Validate checks schema conformance locally (the M1 adapter re-validates
// against schemas/message-v1.json; the manager pre-checks the same rules so
// a misconfigured manager fails at compose time, not at the DLQ).
func (m TaskMessage) Validate() error {
	if !uuidRe.MatchString(m.TaskID) {
		return fmt.Errorf("task_id not a UUID: %q", m.TaskID)
	}
	for name, v := range map[string]string{
		"agent_ref":       m.AgentRef,
		"behavioral_spec": m.BehavioralSpec,
		"repo_target":     m.RepoTarget,
		"requester":       m.Requester,
	} {
		if v == "" {
			return fmt.Errorf("required field %s empty", name)
		}
	}
	if m.TTLS != nil && *m.TTLS < 1 {
		return fmt.Errorf("ttl_s below schema minimum 1")
	}
	if err := ValidatePriority(m.Priority); err != nil {
		return err
	}
	// ADR-0014: a bound toolchain gate must be a complete gate (the
	// executor cannot build without both commands).
	if err := m.ToolchainGate.Validate(); err != nil {
		return err
	}
	return nil
}

// MarshalStrict renders the message with omitempty so no schema-forbidden
// extra properties can appear (additionalProperties=false).
func (m TaskMessage) MarshalStrict() ([]byte, error) {
	b, err := json.Marshal(m)
	if err != nil {
		return nil, err
	}
	var probe map[string]any
	if err := json.Unmarshal(b, &probe); err != nil {
		return nil, err
	}
	allowed := map[string]bool{
		"task_id": true, "agent_ref": true, "behavioral_spec": true,
		"repo_target": true, "requester": true, "ttl_s": true,
		"priority": true, "approval_hash": true, // M1 additive fields
		"reply_to": true, // multi-domain response routing (additive)
		"toolchain_gate": true, // ADR-0014 toolchain gate binding (additive, coder-only)
	}
	for k := range probe {
		if !allowed[k] {
			return nil, fmt.Errorf("field %q not allowed by schemas/message-v1.json", k)
		}
	}
	return b, nil
}

// RoutingKey is the D-routing rule on the shared topic exchange
// `agent.tasks`: V2 tasks publish `ea.tasks.<capability>` — the `ea.`
// prefix keeps the first organization's bridge (bound `agent.tasks.#`)
// from consuming this build's tasks (WorkflowId race, M5 coexistence fix);
// `ea-tasks` is bound
// `ea.tasks.#`.
func RoutingKey(capability string) string {
	return "ea.tasks." + capability
}

// MatchAgent searches the agent index for the request's role/capability
// (M5 §1 step 2). First role match wins; a capability naming a specific
// agent ref also matches.
func MatchAgent(index []AgentIndexEntry, capability string) (AgentIndexEntry, error) {
	if capability == "" {
		return AgentIndexEntry{}, fmt.Errorf("empty agent_capability")
	}
	for _, e := range index {
		if e.Role == capability {
			return e, nil
		}
	}
	for _, e := range index {
		if e.Ref == capability {
			return e, nil
		}
	}
	// POC capability search: substring match on role/ref (M5 §1 step 2 —
	// "search index.json for the agent matching the request's capability"),
	// so "dev" finds role "software-developer" / ref "agents/dev-agent".
	needle := strings.ToLower(capability)
	for _, e := range index {
		if strings.Contains(strings.ToLower(e.Role), needle) || strings.Contains(strings.ToLower(e.Ref), needle) {
			return e, nil
		}
	}
	return AgentIndexEntry{}, fmt.Errorf("no agent in the index matches capability %q", capability)
}

// ParseAgentIndex decodes the clone's index.json. Accepts both shapes:
// a bare array [{...}] and the catalog's wrapped form {"agents":[{...}]}.
func ParseAgentIndex(data []byte) ([]AgentIndexEntry, error) {
	var idx []AgentIndexEntry
	if err := json.Unmarshal(data, &idx); err != nil {
		var wrapped struct {
			Agents []AgentIndexEntry `json:"agents"`
		}
		if err2 := json.Unmarshal(data, &wrapped); err2 != nil || len(wrapped.Agents) == 0 {
			return nil, fmt.Errorf("index.json: %w", err)
		}
		idx = wrapped.Agents
	}
	if len(idx) == 0 {
		return nil, fmt.Errorf("index.json is empty")
	}
	return idx, nil
}

// ResponseMatches is the response-queue filter: consume ea-tasks.response,
// act only on the message whose task_id equals the task this manager
// published (task_id is the single request/response identifier — no
// separate correlation_id). Unknown/blank task_ids are ignored.
func ResponseMatches(resp TaskResponse, taskID string) bool {
	return resp.TaskID != "" && resp.TaskID == taskID
}

// BuildReport turns the worker's response into the human report written to
// /reports/<task_id>.json (outcome + artifact pointer; failure carries the
// reason the engineer can see).
//
// Status vocabulary: the M2 lifecycle publishes complete|failed|timed-out
// (taskconfig state machine); the human report uses success|failure. Both
// vocabularies are accepted and mapped — complete→success, failed|timed-out
// →failure (a timed-out task is a failure to the engineer, with the reason).
func BuildReport(resp TaskResponse, reason string) (HumanReport, error) {
	if resp.TaskID == "" {
		return HumanReport{}, fmt.Errorf("response has no task_id")
	}
	var status string
	switch resp.Status {
	case "success", "complete":
		status = "success"
	case "failure", "failed", "timed-out":
		status = "failure"
	default:
		return HumanReport{}, fmt.Errorf("unknown status %q", resp.Status)
	}
	r := HumanReport{
		TaskID:      resp.TaskID,
		Status:      status,
		Outcome:     fmt.Sprintf("task %s %s", resp.TaskID, status),
		Artifact:    resp.Artifact,
		Reason:      reason,
		CompletedAt: time.Now().UTC().Format(time.RFC3339),
	}
	if status == "failure" && r.Reason == "" {
		r.Reason = "task failed (no reason supplied by the worker)"
	}
	return r, nil
}

// DefaultResponseQueue is the legacy shared response queue; absent
// MANAGER_ID and RESPONSE_QUEUE keep using it (backward compatible).
const DefaultResponseQueue = "ea-tasks.response"

// ResponseQueueName derives the manager's response queue name (multi-domain
// routing): an explicit RESPONSE_QUEUE wins; otherwise MANAGER_ID yields a
// per-domain queue "<default>.<manager_id>"; otherwise the legacy shared
// default. Distinct managers therefore never consume each other's responses.
func ResponseQueueName(responseQueueEnv, managerID string) string {
	if responseQueueEnv != "" {
		return responseQueueEnv
	}
	if managerID != "" {
		return DefaultResponseQueue + "." + managerID
	}
	return DefaultResponseQueue
}

// ParseRepoTargetAllowlist splits REPO_TARGET_ALLOWLIST into a set, trimming
// whitespace and dropping empty entries. Empty env → empty set (only the
// static REPO_TARGET is permitted).
func ParseRepoTargetAllowlist(raw string) map[string]bool {
	allowed := map[string]bool{}
	for _, part := range strings.Split(raw, ",") {
		if p := strings.TrimSpace(part); p != "" {
			allowed[p] = true
		}
	}
	return allowed
}

// ValidateRepoTarget enforces the per-request repo_target contract:
// requested empty → the static target applies (allowed). Otherwise the
// requested target must be allow-listed — the static REPO_TARGET is always
// permitted, plus every REPO_TARGET_ALLOWLIST entry (empty allow-list =
// only the static target). A non-allowlisted target is a 400 at the manager.
func ValidateRepoTarget(requested, static string, allowlist map[string]bool) error {
	if requested == "" {
		return nil // fall back to the static REPO_TARGET
	}
	if requested == static {
		return nil
	}
	if !allowlist[requested] {
		return fmt.Errorf("repo_target %q is not allow-listed (REPO_TARGET_ALLOWLIST)", requested)
	}
	return nil
}

// newUUID is a var so tests can pin task_id deterministically.
var newUUID = defaultUUID
