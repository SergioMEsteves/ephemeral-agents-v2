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

import (
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func testAgent() AgentIndexEntry {
	return AgentIndexEntry{
		Ref: "dev-agent", Name: "Dev Agent", Role: "dev",
		Folder: "agents/dev-agent", Skills: []string{"go", "git"},
		SpecRef: "agents/dev-agent/behavioral-spec.md",
	}
}

func testReq() TaskRequest {
	return TaskRequest{Title: "add health endpoint", AgentCapability: "dev", TaskBrief: "add /healthz"}
}

// --- ttl_s rule: max(3 × B1 boot-time p50, brief estimate) -----------------

func TestComputeTTLS(t *testing.T) {
	cases := []struct {
		name         string
		bootP50, est int64
		want         int64
	}{
		{"estimate dominates", 60, 1800, 1800},
		{"3x p50 dominates", 60, 100, 180},
		{"equal", 300, 900, 900},
		{"zero estimate", 45, 0, 135},
		{"floor at 1 (schema minimum)", 0, 0, 1},
		{"negative p50 clamped", -5, 10, 10},
	}
	for _, tc := range cases {
		if got := ComputeTTLS(tc.bootP50, tc.est); got != tc.want {
			t.Errorf("%s: ComputeTTLS(%d,%d) = %d, want %d", tc.name, tc.bootP50, tc.est, got, tc.want)
		}
	}
}

// --- schema conformance (schemas/message-v1.json) ---------------------------

func TestComposeTaskMessageSchemaConformance(t *testing.T) {
	msg, err := ComposeTaskMessage(testReq(), testAgent(),
		"https://github.com/owner/agent-roster.git",
		"https://github.com/owner/project.git", "desktop-engineer", "ea-tasks.response.domain-a", 60, 100)
	if err != nil {
		t.Fatalf("ComposeTaskMessage: %v", err)
	}
	if err := msg.Validate(); err != nil {
		t.Fatalf("Validate: %v", err)
	}
	// required fields present + typed per the schema
	if !uuidRe.MatchString(msg.TaskID) {
		t.Errorf("task_id %q not a UUID", msg.TaskID)
	}
	if msg.AgentRef == "" || msg.BehavioralSpec == "" || msg.RepoTarget == "" || msg.Requester == "" {
		t.Errorf("a required field is empty: %+v", msg)
	}
	// agent_ref = repo location + repo folder (Note 1)
	if !strings.HasPrefix(msg.AgentRef, "https://github.com/owner/agent-roster.git#") ||
		!strings.HasSuffix(msg.AgentRef, "agents/dev-agent") {
		t.Errorf("agent_ref = %q, want repo#folder", msg.AgentRef)
	}
	// ttl_s written by the manager: max(3*60, 100) = 180
	if msg.TTLS == nil || *msg.TTLS != 180 {
		t.Errorf("ttl_s = %v, want 180 (manager sole writer)", msg.TTLS)
	}
	// MarshalStrict output must contain exactly the schema's allowed keys
	b, err := msg.MarshalStrict()
	if err != nil {
		t.Fatalf("MarshalStrict: %v", err)
	}
	var probe map[string]any
	if err := json.Unmarshal(b, &probe); err != nil {
		t.Fatalf("wire format not JSON: %v", err)
	}
	for _, k := range []string{"task_id", "agent_ref", "behavioral_spec", "repo_target", "requester", "ttl_s"} {
		if _, ok := probe[k]; !ok {
			t.Errorf("wire format missing %q: %s", k, b)
		}
	}
	if len(probe) != 7 {
		t.Errorf("wire format has %d keys, want exactly the 7 schema properties (incl. reply_to): %s", len(probe), b)
	}
	if probe["reply_to"] != "ea-tasks.response.domain-a" {
		t.Errorf("reply_to not stamped on the outbound message: %s", b)
	}
	// unique task_ids across compositions (idempotency key)
	msg2, _ := ComposeTaskMessage(testReq(), testAgent(), "r", "rt", "rq", "", 1, 1)
	if msg2.TaskID == msg.TaskID {
		t.Error("two compositions produced the same task_id")
	}
}

func TestComposeTaskMessageRejections(t *testing.T) {
	if _, err := ComposeTaskMessage(testReq(), AgentIndexEntry{Role: "dev"}, "repo", "rt", "rq", "", 1, 1); err == nil {
		t.Error("entry without folder accepted")
	}
	if _, err := ComposeTaskMessage(testReq(), testAgent(), "", "rt", "rq", "", 1, 1); err == nil {
		t.Error("empty catalog repo accepted")
	}
	if _, err := ComposeTaskMessage(testReq(), testAgent(), "repo", "", "rq", "", 1, 1); err == nil {
		t.Error("empty repo_target accepted")
	}
	if _, err := ComposeTaskMessage(testReq(), testAgent(), "repo", "rt", "", "", 1, 1); err == nil {
		t.Error("empty requester accepted")
	}
}

// --- reply_to: present stamps the manager's queue; absent stays absent ------

func TestReplyToStampedAndOmitted(t *testing.T) {
	msg, err := ComposeTaskMessage(testReq(), testAgent(), "repo", "rt", "rq", "ea-tasks.response.domain-b", 1, 1)
	if err != nil {
		t.Fatalf("ComposeTaskMessage: %v", err)
	}
	if msg.ReplyTo != "ea-tasks.response.domain-b" {
		t.Errorf("reply_to = %q, want the publishing manager's queue", msg.ReplyTo)
	}
	b, err := msg.MarshalStrict()
	if err != nil {
		t.Fatalf("MarshalStrict: %v", err)
	}
	if !strings.Contains(string(b), `"reply_to":"ea-tasks.response.domain-b"`) {
		t.Errorf("marshaled message missing reply_to: %s", b)
	}
	// Absent reply_to (legacy manager): the field must not leak onto the wire
	// so old lifecycle publishers fall back to the shared queue.
	legacy, err := ComposeTaskMessage(testReq(), testAgent(), "repo", "rt", "rq", "", 1, 1)
	if err != nil {
		t.Fatalf("ComposeTaskMessage legacy: %v", err)
	}
	b, err = legacy.MarshalStrict()
	if err != nil {
		t.Fatalf("MarshalStrict legacy: %v", err)
	}
	if strings.Contains(string(b), "reply_to") {
		t.Errorf("absent reply_to leaked onto the wire (omitempty): %s", b)
	}
}

// --- per-domain response queue derivation (wrong-queue isolation) -----------

func TestResponseQueueNameDerivation(t *testing.T) {
	cases := []struct{ env, id, want string }{
		{"", "", DefaultResponseQueue},                       // legacy default
		{"", "domain-a", DefaultResponseQueue + ".domain-a"}, // per-domain
		{"", "domain-b", DefaultResponseQueue + ".domain-b"}, // distinct per manager
		{"custom-queue", "domain-a", "custom-queue"},         // explicit RESPONSE_QUEUE wins
		{"custom-queue", "", "custom-queue"},                 // explicit with no id
	}
	for _, tc := range cases {
		if got := ResponseQueueName(tc.env, tc.id); got != tc.want {
			t.Errorf("ResponseQueueName(%q,%q) = %q, want %q", tc.env, tc.id, got, tc.want)
		}
	}
	if ResponseQueueName("", "domain-a") == ResponseQueueName("", "domain-b") {
		t.Error("two managers with different MANAGER_ID derived the same response queue — no isolation")
	}
}

// --- per-request repo_target allow-list (Change 2) --------------------------

func TestValidateRepoTarget(t *testing.T) {
	static := "repos/primary"
	none := map[string]bool{}
	listed := ParseRepoTargetAllowlist(" repos/docs , repos/infra ,")

	// Absent per-request target → static fallback, always allowed.
	if err := ValidateRepoTarget("", static, none); err != nil {
		t.Errorf("empty target must fall back to static, got %v", err)
	}
	// Static target always permitted.
	if err := ValidateRepoTarget(static, static, none); err != nil {
		t.Errorf("static target rejected: %v", err)
	}
	// Empty allow-list: only the static target is permitted.
	if err := ValidateRepoTarget("repos/docs", static, none); err == nil {
		t.Error("non-allowlisted target accepted with empty allow-list")
	}
	// Non-empty allow-list: listed targets pass, unlisted fail.
	if err := ValidateRepoTarget("repos/docs", static, listed); err != nil {
		t.Errorf("allow-listed target rejected: %v", err)
	}
	if err := ValidateRepoTarget("repos/other", static, listed); err == nil {
		t.Error("unlisted target accepted despite non-empty allow-list")
	}
	// Parse hygiene.
	if listed["repos/docs"] == false || listed["repos/infra"] == false || listed[""] == true {
		t.Errorf("ParseRepoTargetAllowlist mishandled entries: %v", listed)
	}
}

// --- agent index search ------------------------------------------------------

func TestMatchAgent(t *testing.T) {
	index := []AgentIndexEntry{
		{Ref: "dev-agent", Role: "dev", Folder: "agents/dev-agent"},
		{Ref: "review-agent", Role: "reviewer", Folder: "agents/review-agent"},
	}
	got, err := MatchAgent(index, "dev")
	if err != nil || got.Ref != "dev-agent" {
		t.Errorf("MatchAgent(dev) = %+v, %v", got, err)
	}
	if _, err := MatchAgent(index, "qa"); err == nil {
		t.Error("unknown capability accepted")
	}
	if _, err := MatchAgent(index, ""); err == nil {
		t.Error("empty capability accepted")
	}
	if got, err := MatchAgent(index, "review-agent"); err != nil || got.Folder != "agents/review-agent" {
		t.Errorf("exact ref match failed: %+v, %v", got, err)
	}
}

func TestParseAgentIndex(t *testing.T) {
	idx, err := ParseAgentIndex([]byte(`[
		{"ref":"dev-agent","name":"Dev Agent","role":"dev","folder":"agents/dev-agent","skills":["go"],"spec_ref":"agents/dev-agent/behavioral-spec.md"}
	]`))
	if err != nil || len(idx) != 1 || idx[0].Role != "dev" {
		t.Fatalf("ParseAgentIndex = %+v, %v", idx, err)
	}
	if _, err := ParseAgentIndex([]byte(`not json`)); err == nil {
		t.Error("malformed index accepted")
	}
	if _, err := ParseAgentIndex([]byte(`[]`)); err == nil {
		t.Error("empty index accepted")
	}
}

// --- response filtering (ea-tasks.response) -------------------------------

func TestResponseMatches(t *testing.T) {
	const id = "6f9619ff-8b86-d011-b42d-00c04fc964ff"
	if !ResponseMatches(TaskResponse{TaskID: id, Status: "success", Artifact: "task/" + id}, id) {
		t.Error("matching response filtered out")
	}
	for _, resp := range []TaskResponse{
		{TaskID: "00000000-0000-0000-0000-000000000000", Status: "success"},
		{TaskID: "", Status: "success"},
	} {
		if ResponseMatches(resp, id) {
			t.Errorf("response %+v should be ignored", resp)
		}
	}
}

func TestBuildReport(t *testing.T) {
	const id = "6f9619ff-8b86-d011-b42d-00c04fc964ff"
	r, err := BuildReport(TaskResponse{TaskID: id, Status: "success", Artifact: "task/" + id + "@abc123"}, "")
	if err != nil {
		t.Fatalf("BuildReport: %v", err)
	}
	if r.Status != "success" || r.Artifact != "task/"+id+"@abc123" || r.TaskID != id {
		t.Errorf("report = %+v", r)
	}
	if r.CompletedAt == "" {
		t.Error("completed_at missing")
	}
	// failure: human-visible reason (M5 §5)
	r, err = BuildReport(TaskResponse{TaskID: id, Status: "failure"}, "hydration source down")
	if err != nil {
		t.Fatalf("BuildReport failure: %v", err)
	}
	if r.Status != "failure" || r.Reason != "hydration source down" {
		t.Errorf("failure report = %+v", r)
	}
	r, _ = BuildReport(TaskResponse{TaskID: id, Status: "failure"}, "")
	if r.Reason == "" {
		t.Error("failure without worker reason must still carry a human-visible reason")
	}
	if _, err := BuildReport(TaskResponse{TaskID: id, Status: "weird"}, ""); err == nil {
		t.Error("unknown status accepted")
	}
	if _, err := BuildReport(TaskResponse{}, ""); err == nil {
		t.Error("response without task_id accepted")
	}
	// report marshals to the /reports/<task_id>.json shape
	b, _ := json.Marshal(r)
	var probe map[string]any
	json.Unmarshal(b, &probe)
	for _, k := range []string{"task_id", "status", "outcome", "reason", "completed_at"} {
		if _, ok := probe[k]; !ok {
			t.Errorf("report JSON missing %q: %s", k, b)
		}
	}
}

// --- catalog-consumption contract --------------------------------------------
// Only consumption:"runtime" entries are valid work-package targets.
// Explicit "persona" is always rejected; absent classification warns and
// proceeds unless EA_STRICT_CATALOG=true (older roster clones, fail-open).

func TestCheckConsumption(t *testing.T) {
	runtime := testAgent()
	runtime.Consumption = "runtime"
	persona := testAgent()
	persona.Consumption = "persona"
	unset := testAgent() // no field (older roster clone)

	if _, err := checkConsumption(runtime); err != nil {
		t.Errorf("runtime entry must pass, got %v", err)
	}
	if cls, err := checkConsumption(persona); cls != consumptionPersona || err == nil {
		t.Errorf("persona entry must be rejected as persona, got cls=%d err=%v", cls, err)
	} else if !strings.Contains(err.Error(), "not directly manager-routed") {
		t.Errorf("persona rejection should explain the contract, got %v", err)
	}
	if cls, err := checkConsumption(unset); cls != consumptionUnset || err == nil {
		t.Errorf("unset classification must be flagged as unset, got cls=%d err=%v", cls, err)
	}
}

func TestResolveAgentConsumption(t *testing.T) {
	writeIndex := func(t *testing.T, entries ...AgentIndexEntry) string {
		t.Helper()
		dir := t.TempDir()
		b, _ := json.Marshal(struct {
			Agents []AgentIndexEntry `json:"agents"`
		}{entries})
		if err := os.WriteFile(filepath.Join(dir, "index.json"), b, 0o644); err != nil {
			t.Fatal(err)
		}
		return dir
	}

	persona := testAgent()
	persona.Consumption = "persona"
	unset := testAgent() // pre-classification clone

	req := TaskRequest{Title: "t", AgentCapability: "dev", TaskBrief: "b"}

	// persona classification: rejected regardless of strict mode
	dir := writeIndex(t, persona)
	if _, _, err := resolveAgent(dir, req); err == nil {
		t.Error("persona-classified entry must be rejected")
	} else if !strings.Contains(err.Error(), "not directly manager-routed") {
		t.Errorf("unexpected error: %v", err)
	}

	// absent classification, strict off (default): warn-and-proceed
	dir = writeIndex(t, unset)
	agent, _, err := resolveAgent(dir, req)
	if err != nil {
		t.Errorf("absent classification must fail-open in lenient mode, got %v", err)
	} else if agent.Ref != unset.Ref {
		t.Errorf("wrong agent returned: %s", agent.Ref)
	}

	// absent classification, strict on: rejected
	t.Setenv(EnvStrictCatalog, "true")
	if _, _, err := resolveAgent(dir, req); err == nil {
		t.Error("absent classification must be rejected under EA_STRICT_CATALOG=true")
	}
}
