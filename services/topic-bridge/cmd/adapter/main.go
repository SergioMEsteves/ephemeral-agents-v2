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

// Command adapter is the M1 RabbitMQ -> Temporal topic bridge.
//
// Correctness contract (M1 installation doc §1):
//  1. QoS(prefetch=1), manual ack.
//  2. Consume the durable queue bound to the agent.tasks topic exchange.
//  3. Validate each message against schemas/message-v1.json; invalid ->
//     publish to the DLQ with the failure reason, then ack (never requeue).
//  4. Valid -> client.StartWorkflow with WorkflowID = task_id and
//     WorkflowIDReusePolicy=AllowDuplicate; on ErrWorkflowExecutionAlreadyExists
//     ack (idempotent duplicate); otherwise ack only after start is confirmed.
package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"log"
	"os"
	"os/signal"
	"regexp"
	"strconv"
	"syscall"
	"time"

	amqp "github.com/rabbitmq/amqp091-go"
	enumspb "go.temporal.io/api/enums/v1"
	"go.temporal.io/api/workflowservice/v1"
	"go.temporal.io/sdk/client"
	"go.temporal.io/sdk/temporal"
)

// Env var names per the M1 compose block.
const (
	envRabbitMQURL   = "RABBITMQ_URL"   // e.g. amqp://ea:***@rabbitmq:5672/
	envTemporalAddr  = "TEMPORAL_ADDR"  // e.g. temporal:7233
	envTemporalNS    = "TEMPORAL_NAMESPACE" // optional, default "default"
	envTasksExchange = "TASKS_EXCHANGE" // agent.tasks
	envTasksQueue    = "TASKS_QUEUE"    // agent.tasks.durable
	envDLQQueue      = "DLQ_QUEUE"      // agent.tasks.dlq
	// estate D-40: cap on concurrently running TaskWorkflows. 0/unset =
	// unlimited (upstream behaviour). With a cap, excess tasks stay in the
	// x-max-priority queue, so message priority decides which starts next.
	envMaxConcurrent = "EA_MAX_CONCURRENT_TASKS"
)

// TaskWorkflow is the workflow started per valid task message (M1 doc §1 step 4).
const TaskWorkflow = "TaskWorkflow"

// DLQ reason header/property key for rejected messages.
const dlqReasonHeader = "x-reject-reason"

// TaskMessage mirrors schemas/message-v1.json.
// additionalProperties=false and required-field checks live in ValidateTaskMessage.
type TaskMessage struct {
	TaskID         string `json:"task_id"`
	AgentRef       string `json:"agent_ref"`
	BehavioralSpec string `json:"behavioral_spec"`
	RepoTarget     string `json:"repo_target"`
	Requester      string `json:"requester"`
	TTLS           *int64 `json:"ttl_s,omitempty"`
	// Optional additive fields (message-v1). Executor reaches the lifecycle's
	// TaskConfig.Executor (estate D-40); priority is broker-level only.
	Priority     string `json:"priority,omitempty"`
	ApprovalHash string `json:"approval_hash,omitempty"`
	Executor     string `json:"executor,omitempty"`
}

var uuidRe = regexp.MustCompile(`^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$`)

var requiredStringFields = []struct {
	name string
}{
	{"task_id"}, {"agent_ref"}, {"behavioral_spec"}, {"repo_target"}, {"requester"},
}

// allowedFields mirrors the schema's `properties`; anything else is rejected
// because the schema says additionalProperties: false.
var allowedFields = map[string]bool{
	"task_id": true, "agent_ref": true, "behavioral_spec": true,
	"repo_target": true, "requester": true, "ttl_s": true,
	// additive-optional fields already in schemas/message-v1.json (M1 priority /
	// approval_hash; estate D-40 executor). Before D-40 the bridge DLQ'd any
	// message carrying them.
	"priority": true, "approval_hash": true, "executor": true,
}

var enumFields = map[string]map[string]bool{
	"priority": {"high": true, "normal": true, "low": true},
	"executor": {"hermes": true, "coder": true},
}

var hashRe = regexp.MustCompile(`^[0-9a-f]{64}$`)

