#!/usr/bin/env bash
# Ocean's 14 installer (four DGX Sparks on one switch). Run on the head Spark. Safe to re-run: finished steps are skipped.
#   NODES="spark-head spark-worker-1 spark-worker-2 spark-worker-3" bash install.sh
# Options: DATA (default ~/oceans14-data, same path on every Spark), WEIGHTS (weights you already have), HEAD_IP, ROCE_CIDR, NO_START=1, VERIFY=1 (check everything again)
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DATA="${DATA:-$HOME/oceans14-data}"; CONF="${O14_CONF:-$HOME/.config/oceans14.conf}"
ENGINE_REPO="${ENGINE_REPO:-https://github.com/Aldrise/aldrise-dsv41-spark.git}"
ENGINE_REV="4a33fee1765e394ee517bd1fcc73297e848ee5af"   # ALDRISE Engine DSV41 v2.0.1
TABLE_REV="b8a84a277d4493f29ec34c7960e5256bf1a00f31"    # v2.0.0: its table maker and word table are the same files in v2.0.1, so its memory tables stay
FIX="$HERE/patches"; FIX_SHA="20f0899e58e2b16c77ccb177387c8afa2c4ef62b710e0a3ebb7d82bc4b9dbfe8"   # our fix on top, all files as one hash; see the README
HF_REPO="dealignai/DeepSeek-V4.1-Flash-1214-UNCENSORED"
HF_REV="01c54b3f3a9c33dae654f06f91df1248471afce0"
DRAFT_REPO="ALDRISE/DeepSeek-V4.1-Flash-1214-ALDRISE-SM121"; DRAFT_REV="50871d35759120041a44f75085956276b41e67e3"
DRAFT_FILE="fp8_u11_spark_super.safetensors"; DRAFT_SHA="59c4db4dbc3ea2b8bbf80710b3646a1e9f1d1f21ad84a05a29df285cb84d8fc8"
ENGINE="$DATA/engine"; MODEL="$DATA/weights"; ENGRAM="$DATA/engram"; DRAFT="$DATA/draft"; BIN=aldrise_dsv41_v2
say() { printf '\n\033[1m== %s\033[0m\n' "$*"; }
die() { printf '\033[31mERROR:\033[0m %s\n' "$*" >&2; exit 1; }
read -r -a N <<< "${NODES:-}"
[ "${#N[@]}" -eq 4 ] || die 'name the four Sparks by their SSH names, head first: NODES="spark-head spark-worker-1 spark-worker-2 spark-worker-3" bash install.sh'
case "$DATA" in *[!A-Za-z0-9/._-]*) die "DATA must be a plain path without spaces";; esac
on() { local n="$1"; shift; ssh -n -o BatchMode=yes -o StrictHostKeyChecking=accept-new "$n" "$*" 9>&-; }
export RSYNC_RSH="ssh -o BatchMode=yes"

# A finished folder gets a seal: a note inside with its version and the size and times of every file. Re-runs compare only that,
# which takes a second. A file that changed, vanished or was swapped breaks the seal, and then the folder is checked in full.
WSEAL=.oceans14-weights; TSEAL=.oceans14-packed; DSEAL=.oceans14-draft
files="find -L . -name .cache -prune -o -type f ! -name '.oceans14-*'"
list="$files -printf '%s %T@ %C@ %P\n' | LC_ALL=C sort"
# seal NODE FOLDER SEAL VERSION; "sync" also reports a disk that failed to store what was written
seal() { on "$1" "set -e -o pipefail; cd '$2'; $files -print0 | xargs -0 -r sync -d; { echo '$4'; $list; } > $3.new; mv $3.new $3"; }
# engine_id NODE: one hash over the engine and its word table, the same command as in oceans14
engine_id() { on "$1" "cd '$ENGINE' && [ -s bin/$BIN ] && [ -s assets/engram_tokmap.bin ] && sha256sum bin/$BIN assets/engram_tokmap.bin 2>/dev/null | sha256sum | cut -d' ' -f1"; }
sealed() { [ "${VERIFY:-0}" != 1 ] && on "$1" "cd '$2' 2>/dev/null && [ -f $3 ] && [ \"\$(cat $3)\" = \"\$(echo '$4'; $list)\" ]"; }

