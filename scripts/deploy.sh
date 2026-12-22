#!/usr/bin/env bash
#
# Build and install into the running container.
#
# The point of this script is the verification at the end: a stale module jar in
# the container once cost a full day of every message failing with "the agent
# worker stopped before this turn finished", because the copy that got deployed
# was an older build than the source. Copying is not deploying until the bytes
# in the container are the bytes that were built.
#
# Usage: scripts/deploy.sh [--no-frontend]

set -euo pipefail

container="${AKIBA_CONTAINER:-akiba}"
root="$(cd "$(dirname "$0")/.." && pwd)"
skip_frontend=0
[ "${1:-}" = "--no-frontend" ] && skip_frontend=1

cd "$root"

echo "==> building"
./gradlew :akiba_framework:jar :akiba_mod_utils:moduleJar-AkibaUtils \
  :akiba_db_daemon:jar --console=plain -q -PakibaPackSources=true

framework_jar="$(ls -t subprojects/akiba_framework/build/libs/akiba_framework-*.jar \
  | grep -v sources | head -1)"
module_jar="subprojects/akiba_mod_utils/build/libs/amod-AkibaUtils-1.2.jar"
daemon_jar="$(ls -t subprojects/akiba_db_daemon/build/libs/akiba_db_daemon-*.jar \
  | grep -v sources | head -1)"

for jar in "$framework_jar" "$module_jar" "$daemon_jar"; do
  [ -f "$jar" ] || { echo "missing build output: $jar" >&2; exit 1; }
done

echo "==> installing $(basename "$framework_jar")"
docker cp "$framework_jar" "$container:/home/akiba/akiba_framework/lib/$(basename "$framework_jar")"
# Older builds of the same artifact would be loaded beside it.
docker exec "$container" sh -c "ls /home/akiba/akiba_framework/lib/akiba_framework-*.jar" \
  | { grep -v "$(basename "$framework_jar")" || true; } \
  | while read -r stale; do
      echo "    removing stale $(basename "$stale")"
      docker exec "$container" rm -f "$stale"
    done

# The version marker is what the update checker compares against; a container deployed over
# from an older image otherwise keeps claiming to be the version it was built as.
version="$(sed -n 's/^ *version = "\([0-9.]*\)"/\1/p' build.gradle.kts | head -1)"
if [ -n "$version" ]; then
  docker exec "$container" sh -c "echo '$version' > /home/akiba/.akiba/current_version"
fi

# The launcher shipped in an image names the framework jar of that image's build. Replacing
# the jar then leaves it pointing at a file that was just removed (ClassNotFoundException),
# so let the classpath be the whole lib directory.
docker exec "$container" sh -c '
  f=/home/akiba/akiba_framework/bin/akiba
  [ -f "$f" ] || exit 0
  grep -q "^CLASSPATH=\"\$APP_HOME/lib/\*\"$" "$f" && exit 0
  sed -i "s|^CLASSPATH=.*|CLASSPATH=\"\$APP_HOME/lib/*\"|" "$f"
'

echo "==> installing $(basename "$module_jar")"
docker cp "$module_jar" "$container:/home/akiba/akiba_framework/modules/$(basename "$module_jar")"
# A per-user private copy under modules/<user>/ shadows the public jar for that
# operator. Leaving an older private copy behind made the deployed fix invisible to
# the resident worker (AkibaUtils was loaded from modules/admin). Refresh matching
# private copies too, with the same ownership/mode the module installer uses.
private_copies="$(docker exec "$container" sh -c \
  'for f in /home/akiba/akiba_framework/modules/*/$(basename "$0"); do [ -f "$f" ] && echo "$f"; done' \
  "$(basename "$module_jar")")"
while IFS= read -r private_jar; do
  [ -n "$private_jar" ] || continue
  echo "    refreshing private $private_jar"
  docker cp "$module_jar" "$container:$private_jar"
  docker exec -u root "$container" sh -c "chown akiba:akiba '$private_jar' && chmod 600 '$private_jar'"
done <<< "$private_copies"

echo "==> installing $(basename "$daemon_jar")"
docker cp "$daemon_jar" "$container:/home/akiba/akiba_db_daemon/lib/$(basename "$daemon_jar")"
echo "==> installing framework sources"
# A read-only copy for the agent; the workspace exposes it through a symlink.
sources_dir="/home/akiba/akiba_framework/sources"
docker exec -u root "$container" sh -c "rm -rf '$sources_dir' && mkdir -p '$sources_dir'"
docker cp "$root/subprojects/akiba_framework/src/main/kotlin/." "$container:$sources_dir/"
docker exec -u root "$container" sh -c "chown -R root:root '$sources_dir' && chmod -R a-w '$sources_dir'"

