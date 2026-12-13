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

// Command manager is the M5 Manager Agent on vm-xa — the persistent,
// human-facing front-of-house component (M5 install doc §1).
//
// Per request from the gateway:
//  1. git clone --depth 1 the agent roster (agent-roster; read token).
//  2. Search index.json for the agent matching the request's capability.
//  3. Locate the folder: persona + skill-and-tools + behavioral spec.
//  4. Compose the M1 task message (schemas/message-v1.json) — the manager is
//     the ONLY writer of ttl_s: max(3 × B1 boot-time p50, brief estimate) —
//     and publish it directly to the ea-tasks queue (default exchange,
//     routing key = queue name). Coexistence fix (2026-11-14): the old path
//     published to the shared agent.tasks exchange, where BOTH the first organization's bridge
//     (agent.tasks.durable) and this build's bridge (ea-tasks) are bound —
//     first WorkflowId start wins, so the first organization could execute
//     this build's tasks. Direct-to-queue publishing removes the
//     neighboring stack from the task path entirely; the capability rides
//     inside the message payload (D-routing key shape preserved for the
//     shared topic exchange).
//  5. Consume ea-tasks.response filtered by task_id → write the human
//     report (outcome + artifact pointer) to /reports/<task_id>.json.
//
// Unit tests (message_test.go) cover the pure parts: message composition +
// schema conformance, the ttl_s rule, index search, and response filtering.
package main

import (
	"context"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"log"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"sync"
	"time"

	amqp "github.com/rabbitmq/amqp091-go"
)

// pending tracks tasks this manager published, awaiting the correlated
// response on ea-tasks.response. Entries are persisted as
// <reports_dir>/<task_id>.pending (the originating request, JSON) so a
// manager restart does not lose them: newPending reloads the directory at
// boot, and take() deletes the file when the report is (or becomes)
// written. Memory stays the serving cache; the files are the record.
type pending struct {
	mu      sync.Mutex
	dir     string
	waiting map[string]TaskRequest // task_id -> originating request
}

func newPending(dir string) *pending {
	p := &pending{dir: dir, waiting: map[string]TaskRequest{}}
	entries, err := os.ReadDir(dir)
	if err != nil {
		return p // reports dir unreadable: run memory-only
	}
	for _, e := range entries {
		if filepath.Ext(e.Name()) != ".pending" {
			continue
		}
		id := strings.TrimSuffix(e.Name(), ".pending")
		b, err := os.ReadFile(filepath.Join(dir, e.Name()))
		if err != nil {
			log.Printf("pending: read %s: %v", e.Name(), err)
			continue
		}
		var req TaskRequest
		if err := json.Unmarshal(b, &req); err != nil {
			log.Printf("pending: unparsable %s — removing", e.Name())
			_ = os.Remove(filepath.Join(dir, e.Name()))
			continue
		}
		p.waiting[id] = req
	}
	if n := len(p.waiting); n > 0 {
		log.Printf("pending: reloaded %d task(s) from %s", n, dir)
	}
	return p
}

func (p *pending) add(id string, req TaskRequest) {
	p.mu.Lock()
	defer p.mu.Unlock()
	p.waiting[id] = req
	if b, err := json.Marshal(req); err == nil {
		if err := writeAtomic(filepath.Join(p.dir, id+".pending"), b); err != nil {
			log.Printf("pending: persist %s: %v (memory-only until restart)", id, err)
		}
	}
}

func (p *pending) take(id string) (TaskRequest, bool) {
	p.mu.Lock()
	defer p.mu.Unlock()
	req, ok := p.waiting[id]
	if ok {
		delete(p.waiting, id)
		_ = os.Remove(filepath.Join(p.dir, id+".pending"))
	}
	return req, ok
}

type server struct {
	cfg        config
	pending    *pending
	amqpCancel chan struct{}
}