# ------------------------------------------------------------------ 1. checks
say "1/7 Checking the four Sparks"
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
# One install, start or restart at a time for this folder. We keep the lock until the short test is over.
nowrite="cannot write to $DATA. Set DATA to a folder that you can write to on all four Sparks"
mkdir -p "$DATA" && touch "$DATA/.start.lock" || die "${N[0]}: $nowrite"
exec 9>> "$DATA/.start.lock"; flock -n 9 || die "another install or start is still running for $DATA. Nothing was changed"
for i in 0 1 2 3; do
  n="${N[$i]}"
  on "$n" "ping -c1 -W2 $HEAD_IP >/dev/null" || die "$n cannot reach the head at $HEAD_IP"
  on "$n" "mkdir -p '$ENGINE' '$ENGRAM' '$DRAFT' '$DATA/weights-parts' && [ -w '$DATA' ] && [ -w '$ENGINE' ]" ||
    die "$n: $nowrite"
  # a re-run would replace the engine under a server that is answering people
  busy="$(on "$n" "b=\$(readlink -f '$ENGINE')/bin/$BIN; for p in /proc/[0-9]*; do case \"\$(readlink \$p/exe 2>/dev/null)\" in \"\$b\"*) echo \$p;; esac; done")" ||
    die "cannot check whether a server is running on $n. The engine was not changed"
  [ -z "$busy" ] || die "the server is running on $n from $DATA. Stop it first ($HERE/oceans14 stop)"
  # GiB still to come: weights 476, memory tables 48, draft file 8, and some room for the engine
  need=12; ! on "$n" "[ -x '$ENGINE/bin/$BIN' ]" || need=2
  [ -n "${WEIGHTS:-}" ] || sealed "$n" "$MODEL" "$WSEAL" "$HF_REV" || need=$((need + $(on "$n" "d='$MODEL'; [ -f \"\$d/$WSEAL\" ] || d='$DATA/weights-parts'; g=\$(du -sL --block-size=1G \"\$d\" | cut -f1); echo \$((g < 476 ? 476 - g : 0))")))
  sealed "$n" "$ENGRAM" "$TSEAL" "$HF_REV $TABLE_REV $i" || need=$((need + $(on "$n" "g=\$(du -sL --block-size=1G '$ENGRAM' | cut -f1); echo \$((g < 48 ? 48 - g : 0))")))
  sealed "$n" "$DRAFT" "$DSEAL" "$DRAFT_SHA" || need=$((need + 8))
  free="$(on "$n" "df --output=avail --block-size=1G '$DATA' | tail -1" | tr -d ' ')"
  [ "$free" -ge "$need" ] || die "$n needs about $need GiB free for $DATA (has $free)"
done

