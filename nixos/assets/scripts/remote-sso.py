#!/usr/bin/env python3
"""Log in through a remote Linux desktop browser and copy an Argo CD context or Kargo login."""

import argparse
import fcntl
import json
import os
from pathlib import Path
import re
import shlex
import subprocess
import sys
import tempfile


def config_path(tool):
  if tool == 'argocd':
    return Path.home() / '.config/argocd/config'
  return Path(os.environ.get('XDG_CONFIG_HOME') or Path.home() / '.config') / 'kargo/config'


def read_config(path):
  if not path.exists():
    return {}
  return json.loads(subprocess.check_output(['yq', '-o=json', '.', str(path)], timeout=10)) or {}


def select(settings, options):
  contexts = settings.get('contexts', [])
  if options['context']:
    matches = [c for c in contexts if c['name'] == options['context']]
  elif options['server']:
    matches = [c for c in contexts if c['server'] == options['server']]
    current = [c for c in matches if c['name'] == settings.get('current-context')]
    if current:
      matches = current
  else:
    matches = [c for c in contexts if c['name'] == settings.get('current-context')]
  if len(matches) != 1:
    raise ValueError('select one remote context with --context or --server')
  if options['server'] and matches[0]['server'] != options['server']:
    raise ValueError('selected context does not use the requested server')
  return matches[0]


def login(command):
  session = json.loads(subprocess.check_output(
    ['systemctl', '--user', 'show-environment', '--output=json'], timeout=5))
  env = os.environ.copy()
  for key in ('WAYLAND_DISPLAY', 'DISPLAY', 'XDG_RUNTIME_DIR', 'DBUS_SESSION_BUS_ADDRESS',
              'XDG_CURRENT_DESKTOP', 'XDG_SESSION_TYPE', 'PATH', 'BROWSER'):
    if key in session:
      env[key] = session[key]
  subprocess.run(command, env=env, stdout=sys.stderr, check=True, timeout=240)


def remote(tool, options):
  path = config_path(tool)
  settings = read_config(path)
  if tool == 'kargo':
    server = options['server'] or settings.get('apiAddress')
    if not server:
      raise ValueError('specify --server for the first remote login')
    if not options['copy_only']:
      login(['kargo', 'login', server, '--sso', '--port', str(options['port'])])
      settings = read_config(path)
    if settings.get('apiAddress', '').rstrip('/') != server.rstrip('/'):
      raise ValueError('remote login does not use the requested server')
    return merge_config({}, settings)
  if not options['copy_only']:
    if options['server']:
      server = options['server']
      name = options['context'] or server
    else:
      selected = select(settings, options)
      server, name = selected['server'], selected['name']
    login(['argocd', 'login', server, '--name', name, '--sso', '--sso-launch-browser', '--sso-port', '8085'])
    options['context'] = name
    settings = read_config(path)
  context = select(settings, options)
  servers = [s for s in settings.get('servers', []) if s['server'] == context['server']]
  users = [u for u in settings.get('users', []) if u['name'] == context['user']]
  if len(servers) != 1 or len(users) != 1 or not users[0].get('auth-token'):
    raise ValueError('remote context has no unique server and token-bearing user')
  return {'context': context, 'server': servers[0], 'user': users[0]}


def merge_context(settings, bundle):
  context, server, user = (bundle[key] for key in ('context', 'server', 'user'))
  if (not context.get('name') or context.get('server') != server.get('server')
      or not context.get('user') or context.get('user') != user.get('name')
      or not user.get('auth-token')):
    raise ValueError('received an incomplete or inconsistent context')
  # A remote username may also name a different local login. Give the imported
  # user a distinct identity rather than changing credentials for other contexts.
  other_contexts = [value for value in settings.get('contexts', [])
                    if value['name'] != context['name']]
  local_users = {value['name']: value for value in settings.get('users', [])}
  original_name = user['name']
  if (original_name in local_users and local_users[original_name] != user
      and any(value['user'] == original_name for value in other_contexts)):
    user = dict(user)
    context = dict(context)
    candidate = original_name + '@' + context['name']
    suffix = 1
    while any(value['user'] == candidate for value in other_contexts):
      candidate = original_name + '@' + context['name'] + '-' + str(suffix)
      suffix += 1
    user['name'] = candidate
    context['user'] = candidate
  for existing in settings.get('servers', []):
    if (existing['server'] == server['server'] and existing != server
        and any(value['server'] == server['server'] for value in other_contexts)):
      raise ValueError('server settings conflict with another local context; use a separate --config')
  for collection, key, entry in (
      ('contexts', 'name', context), ('servers', 'server', server), ('users', 'name', user)):
    settings[collection] = [value for value in settings.get(collection, [])
                            if value[key] != entry[key]] + [entry]
  settings['current-context'] = context['name']
  return settings


