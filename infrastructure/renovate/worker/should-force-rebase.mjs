export async function shouldForceRebase(config, scm) {
  return (
    config.rebaseWhen === "behind-base-branch" &&
    (await scm.isBranchBehindBase(config.branchName, config.baseBranch))
  );
}

export async function skipMergeBranch(config, scm, exists, pr, env = process.env) {
  if (env.MERGE_REBASE_ONLY !== "true") {
    return false;
  }
  return (
    !exists ||
    pr?.state !== "open" ||
    !(await scm.isBranchBehindBase(config.branchName, config.baseBranch))
  );
}
