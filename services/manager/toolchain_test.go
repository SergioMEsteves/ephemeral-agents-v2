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

// ADR-0014 toolchain consumption: table-driven tests for the manifest-list
// schema bound into the package envelope at proposal acceptance.

import (
	"encoding/json"
	"strings"
	"testing"
)

// validBlock is a fully-declared toolchain block (valid single block).
var validBlock = ToolchainBlock{
	Version: "1.22.5",
	Lint:    "lint ./...",
	Build:   "build ./...",
	Test:    "test ./...",
}

func TestBindToolchain(t *testing.T) {
	tests := []struct {
		name     string
		executor string
		gate     ToolchainGate
		wantNil  bool  // envelope must NOT carry toolchain_gate
		wantBind bool  // envelope MUST carry toolchain_gate (when gate configured)
	}{
		{
			name:     "coder + valid single block → bound",
			executor: ExecutorCoder,
			gate:     ToolchainGate{validBlock},
			wantNil:  false,
			wantBind: true,
		},
		{
			name:     "coder + valid multi-block list → whole list bound",
			executor: ExecutorCoder,
			gate: ToolchainGate{
				validBlock,
				{Version: "3.11.0", Build: "build2 ./...", Test: "test2 ./..."},
			},
			wantNil:  false,
			wantBind: true,
		},
		{
			name:     "coder + empty declaration → nothing bound (pre-ADR-0014 manifest)",
			executor: ExecutorCoder,
			gate:     nil,
			wantNil:  true,
			wantBind: false,
		},
		{
			// D-tool-boundary: hermes ignores toolchain commands entirely —
			// even a fully configured gate never reaches the envelope.
			name:     "hermes executor → toolchain ignored",
			executor: ExecutorHermes,
			gate:     ToolchainGate{validBlock},
			wantNil:  true,
			wantBind: false,
		},
		{
			name:     "unrecognized executor class → toolchain ignored (hermes-class)",
			executor: "m3-stub",
			gate:     ToolchainGate{validBlock},
			wantNil:  true,
			wantBind: false,
		},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			msg := TaskMessage{
				TaskID:         "0f0f0f0f-0f0f-4f0f-8f0f-0f0f0f0f0f0f",
				AgentRef:       "repo#folder",
				BehavioralSpec: "spec",
				RepoTarget:     "repo",
				Requester:      "requester",
			}
			bound, err := BindToolchain(msg, tt.executor, tt.gate)
			if err != nil {
				t.Fatalf("BindToolchain: unexpected error: %v", err)
			}
			if tt.wantNil && bound.ToolchainGate != nil {
				t.Fatalf("toolchain_gate bound where the contract forbids it: %+v", bound.ToolchainGate)
			}
			if tt.wantBind {
				if len(bound.ToolchainGate) != len(tt.gate) {
					t.Fatalf("toolchain_gate blocks = %d, want %d", len(bound.ToolchainGate), len(tt.gate))
				}
				if err := bound.Validate(); err != nil {
					t.Fatalf("bound envelope failed schema validation: %v", err)
				}
			}
		})
	}
}

func TestBindToolchainIncompleteGateRejected(t *testing.T) {
	tests := []struct {
		name    string
		gate    ToolchainGate
		wantErr string
	}{
		{
			name:    "missing pinned version → reject",
			gate:    ToolchainGate{{Build: "b", Test: "t"}},
			wantErr: "toolchain_gate[0].version",
		},
		{
			name:    "missing build → reject",
			gate:    ToolchainGate{{Version: "1.0.0", Test: "t"}},
			wantErr: "toolchain_gate[0].build",
		},
		{
			name:    "missing test → reject",
			gate:    ToolchainGate{{Version: "1.0.0", Build: "b"}},
			wantErr: "toolchain_gate[0].test",
		},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			_, err := BindToolchain(TaskMessage{}, ExecutorCoder, tt.gate)
			if err == nil || !strings.Contains(err.Error(), tt.wantErr) {
				t.Fatalf("error = %v, want it to name %s", err, tt.wantErr)
			}
		})
	}
}

func TestParseToolchainEnv(t *testing.T) {
	tests := []struct {
		name    string
		raw     string
		wantLen int
		wantErr bool
	}{
		{name: "empty env → no gate", raw: "", wantLen: 0},
		{name: "valid single block", raw: `[{"version":"1.22.5","build":"build ./...","test":"test ./..."}]`, wantLen: 1},
		{name: "valid multi-block list", raw: `[{"version":"1.22.5","lint":"l","build":"b","test":"t"},{"version":"3.11.0","build":"b2","test":"t2"}]`, wantLen: 2},
		{name: "lint absent → valid (warn-only path)", raw: `[{"version":"1.22.5","build":"b","test":"t"}]`, wantLen: 1},
		{name: "malformed JSON", raw: `[{`, wantErr: true},
		{name: "missing pinned version", raw: `[{"build":"b","test":"t"}]`, wantErr: true},
		{name: "empty blocks list → no gate", raw: `[]`, wantLen: 0},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			gate, err := ParseToolchainEnv(tt.raw)
			if tt.wantErr {
				if err == nil {
					t.Fatalf("expected error for %s, got nil", tt.raw)
				}
				return
			}
			if err != nil {
				t.Fatalf("unexpected error: %v", err)
			}
			if len(gate) != tt.wantLen {
				t.Fatalf("gate length = %d, want %d", len(gate), tt.wantLen)
			}
		})
	}
}

func TestToolchainGateMarshalStrict(t *testing.T) {
	// Coder task: the bound gate rides the wire as toolchain_gate.
	msg := TaskMessage{
		TaskID:         "0f0f0f0f-0f0f-4f0f-8f0f-0f0f0f0f0f0f",
		AgentRef:       "repo#folder",
		BehavioralSpec: "spec",
		RepoTarget:     "repo",
		Requester:      "requester",
	}
	bound, err := BindToolchain(msg, ExecutorCoder, ToolchainGate{validBlock})
	if err != nil {
		t.Fatalf("BindToolchain: %v", err)
	}
	wire, err := bound.MarshalStrict()
	if err != nil {
		t.Fatalf("MarshalStrict with bound gate: %v", err)
	}
	var probe map[string]any
	if err := json.Unmarshal(wire, &probe); err != nil {
		t.Fatalf("wire not JSON: %v", err)
	}
	if _, ok := probe["toolchain_gate"]; !ok {
		t.Fatal("toolchain_gate absent from the coder envelope")
	}

	// Hermes task: same configuration, the field must not appear on the wire.
	hermesBound, err := BindToolchain(msg, ExecutorHermes, ToolchainGate{validBlock})
	if err != nil {
		t.Fatalf("BindToolchain (hermes): %v", err)
	}
	hermesWire, err := hermesBound.MarshalStrict()
	if err != nil {
		t.Fatalf("MarshalStrict (hermes): %v", err)
	}
	if strings.Contains(string(hermesWire), "toolchain_gate") {
		t.Fatal("toolchain_gate present on a hermes-class envelope — D-tool-boundary violated")
	}
}

func TestToolchainGateValidateErrorNamesField(t *testing.T) {
	tests := []struct {
		name    string
		raw     string
		wantErr string
	}{
		{
			name:    "empty pinned version → reject, naming the field",
			raw:     `[{"version":"","build":"b","test":"t"}]`,
			wantErr: "toolchain_gate[0].version",
		},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			_, err := ParseToolchainEnv(tt.raw)
			if err == nil || !strings.Contains(err.Error(), tt.wantErr) {
				t.Fatalf("error = %v, want it to name %s", err, tt.wantErr)
			}
		})
	}
}
