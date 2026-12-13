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

// ADR-0014 — Executor Toolchains: manager consumption (D-tool-boundary +
// D-tool-gate).
//
// The project's manifest (project.yaml, ADR-0007) declares a `toolchains`
// LIST (OQ-T1 ruling: list from day one) of blocks — version pin, packages,
// and the exact build/test/lint commands. Declarative strings all the way
// down: this file contains no language names and no per-language branches;
// every field is an opaque string consumed, not understood.
//
// The manager does not build (ADR-0014 §8) — but the coder executor is
// brief-only: the ONLY toolchain knowledge it ever gets is what the task
// message carries. At proposal acceptance the manager therefore binds the
// project's declared gate commands into the package envelope
// (TaskMessage.ToolchainGate) deterministically, so the executor's
// pre-push gate runs the same strings the manifest declared.
//
// Configuration seam: EA_TOOLCHAIN_JSON — the onboarding/image layer (the
// consumer of project.yaml per ADR-0007) projects the validated manifest
// list into this env var for the manager container. Absent/empty = no
// toolchain declared; the envelope stays free of the field.
//
// D-tool-boundary: ONLY the coder class receives the binding. The hermes
// executor hydrates its own environment and owns its post-flight — a
// configured toolchain is IGNORED for it, and the message never carries
// the field (one deterministic rule, one place: BindToolchain).

import (
	"encoding/json"
	"fmt"
)

// EnvToolchainJSON carries the project's declared toolchain blocks into the
// manager (JSON array; the onboarding layer projects them from
// project.yaml). Empty = the project declares no toolchain.
const EnvToolchainJSON = "EA_TOOLCHAIN_JSON"

// ToolchainBlock is one `toolchains` list entry from project.yaml. Fields
// mirror the manifest schema (ADR-0014 §3/OQ-T1): version + build/test are
// required; lint is optional (OQ-T3: warn-only at the gate). No language
// name — the version/packages semantics belong to the image layer, which
// projects the full list including packages into its own config; the
// envelope carries only what the entrypoint gate executes.
type ToolchainBlock struct {
	Version string `json:"version"` // the exact pin (opaque)
	Lint    string `json:"lint,omitempty"`  // optional: warn-only at the gate
	Build   string `json:"build"`           // required: blocks the push
	Test    string `json:"test"`            // required: blocks the push
}

// ToolchainGate is the manager-side projection of the manifest's
// `toolchains` list; it serializes into the message's optional
// `toolchain_gate` field (additive-only evolution, documented in
// schemas/message-v1.json).
type ToolchainGate []ToolchainBlock

// Validate enforces the manifest rules deterministically, naming the
// offending field (the manager re-checks what the onboarding validator
// checked — a misconfigured manager fails at boot/compose, not at the
// gate). Empty gate is valid (the field is additive-optional).
func (g ToolchainGate) Validate() error {
	for i, tc := range g {
		if tc.Version == "" {
			return fmt.Errorf("toolchain_gate[%d].version empty — pinned version required (D-tool-pin)", i)
		}
		if tc.Build == "" {
			return fmt.Errorf("toolchain_gate[%d].build empty — commands.build is a required plain string", i)
		}
		if tc.Test == "" {
			return fmt.Errorf("toolchain_gate[%d].test empty — commands.test is a required plain string", i)
		}
	}
	return nil
}

// ParseToolchainEnv decodes the EA_TOOLCHAIN_JSON projection of the
// manifest list. Empty raw → nil gate (no toolchain declared; the envelope
// stays clean). Malformed JSON or a block missing a required field is a
// deterministic error naming the field.
func ParseToolchainEnv(raw string) (ToolchainGate, error) {
	if raw == "" {
		return nil, nil
	}
	var gate ToolchainGate
	if err := json.Unmarshal([]byte(raw), &gate); err != nil {
		return nil, fmt.Errorf("%s: %w", EnvToolchainJSON, err)
	}
	if err := gate.Validate(); err != nil {
		return nil, err
	}
	return gate, nil
}

// BindToolchain binds the declared gate into the package envelope at
// proposal acceptance — deterministically, and ONLY for the coder
// executor (D-tool-boundary): hermes-class executors ignore the toolchain
// declaration entirely (their post-flight is their own contract) and the
// envelope never gains the field for them. A coder task with no declared
// toolchain binds nothing (pre-ADR-0014 manifest = pre-ADR-0014 behavior).
func BindToolchain(msg TaskMessage, executor string, gate ToolchainGate) (TaskMessage, error) {
	if executor != ExecutorCoder {
		return msg, nil // hermes: hydration contract; toolchain ignored
	}
	if len(gate) == 0 {
		return msg, nil // nothing declared — nothing bound
	}
	if err := gate.Validate(); err != nil {
		return msg, err
	}
	msg.ToolchainGate = gate
	return msg, nil
}
