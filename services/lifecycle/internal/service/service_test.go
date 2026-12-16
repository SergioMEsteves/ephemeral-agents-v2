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

package lifecycle

// ADR-0014 — executor toolchains: the lifecycle-side env wiring tests
// (D-tool-boundary + D-tool-gate). The gate rides the message's
// toolchain_gate (schemas/message-v1.json) into the executor container as
// EA_TOOLCHAIN_JSON — coder executor only; hermes never sees it; absent
// gate = pre-ADR-0014 behavior (env unset).

import (
	"encoding/json"
	"log/slog"
	"strings"
	"testing"

	"github.com/ephemeral-agents/ea/services/lifecycle/internal/dockercli"
	"github.com/ephemeral-agents/ea/services/lifecycle/internal/taskconfig"
)

const (
	taskIDValid = "01893d9f-8b7e-7cc6-9b6a-4f3d1e2a1101"
	gateSingle  = `[{"version":"1.22.5","build":"go build ./...","test":"go test ./..."}]`
	gatePretty  = "[\n  {\n    \"version\": \"1.22.5\",\n" +
		"    \"lint\": \"go vet ./...\",\n" +
		"    \"build\": \"go build ./...\",\n    \"test\": \"go test ./...\"\n  }\n]\n"
	gateBad = `not-json`
)

func testService(t *testing.T) *Service {
	t.Helper()
	s := New(dockercli.New(), slog.Default(), "stub:latest", 0, 0, 0, t.TempDir(), 0, 0, 0)
	s.issueTokenFn = func() (string, error) { return "tok", nil } // §1c seam: no host script
	return s
}

func findEnv(env []string, key string) (string, bool) {
	prefix := key + "="
	for _, e := range env {
		if strings.HasPrefix(e, prefix) {
			return e[len(prefix):], true
		}
	}
	return "", false
}

// TestSpawnEnvToolchainGate is the wiring table: gate present → env set on
// the coder executor (compacted — the docker --env-file contract forbids
// newlines); gate absent → unset; hermes executor → never set, even when
// the message carries a gate; malformed gate → deterministic spawn error.
func TestSpawnEnvToolchainGate(t *testing.T) {
	cases := []struct {
		name      string
		executor  string
		gate      []byte
		wantSet   bool
		wantJSON  string
		wantErr   bool
	}{
		{
			name:     "coder with gate: env set verbatim",
			executor: "coder",
			gate:     []byte(gateSingle),
			wantSet:  true,
			wantJSON: gateSingle,
		},
		{
			name:     "coder with pretty-printed gate: env compacted",
			executor: "coder",
			gate:     []byte(gatePretty),
			wantSet:  true,
			wantJSON: `[{"version":"1.22.5","lint":"go vet ./...","build":"go build ./...","test":"go test ./..."}]`,
		},
		{
			name:     "coder without gate: env unset (pre-ADR-0014 behavior)",
			executor: "coder",
			gate:     nil,
			wantSet:  false,
		},
		{
			name:     "hermes with gate: env never set (D-tool-boundary)",
			executor: "hermes",
			gate:     []byte(gateSingle),
			wantSet:  false,
		},
		{
			name:     "coder with malformed gate: deterministic error",
			executor: "coder",
			gate:     []byte(gateBad),
			wantErr:  true,
		},
		{
			name:     "hermes with malformed gate: no error, never read",
			executor: "hermes",
			gate:     []byte(gateBad),
			wantSet:  false,
		},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			s := testService(t)
			cfg := taskconfig.TaskConfig{
				TaskID: taskIDValid, AgentRef: "repos/catalog#agents/x", BehavioralSpec: "brief",
				RepoTarget: "repos/proj", Requester: "m", Executor: tc.executor,
				ToolchainGate: tc.gate,
			}
			env, err := s.spawnEnv(cfg, tc.executor)
			if tc.wantErr {
				if err == nil {
					t.Fatalf("want error for malformed toolchain_gate, got env %v", env)
				}
				if !strings.Contains(err.Error(), "toolchain_gate") {
					t.Fatalf("error must name the field, got: %v", err)
				}
				return
			}
			if err != nil {
				t.Fatalf("spawnEnv: %v", err)
			}
			v, ok := findEnv(env, "EA_TOOLCHAIN_JSON")
			if tc.wantSet && !ok {
				t.Fatalf("EA_TOOLCHAIN_JSON unset, want set (env: %v)", env)
			}
			if !tc.wantSet && ok {
				t.Fatalf("EA_TOOLCHAIN_JSON=%q set where the contract forbids it", v)
			}
			if tc.wantSet && v != tc.wantJSON {
				t.Fatalf("EA_TOOLCHAIN_JSON=%q, want %q", v, tc.wantJSON)
			}
		})
	}
}

