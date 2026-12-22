![Ocean's 14: DeepSeek V4.1 1214 uncensored on four DGX Sparks](charts/banner.png)

# DSV4.1-1214 Ocean's 14 B.E. (Blackwellboy Edition)

Uncensored **DeepSeek-V4.1-Flash-1214** on **four DGX Sparks**, running on Robert Aldridge's
[ALDRISE Engine DSV41 v2.0.0](https://github.com/Aldrise/aldrise-dsv41-spark). OpenAI- and Anthropic-style API, one-line install.

The speed is Robert's work. This repository adds the uncensored weights, checks that every Spark really has them, and
an installer that sets up all four Sparks. The engine is his v2.0.0 release with three fixes of ours on top ([Long chats](#long-chats), [Changes](#changes)), built from his source on your own Spark. The tool that makes the memory tables gets
one extra check, as a separate copy: it stops when the disk fails to store a table.

| | |
|---|---|
| Engine | [ALDRISE Engine DSV41 v2.0.0](https://github.com/Aldrise/aldrise-dsv41-spark/tree/b8a84a277d4493f29ec34c7960e5256bf1a00f31), Apache-2.0, C++ and CUDA 13, no Python in the server |
| Model | [`dealignai/DeepSeek-V4.1-Flash-1214-UNCENSORED`](https://huggingface.co/dealignai/DeepSeek-V4.1-Flash-1214-UNCENSORED/tree/01c54b3f3a9c33dae654f06f91df1248471afce0) at commit `01c54b3f`, used as published (476 GiB) |
| Hardware | 4x DGX Spark on one 200G switch |
| Context | 270,336 tokens per request by default, up to 8 conversations at once |
| API | `/v1/chat/completions`, `/v1/completions`, `/v1/messages` on the head Spark, port 8000 |

## Speed

Measured by us on 22 December 2026 on four Sparks and one 200G switch, with the uncensored weights, temperature 0 and
thinking off. Your numbers will move with the network, clocks and cooling.

| Writing, tokens per second | Prose | Code |
|---|---:|---:|
| 1 user, middle of 5 runs | 67.3 | 111.5 |
| 1 user, lowest to highest | 67.2 to 72.6 | 100.9 to 120.3 |
| 8 users, total, average of 2 runs | 160.1 | 289.5 |

Measured on the first public build. Every user and every run had a different prompt, with answers of up to 800 tokens (`tools/bench.sh`). The 8-user totals include
the time to read the prompts. The table was measured while the engine still read short prompts together, which this release now turns
off (see [Known limits](#known-limits)). Measured again with the second update, so with all three
fixes and prompts read one at a time: 66.9 for prose and 113.7 for code with 1 user, 166.5 and 277.1 in total with 8 users.

This is with Robert's draft file, which helps the engine guess the next words; the model still checks every guess. We didn't compare
with and without it on this build. Robert made it for the original DeepSeek weights.

| Reading a new prompt, generated text | Tokens per second, three runs |
|---|---:|
| 32K tokens | 8,060 / 14,560 / 11,968 |
| 131K tokens | 14,704 / 15,444 / 15,361 |

| Reading a new prompt, real text | Tokens per second, one run each |
|---|---:|
| 31,469 tokens | 13,145 |
| 26,311 tokens | 14,061 |
| 37,123 tokens | 14,563 |

The first table was measured on the first public build; three runs each with the second update gave 14,900 to 15,062 at 32K and
15,226 to 15,901 at 131K. Its prompts are random sentences from a list of only 32 words, new for
every run, with a code to find; all answers were right. Text like that can read faster than real text. The second table is three
different real texts, timed until the first token, after other long prompts. It was measured on our test build, which has the same long-chat fix.
The first long prompt after a start is slower, as the first 32K run shows.
All runs used the 4-bit shortcut described under [Precision](#precision).
In an earlier comparison on one setup, that shortcut made reading about 30% faster.

Turning thinking on or off in a chat of about 48,000 tokens makes the engine read all of it again: 2.6 to 2.7 seconds to the first word.
To keep the read text, send `"stable_thinking_prefix": true` in every request of the chat, from the first one on. Then turning thinking on
took 0.13 and 0.18 seconds (two runs). Both were measured on the engine this installer builds.

Robert's own numbers, on the original DeepSeek weights, are in
[his README](https://github.com/Aldrise/aldrise-dsv41-spark#readme).

## Precision

The weights are used as published. By our reading of the engine's source, the preset we use (`golden_w70_flags.json`) takes
two shortcuts while **reading prompts**: the experts work with 4-bit activations where the model's reference code uses
8-bit (`DSV41_PF_MOE_FP4=1`), and in larger chunks the Sparks exchange expert results in 8-bit. So answers can differ from
the reference code's. With the 4-bit shortcut on and off, 9 of 9 fixed prompts gave the same answer at temperature 0. That is a small check.
To turn it off, add `export DSV41_PF_MOE_FP4=0` to `profiles/oceans14-tp4.env`.

## Long chats

The installer adds three fixes of ours to Robert's engine (the other two are under [Changes](#changes)). This part is about
[`patches/long-chat-fix.patch`](patches/long-chat-fix.patch). While reading a prompt, some
later layers reuse a list, made by an earlier layer, of the places in the text worth looking at. In v2.0.0 a later layer could pick up the
list of an earlier token, and then miss a detail. With the fix every layer uses the list of its own token.

On 22 December 2026 we hid one code in each long text and asked for it, once at temperature 0 and then 10 more times with
temperature 1, `top_p` 0.95 and `top_k` 20:

| Right answers | Temperature 0 | Temperature 1 |
|---|---:|---:|
| 20 texts of 130,000 to 260,000 tokens, before the fix | 17 of 20 | 172 of 200 |
| The same 20 texts, with the fix | 20 of 20 | 200 of 200 |
| 24 other texts of real writing and code, 105,000 to 245,000 tokens, with the fix | 24 of 24 | 240 of 240 |

- Of the 20 texts, 17 are random words, which is harder than normal text, and 3 are real writing and code.
- On 12 prompts, the fixed engine was as sure of the right answer as a slow mode that skips no work.
- Before the fix, a wrong answer could be a made-up code or a piece of text from elsewhere in the prompt. It depended on the size of the
  engine's last reading step, not on length alone. By the source, new text of about 2,700 tokens or more could be affected.
- On the test build described below, reading was as fast with the fix as without it.
- This is a simple test: one user, one hidden line. We haven't tested harder work, such as joining facts from several places.
- The long tests in the table ran on a test build with the same fix behind a switch, plus other changes of ours that were turned off. The
  installer's own build passed a shorter check: on six prompts of about 230,000 tokens it was at least 99% sure of the right first word.
- All of these tests ran with Robert's draft file loaded.

## What you need

- 4x DGX Spark on DGX OS with CUDA 13 and the same driver, called **spark-head** and **spark-worker-1** to **-3** below.
- One switch, with every connected ConnectX-7 port on a network that all four Sparks share, MTU 9000.
- SSH without a password from the head to all four, itself included, with the same user name and home folder.
  If the home folders differ, set `DATA` to a folder that you can write to under the same path on all four.
- About **545 GiB** free on every Spark: 476 GiB for the weights, 48 GB for the engine's memory tables and 7.4 GiB for the draft file.
- On every Spark: `sudo apt install libibverbs-dev ibverbs-providers rsync python3`. On the head also: `git make g++ curl`
  and the Hugging Face command line tool (`pip install -U 'huggingface_hub[cli]'`).

## Install

On the **head**:

```sh
git clone https://github.com/Blackwellboy/dsv41-1214-oceans14-be.git ~/oceans14
NODES="spark-head spark-worker-1 spark-worker-2 spark-worker-3" bash ~/oceans14/install.sh
```

It checks the four Sparks and the network between them, adds our fixes and builds the engine, downloads the weights and checks them against
their published hashes, copies both to the other three, makes the engine's memory tables, fetches
Robert's draft file, starts the server and runs a
short test. It is safe to run again: finished steps are skipped. While the server runs from that folder, a re-run stops before changing
anything; stop the server first, or use `NO_START=1`.

A re-run looks only at the size and times of the files, which takes a second or so. If one changed or is missing, that Spark's 48 weight files
are checked against their hashes and only the damaged ones are fetched again; damaged memory tables are made again. Damage that
leaves size and times as they were, such as a failing disk, is found only with `VERIFY=1`. `oceans14 start` checks that all four Sparks have the same engine, but doesn't check the weights or tables.
The hashes cover the 48 weight files. The small files next to them, such as `config.json`, are only compared between the Sparks.

| Option | Default | Meaning |
|---|---|---|
| `NODES` | none, required | SSH names of the four Sparks, head first |
| `DATA` | `~/oceans14-data` | where everything goes; the same path on every Spark |
| `WEIGHTS` | none | a folder with these weights that you already have. It is checked, linked to and left as it is |
| `ROCE_CIDR` | found by itself | the networks between the Sparks, comma-separated |
| `HEAD_IP` | found by itself | the head's address on that network |
| `VERIFY` | `0` | `1` hashes all weights again and makes the memory tables again |
| `NO_START` | `0` | `1` stops before starting the server |

The engine also runs on Sparks joined in a ring by direct cables. We only use a switch, so that is untested here: set
`HEAD_IP` yourself and leave `ROCE_CIDR` empty.

On 22 December 2026 the installer ran on our four Sparks from the first check to the short test in 17 minutes, using weights
we already had. The checks and repairs of damaged files, and the rules for re-runs, were added after that run and tested only on small stand-in files, not yet on
real Sparks. The draft file's download and copying, and the engine build with our fixes, were checked on our four Sparks. **Not yet
tested on real Sparks:** the full download and copying of the weights, and making the memory tables inside
the installer (we had made them by hand, with the same command). Please open an issue if one of those fails.

A start takes about 40 to 60 seconds.

## Start, stop, look

```sh
cd ~/oceans14
./oceans14 start
./oceans14 status
./oceans14 logs
./oceans14 stop
./oceans14 restart
```

`start` never stops a server that is already running from the same folder; use `restart` for that. If a start or the installer's short test
fails, only the processes of that start are stopped. `stop` stops everything that runs from the folder.

Settings are in `profiles/oceans14-tp4.env`: port, engine preset, longest conversation, and any of the engine's own `DSV41_*`
settings. The server answers on the head only; to open it to your network, set `BIND=0.0.0.0` and read [Security](#security) first. For coding agents, try the engine's `configs/interactive_agent_flags.json` preset.

## Use it

```sh
curl -s http://127.0.0.1:8000/v1/chat/completions -H 'Content-Type: application/json' -d '{
  "model": "deepseek-v4.1-flash-1214",
  "messages": [{"role": "user", "content": "Write a haiku about four small computers."}],
  "max_tokens": 400
}'
```

Turn thinking on or off per request with
`"enable_thinking": true` or `false`. `tools/smoke.sh` repeats the short test, and `tools/bench.sh` measures writing speed for 1 and 8 users.

## Security

- **The server speaks plain HTTP and has no password.** It answers on the head Spark only. With `BIND=0.0.0.0`, anyone who can
  reach the head can use it, so do that only on a private network you trust, and never forward its port to the internet.
- The Sparks also talk to each other on other ports without a password. Let a firewall allow only the four Sparks to
  reach each other there, and only your own machines to reach port 8000.

## Good to know

- The weights' licence (`dealignai-community-v0.3`) covers personal use and use inside your own business. It
  **doesn't let you host this model for other people**, paid or free: no public demos, bots or APIs. Read it on the
  model page before you download.
- The model is uncensored. You are responsible for what you do with it.
- The model fills almost all of each Spark's memory: about 12 GiB stayed free on ours after a set of tests. Close desktop sessions and other containers.
- Keep the Sparks cool, under about 88 °C.

## Known limits

- Prompts are read one at a time. With the preset's own setting (`DSV41_BATCH_PACKED_PREFILL=1`), the engine reads short prompts (17 to
  1,024 tokens each) together when they arrive together. That has a fault in v2.0.0: when such prompts have exactly the same length, a
  user can get another user's rows from the word tables. We found it in the source and reproduced it on a CPU with the engine's own
  code. We haven't measured what it does to answers. One user at a time was not affected.
- Turning that off makes short chats that arrive together start more slowly. From our logs, eight prompts of about 150 tokens take
  about 0.4 seconds read together, and we estimate 1.9 seconds read one after the other.
- An earlier version of this page gave test results for this setting (22 and 24 of 24 right, no loss of speed). That test used long
  prompts, which are never read together with this preset, so it showed nothing about the fault. We removed it.
- The first long prompt after a start is read more slowly: 8,060 tokens per second for 32K tokens, against 14,560 for the next one.
- `/v1/completions` takes prompts as token IDs only when the JSON has no space after `"prompt":`. Many clients write that
  space and get a 400 error; in Python, use `json.dumps(body, separators=(",", ":"))`. Text prompts are not affected.
- The memory tables belong to one engine version. Tables made by an older version are refused, so the installer makes its own.
- A prompt and its reply together can be up to 270,336 tokens. Longer requests get a clear 400 error and the server stays up.
- Any model can miss a detail in a very long chat. Our tests only asked for one line at a time ([Long chats](#long-chats)), so check
  what matters against the source.
- Two chats of more than 135,000 tokens can run at once. While the Sparks read two 138K prompts, a short chat sent at the same time
  waited 11 to 15 seconds for its answer to start.
- The engine has no setting for a default `top_p` or `top_k`, only for temperature (`DSV41_DEFAULT_TEMPERATURE`). We send
  `top_p` 0.95 and `top_k` 20 with each request.
- `/v1/models` lists `deepseek-v4.1-flash-1214`, but the engine answers to any model name.

## Changes

**22 December 2026, second update: please install this one, it fixes a crash.** `git pull` and a restart are not enough, because the engine
has to be built again (about 10 minutes). Stop the server and run the installer again with the same options as the first time:

```sh
cd ~/oceans14
git pull
./oceans14 stop
NODES="spark-head spark-worker-1 spark-worker-2 spark-worker-3" bash install.sh
```

It keeps your weights and tables. After `git pull`, `start` and `restart` refuse until the installer has built the new engine. If `git pull` complains about your own changes in `profiles/`, run `git stash`, `git pull`, `git stash pop`.

- [`server-stops.patch`](patches/server-stops.patch): three of the four Sparks could quit when a chat went on after a request for
  `logprobs`, or after its first message was sent again for a one-token answer. We saw both stop the server
  on real Sparks, and neither did with this patch. Until you update, stopping and starting the server brings it back.
- [`long-chat-beside-others.patch`](patches/long-chat-beside-others.patch): with `DSV41_BATCH_SLOT_MAX_SEQ` below its default here, a chat longer than
  that got wrong word-table rows while someone else was being answered. The default setting was not affected.
  This one was checked with the engine's own code on a CPU only.

**22 December 2026, first update.**

- Prompts from several users are read one at a time, because reading short ones together can mix up word-table rows (see [Known limits](#known-limits)).
- `oceans14 start` and `install.sh` no longer stop a server that already runs from the same folder. They refuse and leave it running;
  use `oceans14 restart`. If a start or the short test fails, only what that start launched is stopped.
- Running the installer again keeps memory tables made by our first installer, never deletes tables through a link, counts free space
  correctly for linked tables, and says so when it can't write to a folder.

## Credits

- **Engine:** [ALDRISE Engine DSV41](https://github.com/Aldrise/aldrise-dsv41-spark) by Robert Aldridge
  ([ALDRISE](https://aldrise.com)), Apache License 2.0. Thank you, Robert: the speed here is your engine.
- **Draft file:** [`fp8_u9_spark_think.safetensors`](https://huggingface.co/ALDRISE/DeepSeek-V4.1-Flash-1214-ALDRISE-SM121), also by
  Robert Aldridge (ALDRISE), Apache License 2.0.
- **Weights:** Eric, as [dealignai](https://huggingface.co/dealignai) on Hugging Face, and
  [Lyber AI](https://huggingface.co/lyber-ai), for the uncensored DeepSeek-V4.1-Flash-1214.
- **Model:** [DeepSeek](https://huggingface.co/deepseek-ai) for DeepSeek-V4.1-Flash-1214 (MIT).
- **Ocean's 14 B.E.:** Blackwellboy.

None of the above endorse this release. Licences and notices: [NOTICE.md](NOTICE.md).