type config struct {
	rabbitURL           string
	catalogRepo         string
	readToken           string
	tasksExchange       string
	tasksQueue          string
	responseQueue       string
	reportsDir          string
	bootP50S            int64
	briefEstS           int64
	repoTarget          string // REPO_TARGET
	repoTargetAllowlist string // REPO_TARGET_ALLOWLIST (comma-separated; empty = static only)
	toolchain           ToolchainGate // EA_TOOLCHAIN_JSON (ADR-0014; bound for coder tasks only)
	requester           string
	listen              string
	defaultExecutor     string // EA_EXECUTOR_DEFAULT (M5 §2' default hermes)
}

func loadConfig() config {
	c := config{
		rabbitURL:           getenv(EnvRabbitMQURL, "amqp://guest:guest@localhost:5672/"),
		catalogRepo:         os.Getenv(EnvAgentListRepo),
		readToken:           os.Getenv(EnvGitHubReadToken),
		tasksExchange:       getenv(EnvTasksExchange, ""),
		tasksQueue:          getenv(EnvTasksQueue, "ea-tasks"),
		responseQueue:       ResponseQueueName(os.Getenv(EnvResponseQueue), os.Getenv(EnvManagerID)),
		reportsDir:          getenv(EnvReportsDir, "/reports"),
		repoTarget:          os.Getenv(EnvRepoTarget),
		repoTargetAllowlist: os.Getenv(EnvRepoTargetAllowlist),
		requester:          getenv(EnvRequester, "desktop-engineer"),
		listen:             getenv(EnvListen, "0.0.0.0:8086"),
		defaultExecutor:    getenv(EnvDefaultExecutor, ExecutorHermes),
	}
	c.bootP50S = getInt64(EnvBootP50S, DefaultBootP50S)
	c.briefEstS = getInt64(EnvBriefEstimateS, DefaultBriefEstS)
	toolchain, err := ParseToolchainEnv(os.Getenv(EnvToolchainJSON))
	if err != nil {
		log.Fatalf("%s is malformed: %v", EnvToolchainJSON, err)
	}
	c.toolchain = toolchain
	return c
}

func getenv(k, def string) string {
	if v := os.Getenv(k); v != "" {
		return v
	}
	return def
}

func getInt64(k string, def int64) int64 {
	if v := os.Getenv(k); v != "" {
		var n int64
		if _, err := fmt.Sscan(v, &n); err == nil {
			return n
		}
		log.Printf("warn: bad %s %q — using default %d", k, v, def)
	}
	return def
}

func main() {
	cfg := loadConfig()
	if cfg.catalogRepo == "" {
		log.Fatalf("%s is required", EnvAgentListRepo)
	}
	if cfg.repoTarget == "" {
		log.Fatalf("%s is required", EnvRepoTarget)
	}
	if err := os.MkdirAll(cfg.reportsDir, 0o755); err != nil {
		log.Fatalf("reports dir %s: %v", cfg.reportsDir, err)
	}
	s := &server{cfg: cfg, pending: newPending(cfg.reportsDir), amqpCancel: make(chan struct{})}

	// The response consumer runs in its own reconnect loop: a broker drop or
	// channel close no longer silences reporting for the process's lifetime.
	// The queue is declared (durable, matching M0 §3) inside the loop so a
	// fresh broker is self-healing too.
	go s.consumeLoop()

	mux := http.NewServeMux()
	mux.HandleFunc("GET /healthz", func(w http.ResponseWriter, _ *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		fmt.Fprint(w, `{"status":"ok"}`)
	})
	mux.HandleFunc("POST /tasks", s.handleTask)
	mux.HandleFunc("GET /reports/", s.handleGetReport)

	log.Printf("manager listening on %s (exchange=%s queue=%s reports=%s)",
		cfg.listen, cfg.tasksExchange, cfg.responseQueue, cfg.reportsDir)
	if err := http.ListenAndServe(cfg.listen, mux); err != nil {
		log.Fatal(err)
	}
}

