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

package workflow

import (
	"context"
	"errors"
	"testing"

	"go.temporal.io/sdk/activity"
	"go.temporal.io/sdk/testsuite"

	"github.com/ephemeral-agents/ea/services/lifecycle/internal/taskconfig"
)

func testCfg() taskconfig.TaskConfig {
	return taskconfig.TaskConfig{TaskID: "t001", AgentRef: "a", BehavioralSpec: "b", RepoTarget: "r", Requester: "m", TTLS: 60}
}

// estate D-28: when executes_activity fails every attempt (e.g. /spawn hangs),
// the workflow must publish a failed response before returning the error.
func TestTaskWorkflow_FailurePublishesResponse(t *testing.T) {
	var s testsuite.WorkflowTestSuite
	env := s.NewTestWorkflowEnvironment()
	execCalls, published := 0, []taskconfig.Response{}
	env.RegisterActivityWithOptions(func(ctx context.Context, c taskconfig.TaskConfig) (taskconfig.Response, error) {
		execCalls++
		return taskconfig.Response{}, errors.New("spawn: context deadline exceeded")
	}, activity.RegisterOptions{Name: "executes_activity"})
	env.RegisterActivityWithOptions(func(ctx context.Context, c taskconfig.TaskConfig) (taskconfig.Response, error) {
		r := c.Response(taskconfig.StatusFailed, "x")
		published = append(published, r)
		return r, nil
	}, activity.RegisterOptions{Name: "publish_failure_activity"})

	env.ExecuteWorkflow(TaskWorkflow, testCfg())
	if !env.IsWorkflowCompleted() || env.GetWorkflowError() == nil {
		t.Fatal("workflow must still end in error")
	}
	if execCalls != 2 {
		t.Fatalf("executes_activity retry policy: want 2 attempts, got %d", execCalls)
	}
	if len(published) != 1 || published[0].TaskID != "t001" || published[0].Status != taskconfig.StatusFailed {
		t.Fatalf("want exactly one failed response for t001, got %+v", published)
	}
}

func TestTaskWorkflow_SuccessDoesNotPublishFailure(t *testing.T) {
	var s testsuite.WorkflowTestSuite
	env := s.NewTestWorkflowEnvironment()
	failures := 0
	env.RegisterActivityWithOptions(func(ctx context.Context, c taskconfig.TaskConfig) (taskconfig.Response, error) {
		return c.Response(taskconfig.StatusComplete, "x"), nil
	}, activity.RegisterOptions{Name: "executes_activity"})
	env.RegisterActivityWithOptions(func(ctx context.Context, c taskconfig.TaskConfig) (taskconfig.Response, error) {
		failures++
		return taskconfig.Response{}, nil
	}, activity.RegisterOptions{Name: "publish_failure_activity"})

	env.ExecuteWorkflow(TaskWorkflow, testCfg())
	if err := env.GetWorkflowError(); err != nil {
		t.Fatalf("unexpected error: %v", err)
	}
	if failures != 0 {
		t.Fatal("success path must not publish a failure response")
	}
}