// TestToolchainGateRidesTaskConfigJSON: the message-v1 toolchain_gate field
// decodes into TaskConfig verbatim (raw passthrough, lifecycle never
// interprets) and omits cleanly when absent.
func TestToolchainGateRidesTaskConfigJSON(t *testing.T) {
	const raw = `{"task_id":"` + taskIDValid + `","agent_ref":"a","behavioral_spec":"b",` +
		`"repo_target":"r","requester":"m","executor":"coder",` +
		`"toolchain_gate":[{"version":"1","build":"b","test":"t","lint":"l"}]}`
	var cfg taskconfig.TaskConfig
	if err := json.Unmarshal([]byte(raw), &cfg); err != nil {
		t.Fatalf("decode: %v", err)
	}
	if len(cfg.ToolchainGate) == 0 || !strings.Contains(string(cfg.ToolchainGate), `"build":"b"`) {
		t.Fatalf("toolchain_gate not carried verbatim: %s", cfg.ToolchainGate)
	}
	// compacted copy must equal the single-line projection spawnEnv emits
	v, err := toolchainEnvJSON("coder", cfg.ToolchainGate)
	if err != nil {
		t.Fatalf("toolchainEnvJSON: %v", err)
	}
	if v != `[{"version":"1","build":"b","test":"t","lint":"l"}]` {
		t.Fatalf("compact = %q", v)
	}
	// absent field → nil raw → unset
	var empty taskconfig.TaskConfig
	if err := json.Unmarshal([]byte(`{"task_id":"`+taskIDValid+`","agent_ref":"a","behavioral_spec":"b","repo_target":"r","requester":"m"}`), &empty); err != nil {
		t.Fatalf("decode: %v", err)
	}
	if v, err := toolchainEnvJSON("coder", empty.ToolchainGate); err != nil || v != "" {
		t.Fatalf("absent gate produced %q (err %v)", v, err)
	}
}

// TestDeliverableEnvHermesOnly (O1): the deliverable write token reaches the
// hermes executor only; the coder executor never sees it.
func TestDeliverableEnvHermesOnly(t *testing.T) {
	s := testService(t)
	s.m3Env["DELIVERABLE_REPO_URL"] = "https://dev.azure.com/o/p/_git/r"
	s.m3Env["DELIVERABLE_WRITE_TOKEN"] = "w"
	cfg := taskconfig.TaskConfig{TaskID: taskIDValid, AgentRef: "repos/catalog#agents/x",
		BehavioralSpec: "brief", RepoTarget: "repos/proj", Requester: "m"}
	for _, ex := range []string{"hermes", "coder"} {
		env, err := s.spawnEnv(cfg, ex)
		if err != nil {
			t.Fatalf("%s: spawnEnv: %v", ex, err)
		}
		_, hasTok := findEnv(env, "DELIVERABLE_WRITE_TOKEN")
		_, hasURL := findEnv(env, "DELIVERABLE_REPO_URL")
		if want := ex == "hermes"; hasTok != want || hasURL != want {
			t.Fatalf("%s: DELIVERABLE_* present=%v/%v, want %v", ex, hasTok, hasURL, want)
		}
	}
}