// ValidateTaskMessage validates a raw message body against schemas/message-v1.json
// exactly: required task_id (UUID format), agent_ref, behavioral_spec, repo_target,
// requester; optional ttl_s integer >= 1; additionalProperties=false.
// Returns "" when valid, otherwise the failure reason.
func ValidateTaskMessage(body []byte) string {
	var raw map[string]json.RawMessage
	if err := json.Unmarshal(body, &raw); err != nil {
		return fmt.Sprintf("invalid JSON: %v", err)
	}

	for k := range raw {
		if !allowedFields[k] {
			return fmt.Sprintf("additional property %q not allowed (additionalProperties=false)", k)
		}
	}

	var m TaskMessage
	if err := json.Unmarshal(body, &m); err != nil {
		return fmt.Sprintf("invalid message shape: %v", err)
	}

	for _, f := range requiredStringFields {
		v, ok := raw[f.name]
		if !ok || len(v) == 0 || string(v) == "null" {
			return fmt.Sprintf("missing required field %q", f.name)
		}
		var s string
		if err := json.Unmarshal(v, &s); err != nil {
			return fmt.Sprintf("field %q must be a string", f.name)
		}
	}

	if !uuidRe.MatchString(m.TaskID) {
		return fmt.Sprintf("task_id %q is not a valid UUID", m.TaskID)
	}

	if v, ok := raw["ttl_s"]; ok {
		var n json.Number
		if err := json.Unmarshal(v, &n); err != nil {
			return "ttl_s must be an integer"
		}
		ttl, err := n.Int64()
		if err != nil {
			return "ttl_s must be an integer"
		}
		if ttl < 1 {
			return fmt.Sprintf("ttl_s=%d is below the schema minimum of 1", ttl)
		}
	}

	for name, enum := range enumFields {
		if v, ok := raw[name]; ok {
			var s string
			if err := json.Unmarshal(v, &s); err != nil || !enum[s] {
				return fmt.Sprintf("field %q has a value outside its enum: %s", name, string(v))
			}
		}
	}
	if v, ok := raw["approval_hash"]; ok {
		var s string
		if err := json.Unmarshal(v, &s); err != nil || !hashRe.MatchString(s) {
			return "approval_hash must be 64 lowercase hex chars"
		}
	}

	return ""
}

// dlqPublish publishes the raw body to the DLQ with the rejection reason as a
// message header. Returns an error if the DLQ publish itself fails, in which
// case the caller must NOT ack (the message will be redelivered).
func dlqPublish(ch *amqp.Channel, dlq, reason string, body []byte) error {
	return ch.PublishWithContext(context.Background(),
		"", // default exchange -> direct publish to queue by name
		dlq,
		false, // mandatory
		false, // immediate
		amqp.Publishing{
			ContentType:  "application/json",
			DeliveryMode: amqp.Persistent,
			Headers:      amqp.Table{dlqReasonHeader: reason},
			Body:         body,
		})
}

// startWorkflow starts TaskWorkflow with WorkflowID = task_id.
// Returns (ackedAsDuplicate, error). Ok means the message may be acked.
func startWorkflow(ctx context.Context, tc client.Client, m TaskMessage) error {
	_, err := tc.ExecuteWorkflow(ctx, client.StartWorkflowOptions{
		ID:                       m.TaskID,
		TaskQueue:                "ea-tasks", // matches M2's worker task queue
		WorkflowIDReusePolicy:    enumspb.WORKFLOW_ID_REUSE_POLICY_ALLOW_DUPLICATE,
		WorkflowExecutionTimeout: 24 * time.Hour,
	}, TaskWorkflow, m)
	return err
}

// runningTasks counts open TaskWorkflows (visibility store).
func runningTasks(ctx context.Context, tc client.Client) (int64, error) {
	r, err := tc.CountWorkflow(ctx, &workflowservice.CountWorkflowExecutionsRequest{
		Query: `WorkflowType="TaskWorkflow" AND ExecutionStatus="Running"`,
	})
	if err != nil {
		return 0, err
	}
	return r.GetCount(), nil
}

