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

// Package publisher publishes task responses to the ea-tasks.response
// queue via the RabbitMQ DEFAULT exchange (empty exchange name, queue name as
// the routing key). The queue is declared unbound by M0 §3 by design.
package publisher

import (
	"context"
	"encoding/json"
	"fmt"
	"sync"
	"time"

	amqp "github.com/rabbitmq/amqp091-go"

	"github.com/ephemeral-agents/ea/services/lifecycle/internal/taskconfig"
)

// QueueName is the legacy shared response queue; also the routing key on the
// default exchange. Messages carrying reply_to (multi-domain routing) are
// routed to that queue instead; an absent reply_to falls back here so a
// mixed-version fleet keeps working.
const QueueName = "ea-tasks.response"

// ResolveQueue picks the response queue for a message: reply_to when present,
// the legacy shared queue otherwise.
func ResolveQueue(replyTo string) string {
	if replyTo != "" {
		return replyTo
	}
	return QueueName
}

// AMQP wraps a lazily-reconnecting connection+channel.
type AMQP struct {
	url  string
	mu   sync.Mutex
	conn *amqp.Connection
	ch   *amqp.Channel
	// declared tracks queues this publisher has declared on the current
	// connection (per-manager reply_to queues are declared on first use).
	declared map[string]bool
}

func New(url string) *AMQP { return &AMQP{url: url, declared: map[string]bool{}} }

func (p *AMQP) channel() (*amqp.Channel, error) {
	p.mu.Lock()
	defer p.mu.Unlock()
	if p.ch != nil && p.conn != nil && !p.conn.IsClosed() {
		return p.ch, nil
	}
	p.ch, p.conn = nil, nil
	p.declared = map[string]bool{} // fresh connection: queues need re-declaring
	conn, err := amqp.Dial(p.url)
	if err != nil {
		return nil, fmt.Errorf("rabbitmq dial: %w", err)
	}
	ch, err := conn.Channel()
	if err != nil {
		_ = conn.Close()
		return nil, err
	}
	p.conn, p.ch = conn, ch
	return ch, nil
}

// ensureQueue declares the response queue idempotently on first use per
// connection (M0 owns topology; this keeps publish self-healing). durable=true
// matches M0 §3's declaration — a durability mismatch would make this
// re-declare fail with a PRECONDITION_FAILED channel error.
func (p *AMQP) ensureQueue(ch *amqp.Channel, queue string) error {
	if p.declared[queue] {
		return nil
	}
	if _, err := ch.QueueDeclare(queue, true, false, false, false, nil); err != nil {
		return err
	}
	p.declared[queue] = true
	return nil
}

// PublishResponse sends the correlated response on the default exchange,
// routed to replyTo (the publishing manager's response queue) when present,
// the legacy shared queue otherwise (backward compatibility).
func (p *AMQP) PublishResponse(ctx context.Context, r taskconfig.Response, replyTo string) error {
	body, err := marshal(r)
	if err != nil {
		return err
	}
	queue := ResolveQueue(replyTo)
	ch, err := p.channel()
	if err != nil {
		return err
	}
	p.mu.Lock()
	defer p.mu.Unlock()
	if err := p.ensureQueue(ch, queue); err != nil {
		return err
	}
	pctx, cancel := context.WithTimeout(ctx, 5*time.Second)
	defer cancel()
	return ch.PublishWithContext(pctx, "" /* default exchange */, queue, false, false,
		amqp.Publishing{ContentType: "application/json", Body: body})
}

func marshal(r taskconfig.Response) ([]byte, error) {
	b, err := json.Marshal(r)
	if err != nil {
		return nil, err
	}
	return b, nil
}
