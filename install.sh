#!/usr/bin/env bash
# Ocean's 14 installer (four DGX Sparks on one switch). Run on the head Spark. Safe to re-run: finished steps are skipped.
#   NODES="spark-head spark-worker-1 spark-worker-2 spark-worker-3" bash install.sh
# Options: DATA (default ~/oceans14-data, same path on every Spark), WEIGHTS (weights you already have), HEAD_IP, ROCE_CIDR, NO_START=1
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DATA="${DATA:-$HOME/oceans14-data}"; CONF="${O14_CONF:-$HOME/.config/oceans14.conf}"
ENGINE_REPO="${ENGINE_REPO:-https://github.com/Aldrise/aldrise-dsv41-spark.git}"
ENGINE_REV="b8a84a277d4493f29ec34c7960e5256bf1a00f31"   # ALDRISE Engine DSV41 v2.0.0
HF_REPO="dealignai/DeepSeek-V4.1-Flash-1214-UNCENSORED"
HF_REV="01c54b3f3a9c33dae654f06f91df1248471afce0"
ENGINE="$DATA/engine"; MODEL="$DATA/weights"; ENGRAM="$DATA/engram"; BIN=aldrise_dsv41_v2
say() { printf '\n\033[1m== %s\033[0m\n' "$*"; }
die() { printf '\033[31mERROR:\033[0m %s\n' "$*" >&2; exit 1; }
read -r -a N <<< "${NODES:-}"
[ "${#N[@]}" -eq 4 ] || die 'name the four Sparks by their SSH names, head first: NODES="spark-head spark-worker-1 spark-worker-2 spark-worker-3" bash install.sh'
case "$DATA" in *[!A-Za-z0-9/._-]*) die "DATA must be a plain path without spaces";; esac
on() { local n="$1"; shift; ssh -n -o BatchMode=yes -o StrictHostKeyChecking=accept-new "$n" "$*"; }
export RSYNC_RSH="ssh -o BatchMode=yes"

# ------------------------------------------------------------------ 1. checks
say "1/6 Checking the four Sparks"
probe='hostname; uname -m; nvidia-smi --query-gpu=name --format=csv,noheader; nvidia-smi --query-gpu=driver_version --format=csv,noheader; [ -e /usr/local/cuda/lib64/libcudart.so.13 ] && echo cuda13 || echo no-cuda13; [ -e /usr/include/infiniband/verbs.h ] && echo verbs || echo no-verbs; command -v rsync >/dev/null && command -v python3 >/dev/null && echo tools || echo no-tools'
me="$(hostname)"; ref=""
for i in 0 1 2 3; do
  n="${N[$i]}"; out="$(on "$n" "$probe")" || die "cannot reach $n over SSH without a password (the head must also be able to reach itself)"
  mapfile -t f <<< "$out"; echo "  $n: ${f[*]:1}"
  [ $i != 0 ] || [ "${f[0]}" = "$me" ] || die "run this on the head Spark: $n is not this machine"
  [ $i = 0 ] || [ "${f[0]}" != "$me" ] || die "$n is the head again; name four different Sparks"
  [ "${f[1]}" = aarch64 ] && [[ "${f[2]}" == *GB10* ]] || die "$n is not a DGX Spark"
  [ "${f[4]}" = cuda13 ] || die "$n: CUDA 13 missing in /usr/local/cuda (install cuda-toolkit-13-0)"
  [ "${f[5]}" = verbs ] || die "$n: libibverbs missing (sudo apt install libibverbs-dev ibverbs-providers)"
  [ "${f[6]}" = tools ] || die "$n: rsync or python3 missing"
  [ -n "$ref" ] || ref="${f[3]}"; [ "${f[3]}" = "$ref" ] || die "$n has driver ${f[3]}, the head has $ref; use the same on all four"
done
for t in git make g++ curl; do command -v $t >/dev/null || die "$t missing on the head"; done

links='for d in /sys/class/infiniband/*; do [ "$(cut -c1 "$d/ports/1/state" 2>/dev/null)" = 4 ] || continue; for i in $(ls "$d/device/net"); do for a in $(ip -4 -o addr show dev "$i" | tr -s " " | cut -d" " -f4); do echo "$a $(cat "/sys/class/net/$i/mtu")"; done; done; done'
if [ -z "${HEAD_IP:-}" ]; then
  all=""; for n in "${N[@]}"; do all+="$(on "$n" "$links" | sed "s/^/$n /")"$'\n'; done
  # networks that all four Sparks share on their ConnectX-7 ports
  net="$(printf '%s' "$all" | python3 -c '