# ------------------------------------------------------------------ 2. engine
say "2/7 Engine: ALDRISE DSV41 v2.0.1 with our fix, built from source"
if [ "$(cat "$ENGINE/.oceans14-built" 2>/dev/null)" != "$ENGINE_REV $FIX_SHA $(engine_id "${N[0]}")" ]; then
  rm -f "$ENGINE/.oceans14-built" "$ENGINE/bin/$BIN"   # from here on oceans14 refuses to start until all of this is done
  [ "$(cat "$FIX"/*.patch | sha256sum | cut -d' ' -f1)" = "$FIX_SHA" ] || die "a file in $FIX is missing or changed; download this repository again"
  [ -d "$ENGINE/.git" ] || git clone -q "$ENGINE_REPO" "$ENGINE" || die "could not download the engine from $ENGINE_REPO"
  git -C "$ENGINE" cat-file -e "$ENGINE_REV^{commit}" 2>/dev/null || git -C "$ENGINE" fetch -q origin
  # From another engine version: its source has the old fixes in it. Keep a copy of what was changed, then take the new version as it is.
  was="$(git -C "$ENGINE" rev-parse HEAD)" || die "$ENGINE is not a usable download of the engine. Move that folder away and run this again"
  if [ "$was" != "$ENGINE_REV" ]; then
    git -C "$ENGINE" cat-file -e "$ENGINE_REV^{commit}" 2>/dev/null || die "the engine download doesn't have version $ENGINE_REV"
    if ! git -C "$ENGINE" diff --quiet HEAD; then
      git -C "$ENGINE" diff --binary HEAD > "$DATA/engine-changes-${was:0:8}.diff" && git -C "$ENGINE" reset -q --hard || die "could not put the old engine source aside in $ENGINE. Move that folder away and run this again"
    fi
    rm -rf "$ENGINE/build"
  fi
  git -C "$ENGINE" checkout -q --detach "$ENGINE_REV" || die "the engine download doesn't have version $ENGINE_REV"
  for p in "$FIX"/*.patch; do
    ! git -C "$ENGINE" apply -R --check "$p" 2>/dev/null || continue   # an earlier run applied it already
    git -C "$ENGINE" apply --check "$p" || die "$p doesn't fit the source in $ENGINE. Move that folder away and run this again"
    rm -rf "$ENGINE/build"; git -C "$ENGINE" apply "$p"   # they change shared headers: build everything again
  done
  echo "  building (about 10 minutes); log: $DATA/build.log"
  make -C "$ENGINE" -j"$(nproc)" all > "$DATA/build.log" 2>&1 || { tail -20 "$DATA/build.log"; die "the build failed"; }
  for b in $BIN pack_engram; do [ -x "$ENGINE/bin/$b" ] || die "the build made no bin/$b; see $DATA/build.log"; done
  id="$(engine_id "${N[0]}")" && [ -n "$id" ] || die "the engine folder has no word table (assets/engram_tokmap.bin)"; echo "$ENGINE_REV $FIX_SHA $id" > "$ENGINE/.oceans14-built"
fi
# The engine's table maker ignores a disk that fails at the very end. We build our own copy that stops there; his files stay as they are.
if [ ! -x "$ENGINE/bin/pack_engram_checked" ]; then
  src="$(sed 's|^    ::fdatasync(dst_fd);$|    if (::fdatasync(dst_fd) != 0) { std::perror("Error: the disk did not store the table"); ::close(dst_fd); ::close(src_fd); ::unlink(tmp_path); return false; }|' "$ENGINE/tools/pack_engram.cpp")"
  [[ "$src" == *"did not store the table"* ]] || die "the engine's table maker is not the version we know"
  g++ -O3 -std=c++17 -x c++ - -o "$ENGINE/bin/pack_engram_checked.new" <<< "$src" || die "could not build the table maker"
  mv "$ENGINE/bin/pack_engram_checked.new" "$ENGINE/bin/pack_engram_checked"
fi
for n in "${N[@]:1}"; do
  rsync -a --checksum --exclude .git --exclude /build "$ENGINE/" "$n:$ENGINE/" || die "could not copy the engine to $n"
  [ "$(engine_id "$n")" = "$(engine_id "${N[0]}")" ] || die "$n did not get the same engine; run this again"
done
echo "  in $ENGINE on all four"

# ------------------------------------------------------------------ 3. weights
say "3/7 Weights: $HF_REPO (476 GiB)"
# The engine would load the stock model just as happily, so every Spark must prove by file hashes that it has these weights.
# hash NODE FOLDER: compares all 48 weight files with their published hashes; the names of missing or damaged ones go in BAD
hash() {
  local out; BAD=()
  out="$(ssh -o BatchMode=yes "$1" "cd '$2' && { LC_ALL=C xargs -P 8 -d '\n' -n 6 sh -c 'printf \"%s\\n\" \"\$@\" | sha256sum -c --quiet - 2>/dev/null' _; echo \"rc \$?\"; }" < "$HERE/weights.sha256")" || die "lost contact with $1 while checking $2"
  mapfile -t BAD < <(sed -n 's/: FAILED.*//p' <<< "$out")
  [ "${#BAD[@]}" = 0 ] || return 1
  [ "${out##*$'\n'}" = "rc 0" ] || die "the check of $2 on $1 did not finish"
}
ready() { sealed "$1" "$MODEL" "$WSEAL" "$HF_REV"; }
finish() { seal "$1" "$2" "$WSEAL" "$HF_REV" || die "$1: could not store $2 safely; check the disk and run this again"; [ "$2" = "$MODEL" ] || on "$1" "mv -T '$2' '$MODEL'" || die "$1: could not rename $2"; }
drop() { echo "  $1: fetching again: ${BAD[*]}"; on "$1" "cd '$2' && rm -f -- ${BAD[*]@Q}"; }
# WEIGHTS: use a folder you already have. It stays as it is: we make a folder of links to it, with our seal inside.
adopt() {
  on "$1" "[ -d '$WEIGHTS' ]" || return 1
  echo "  $1: checking $WEIGHTS against the published hashes (several minutes)"
  hash "$1" "$WEIGHTS" || { echo "  $1: missing, damaged or not from these weights: ${BAD[*]}"; return 1; }
  on "$1" "set -e; from=\$(realpath '$WEIGHTS'); rm -rf '$MODEL.new'; mkdir -p '$MODEL.new'
    cd \"\$from\"; find . -name .cache -prune -o -type d -print | (cd '$MODEL.new' && xargs -d '\n' mkdir -p)
    find . -name .cache -prune -o ! -type d -print | while read -r p; do ln -sfn \"\$(realpath \"\$p\")\" '$MODEL.new'/\"\$p\"; done" || return 1
  finish "$1" "$MODEL.new"
}
# copy NODE FROM TO [rsync options]: over the switch when that address takes the same login, else over the normal network
copy() {
  local n="$1" from="$2" to="$3" ip c; shift 3
  ip="$(on "$n" "$links" | python3 -c '
import ipaddress, sys
nets = [ipaddress.ip_network(x) for x in sys.argv[1].split(",") if x]
print(next((l.split("/")[0] for l in sys.stdin if any(ipaddress.ip_interface(l.split()[0]).ip in k for k in nets)), ""))' "$ROCE_CIDR")"
  c=(-aL --partial --info=progress2 --exclude .cache --exclude '.oceans14-*' "$@" "$from/" "$n:$to/")
  { [ -n "$ip" ] && RSYNC_RSH="ssh -o BatchMode=yes -o StrictHostKeyChecking=accept-new -o HostName=$ip" rsync "${c[@]}"; } || rsync "${c[@]}" || die "the copy to $n broke off; run this again to go on"
}
# the small files have no published hash here, so compare them with the head's
small() { copy "$1" "$MODEL" "$2" --checksum --exclude '*.safetensors'; }
linked() { on "$1" "[ -n \"\$(find '$MODEL' -type l -print -quit)\" ]"; }
# recheck NODE: sets "dir", the folder that still needs work, or leaves it empty when the weights are right after all
recheck() {
  dir="$DATA/weights-parts"
  on "$1" "[ -e '$MODEL' ]" || return 0
  on "$1" "[ -f '$MODEL/$WSEAL' ]" || die "$1: $MODEL is in the way; move it and run this again"
  echo "  $1: checking the weights against the published hashes (several minutes)"
  if hash "$1" "$MODEL"; then
    [ "$1" = "${N[0]}" ] || linked "$1" || small "$1" "$MODEL"
    finish "$1" "$MODEL"; dir=""; return 0
  fi
  ! linked "$1" || die "$1: missing or damaged in the folder you gave as WEIGHTS: ${BAD[*]}. We did not touch it. Repair it, or delete $MODEL (it only holds links), and run this again"
  drop "$1" "$MODEL"; dir="$MODEL"
}
if ! ready "${N[0]}"; then
  recheck "${N[0]}"
  if [ -z "$dir" ]; then :
  elif [ -n "${WEIGHTS:-}" ] && [ "$dir" != "$MODEL" ]; then
    adopt "${N[0]}" || die "could not use $WEIGHTS: a file is missing, damaged or not from these weights"
  else
    command -v hf >/dev/null || die "install the Hugging Face CLI first: pip install -U 'huggingface_hub[cli]'"
    echo "  read the licence on the model page first: https://huggingface.co/$HF_REPO"
    for try in 1 2; do
      hf download "$HF_REPO" --revision "$HF_REV" --local-dir "$dir" || die "the download broke off; run this again to go on"
      echo "  checking every file against its published hash (several minutes)"
      ! hash "${N[0]}" "$dir" || break
      [ $try = 1 ] || die "still damaged after a second download: ${BAD[*]}. Check the disk and run this again"
      drop "${N[0]}" "$dir"
    done
    finish "${N[0]}" "$dir"
  fi
