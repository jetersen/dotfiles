"""Publish deployable closures and check binary availability without building them."""

import argparse
import base64
from concurrent.futures import ThreadPoolExecutor
from functools import lru_cache
import glob
from http.client import HTTPSConnection
import json
import netrc
import os
from pathlib import Path
import re
import signal
import socket
import ssl
import subprocess
import sys
import tempfile
import time
from urllib.error import HTTPError, URLError
from urllib.parse import parse_qsl, urlencode, urljoin, urlsplit, urlunsplit
from urllib.request import HTTPRedirectHandler, HTTPSHandler, Request, build_opener


PRIVATE = "https://nix-cache.jetersen.dev/workstations"
PUBLIC = "https://cache.nixos.org"
STORE_NAME = re.compile(r"[0-9abcdfghijklmnpqrsvwxyz]{32}-[^/\s]+\Z")


@lru_cache(maxsize=32)
def resolve(host, port, minute):
  # urllib opens a connection per request. Thousands of closure probes must not
  # become thousands of DNS queries and trip the resolver's client rate limit.
  # The time bucket expires successful answers within 60 seconds; errors are
  # never cached. Keep the hostname on HTTPSConnection for TLS verification.
  return socket.getaddrinfo(host, port, type=socket.SOCK_STREAM)


def cached_connection(address, timeout=None, source_address=None):
  error = OSError("DNS returned no addresses")
  for family, kind, protocol, _, target in resolve(*address, int(time.monotonic() // 60)):
    connection = None
    try:
      connection = socket.socket(family, kind, protocol)
      connection.settimeout(timeout)
      if source_address:
        connection.bind(source_address)
      connection.connect(target)
      return connection
    except OSError as failure:
      error = failure
      if connection is not None:
        connection.close()
  raise error


class CachedHTTPSConnection(HTTPSConnection):
  def __init__(self, *args, **kwargs):
    super().__init__(*args, **kwargs)
    self._create_connection = cached_connection


class CachedHTTPSHandler(HTTPSHandler):
  def https_open(self, request):
    return self.do_open(CachedHTTPSConnection, request, context=self._context)


def store_path(path):
  if not path.startswith("/nix/store/") or not STORE_NAME.fullmatch(path[11:]):
    raise ValueError(f"Invalid store path: {path!r}")
  return path


class SafeRedirect(HTTPRedirectHandler):
  def redirect_request(self, request, fp, code, message, headers, newurl):
    if urlsplit(newurl).scheme != "https":
      raise RuntimeError("Cache redirect must use HTTPS")
    redirected = super().redirect_request(request, fp, code, message, headers, newurl)
    if urlsplit(request.full_url).netloc != urlsplit(newurl).netloc:
      redirected.remove_header("Authorization")
    return redirected


class Cache:
  def __init__(self, url, credentials=None):
    self.url = url.rstrip("/") + "/"
    if urlsplit(self.url).scheme != "https":
      raise ValueError("Cache URL must use HTTPS")
    self.credentials = credentials
    # Reuse the CA store across probes while keeping connection state per request.
    self.context = ssl.create_default_context()
    self.context.set_alpn_protocols(["http/1.1"])

  def request(self, url, method="GET"):
    request = Request(url, method=method)
    if self.credentials and urlsplit(url).netloc == urlsplit(self.url).netloc:
      user, _, password = self.credentials
      encoded = base64.b64encode(f"{user}:{password}".encode()).decode()
      request.add_header("Authorization", "Basic " + encoded)
    for attempt in range(3):
      try:
        handler = CachedHTTPSHandler(context=self.context)
        with build_opener(SafeRedirect(), handler).open(request, timeout=15) as response:
          return response.read(1024 * 1024) if method == "GET" else b""
      except HTTPError as error:
        if error.code == 404:
          return None
        if error.code != 429 and error.code < 500:
          raise RuntimeError(f"Cache returned HTTP {error.code}: {url}") from None
        reason = f"HTTP {error.code}"
      except (URLError, TimeoutError) as error:
        reason = str(error)
      if attempt == 2:
        raise RuntimeError(f"Cache request failed after retries: {url}: {reason}")
      time.sleep(2 ** attempt)

  def probe(self, path):
    store_path(path)
    data = self.request(self.url + Path(path).name[:32] + ".narinfo")
    if data is None:
      return None
    fields = {}
    for line in data.decode().splitlines():
      key, value = line.split(": ", 1) if ": " in line else (line.rstrip(":"), "")
      if key in fields and key != "Sig":
        raise ValueError(f"Duplicate narinfo field for {path}: {key}")
      fields[key] = value
    if fields.get("StorePath") != path or not fields.get("NarHash") or not fields.get("Sig"):
      raise ValueError(f"Incomplete or mismatched narinfo for {path}")
    references = {store_path("/nix/store/" + name) for name in fields.get("References", "").split()}
    nar_url = urljoin(self.url, fields["URL"])
    if urlsplit(nar_url).scheme != "https":
      raise ValueError(f"NAR URL must use HTTPS: {path}")
    # Attic refreshes last_accessed_at on NAR requests, not narinfo queries.
    # HEAD checks availability and refreshes retention without downloading NARs.
    if self.request(nar_url, method="HEAD") is None:
      return None
    return references


def parallel(items, operation, label=None):
  pool = ThreadPoolExecutor(max_workers=16)
  try:
    results = {}
    for index, (item, value) in enumerate(zip(items, pool.map(operation, items)), start=1):
      results[item] = value
      if label and (index % 1000 == 0 or index == len(items)):
        print(f"{label}: {index}/{len(items)}", flush=True)
  except BaseException:
    pool.shutdown(wait=False, cancel_futures=True)
    raise
  else:
    pool.shutdown()
    return results


def available(path, caches):
  errors = []
  for cache in caches:
    try:
      references = cache.probe(path)
    except (OSError, RuntimeError) as error:
      errors.append(str(error))
      continue
    if references is not None:
      return references
  detail = "; ".join(errors)
  raise RuntimeError(f"Binary not available from any configured cache: {path} {detail}")


def verify(roots, caches, expected=None):
  """Walk remote references, including paths absent from this machine's store."""
  seen = set()
  pending = {store_path(path) for path in roots}
  while pending:
    batch = sorted(pending - seen)
    if not batch:
      break
    results = parallel(batch, lambda path: available(path, caches))
    if expected is not None:
      for path, references in results.items():
        if references != set(expected[path]["references"]):
          raise ValueError(f"Cached references differ for {path}")
    seen.update(batch)
    pending = set().union(*results.values()) - seen
  print(f"Verified {len(seen)} cached system paths.", flush=True)
  return seen


def inventory(roots):
  return json.loads(subprocess.check_output([
    "nix", "path-info", "--recursive", "--json", "--json-format", "1", *roots,
  ]))


def publication_plan(paths, required, upstream, max_bytes):
  candidates = sorted(paths)
  public = parallel(candidates, upstream.probe, label="Checked upstream cache paths")
  selected = []
  for path in candidates:
    metadata = paths[path]
    if public[path] is not None:
      if public[path] != set(metadata["references"]):
        raise ValueError(f"Upstream references differ for {path}")
      continue
    if path in required or metadata["narSize"] < max_bytes:
      selected.append(path)
      if metadata["narSize"] >= max_bytes:
        print(f"Caching large deployment dependency absent upstream: {path}", flush=True)
  return selected


def publish(args, private, public):
  temporary = Path(os.environ["RUNNER_TEMP"])
  systems = [(temporary / f"{host}-system").read_text().strip() for host in ("framework", "rocket")]
  extras = []
  for name in ("project-shells", "check-outputs", "pc2mqtt-deps"):
    extras.extend((temporary / name).read_text().splitlines())
  # Import-from-derivation sources are absent from the runtime closure.
  # Both metadata reads and patched Nix modules must work with max-jobs=0.
  evaluation_sources = [store_path(path) for path in json.loads(subprocess.check_output([
    "nix", "eval", "--json", "--no-update-lock-file",
    ".#deploymentEvaluationSources.x86_64-linux", "--apply", "map toString",
  ], text=True))]
  deployment_roots = [*systems, *evaluation_sources]
  required = inventory(deployment_roots)
  paths = inventory([*deployment_roots, *extras])
  print(f"Checking {len(paths)} paths; {len(required)} are required for deployment.", flush=True)
  selected = publication_plan(paths, required, public, args.max_mib * 1024 * 1024)
  if selected:
    subprocess.run([
      "attic", "push", "--no-closure", "--stdin", "--ignore-upstream-cache-filter",
      "homelab:workstations",
    ], input="".join(path + "\n" for path in selected), text=True, check=True)
  # A successful upload alone is insufficient. Check the complete remote graph
  # and NAR endpoints before the workflow is allowed to send deployment hints.
  verify(deployment_roots, [public, private], expected=required)


def pinned_flake(flake, revision):
  if not re.fullmatch(r"[0-9a-f]{40}", revision):
    raise ValueError("Expected an immutable Git revision")
  url = urlsplit(flake)
  if url.scheme != "git+https" or url.fragment:
    raise ValueError("Expected a Git HTTPS flake without a fragment")
  query = [(key, value) for key, value in parse_qsl(url.query) if key != "rev"]
  return urlunsplit(url._replace(query=urlencode([*query, ("rev", revision)])))


def upgrade(args):
  metadata = json.loads(subprocess.check_output([
    "nix", "flake", "metadata", "--json", "--refresh", "--no-write-lock-file", args.flake,
  ]))
  flake = pinned_flake(args.flake, metadata["locked"]["rev"])
  installable = f"{flake}#nixosConfigurations.{args.host}.config.system.build.toplevel"
  target = store_path(subprocess.check_output([
    "nix", "eval", "--raw", "--no-write-lock-file", installable,
  ], text=True).strip())
  if str(Path("/run/current-system").resolve()) == target:
    # A switch can select this system before Home Manager activation fails.
    # Retry only explicitly declared failed activations, without transferring
    # network ownership or restarting healthy services on every notification.
    for unit in getattr(args, "retry_failed_unit", []):
      state = subprocess.check_output([
        "systemctl", "show", unit, "--property=ActiveState", "--value",
      ], text=True).strip()
      if state == "failed":
        subprocess.run(["systemctl", "start", unit], check=True)
    print("Selected system is already running.", flush=True)
    return
  # CI verifies publication. Nix substitutes and validates missing paths, with
  # local and remote builds disabled by the upgrade service.
  with tempfile.TemporaryDirectory(prefix="nixos-upgrade-") as staging:
    # Keep the downloaded closure rooted until switch creates its generation.
    root = Path(staging) / "system"
    subprocess.run([
      "nix", "build", "--out-link", str(root), "--no-write-lock-file", installable,
    ], check=True)
    if str(root.resolve(strict=True)) != target:
      raise RuntimeError("Downloaded system does not match the selected store path")
    prepare = getattr(args, "prepare_switch", None)
    if prepare:
      subprocess.run([prepare], check=True)
    signal.alarm(0)
    # Some nixos-rebuild versions re-execute through a fresh evaluation even
    # with --store-path. Switch using the rebuild executable we already have.
    subprocess.run([args.rebuild, "switch", "--no-reexec", "--store-path", target], check=True)


def refresh(private, public, max_bytes):
  links = ["/run/current-system", "/run/booted-system", *glob.glob("/nix/var/nix/profiles/system-*-link")]
  roots = sorted({str(Path(link).resolve(strict=True)) for link in links if Path(link).exists()})
  if not roots:
    raise RuntimeError("No installed NixOS generations found")
  paths = inventory(roots)
  def renew(path):
    # A large private copy can expire once the exact binary is served upstream,
    # even while the corresponding generation remains installed.
    if paths[path]["narSize"] >= max_bytes and public.probe(path) is not None:
      return None
    return private.probe(path)

  results = parallel(sorted(paths), renew)
  count = sum(value is not None for value in results.values())
  print(f"Refreshed retention for {count} private-cache paths used by installed generations.", flush=True)


def main():
  parser = argparse.ArgumentParser(description=__doc__)
  parser.add_argument("mode", choices=["publish", "upgrade", "refresh", "verify"])
  parser.add_argument("--netrc")
  parser.add_argument("--timeout", type=int, default=900)
  parser.add_argument("--max-mib", type=int, default=512)
  parser.add_argument("--flake")
  parser.add_argument("--host", choices=["framework", "rocket"])
  parser.add_argument("--rebuild")
  parser.add_argument("--prepare-switch")
  parser.add_argument("--retry-failed-unit", action="append", default=[])
  parser.add_argument("paths", nargs="*")
  args = parser.parse_args()
  if args.timeout <= 0 or args.max_mib < 0:
    parser.error("timeout must be positive and max-mib must be nonnegative")
  if args.mode == "upgrade":
    if not all((args.flake, args.host, args.rebuild)):
      parser.error("upgrade requires --flake, --host and --rebuild")
  else:
    if not args.netrc:
      parser.error(f"{args.mode} requires --netrc")
    credentials = netrc.netrc(args.netrc).authenticators(urlsplit(PRIVATE).hostname)
    if not credentials:
      parser.error("netrc has no private-cache credentials")
    private, public = Cache(PRIVATE, credentials), Cache(PUBLIC)

  def timed_out(signum, frame):
    raise TimeoutError("Cache readiness deadline exceeded; leaving the running system unchanged")

  signal.signal(signal.SIGALRM, timed_out)
  signal.alarm(args.timeout)
  try:
    if args.mode == "publish":
      publish(args, private, public)
    elif args.mode == "upgrade":
      upgrade(args)
    elif args.mode == "refresh":
      refresh(private, public, args.max_mib * 1024 * 1024)
    else:
      if not args.paths:
        parser.error("verify requires system store paths")
      verify(args.paths, [public, private])
  finally:
    signal.alarm(0)


if __name__ == "__main__":
  try:
    main()
  except (OSError, RuntimeError, ValueError, KeyError, subprocess.CalledProcessError) as error:
    print(f"Cache policy: {error}", file=sys.stderr)
    sys.exit(1)
