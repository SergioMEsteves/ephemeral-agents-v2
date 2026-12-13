package main

// Tests for the executor/definition contract (hydration-requirement gate):
// the claude-coder executor is brief-only, so a hydration-dependent agent
// definition routed to it must be rejected deterministically. Strictness
// mirrors the catalog-consumption contract (EA_STRICT_CATALOG): explicit
// classifications always enforce; pre-classification clones warn-and-proceed
// unless strict (ADR-0008 §3).

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

// hydrationFixture builds a temp catalog dir whose agent folder carries the
// hermes-ephemeral hydration profile (persona.md + skill-and-tools.md +
// behavioral-spec.md) exactly when hydrated is true.
func hydrationFixture(t *testing.T, folder string, hydrated bool) string {
	t.Helper()
	dir := t.TempDir()
	if folder == "" {
		return dir
	}
	if err := os.MkdirAll(filepath.Join(dir, folder), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dir, folder, "behavioral-spec.md"), []byte("spec"), 0o644); err != nil {
		t.Fatal(err)
	}
	if hydrated {
		for _, f := range []string{"persona.md", "skill-and-tools.md"} {
			if err := os.WriteFile(filepath.Join(dir, folder, f), []byte("persona"), 0o644); err != nil {
				t.Fatal(err)
			}
		}
	}
	return dir
}

func TestCheckExecutorHydration(t *testing.T) {
	tests := []struct {
		name      string
		executor  string
		folder    string // "" = no catalog folder (brief-appropriate entry)
		hydrated  bool
		classify  string // consumption value: "runtime", "persona", or "" (older clone)
		strict    string // EA_STRICT_CATALOG value: "" (off) or "true"
		wantErr   bool
		wantWarn  bool
		errSubstr string
	}{
		{
			name:     "hermes executor + hydration-dependent ref → accept",
			executor: ExecutorHermes,
			folder:   "ephemeral-org/eph-backend-engineer",
			hydrated: true,
			classify: "runtime",
			wantErr:  false,
		},
		{
			name:     "hermes executor (unset EA_EXECUTOR_DEFAULT) + hydration-dependent ref → accept",
			executor: "",
			folder:   "ephemeral-org/eph-backend-engineer",
			hydrated: true,
			classify: "runtime",
			wantErr:  false,
		},
		{
			name:     "coder executor + hydration-dependent ref → reject",
			executor: ExecutorCoder,
			folder:   "ephemeral-org/eph-backend-engineer",
			hydrated: true,
			classify: "runtime",
			wantErr:  true,
			errSubstr: "requires definition hydration; coder executor is brief-only",
		},
		{
			name:     "coder executor + brief-appropriate ref (no persona profile) → accept",
			executor: ExecutorCoder,
			folder:   "agents/backend-coder",
			hydrated: false,
			classify: "runtime",
			wantErr:  false,
		},
		{
			name:     "coder executor + pre-classification clone, hydration profile present, lenient → warn and proceed",
			executor: ExecutorCoder,
			folder:   "agents/legacy",
			hydrated: true,
			classify: "",
			strict:   "",
			wantWarn: true,
			wantErr:  false,
		},
		{
			name:      "coder executor + pre-classification clone, hydration profile present, strict → reject",
			executor:  ExecutorCoder,
			folder:    "agents/legacy",
			hydrated:  true,
			classify:  "",
			strict:    "true",
			wantErr:   true,
			errSubstr: "requires definition hydration; coder executor is brief-only",
		},
	}

	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			if tt.strict != "" {
				t.Setenv(EnvStrictCatalog, tt.strict)
			} else {
				t.Setenv(EnvStrictCatalog, "")
			}
			dir := hydrationFixture(t, tt.folder, tt.hydrated)
			agent := testAgent()
			agent.Folder = tt.folder
			agent.Consumption = tt.classify
			warn, err := checkExecutorHydration(tt.executor, agent, hydrationDependent(dir, agent))
			if tt.wantErr != (err != nil) {
				t.Fatalf("checkExecutorHydration() err = %v, wantErr %v", err, tt.wantErr)
			}
			if tt.wantWarn != warn {
				t.Fatalf("checkExecutorHydration() warn = %v, wantWarn %v", warn, tt.wantWarn)
			}
			if tt.wantErr && !strings.Contains(err.Error(), tt.errSubstr) {
				t.Fatalf("error %q should name the reason %q", err, tt.errSubstr)
			}
			if tt.wantErr && !strings.Contains(err.Error(), agent.Ref) {
				t.Fatalf("error %q should name the agent_ref %q", err, agent.Ref)
			}
		})
	}
}

// The hydration evidence must match the hermes-ephemeral boot contract:
// the full profile present → dependent; any file missing → brief-appropriate.
func TestHydrationDependent(t *testing.T) {
	full := hydrationFixture(t, "ephemeral-org/eph-backend-engineer", true)
	agent := testAgent()
	agent.Folder = "ephemeral-org/eph-backend-engineer"
	if !hydrationDependent(full, agent) {
		t.Error("folder with the full hydration profile must be hydration-dependent")
	}

	partial := hydrationFixture(t, "agents/backend-coder", false)
	coderAgent := testAgent()
	coderAgent.Folder = "agents/backend-coder"
	if hydrationDependent(partial, coderAgent) {
		t.Error("folder without the hydration profile must be brief-appropriate")
	}

	if hydrationDependent(full, AgentIndexEntry{Folder: ""}) {
		t.Error("entry with no folder must not be hydration-dependent")
	}
}
