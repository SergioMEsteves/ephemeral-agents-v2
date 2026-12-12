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

package publisher

import "testing"

// Multi-domain routing: a response must go to the queue the publishing
// manager stamped as reply_to; absent reply_to falls back to the legacy
// shared queue so mixed-version fleets keep working.
func TestResolveQueue(t *testing.T) {
	cases := []struct{ replyTo, want string }{
		{"", QueueName},
		{"ea-tasks.response.domain-a", "ea-tasks.response.domain-a"},
		{"ea-tasks.response.domain-b", "ea-tasks.response.domain-b"},
	}
	for _, tc := range cases {
		if got := ResolveQueue(tc.replyTo); got != tc.want {
			t.Errorf("ResolveQueue(%q) = %q, want %q", tc.replyTo, got, tc.want)
		}
	}
	if ResolveQueue("ea-tasks.response.domain-a") == ResolveQueue("") {
		t.Error("reply_to routing collapsed onto the shared queue — no isolation")
	}
}