# The daemon reads its schemas from resources/ on disk and re-applies them to every instance
# database at startup. Copying only the jar left the container running the previous release's
# schemas, so a new table had to be created by hand after every upgrade.
echo "==> installing schema resources"
for schema in subprojects/akiba_db_daemon/src/main/resources/*.sql; do
  docker cp "$schema" "$container:/home/akiba/akiba_db_daemon/resources/$(basename "$schema")"
done
# The launcher names the jar it starts. A launcher generated before the build learned to
# use `lib/*` keeps pointing at whatever version was current then, so replacing the jar
# leaves it naming a file that is gone — the daemon then dies with ClassNotFoundException.
docker exec -u root "$container" sh -c \
  "sed -i 's#^CLASSPATH=.*#CLASSPATH=\"\$APP_HOME/lib/*\"#' /home/akiba/akiba_db_daemon/bin/akiba_db_daemon" || {
    echo "could not rewrite the daemon launcher's classpath" >&2; exit 1; }
docker exec "$container" sh -c "ls /home/akiba/akiba_db_daemon/lib/akiba_db_daemon-*.jar" \
  | { grep -v "$(basename "$daemon_jar")" || true; } \
  | while read -r stale; do
      echo "    removing stale $(basename "$stale")"
      docker exec "$container" rm -f "$stale"
    done

echo "==> verifying the module jar in the container"
local_sum="$(sha256sum "$module_jar" | cut -d' ' -f1)"
remote_sum="$(docker exec "$container" sha256sum \
  "/home/akiba/akiba_framework/modules/$(basename "$module_jar")" | cut -d' ' -f1)"
if [ "$local_sum" != "$remote_sum" ]; then
  echo "module jar in the container is not the one that was built:" >&2
  echo "  built:     $local_sum" >&2
  echo "  container: $remote_sum" >&2
  exit 1
fi
echo "    $local_sum"

daemon_sum="$(sha256sum "$daemon_jar" | cut -d' ' -f1)"
daemon_remote="$(docker exec "$container" sha256sum \
  "/home/akiba/akiba_db_daemon/lib/$(basename "$daemon_jar")" | cut -d' ' -f1)"
if [ "$daemon_sum" != "$daemon_remote" ]; then
  echo "daemon jar in the container is not the one that was built:" >&2
  echo "  built:     $daemon_sum" >&2
  echo "  container: $daemon_remote" >&2
  exit 1
fi
echo "    daemon $daemon_sum"

if [ "$skip_frontend" -eq 0 ]; then
  echo "==> building the frontend"
  ( cd subprojects/akiba_frontend && npm run build >/dev/null )
  docker exec "$container" sh -c 'rm -rf /home/akiba/akiba_frontend/dist.new'
  docker cp subprojects/akiba_frontend/dist "$container:/home/akiba/akiba_frontend/dist.new"
  docker exec "$container" sh -c '
    cp -r /home/akiba/akiba_frontend/dist /home/akiba/akiba_frontend/dist.prev 2>/dev/null || true
    rm -rf /home/akiba/akiba_frontend/dist
    mv /home/akiba/akiba_frontend/dist.new /home/akiba/akiba_frontend/dist'
fi

# The nginx config lives in the image, but the cache headers matter for what the browser kept
# from a previous deploy; refreshing it here keeps the running container honest without a rebuild.
if [ -f dockerfile_needed/nginx.conf ]; then
  echo "==> installing the nginx config"
  docker cp dockerfile_needed/nginx.conf "$container:/etc/nginx/sites-available/akiba_frontend"
fi

echo "==> restarting $container"
docker restart "$container" >/dev/null

echo "==> waiting for the web interface"
# Ghidra's first start in a container initializes its language catalogue and can take
# well over a minute; the wait is long enough for that rather than for the happy path.
for _ in $(seq 1 75); do
  code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 2 http://127.0.0.1/ || true)"
  [ "$code" = "200" ] && { echo "    web=200"; exit 0; }
  sleep 2
done

echo "the web interface did not come back within 150s" >&2
exit 1
