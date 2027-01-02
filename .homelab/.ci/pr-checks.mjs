import { execFileSync } from "node:child_process";
import { readFileSync } from "node:fs";
import { pathToFileURL } from "node:url";

const GATE_FILES = new Set([
  ".ci/pr-checks.mjs",
  ".ci/pr-checks.json",
  ".forgejo/workflows/pr-checks.yaml",
  ".ci/pr-checks-gate.mjs",
  ".ci/generate-pr-checks.mjs",
]);

function globToRegex(pattern) {
  let regex = "^";
  let index = 0;
  while (index < pattern.length) {
    if (pattern.startsWith("**/", index)) {
      regex += "(?:.*/)?";
      index += 3;
    } else if (pattern.startsWith("**", index)) {
      regex += ".*";
      index += 2;
    } else if (pattern[index] === "*") {
      regex += "[^/]*";
      index += 1;
    } else if (pattern[index] === "?") {
      regex += "[^/]";
      index += 1;
    } else {
      regex += pattern[index].replace(/[.+^${}()|[\]\\]/g, "\\$&");
      index += 1;
    }
  }
  return new RegExp(`${regex}$`);
}

export function selectChecks(paths, rules) {
  const cleanPaths = paths.filter(Boolean);
  const runAll = cleanPaths.some((filePath) => GATE_FILES.has(filePath));
  return Object.fromEntries(
    Object.entries(rules).map(([name, patterns]) => {
      const matchers = patterns.map(globToRegex);
      return [
        name,
        runAll || cleanPaths.some((filePath) => matchers.some((matcher) => matcher.test(filePath))),
      ];
    }),
  );
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  if (process.argv[2] !== "select" || !process.argv[3] || !process.argv[4]) {
    throw new Error("Usage: node .ci/pr-checks.mjs select <base-sha> <head-sha>");
  }
  const paths = execFileSync(
    "git",
    ["diff", "--name-only", "-z", `${process.argv[3]}...${process.argv[4]}`, "--"],
    { encoding: "utf8" },
  ).split("\0");
  const rules = JSON.parse(readFileSync(".ci/pr-checks.json", "utf8"));
  for (const [name, selected] of Object.entries(selectChecks(paths, rules))) {
    console.log(`${name}=${selected}`);
  }
}