// gate is the D-40 concurrency cap. admit returns true when the delivery may
// start now. When at capacity it holds (prefetch=1, so nothing else is
// dispatched); once capacity frees, a delivery that had to wait is requeued
// so the broker hands out the highest-priority message next, not this one.
type gate struct {
	max     int64
	started int64     // our own last count+1 (covers visibility lag)
	lastAt  time.Time // when we last started a workflow
}

func (g *gate) admit(ctx context.Context, tc client.Client, d amqp.Delivery) bool {
	if g.max <= 0 {
		return true
	}
	waited := false
	deadline := time.Now().Add(10 * time.Minute) // well under consumer_timeout (30 min)
	for {
		n, err := runningTasks(ctx, tc)
		if err != nil {
			log.Printf("concurrency gate: count failed (%v) — admitting (fail open)", err)
			return true
		}
		if time.Since(g.lastAt) < 5*time.Second && n < g.started {
			n = g.started // visibility has not caught up with our own last start
		}
		if n < g.max {
			if waited {
				log.Printf("concurrency gate: capacity free (%d/%d) — requeue delivery %d so priority picks next", n, g.max, d.DeliveryTag)
				_ = d.Nack(false, true)
				g.lastAt = time.Time{}
				return false
			}
			g.started, g.lastAt = n+1, time.Now()
			return true
		}
		if !waited {
			log.Printf("concurrency gate: %d/%d running — holding queue", n, g.max)
		}
		waited = true
		if time.Now().After(deadline) {
			_ = d.Nack(false, true)
			return false
		}
		select {
		case <-ctx.Done():
			_ = d.Nack(false, true)
			return false
		case <-time.After(5 * time.Second):
		}
	}
}

func handleMessage(ctx context.Context, ch *amqp.Channel, tc client.Client, dlq string, delivery amqp.Delivery, g *gate) {
	// 3. Validate; invalid -> DLQ with reason, then ack (never requeue).
	if reason := ValidateTaskMessage(delivery.Body); reason != "" {
		log.Printf("invalid message (delivery tag %d): %s", delivery.DeliveryTag, reason)
		if err := dlqPublish(ch, dlq, reason, delivery.Body); err != nil {
			log.Printf("DLQ publish failed (delivery tag %d kept unacked for redelivery): %v", delivery.DeliveryTag, err)
			return // no ack: broker redelivers
		}
		if err := delivery.Ack(false); err != nil {
			log.Printf("ack failed after DLQ publish: %v", err)
		}
		return
	}

	var m TaskMessage
	if err := json.Unmarshal(delivery.Body, &m); err != nil {
		// Should be unreachable after validation; treat as a poison pill.
		log.Printf("unmarshal after valid schema check failed: %v", err)
		if err := dlqPublish(ch, dlq, "post-validation unmarshal failed: "+err.Error(), delivery.Body); err != nil {
			return
		}
		_ = delivery.Ack(false)
		return
	}

	// D-40: concurrency cap (priority only matters while tasks wait in the queue).
	if !g.admit(ctx, tc, delivery) {
		return
	}

	// 4. Valid: start the workflow, ack only after the start is confirmed.
	err := startWorkflow(ctx, tc, m)
	if temporal.IsWorkflowExecutionAlreadyStartedError(err) {
		// Idempotent duplicate: ack as success.
		log.Printf("workflow already exists for task_id %s (duplicate) - acking", m.TaskID)
		if err := delivery.Ack(false); err != nil {
			log.Printf("ack failed (duplicate): %v", err)
		}
		return
	}
	if err != nil {
		// Transient failure: do NOT ack, broker redelivers; idempotency key
		// (workflow ID = task_id) makes the retry safe.
		log.Printf("StartWorkflow failed for task_id %s (left unacked): %v", m.TaskID, err)
		return
	}

	if err := delivery.Ack(false); err != nil {
		log.Printf("ack failed after workflow start for task_id %s: %v", m.TaskID, err)
	}
}

func envOr(key, def string) string {
	if v := os.Getenv(key); v != "" {
		return v
	}
	return def
}

