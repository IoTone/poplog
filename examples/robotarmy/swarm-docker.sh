#!/bin/sh
# swarm-docker.sh -- run the Kuramoto swarm with every robot in its own
# container, on one Docker bridge network, and report how well it locked.
#
#   git archive HEAD | docker build -t poplog-fleet -f examples/robotarmy/Dockerfile -
#   examples/robotarmy/swarm-docker.sh
#
# A passive watcher in one more container logs the order parameter R (1.0
# is a fleet in perfect step).  Robots write their phase histories to a
# shared volume, and a last container renders them as swarm.ppm.
#
# Environment:
#   ROBOTS         robots to run                     (default 6)
#   SWARM_SECONDS  how long each robot runs          (default 30)
#   SWARM_K        coupling strength, 0 = uncoupled  (default 2.2)
#   SWARM_TICK     milliseconds a tick               (default 20)
#   IMAGE          image to run                      (default poplog-fleet)
#   OUT            where R log and swarm.ppm go      (default ./swarm-docker-out)
#
# No --security-opt anywhere: the containers run under Docker's default
# seccomp profile.

set -eu

ROBOTS=${ROBOTS:-6}
SWARM_SECONDS=${SWARM_SECONDS:-30}
SWARM_K=${SWARM_K:-2.2}
SWARM_TICK=${SWARM_TICK:-20}
IMAGE=${IMAGE:-poplog-fleet}
OUT=${OUT:-$PWD/swarm-docker-out}
NET=poplog-fleet
SUBNET=172.31.99            # robots at .10, .11, ...; the watcher at .5
WATCH_PORT=9940

mkdir -p "$OUT"
OUT=$(cd "$OUT" && pwd)
vol=poplog-fleet-$$

cleanup() {
    i=0
    while [ $i -lt "$ROBOTS" ]; do
        docker rm -f "fleet-robot-$i" >/dev/null 2>&1 || true
        i=$((i + 1))
    done
    docker rm -f fleet-watch >/dev/null 2>&1 || true
    docker network rm "$NET" >/dev/null 2>&1 || true
    docker volume rm "$vol" >/dev/null 2>&1 || true
}
trap cleanup EXIT
cleanup

docker network create --subnet "$SUBNET.0/24" "$NET" >/dev/null
docker volume create "$vol" >/dev/null

hosts=""
i=0
while [ $i -lt "$ROBOTS" ]; do
    hosts="${hosts:+$hosts,}$SUBNET.$((10 + i))"
    i=$((i + 1))
done

echo "fleet of $ROBOTS robots, one container each, on $NET"
echo "  K $SWARM_K   tick ${SWARM_TICK}ms   ${SWARM_SECONDS}s"

rm -f "$OUT/R.log"
docker run -d --name fleet-watch --network "$NET" --ip "$SUBNET.5" \
    -v "$OUT:/out" -e SWARM_WATCH_LOG=/out/R.log \
    "$IMAGE" ./poplog basepop11 examples/robotarmy/swarm.p \
    --watch "$ROBOTS" "$WATCH_PORT" >/dev/null

i=0
while [ $i -lt "$ROBOTS" ]; do
    docker run -d --name "fleet-robot-$i" --network "$NET" \
        --ip "$SUBNET.$((10 + i))" -v "$vol:/tmp" \
        -e SWARM_SECONDS="$SWARM_SECONDS" -e SWARM_K="$SWARM_K" \
        -e SWARM_TICK="$SWARM_TICK" \
        "$IMAGE" ./poplog basepop11 examples/robotarmy/swarm.p \
        "$i" "$ROBOTS" "$hosts" "$SUBNET.5:$WATCH_PORT" >/dev/null
    i=$((i + 1))
done

i=0
while [ $i -lt "$ROBOTS" ]; do
    docker wait "fleet-robot-$i" >/dev/null
    # Pop's printer wraps long lines; join the report back into one
    docker logs "fleet-robot-$i" 2>&1 | sed -n '/done/,$p' | tr -s '\n\t' '  '
    echo
    i=$((i + 1))
done
docker rm -f fleet-watch >/dev/null

docker run --rm -v "$vol:/tmp" "$IMAGE" \
    ./poplog basepop11 examples/robotarmy/swarm.p --render "$ROBOTS" >/dev/null
docker run --rm -v "$vol:/tmp" -v "$OUT:/out" "$IMAGE" \
    cp /tmp/swarm.ppm /out/swarm.ppm

# R over the second half of the run, when the fleet has had time to settle,
# and stopping a second before the robots do: they finish one by one, and
# the watcher keeps a stopped robot's last phase, so R falls in those last
# moments for a reason that has nothing to do with the fleet.  The watcher
# is killed, not asked to stop, so its last line may be cut off: only
# whole "<microtime> <R>" lines count.
if [ -s "$OUT/R.log" ]; then
    awk -v secs="$SWARM_SECONDS" 'NF == 2 && $1 ~ /^[0-9]+$/ { t[++m] = $1; r[m] = $2 } END {
        if (m == 0) exit;
        stop = t[1] + (secs - 1) * 1000000;
        from = t[1] + (stop - t[1]) / 2;
        lo = 1; hi = 0; s = 0; n = 0;
        for (i = 1; i <= m; i++) {
            if (t[i] < from || t[i] > stop) continue;
            s += r[i]; n++;
            if (r[i] < lo) lo = r[i]; if (r[i] > hi) hi = r[i];
        }
        if (n > 0)
            printf "R over the settled half (%d samples): mean %.3f, min %.3f, max %.3f\n",
                   n, s / n, lo, hi
        for (i = 1; i <= m && r[i] < 0.9; i++) ;
        if (i <= m) printf "R first above 0.9 %.1f s after every robot was heard\n",
                           (t[i] - t[1]) / 1000000
    }' "$OUT/R.log"
else
    echo "the watcher logged nothing: it only logs once every robot has reported"
fi
echo "phase plot: $OUT/swarm.ppm"