fi
echo "  ${N[0]} has the right weights"
for n in "${N[@]:1}"; do
  if ! ready "$n"; then
    recheck "$n"
    if [ -n "$dir" ] && ! { [ -n "${WEIGHTS:-}" ] && [ "$dir" != "$MODEL" ] && adopt "$n"; }; then
      echo "  copying to $n"
      for try in 1 2; do
        copy "$n" "$MODEL" "$dir"
        ! hash "$n" "$dir" || break
        [ $try = 1 ] || die "still damaged on $n after a second copy: ${BAD[*]}. Check the disk and run this again"
        drop "$n" "$dir"
      done
      small "$n" "$dir"
      finish "$n" "$dir"
    fi
  fi
  echo "  $n has the right weights"
done

# ------------------------------------------------------------------ 4. memory tables
say "4/7 Memory tables, 48 GB on each Spark (a few minutes)"
tables() {
  local id="$HF_REV $TABLE_REV $2"
  ! sealed "$1" "$ENGRAM" "$TSEAL" "$id" || return 0
  local link; link="$(on "$1" "find '$ENGRAM' -name .cache -prune -o -type l -print -quit")" || return 1
  # A seal from our first installers holds only the version. If the tables have the right headers and sizes, keep them.
  if [ "${VERIFY:-0}" != 1 ] && on "$1" "[ \"\$(cat '$ENGRAM/$TSEAL' 2>/dev/null)\" = '$id' ] && cd '$ENGINE' && ./bin/pack_engram_checked --verify --out-dir '$ENGRAM' --tp-size 4 --rank $2 > '$DATA/engram.log' 2>&1"; then
    [ -n "$link" ] || seal "$1" "$ENGRAM" "$TSEAL" "$id"; return
  fi
  # Never delete through a link: something else may be using those tables.
  [ -z "$link" ] || { echo "  $1: $link is a link, so we did not touch its tables. Remove the link and run this again to make new ones" >&2; return 1; }
  on "$1" "rm -f '$ENGRAM'/engram-*.bin '$ENGRAM'/*.tmp '$ENGRAM/$TSEAL'; cd '$ENGINE' && ./bin/pack_engram_checked --model-dir '$MODEL' --out-dir '$ENGRAM' --tp-size 4 --rank $2 > '$DATA/engram.log' 2>&1" &&
    seal "$1" "$ENGRAM" "$TSEAL" "$id"
}
pids=()
for i in 0 1 2 3; do tables "${N[$i]}" $i & pids+=($!); done
bad=0; for i in 0 1 2 3; do wait "${pids[$i]}" && echo "  ${N[$i]} ready" || { echo "  ${N[$i]} failed; see the message above or $DATA/engram.log there"; bad=1; }; done
[ $bad = 0 ] || die "the memory tables are not complete; fix the problem and run this again"

