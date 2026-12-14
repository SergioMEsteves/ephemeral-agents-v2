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

package dockercli

import (
	"context"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"testing"
	"time"
)

// F16 (R26): a multi-line value reaches the client env intact, and argv
// carries the name only — never the value.
func TestRunEnvByNameCarriesNewlinesAndKeepsValuesOffArgv(t *testing.T) {
	if runtime.GOOS == "windows" {
		t.Skip("fake docker client is a POSIX shell script")
	}
	dir := t.TempDir()
	fake := filepath.Join(dir, "docker")
	script := "#!/bin/sh\nprintf '%s\\n' \"$@\" > \"$OUT_DIR/argv\"\nprintf '%s' \"$BEHAVIORAL_SPEC\" > \"$OUT_DIR/spec\"\necho cid123\n"
	if err := os.WriteFile(fake, []byte(script), 0o755); err != nil {
		t.Fatal(err)
	}
	t.Setenv("OUT_DIR", dir)
	spec := "# spec\n\n## Work package (task brief)\ndo it\n"
	c := &CLI{Bin: fake, Timeout: 10 * time.Second}
	cid, err := c.Run(context.Background(), RunSpec{
		TaskID: "t1", Image: "img", WorkDir: dir, Expires: time.Now(),
		Env: []string{"BEHAVIORAL_SPEC=" + spec, "SECRET_TOKEN=s3cr3t"},
	})
	if err != nil || cid != "cid123" {
		t.Fatalf("Run = %q, %v", cid, err)
	}
	got, _ := os.ReadFile(filepath.Join(dir, "spec"))
	if string(got) != spec {
		t.Fatalf("spec mangled: %q", got)
	}
	argv, _ := os.ReadFile(filepath.Join(dir, "argv"))
	a := string(argv)
	if strings.Contains(a, "s3cr3t") || strings.Contains(a, "Work package") {
		t.Fatalf("value leaked into argv:\n%s", a)
	}
	if !strings.Contains(a, "-e\nSECRET_TOKEN\n") || !strings.Contains(a, "-e\nBEHAVIORAL_SPEC\n") {
		t.Fatalf("names missing from argv:\n%s", a)
	}
	if _, err := os.Stat(filepath.Join(dir, ".container-env")); !os.IsNotExist(err) {
		t.Fatalf("env-file still written")
	}
}
