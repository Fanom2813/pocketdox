#!/bin/bash
# gastro_run.sh <name> <round> [tests]: one run of the suite for one server, on a machine with 4 CPUs. The server has CPU 0-2
# and the load generator CPU 3. <name> is pocketbase, pocketbun, or the folder of a PocketDox build in /root/pdbench/dox.
# It runs without a network (loopback only), because the servers of the suite listen everywhere with a known password, and
# with a low CPU weight, because the machine has a live site.
set -uo pipefail
R=/root/pdbench; name=$1; round=$2; tests=${3:-create,auth,search,custom,delete}
if [ "${INNER:-}" = "" ]; then
  exec systemd-run --quiet --wait --collect --unit="pdbench-$name-$round" -p PrivateNetwork=yes -p CPUWeight=10 -p MemoryMax=6G \
    -p LimitNOFILE=65535 -E INNER=1 -E HOME=/root -E WARMUP="${WARMUP:-1000}" /bin/bash "$R/gastro_run.sh" "$name" "$round" "$tests"
fi
export PATH=$R/bin:$PATH TMPDIR=$R/tmp; mkdir -p $R/tmp $R/res; cd $R/pocketbun; out=$R/res/$name-$round
export POCKETBUN_BENCH_EXTERNAL_LOAD_TOKEN=local POCKETBUN_BENCH_EXTERNAL_LOAD_URL=http://127.0.0.1:19100 POCKETBUN_BENCH_TARGET_HOST=127.0.0.1
export POCKETBUN_BENCHMARK_WARMUP_REQUESTS=$WARMUP POCKETBUN_BENCHMARK_RUN=$tests POCKETBUN_BENCHMARK_RESULT_FILE=$out.md
export POCKETBUN_BENCHMARK_RESULT_LATEST_FILE=$R/tmp/latest.txt POCKETBUN_BENCH_SERVER_WORKERS=3 POCKETBUN_GO_BIN=$R/bin/go
POCKETBUN_BENCH_LOAD_LOG=$out.load.jsonl taskset -c 3 bun scripts/bench_external_load_server.ts > $out.load.log 2>&1 & load=$!
peak() { while sleep 1; do ps -eo rss=,args= | awk -v t="$(date +%s)" '/pdbench|app-upstream|bench_app|bench_upstream/ && !/load_server|awk/ {s+=$1} END {print t, int(s/1024)}'; done; }
peak > $out.mem & mem=$!
sleep 1; start=$(date +%s); read -r _ u0 n0 s0 i0 w0 h0 q0 st0 _ < /proc/stat
case $name in
  pocketbase) GOMAXPROCS=3 taskset -c 0-2 bun scripts/bench_run_upstream.ts ;;
  pocketbun) taskset -c 0-2 bun scripts/bench_run_upstream_pocketbun.ts ;;
  *) POCKETDOX_BIN=$R/dox/$name/bundle/bin/bench_app taskset -c 0-2 bun scripts/bench_run_upstream_pocketdox.ts ;;
esac > $out.log 2>&1
code=$?; read -r _ u1 n1 s1 i1 w1 h1 q1 st1 _ < /proc/stat
all=$((u1+n1+s1+i1+w1+h1+q1+st1-u0-n0-s0-i0-w0-h0-q0-st0))
echo "exit=$code seconds=$(($(date +%s)-start)) steal=$((100*(st1-st0)/all))% peak_mib=$(sort -k2 -n $out.mem | tail -1 | cut -d' ' -f2)" > $out.info
kill $load $mem; exit $code