# ------------------------------------------------------------------ 5. draft file
say "5/7 Robert's draft file (7.4 GiB)"
right() { on "$1" "cd '$DRAFT' && echo '$DRAFT_SHA  $2' | sha256sum -c --status - 2>/dev/null"; }
get() {
  curl -fL --retry 3 -C - -o "$DRAFT/$DRAFT_FILE.part" "https://huggingface.co/$DRAFT_REPO/resolve/$DRAFT_REV/$DRAFT_FILE" ||
    die "the draft file's download broke off; run this again to go on"
}
for n in "${N[@]}"; do
  if ! sealed "$n" "$DRAFT" "$DSEAL" "$DRAFT_SHA"; then
    if ! right "$n" "$DRAFT_FILE"; then
      on "$n" "rm -f '$DRAFT/$DRAFT_FILE'"
      for try in 1 2; do
        if [ "$n" != "${N[0]}" ]; then copy "$n" "$DRAFT" "$DRAFT"; ! right "$n" "$DRAFT_FILE" || break
        else
          # a finished part may be left from a run that was stopped while checking
          right "$n" "$DRAFT_FILE.part" || get
          ! right "$n" "$DRAFT_FILE.part" || { mv "$DRAFT/$DRAFT_FILE.part" "$DRAFT/$DRAFT_FILE"; break; }
        fi
        on "$n" "rm -f '$DRAFT/$DRAFT_FILE' '$DRAFT/$DRAFT_FILE.part'"
        [ $try = 1 ] || die "the draft file is still damaged on $n after a second try. Check the disk and run this again"
      done
    fi
    seal "$n" "$DRAFT" "$DSEAL" "$DRAFT_SHA" || die "$n: could not store the draft file safely; check the disk and run this again"
  fi
  echo "  $n ready"
done

# ------------------------------------------------------------------ 6. settings
say "6/7 Settings"
mkdir -p "$(dirname "$CONF")"
printf 'DATA=%q\nNODES=%q\nHEAD_IP=%q\nROCE_CIDR=%q\n' "$DATA" "${N[*]}" "$HEAD_IP" "$ROCE_CIDR" > "$CONF"
chmod +x "$HERE/oceans14"; echo "  $CONF"

# ------------------------------------------------------------------ 7. start
if [ "${NO_START:-0}" = 1 ]; then say "Done. Start with: $HERE/oceans14 start"; exit 0; fi
say "7/7 Start and a short test"
export O14_START_ID="$(date +%s)-$$-$RANDOM"   # marks the server we start here; the cleanup below stops only that one
"$HERE/oceans14" start
. "$HERE/profiles/oceans14-tp4.env"; [ "$BIND" != 0.0.0.0 ] || BIND=127.0.0.1
trap 'trap "" INT TERM HUP; "$HERE/oceans14" undo || true' EXIT; trap 'exit 130' INT TERM HUP   # don't leave a server running that failed its test
bash "$HERE/tools/smoke.sh" "$BIND" "$PORT" || die "the short test failed, so the server is being stopped. See $DATA/engine.log on each Spark"
trap - EXIT INT TERM HUP
say "Ready. Stop: $HERE/oceans14 stop   Start: $HERE/oceans14 start"
