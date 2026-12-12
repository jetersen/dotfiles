def kargo($b):
  if (($b.apiAddress // "") == "" or $b.authMethod != "sso" or ($b.bearerToken // "") == "")
  then error("Incomplete Kargo login") end |
  if has("project") and ((.apiAddress // "" | rtrimstr("/")) == ($b.apiAddress | rtrimstr("/")))
  then $b + {project} else $b end;

def argo($b):
  $b.context as $c | $b.user as $u | $b.server as $s |
  if ([$c.name,$c.user,$c.server,$u["auth-token"]] | any(. == null or . == "")) or
     $c.server != $s.server or $c.user != $u.name then error("Invalid Argo CD login") end |
  .contexts = [.contexts[]? | select(.name != $c.name)] |
  if any(.contexts[]; .server == $s.server) and any(.servers[]?; .server == $s.server and . != $s)
  then error("Shared server settings conflict, use --config") end |
  # Never overwrite credentials used by a different context.
  [.contexts[].user] as $used |
  (if ($used | index($u.name)) and any(.users[]?; .name == $u.name and . != $u)
   then ($u.name + "@" + $c.name) as $prefix |
     first(range(0; ($used | length) + 1) |
       if . == 0 then $prefix else $prefix + "-" + tostring end |
       select(. as $candidate | $used | index($candidate) == null))
   else $u.name end) as $name |
  .contexts += [$c + {user:$name}] |
  .servers = ([.servers[]? | select(.server != $s.server)] + [$s]) |
  .users = ([.users[]? | select(.name != $name)] + [$u + {name:$name}]) |
  .["current-context"] = $c.name;

if length != 2 then error("Expected one local and one remote config") end |
.[1] as $bundle | (.[0] // {}) |
if $tool == "kargo" then kargo($bundle) else argo($bundle) end