def merge_config(settings, bundle):
  if (not isinstance(bundle, dict) or not bundle.get('apiAddress')
      or bundle.get('authMethod') != 'sso' or not bundle.get('bearerToken')):
    raise ValueError('received an incomplete SSO configuration')
  # Kargo stores one login. Preserve local preferences only for the same server,
  # and replace authentication fields so an old refresh token cannot survive.
  merged = {key: bundle[key] for key in (
    'apiAddress', 'authMethod', 'bearerToken', 'refreshToken', 'insecureSkipTLSVerify',
    'callbackPort') if key in bundle}
  if settings.get('apiAddress', '').rstrip('/') == bundle['apiAddress'].rstrip('/'):
    if 'project' in settings:
      merged['project'] = settings['project']
  return merged


def main(tool):
  parser = argparse.ArgumentParser(prog=tool + '-remote-sso', description=__doc__)
  parser.add_argument('host', help='remote browser host, for example framework')
  parser.add_argument('--server', help='defaults to the current remote login server')
  if tool == 'argocd':
    parser.add_argument('--context', help='remote Argo CD context')
  else:
    parser.add_argument('--port', type=int, default=8086, help='remote SSO callback port')
  parser.add_argument('--copy-only', action='store_true', help='copy without opening the remote browser')
  parser.add_argument('--config', type=Path, default=config_path(tool))
  args = parser.parse_args()
  if not re.fullmatch(r'[A-Za-z0-9][A-Za-z0-9_.@-]*', args.host):
    parser.error('host must be a Tailscale hostname or user@hostname')
  if tool == 'kargo':
    if not 0 <= args.port <= 65535:
      parser.error('port must be between 0 and 65535')
    if args.server:
      if not args.server.startswith(('http://', 'https://')):
        args.server = 'https://' + args.server
      args.server = args.server.rstrip('/')
  options = {k: v for k, v in vars(args).items() if k not in ('host', 'config')}
  response = subprocess.run(
    ['tailscale', 'ssh', args.host, '-T', '-o', 'BatchMode=yes', '-o', 'ConnectTimeout=8',
     '-o', 'ServerAliveInterval=5', '-o', 'ServerAliveCountMax=2',
     shlex.join(['python3', '-', tool, json.dumps(options)])],
    input=Path(__file__).read_text(), stdout=subprocess.PIPE, text=True, check=True,
    timeout=30 if args.copy_only else 270,
  ).stdout
  bundle = json.loads(response)
  config = args.config.expanduser()
  config.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
  lock = os.open(config.with_name('.remote-sso.lock'), os.O_CREAT | os.O_RDWR, 0o600)
  with os.fdopen(lock, 'w') as stream:
    fcntl.flock(stream, fcntl.LOCK_EX | fcntl.LOCK_NB)
    merge = merge_context if tool == 'argocd' else merge_config
    settings = merge(read_config(config), bundle)
    content = subprocess.check_output(
      ['yq', '-p=json', '-o=yaml', '-P', '.'], input=json.dumps(settings), text=True, timeout=10)
    descriptor, temporary = tempfile.mkstemp(prefix='.remote-sso-', dir=config.parent)
    try:
      with os.fdopen(descriptor, 'w') as output:
        output.write(content)
      os.replace(temporary, config)
    finally:
      if os.path.exists(temporary):
        os.unlink(temporary)
  print(f"{tool} login copied from {args.host}.")


if __name__ == '__main__':
  try:
    tool = sys.argv.pop(1)
    if sys.argv[0] == '-':
      print(json.dumps(remote(tool, json.loads(sys.argv[1]))))
    else:
      main(tool)
  except (OSError, ValueError, KeyError, TypeError, subprocess.SubprocessError) as error:
    print(f'{tool}-remote-sso: {error}', file=sys.stderr)
    sys.exit(1)
