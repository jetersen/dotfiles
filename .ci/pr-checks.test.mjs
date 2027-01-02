import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import { selectChecks } from "./pr-checks.mjs";

const RULES = JSON.parse(readFileSync(new URL("./pr-checks.json", import.meta.url), "utf8"));

test("operator build required for release pin and patch changes", () => {
  for (const filePath of [
    "kubernetes/apps/renovate/app/source.yaml",
    "infrastructure/renovate/operator/Dockerfile",
    "infrastructure/renovate/operator/pending-events.patch",
    "infrastructure/renovate/worker/sync-source.py",
  ]) {
    assert.equal(selectChecks([filePath], RULES).operator, true, filePath);
  }
});

test("cluster route changes validate DNS", () => {
  assert.equal(selectChecks(["kubernetes/apps/renovate/app/httproute.yaml"], RULES).dns, true);
});

test("backup-helper Go changes trigger Go PR checks", () => {
  for (const filePath of [
    "infrastructure/backup/image/main.go",
    ".forgejo/workflows/check-go.yaml",
    ".ci/actions/check-go/action.yaml",
  ]) {
    assert.equal(selectChecks([filePath], RULES).go, true, filePath);
  }
});

test("hidden workflows, root sources, and dotfiles are matched accurately", () => {
  for (const filePath of ["infrastructure/truenas/Program.cs", ".forgejo/workflows/truenas.yaml"]) {
    assert.equal(selectChecks([filePath], RULES).truenas, true, filePath);
  }
  assert.equal(selectChecks(["global.json"], RULES).csharp, true);
  assert.equal(selectChecks([".ci/image-retention.mjs"], RULES).javascript, true);
  assert.equal(
    selectChecks([".agents/skills/unifi-network/scripts/request.mjs"], RULES).javascript,
    true,
  );
});

test("docs skip checks and gate changes run every check", () => {
  assert.equal(Object.values(selectChecks(["README.md"], RULES)).some(Boolean), false);
  assert.equal(Object.values(selectChecks([".ci/pr-checks.mjs"], RULES)).every(Boolean), true);
});

test("Pulumi setup action changes select only the TrueNAS check", () => {
  const selected = selectChecks([".ci/actions/setup-pulumi/action.yaml"], RULES);
  assert.deepEqual(
    Object.entries(selected)
      .filter(([, enabled]) => enabled)
      .map(([name]) => name),
    ["truenas"],
  );
});

test("Flux manifest changes trigger Flux validation while Talos changes do not", () => {
  assert.equal(selectChecks(["kubernetes/apps/homepage/app/deployment.yaml"], RULES).flux, true);
  assert.equal(selectChecks([".forgejo/workflows/check-flux.yaml"], RULES).flux, true);
  assert.equal(selectChecks([".ci/flate/secrets-sync/kustomization.yaml"], RULES).flux, true);
  assert.equal(selectChecks(["kubernetes/talos/topf.yaml"], RULES).flux, false);
});
