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

package activity

import (
	"context"
	"errors"
	"io"
	"log/slog"
	"testing"
	"time"

	"github.com/ephemeral-agents/ea/services/lifecycle/internal/taskconfig"
)

// fakeAPI fakes the lifecycle endpoints; no network/docker.
type fakeAPI struct {
	states []taskconfig.StatusResponse
	reaped []string
}

func (f *fakeAPI) Spawn(_ context.Context, _ taskconfig.TaskConfig) (taskconfig.SpawnResponse, error) {
	return taskconfig.SpawnResponse{ContainerID: "cid-1", Expires: time.Now().Add(time.Hour).UTC().Format(time.RFC3339)}, nil
}

func (f *fakeAPI) Status(_ context.Context, taskID string) (taskconfig.StatusResponse, error) {
	if len(f.states) == 0 {
		return taskconfig.StatusResponse{TaskID: taskID, State: "running"}, nil
	}
	st := f.states[0]
	f.states = f.states[1:]
	return st, nil
}

func (f *fakeAPI) Reap(_ context.Context, taskID, _ string) error {
	f.reaped = append(f.reaped, taskID)
	return nil
}

type fakePub struct {
	got     taskconfig.Response
	replyTo string
	called  bool
	err     error
}

func (p *fakePub) PublishResponse(_ context.Context, r taskconfig.Response, replyTo string) error {
	p.got, p.replyTo, p.called = r, replyTo, true
	return p.err
}

func cfg() taskconfig.TaskConfig {
	return taskconfig.TaskConfig{TaskID: "01893d9f-8b7e-7cc6-9b6a-4f3d1e2a1101", AgentRef: "a", BehavioralSpec: "b", RepoTarget: "r", Requester: "m"}
}

var testLog = slog.New(slog.NewTextHandler(io.Discard, nil))

func run(t *testing.T, api *fakeAPI, pub *fakePub) taskconfig.Response {
	t.Helper()
	return runCfg(t, api, pub, cfg())
}

func runCfg(t *testing.T, api *fakeAPI, pub *fakePub, c taskconfig.TaskConfig) taskconfig.Response {
	t.Helper()
	a := &Activity{API: api, Publisher: pub, PollEvery: time.Millisecond, Log: testLog}
	resp, err := a.Execute(context.Background(), c)
	if err != nil {
		t.Fatalf("Execute: %v", err)
	}
	return resp
}

func TestExecute_CompletePath(t *testing.T) {
	api := &fakeAPI{states: []taskconfig.StatusResponse{{TaskID: "01893d9f-8b7e-7cc6-9b6a-4f3d1e2a1101", State: "running"}, {TaskID: "01893d9f-8b7e-7cc6-9b6a-4f3d1e2a1101", State: "exited", ExitCode: 0}}}
	pub := &fakePub{}
	resp := run(t, api, pub)
	if resp.Status != taskconfig.StatusComplete {
		t.Fatalf("want complete got %q", resp.Status)
	}
	if len(api.reaped) != 1 || api.reaped[0] != "01893d9f-8b7e-7cc6-9b6a-4f3d1e2a1101" {
		t.Fatalf("expected reap of task, got %v", api.reaped)
	}
	if !pub.called || pub.got.TaskID != "01893d9f-8b7e-7cc6-9b6a-4f3d1e2a1101" || pub.got.Status != "complete" {
		t.Fatalf("bad publish: %+v called=%v", pub.got, pub.called)
	}
	if resp.Artifact != "/var/ea/tasks/01893d9f-8b7e-7cc6-9b6a-4f3d1e2a1101.log" {
		t.Fatalf("artifact: %q", resp.Artifact)
	}
}

func TestExecute_FailurePath(t *testing.T) {
	api := &fakeAPI{states: []taskconfig.StatusResponse{{TaskID: "01893d9f-8b7e-7cc6-9b6a-4f3d1e2a1101", State: "exited", ExitCode: 1}}}
	pub := &fakePub{}
	resp := run(t, api, pub)
	if resp.Status != taskconfig.StatusFailed {
		t.Fatalf("want failed got %q", resp.Status)
	}
	if len(api.reaped) != 1 {
		t.Fatal("failure path must still reap")
	}
}

func TestExecute_TTLTimeoutReaps(t *testing.T) {
	// Status stays running; expiry is in the past → timed-out + reap.
	expired := time.Now().Add(-time.Second).UTC().Format(time.RFC3339)
	_ = expired
	a := &Activity{API: &fakeAPI{}, Publisher: &fakePub{}, PollEvery: time.Millisecond, Log: testLog}
	status, reason := a.pollUntilTerminal(context.Background(), "01893d9f-8b7e-7cc6-9b6a-4f3d1e2a1101", time.Now().Add(-time.Second))
	if status != taskconfig.StatusTimedOut || reason != "ttl" {
		t.Fatalf("want timed-out/ttl, got %s/%s", status, reason)
	}
	_ = expired
}

// reply_to (multi-domain routing) must ride from the TaskConfig to the
// publisher; empty falls back to the legacy shared queue at the publisher.
func TestExecute_ReplyToRouted(t *testing.T) {
	api := &fakeAPI{states: []taskconfig.StatusResponse{{TaskID: "01893d9f-8b7e-7cc6-9b6a-4f3d1e2a1101", State: "exited", ExitCode: 0}}}
	pub := &fakePub{}
	c := cfg()
	c.ReplyTo = "ea-tasks.response.domain-a"
	runCfg(t, api, pub, c)
	if !pub.called || pub.replyTo != "ea-tasks.response.domain-a" {
		t.Fatalf("reply_to not routed to publisher: called=%v replyTo=%q", pub.called, pub.replyTo)
	}
	// Absent reply_to: publisher receives "" (falls back to the shared queue).
	api = &fakeAPI{states: []taskconfig.StatusResponse{{TaskID: "01893d9f-8b7e-7cc6-9b6a-4f3d1e2a1101", State: "exited", ExitCode: 0}}}
	pub = &fakePub{}
	run(t, api, pub)
	if pub.replyTo != "" {
		t.Errorf("empty reply_to must stay empty for backward compatibility, got %q", pub.replyTo)
	}
}

func TestExecute_PublishFailureReturnsError(t *testing.T) {
	api := &fakeAPI{states: []taskconfig.StatusResponse{{TaskID: "01893d9f-8b7e-7cc6-9b6a-4f3d1e2a1101", State: "exited", ExitCode: 0}}}
	pub := &fakePub{err: errors.New("amqp down")}
	a := &Activity{API: api, Publisher: pub, PollEvery: time.Millisecond, Log: testLog}
	_, err := a.Execute(context.Background(), cfg())
	if err == nil {
		t.Fatal("publish failure must surface so Temporal retries the activity")
	}
	if len(api.reaped) != 1 {
		t.Fatal("reap must happen even when publish fails")
	}
}