import ipaddress, sys
head, seen, ips, low = sys.argv[1], {}, {}, False
for line in sys.stdin:
    if len(line.split()) != 3: continue
    node, addr, mtu = line.split(); i = ipaddress.ip_interface(addr)
    if i.ip.is_link_local: continue
    seen.setdefault(i.network, set()).add(node); low |= int(mtu) < 9000
    if node == head: ips.setdefault(i.network, str(i.ip))
good = sorted(n for n, s in seen.items() if len(s) == 4)
if good: print(ips[good[0]], ",".join(map(str, good)), int(low))' "${N[0]}")"
  [ -n "$net" ] || die "the four Sparks share no network on their ConnectX-7 ports. On a switch, give every port an address in the same network. For direct cables see the README"
  read -r HEAD_IP found low <<< "$net"; ROCE_CIDR="${ROCE_CIDR:-$found}"
  [ "$low" = 0 ] || echo "  (set MTU 9000 on every ConnectX-7 port for full speed)"
fi
ROCE_CIDR="${ROCE_CIDR:-}"; echo "  head address $HEAD_IP, networks between the Sparks: ${ROCE_CIDR:-direct cables}"
for n in "${N[@]}"; do
  on "$n" "ping -c1 -W2 $HEAD_IP >/dev/null" || die "$n cannot reach the head at $HEAD_IP"
  on "$n" "mkdir -p '$ENGINE' '$ENGRAM' '$DATA/weights-parts'"
  # GiB still to come: weights 476, memory tables 48, and some room for the engine
  need=12
  [ -n "${WEIGHTS:-}" ] || on "$n" "[ -f '$MODEL/.oceans14-weights' ]" || need=$((need + 476 - $(on "$n" "du -s --block-size=1G '$DATA/weights-parts' | cut -f1")))
  on "$n" "[ -f '$ENGRAM/.oceans14-packed' ]" || need=$((need + 48))
  free="$(on "$n" "df --output=avail --block-size=1G '$DATA' | tail -1" | tr -d ' ')"
  [ "$free" -ge "$need" ] || die "$n needs about $need GiB free for $DATA (has $free)"
done

# ------------------------------------------------------------------ 2. engine
say "2/6 Engine: ALDRISE DSV41 v2.0.0, built from source"
if [ "$(cat "$ENGINE/.oceans14-built" 2>/dev/null)" != "$ENGINE_REV" ]; then
  [ -d "$ENGINE/.git" ] || git clone -q "$ENGINE_REPO" "$ENGINE" || die "could not download the engine from $ENGINE_REPO"
  git -C "$ENGINE" cat-file -e "$ENGINE_REV^{commit}" 2>/dev/null || git -C "$ENGINE" fetch -q origin
  git -C "$ENGINE" checkout -q --detach "$ENGINE_REV" || die "the engine download doesn't have version $ENGINE_REV"
  echo "  building (about 10 minutes); log: $DATA/build.log"
  make -C "$ENGINE" -j"$(nproc)" all > "$DATA/build.log" 2>&1 || { tail -20 "$DATA/build.log"; die "the build failed"; }
  for b in $BIN pack_engram; do [ -x "$ENGINE/bin/$b" ] || die "the build made no bin/$b; see $DATA/build.log"; done
  echo "$ENGINE_REV" > "$ENGINE/.oceans14-built"
fi
for n in "${N[@]:1}"; do rsync -a --exclude .git --exclude /build "$ENGINE/" "$n:$ENGINE/" || die "could not copy the engine to $n"; done
echo "  in $ENGINE on all four"

# ------------------------------------------------------------------ 3. weights
say "3/6 Weights: $HF_REPO (476 GiB)"
# The engine would load the stock model just as happily, so every Spark must prove by file hashes that it has these weights.
check() { ssh -o BatchMode=yes "$1" "cd '$2' && xargs -P 8 -d '\n' -n 6 sh -c 'printf \"%s\\n\" \"\$@\" | sha256sum -c --status -' _" < "$HERE/weights.sha256"; }
ready() { [ "$(on "$1" "cat '$MODEL/.oceans14-weights' 2>/dev/null")" = "$HF_REV" ]; }
# WEIGHTS: use a folder you already have. It stays as it is: we make a folder of links to it, with our mark inside.
adopt() {
  on "$1" "[ -d '$WEIGHTS' ]" || return 1
  echo "  $1: checking $WEIGHTS against the published hashes (several minutes)"
  check "$1" "$WEIGHTS" || return 1
  on "$1" "set -e; [ ! -e '$MODEL' ] || { echo '$MODEL is in the way' >&2; exit 1; }; from=\$(realpath '$WEIGHTS'); mkdir -p '$MODEL.new'
    cd \"\$from\"; find . -name .cache -prune -o -type d -print | (cd '$MODEL.new' && xargs -d '\n' mkdir -p)
    find . -name .cache -prune -o ! -type d -print | while read -r p; do ln -sfn \"\$(realpath \"\$p\")\" '$MODEL.new'/\"\$p\"; done
    echo $HF_REV > '$MODEL.new/.oceans14-weights'; mv '$MODEL.new' '$MODEL'"
}
if ! ready "${N[0]}"; then
  if [ -n "${WEIGHTS:-}" ]; then
    adopt "${N[0]}" || die "could not use $WEIGHTS: a file is missing, damaged or not from these weights"
  else
    command -v hf >/dev/null || die "install the Hugging Face CLI first: pip install -U 'huggingface_hub[cli]'"
    echo "  read the licence on the model page first: https://huggingface.co/$HF_REPO"
    hf download "$HF_REPO" --revision "$HF_REV" --local-dir "$DATA/weights-parts"
    echo "  checking every file against its published hash (several minutes)"
    check "${N[0]}" "$DATA/weights-parts" || die "a file in $DATA/weights-parts is damaged; delete that folder and run this again"
    [ ! -e "$MODEL" ] || die "$MODEL is in the way; move it and run this again"
    echo "$HF_REV" > "$DATA/weights-parts/.oceans14-weights"; mv "$DATA/weights-parts" "$MODEL"
  fi