// catalogHostURL returns the tokenless https clone URL for the catalog repo.
func (c config) catalogHostURL() string {
	repo := c.catalogRepo
	if strings.HasPrefix(repo, "git@github.com:") {
		repo = "https://github.com/" + strings.TrimPrefix(repo, "git@github.com:")
	}
	repo = strings.TrimSuffix(repo, ".git")
	return repo
}

// cloneCatalog runs step 1: git clone --depth 1 of the agent roster
// into a temp dir; returns the path (caller cleans up).
//
// Credential hygiene (security review 2026-12-12): the read token is NEVER
// placed in the clone URL — a URL rides in the child process's argv, where
// any same-host process can read it from /proc/<pid>/cmdline. The token
// instead travels via GIT_CONFIG_* env (http.extraheader with a Basic
// auth header), which is readable only by the git process's own user.
func (s *server) cloneCatalog() (string, error) {
	dir, err := os.MkdirTemp("", "agent-list-")
	if err != nil {
		return "", err
	}
	url := s.cfg.catalogHostURL()
	cmd := exec.Command("git", "clone", "--depth", "1", "--quiet", url, dir)
	cmd.Env = append(os.Environ(), "GIT_ASKPASS=/bin/true", "GIT_TERMINAL_PROMPT=0")
	if s.cfg.readToken != "" {
		basic := base64.StdEncoding.EncodeToString(
			[]byte("x-access-token:" + s.cfg.readToken))
		cmd.Env = append(cmd.Env,
			"GIT_CONFIG_COUNT=1",
			"GIT_CONFIG_KEY_0=http.extraheader",
			"GIT_CONFIG_VALUE_0=Authorization: Basic "+basic,
		)
	}
	cmd.Stderr = nil
	if out, err := cmd.CombinedOutput(); err != nil {
		os.RemoveAll(dir)
		return "", fmt.Errorf("git clone of the agent catalog failed: %v: %s", err, redact(string(out), s.cfg.readToken))
	}
	return dir, nil
}

func redact(s, secret string) string {
	if secret == "" {
		return s
	}
	return strings.ReplaceAll(s, secret, "***")
}

// resolveAgent runs steps 2–3: read index.json, match capability, read the
// behavioral spec from the agent's folder (fall back to the index's spec_ref).
func resolveAgent(dir string, req TaskRequest) (AgentIndexEntry, string, error) {
	raw, err := os.ReadFile(filepath.Join(dir, "index.json"))
	if err != nil {
		return AgentIndexEntry{}, "", fmt.Errorf("reading index.json: %w", err)
	}
	idx, err := ParseAgentIndex(raw)
	if err != nil {
		return AgentIndexEntry{}, "", err
	}
	agent, err := MatchAgent(idx, req.AgentCapability)
	if err != nil {
		return AgentIndexEntry{}, "", err
	}
	// Catalog-consumption contract (ADR-0007 companion): only consumption:"runtime"
	// entries are valid work-package targets. Explicit "persona" classifications are
	// always rejected; absent classifications (older roster clones) warn and proceed
	// unless EA_STRICT_CATALOG=true, so existing signed evidence is not invalidated —
	// strict flips on at the next signed milestone.
	cls, cerr := checkConsumption(agent)
	if cerr != nil {
		if cls == consumptionUnset && getenv(EnvStrictCatalog, "false") != "true" {
			log.Printf("warn: %v (pre-classification roster clone; set %s=true to enforce)", cerr, EnvStrictCatalog)
		} else {
			return AgentIndexEntry{}, "", cerr
		}
	}
	spec := agent.SpecRef
	if b, err := os.ReadFile(filepath.Join(dir, agent.Folder, "behavioral-spec.md")); err == nil && len(strings.TrimSpace(string(b))) > 0 {
		spec = string(b)
	}
	return agent, spec, nil
}