func main() {
	log.SetFlags(log.LstdFlags | log.LUTC)

	exchange := envOr(envTasksExchange, "agent.tasks")
	queue := envOr(envTasksQueue, "agent.tasks.durable")
	dlq := envOr(envDLQQueue, "agent.tasks.dlq")
	rabbitURL := os.Getenv(envRabbitMQURL)
	temporalAddr := envOr(envTemporalAddr, "localhost:7233")
	namespace := envOr(envTemporalNS, "default")

	if rabbitURL == "" {
		log.Fatalf("%s is required", envRabbitMQURL)
	}
	g := &gate{}
	if v := os.Getenv(envMaxConcurrent); v != "" {
		n, err := strconv.ParseInt(v, 10, 64)
		if err != nil || n < 0 {
			log.Fatalf("%s=%q must be a non-negative integer", envMaxConcurrent, v)
		}
		g.max = n
	}
	log.Printf("concurrency cap: %d (0 = unlimited)", g.max)

	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGINT, syscall.SIGTERM)
	defer stop()

	// Temporal client: reconnect is handled by the SDK; fatal only on first dial.
	tc, err := client.Dial(client.Options{
		HostPort:  temporalAddr,
		Namespace: namespace,
	})
	if err != nil {
		log.Fatalf("temporal dial %s (namespace %s): %v", temporalAddr, namespace, err)
	}
	defer tc.Close()

	for { // restart: unless-stopped wrapper; reconnect to RabbitMQ forever
		if err := consumeLoop(ctx, rabbitURL, exchange, queue, dlq, tc, g); err != nil {
			log.Printf("consume loop ended: %v; reconnecting in 5s", err)
		}
		select {
		case <-ctx.Done():
			log.Println("shutdown")
			return
		case <-time.After(5 * time.Second):
		}
	}
}

func consumeLoop(ctx context.Context, rabbitURL, exchange, queue, dlq string, tc client.Client, g *gate) error {
	conn, err := amqp.Dial(rabbitURL)
	if err != nil {
		return fmt.Errorf("rabbitmq dial: %w", err)
	}
	defer conn.Close()

	ch, err := conn.Channel()
	if err != nil {
		return fmt.Errorf("channel: %w", err)
	}
	defer ch.Close()

	// 1. QoS(prefetch=1), manual ack.
	if err := ch.Qos(1, 0, false); err != nil {
		return fmt.Errorf("qos(1): %w", err)
	}

	// Durable queue; DLQ bound to the same exchange's dead routing key.
	// The tasks queue must be declared with the SAME args as the M0 topology
	// declare (ea-tasks: x-max-priority 3) — an inequivalent re-declare is
	// rejected with PRECONDITION_FAILED and the bridge can never consume.
	tasksArgs := amqp.Table{"x-max-priority": int8(3)}
	if _, err := ch.QueueDeclare(queue, true, false, false, false, tasksArgs); err != nil {
		return fmt.Errorf("queue declare %s: %w", queue, err)
	}
	if _, err := ch.QueueDeclare(dlq, true, false, false, false, nil); err != nil {
		return fmt.Errorf("queue declare %s: %w", dlq, err)
	}
	routingKey := queue // M0 binds agent.tasks.durable to agent.tasks with the queue name as key
	if err := ch.QueueBind(queue, routingKey, exchange, false, nil); err != nil {
		return fmt.Errorf("bind %s -> %s: %w", queue, exchange, err)
	}
	if err := ch.QueueBind(dlq, dlq, exchange, false, nil); err != nil {
		return fmt.Errorf("bind %s -> %s: %w", dlq, exchange, err)
	}

	deliveries, err := ch.Consume(queue, "topic-bridge", false /* manual ack */, false, false, false, nil)
	if err != nil {
		return fmt.Errorf("consume %s: %w", queue, err)
	}

	log.Printf("connected; consuming %s (exchange %s, prefetch=1, manual ack), DLQ %s", queue, exchange, dlq)

	for {
		select {
		case <-ctx.Done():
			return nil
		case d, ok := <-deliveries:
			if !ok {
				return errors.New("delivery channel closed (connection lost)")
			}
			handleMessage(ctx, ch, tc, dlq, d, g)
		}
	}
}
