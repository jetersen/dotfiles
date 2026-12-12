---
name: file-pr
description: Open or update a pull request and write its title and description.
---

# File a PR

Refresh the remote and look for an existing PR for this branch or change.
Review the diff against the intended base. Update the existing PR when applicable.
Follow the repository's title conventions. Open for review unless a draft is requested.

Explain the problem and resulting behavior in plain language. Keep implementation
details that help review. Include a reproduction, screenshot, video or artifact
when it demonstrates the change. Omit routine validation sections, command
lists and checks CI already reports.

End with `Created with <model> in <harness>.` Credit models that contributed
code. Use the human-readable model name reported by the harness. Credit
only the harness when it provides no model name.

Check text, quotes and attachments for secrets and private details. If GitHub
GraphQL is rate limited, use REST. Use `leaving-pr-comments` for authorized
comments and `babysit-pr` when monitoring is requested.