// hydrationProfile is the catalog-file set the hermes-ephemeral executor's
// boot-time hydration contract requires for every task
// (deploy-v2/m3/hermes-ephemeral/entrypoint.sh: persona.md + skill-and-tools.md
// + behavioral-spec.md — a missing file is a malformed persona there). An
// agent whose catalog folder carries the same profile is
// hydration-dependent: its definition is only complete when an executor
// actually hydrates it from the roster.
var hydrationProfile = []string{"persona.md", "skill-and-tools.md", "behavioral-spec.md"}

// hydrationDependent reads the resolved catalog clone and reports whether
// the agent's definition is hydration-dependent (deterministic evidence,
// not a string heuristic: same file set the hermes-ephemeral entrypoint
// enforces at boot).
func hydrationDependent(catalogDir string, agent AgentIndexEntry) bool {
	if agent.Folder == "" {
		return false
	}
	for _, f := range hydrationProfile {
		if _, err := os.Stat(filepath.Join(catalogDir, agent.Folder, f)); err != nil {
			return false
		}
	}
	return true
}

// handleTask is steps 1–4 of the manager entrypoint, per gateway request.
func (s *server) handleTask(w http.ResponseWriter, r *http.Request) {
	var req TaskRequest
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 1<<20)).Decode(&req); err != nil {
		httpError(w, http.StatusBadRequest, "invalid JSON body: "+err.Error())
		return
	}
	if strings.TrimSpace(req.Title) == "" || strings.TrimSpace(req.AgentCapability) == "" || strings.TrimSpace(req.TaskBrief) == "" {
		httpError(w, http.StatusBadRequest, "title, agent_capability and task_brief are required")
		return
	}

	dir, err := s.cloneCatalog()
	if err != nil {
		// M5 §5 F2 policy: catalog unreachable ⇒ fail fast, human-visible error.
		httpError(w, http.StatusBadGateway, err.Error())
		return
	}
	defer os.RemoveAll(dir)

	agent, spec, err := resolveAgent(dir, req)
	if err != nil {
		httpError(w, http.StatusUnprocessableEntity, err.Error())
		return
	}

	// Executor/definition contract (companion to the catalog-consumption
	// check above): the coder executor is brief-only — it receives the
	// composed TASK_PROMPT + BEHAVIORAL_SPEC and never hydrates the agent
	// definition — so routing a hydration-dependent definition to it would
	// fail silently at runtime. Reject deterministically instead (fail
	// closed like the strict catalog path; pre-classification clones
	// warn-and-proceed unless EA_STRICT_CATALOG=true, mirroring ADR-0008 §3).
	if warn, herr := checkExecutorHydration(s.cfg.defaultExecutor, agent, hydrationDependent(dir, agent)); herr != nil {
		httpError(w, http.StatusUnprocessableEntity, herr.Error())
		return
	} else if warn {
		log.Printf("warn: executor-hydration: agent %q routed to the coder executor (pre-classification roster clone; set %s=true to enforce)", agent.Ref, EnvStrictCatalog)
	}

	// Brief estimate: an explicit ttl_s in the request is the engineer's
	// estimate; otherwise the configured default estimate. The manager still
	// owns the final value via the max() rule.
	est := s.cfg.briefEstS
	if req.TTLS > 0 {
		est = req.TTLS
	}
	// The manager composes the work package: located spec content + the
	// engineer's task_brief (message-v1 has no task_prompt field, so the
	// brief rides in behavioral_spec — the executor's prompt input).
	if strings.TrimSpace(req.TaskBrief) != "" {
		spec = spec + "\n\n## Work package (task brief)\n" + strings.TrimSpace(req.TaskBrief) + "\n"
	}
	agent.SpecRef = spec // the behavioral spec the manager passes through (content or spec_ref)

	// Per-request repo_target (Change 2): the request may override the static
	// REPO_TARGET, but only onto an allow-listed repo. Empty allow-list = the
	// static target is the only permitted value. Rejected with 400.
	if err := ValidateRepoTarget(req.RepoTarget, s.cfg.repoTarget, ParseRepoTargetAllowlist(s.cfg.repoTargetAllowlist)); err != nil {
		httpError(w, http.StatusBadRequest, err.Error())
		return
	}
	repoTarget := req.RepoTarget
	if repoTarget == "" {
		repoTarget = s.cfg.repoTarget
	}
	// Change 1: stamp the manager's own response queue as reply_to so the
	// lifecycle routes the response back to THIS domain manager's queue
	// (absent reply_to falls back to the shared ea-tasks.response queue).
	msg, err := ComposeTaskMessage(req, agent, s.cfg.catalogRepo, repoTarget, s.cfg.requester, s.cfg.responseQueue, s.cfg.bootP50S, est)
	if err != nil {
		httpError(w, http.StatusInternalServerError, "compose task message: "+err.Error())
		return
	}
	// ADR-0014 (D-tool-boundary): bind the project's declared toolchain
	// gate into the envelope at proposal acceptance — deterministically,
	// and ONLY for the coder executor. Hermes-class tasks ignore the
	// declaration; the envelope never carries the field for them.
	if msg, err = BindToolchain(msg, s.cfg.defaultExecutor, s.cfg.toolchain); err != nil {
		httpError(w, http.StatusUnprocessableEntity, "toolchain gate: "+err.Error())
		return
	}
	wire, err := msg.MarshalStrict()
	if err != nil {
		httpError(w, http.StatusInternalServerError, "marshal task message: "+err.Error())
		return
	}
	if err := s.publish(wire, RoutingKey(req.AgentCapability)); err != nil {
		httpError(w, http.StatusBadGateway, "publish to "+s.cfg.tasksExchange+": "+err.Error())
		return
	}
	s.pending.add(msg.TaskID, req)
	log.Printf("published task_id=%s routing_key=%s ttl_s=%d agent_ref=%s",
		msg.TaskID, RoutingKey(req.AgentCapability), *msg.TTLS, msg.AgentRef)
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(http.StatusAccepted)
	json.NewEncoder(w).Encode(map[string]any{
		"task_id": msg.TaskID, "agent_ref": msg.AgentRef, "ttl_s": *msg.TTLS,
	})
}

