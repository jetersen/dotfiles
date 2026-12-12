# Niri validates the syntax separately. Exercise app-id patterns against representative windows.
[scan("window-rule \\{([^{}]*)\\}") | .[0] |
  {patterns: [scan("match app-id=(?:r#)?\"([^\"]+)\"") | .[0]],
   workspace: ([scan("open-on-workspace \"([^\"]+)\"") | .[0]][0]),
   floating: contains("open-floating true")}] |
def matches($id): any(.patterns[]; . as $pattern | $id | test($pattern));
def destinations($id): [.[] | select(.workspace and matches($id)) | .workspace];
def floats($id): any(.[]; .floating and matches($id));
destinations("slack") == ["chat"] and destinations("Slack") == ["chat"] and
destinations("discord") == ["chat"] and destinations("zen") == ["browser"] and
destinations("zen-beta") == ["browser"] and floats("dev.duxlabs.shell") and
(floats("devXduxlabsXshell") | not)