fi
echo "  ${N[0]} has the right weights"
for n in "${N[@]:1}"; do
  if ! ready "$n" && ! { [ -n "${WEIGHTS:-}" ] && adopt "$n"; }; then
    ip="$(on "$n" "$links" | python3 -c '
import ipaddress, sys
nets = [ipaddress.ip_network(x) for x in sys.argv[1].split(",") if x]
print(next((l.split("/")[0] for l in sys.stdin if any(ipaddress.ip_interface(l.split()[0]).ip in k for k in nets)), ""))' "$ROCE_CIDR")"
    echo "  copying to $n"
    c=(-aL --partial --info=progress2 --exclude .cache --exclude .oceans14-weights "$MODEL/" "$n:$DATA/weights-parts/")
    # over the switch when that address takes the same login, else over the normal network
    { [ -n "$ip" ] && RSYNC_RSH="ssh -o BatchMode=yes -o StrictHostKeyChecking=accept-new -o HostName=$ip" rsync "${c[@]}"; } || rsync "${c[@]}" || die "the copy to $n broke off; run this again to go on"
    check "$n" "$DATA/weights-parts" || die "the copy on $n is damaged; run this again"
    on "$n" "[ ! -e '$MODEL' ] && mv '$DATA/weights-parts' '$MODEL' && echo $HF_REV > '$MODEL/.oceans14-weights'" || die "$n: $MODEL is in the way; move it and run again"
  fi
  echo "  $n has the right weights"
done

# ------------------------------------------------------------------ 4. memory tables
say "4/6 Memory tables, 48 GB on each Spark (a few minutes)"
pids=()
for i in 0 1 2 3; do
  on "${N[$i]}" "[ \"\$(cat '$ENGRAM/.oceans14-packed' 2>/dev/null)\" = '$HF_REV $ENGINE_REV $i' ] || { cd '$ENGINE' && ./bin/pack_engram --model-dir '$MODEL' --out-dir '$ENGRAM' --tp-size 4 --rank $i > '$DATA/engram.log' 2>&1 && echo '$HF_REV $ENGINE_REV $i' > '$ENGRAM/.oceans14-packed'; }" &
  pids+=($!)
done
bad=0; for i in 0 1 2 3; do wait "${pids[$i]}" && echo "  ${N[$i]} ready" || { echo "  ${N[$i]} failed; see $DATA/engram.log there"; bad=1; }; done
[ $bad = 0 ] || die "the memory tables are not complete; fix the problem and run this again"

# ------------------------------------------------------------------ 5. settings
say "5/6 Settings"
mkdir -p "$(dirname "$CONF")"
printf 'DATA=%q\nNODES=%q\nHEAD_IP=%q\nROCE_CIDR=%q\n' "$DATA" "${N[*]}" "$HEAD_IP" "$ROCE_CIDR" > "$CONF"
chmod +x "$HERE/oceans14"; echo "  $CONF"

# ------------------------------------------------------------------ 6. start
if [ "${NO_START:-0}" = 1 ]; then say "Done. Start with: $HERE/oceans14 start"; exit 0; fi
say "6/6 Start and a short test"
"$HERE/oceans14" start
. "$HERE/profiles/oceans14-tp4.env"; [ "$BIND" != 0.0.0.0 ] || BIND=127.0.0.1; bash "$HERE/tools/smoke.sh" "$BIND" "$PORT"
say "Ready. Stop: $HERE/oceans14 stop   Start: $HERE/oceans14 start"