func (s *server) publish(body []byte, routingKey string) error {
	conn, ch, err := s.connectAMQP()
	if err != nil {
		return err
	}
	defer conn.Close()
	defer ch.Close()
	if s.cfg.tasksExchange == "" {
		// queue-direct mode: default exchange, routing key = queue name.
		// Bypasses the shared agent.tasks exchange so the first organization's
		// bridge (which binds agent.tasks.# and derives the same WorkflowId)
		// cannot race this build's tasks to first-start.
		routingKey = s.cfg.tasksQueue
	} else {
		if err := ch.ExchangeDeclarePassive(s.cfg.tasksExchange, "topic", true, false, false, false, nil); err != nil {
			log.Printf("passive exchange declare failed (%v) — declaring topic exchange", err)
			if err := ch.ExchangeDeclare(s.cfg.tasksExchange, "topic", true, false, false, false, nil); err != nil {
				return err
			}
		}
	}
	return ch.PublishWithContext(context.Background(), s.cfg.tasksExchange, routingKey, false, false,
		amqp.Publishing{ContentType: "application/json", Body: body, DeliveryMode: amqp.Persistent})
}

func (s *server) connectAMQP() (*amqp.Connection, *amqp.Channel, error) {
	conn, err := amqp.Dial(s.cfg.rabbitURL)
	if err != nil {
		return nil, nil, err
	}
	ch, err := conn.Channel()
	if err != nil {
		conn.Close()
		return nil, nil, err
	}
	return conn, ch, nil
}

// consumeLoop keeps step 5 alive for the process's lifetime: consume
// ea-tasks.response, filter by this manager's task_ids, write
// /reports/<task_id>.json. Any consumer error (broker restart, channel
// close, network drop) is logged and retried after a 5s backoff —
// reconnection is the default, not a fatal path.
func (s *server) consumeLoop() {
	for {
		err := s.consumeOnce()
		if err == nil {
			return // canceled
		}
		log.Printf("response consumer ended (%v) — reconnecting in 5s", err)
		select {
		case <-s.amqpCancel:
			return
		case <-time.After(5 * time.Second):
		}
	}
}

// consumeOnce runs one consume session against one connection.
func (s *server) consumeOnce() error {
	conn, ch, err := s.connectAMQP()
	if err != nil {
		return fmt.Errorf("rabbitmq dial: %w", err)
	}
	defer conn.Close()
	defer ch.Close()
	// The response queue is declared by M0 §3 (no exchange binding); the
	// manager only consumes it — publishing responses is M2's job, on the
	// default exchange. Passive first, durable re-declare as fallback.
	if _, err := ch.QueueDeclarePassive(s.cfg.responseQueue, true, false, false, false, nil); err != nil {
		log.Printf("warn: passive declare of %s failed (%v) — declaring durable", s.cfg.responseQueue, err)
		if _, err := ch.QueueDeclare(s.cfg.responseQueue, true, false, false, false, nil); err != nil {
			return fmt.Errorf("declare %s: %w", s.cfg.responseQueue, err)
		}
	}
	deliveries, err := ch.Consume(s.cfg.responseQueue, "", true, false, false, false, nil)
	if err != nil {
		return fmt.Errorf("consume %s: %w", s.cfg.responseQueue, err)
	}
	for {
		select {
		case <-s.amqpCancel:
			return nil
		case d, ok := <-deliveries:
			if !ok {
				return fmt.Errorf("delivery channel closed")
			}
			var resp TaskResponse
			if err := json.Unmarshal(d.Body, &resp); err != nil {
				log.Printf("response not JSON — ignored: %v", err)
				continue
			}
			req, ok := s.pending.take(resp.TaskID)
			if !ok || !ResponseMatches(resp, resp.TaskID) {
				continue // not this task — other managers may share the queue
			}
			reason := ""
			if b := d.Headers["reason"]; b != nil {
				if str, ok := b.(string); ok {
					reason = str
				}
			}
			report, err := BuildReport(resp, reason)
			if err != nil {
				log.Printf("build report: %v", err)
				continue
			}
			path := filepath.Join(s.cfg.reportsDir, resp.TaskID+".json")
			b, _ := json.MarshalIndent(report, "", "  ")
			if err := writeAtomic(path, b); err != nil {
				log.Printf("write %s: %v", path, err)
				s.pending.add(resp.TaskID, req) // retry on the next delivery/re-poll
				continue
			}
			log.Printf("report written: %s (status=%s artifact=%s)", path, report.Status, report.Artifact)
		}
	}
}

func writeAtomic(path string, b []byte) error {
	tmp := path + ".tmp"
	if err := os.WriteFile(tmp, b, 0o644); err != nil {
		return err
	}
	return os.Rename(tmp, path)
}

// handleGetReport serves the persisted report for the gateway to proxy.
func (s *server) handleGetReport(w http.ResponseWriter, r *http.Request) {
	id := strings.TrimPrefix(r.URL.Path, "/reports/")
	if !uuidOK(id) {
		httpError(w, http.StatusBadRequest, "malformed task_id")
		return
	}
	b, err := os.ReadFile(filepath.Join(s.cfg.reportsDir, id+".json"))
	if err != nil {
		httpError(w, http.StatusNotFound, "no report yet for "+id)
		return
	}
	w.Header().Set("Content-Type", "application/json")
	w.Write(b)
}

func uuidOK(s string) bool {
	if len(s) != 36 {
		return false
	}
	for i, c := range s {
		switch i {
		case 8, 13, 18, 23:
			if c != '-' {
				return false
			}
		default:
			if !strings.ContainsRune("0123456789abcdefABCDEF", c) {
				return false
			}
		}
	}
	return true
}

func httpError(w http.ResponseWriter, code int, msg string) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(code)
	json.NewEncoder(w).Encode(map[string]string{"error": msg})
}
