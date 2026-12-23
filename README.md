![Ocean's 14: DeepSeek V4.1 1214 uncensored on four DGX Sparks](charts/banner.png)

# DSV4.1-1214 Ocean's 14 B.E. (Blackwellboy Edition)

Uncensored **DeepSeek-V4.1-Flash-1214** on **four DGX Sparks**, running on Robert Aldridge's
[ALDRISE Engine DSV41 v2.0.1](https://github.com/Aldrise/aldrise-dsv41-spark). OpenAI- and Anthropic-style API, one-line install.

**New on 23 December 2026: this release now builds Robert's v2.0.1.** In our tests, file edits were about 3 to 8 times faster than with our last release. [How to update](#changes).

The speed is Robert's work. This repository adds the uncensored weights, checks that every Spark really has them, and
an installer that sets up all four Sparks. The engine is his v2.0.1 release with one small fix of ours on top ([Changes](#changes)), built from his source
on your own Spark. The tool that makes the memory tables gets one extra check, as a separate copy: it stops when the disk fails to store a table.

| | |
|---|---|
| Engine | [ALDRISE Engine DSV41 v2.0.1](https://github.com/Aldrise/aldrise-dsv41-spark/tree/4a33fee1765e394ee517bd1fcc73297e848ee5af), Apache-2.0, C++ and CUDA 13, no Python in the server |
| Model | [`dealignai/DeepSeek-V4.1-Flash-1214-UNCENSORED`](https://huggingface.co/dealignai/DeepSeek-V4.1-Flash-1214-UNCENSORED/tree/01c54b3f3a9c33dae654f06f91df1248471afce0) at commit `01c54b3f`, used as published (476 GiB) |
| Hardware | 4x DGX Spark on one 200G switch |
| Context | 270,336 tokens per request by default, up to 8 conversations at once |
| API | `/v1/chat/completions`, `/v1/completions`, `/v1/messages` on the head Spark, port 8000 |

## Speed

Measured by us on 23 December 2026 on four Sparks and one 200G switch, with the uncensored weights, temperature 0 and thinking off. Both releases
got the same prompts in the same hour. One of the four Sparks ran at a lower clock (2,000 MHz) for both. Your numbers will move with
the network, clocks and cooling.

| File edits, one user | Last release (v2.0.0) | This release (v2.0.1) |
|---|---:|---:|
| 300 lines, middle of 3 files | 252 tokens/s | 677 tokens/s |
| 300 lines, lowest to highest | 169 to 257 tokens/s | 427 to 1,157 tokens/s |
| 1,500 lines, one run | 47.5 s | 5.6 s |
| 5,000 lines, one run, stopped at 16,000 tokens | 67.5 s | 11.3 s |

Each edit renamed one word throughout a real Python file and sent the whole file back. No edit had a wrong line. The engine copies text
that is already in the prompt, so edits that change more will gain less.

| Reading a new prompt, real text | Last release (v2.0.0) | This release (v2.0.1) |
|---|---:|---:|
| about 32K tokens, middle of 3 runs | 10,774 tokens/s | 14,477 tokens/s |
| about 110K tokens, middle of 3 runs | 14,792 tokens/s | 16,140 tokens/s |

| Writing, tokens per second | Last release (v2.0.0) | This release (v2.0.1) |
|---|---:|---:|
| Prose, 1 user, middle of 5 runs | 64.9 | 70.1 |
| Code, 1 user, middle of 5 runs | 109.0 | 113.5 |
| Prose, 8 users, total, middle of 3 runs | 177.7 | 181.7 |
| Code, 8 users, total, middle of 3 runs | 263.9 | 274.5 |

Take writing as about level, because most of those runs overlap. A short background job ran on the Sparks during some of the older release's writing and
300-line edits, and during none of the new one's.
Every user and run had a different prompt, with answers of up to 800 tokens. The 8-user totals include the time to read the prompts.
`tools/bench.sh` measures writing the same way.

Going back and forth between two chats of about 34,000 tokens each, the first word came after 0.11 seconds. All of this is with Robert's draft
file, which helps the engine guess the next words; the model still checks every guess. Robert made it for the original DeepSeek weights.
His own numbers, on those weights, are in [his README](https://github.com/Aldrise/aldrise-dsv41-spark#readme).

## Answers

Both releases got the same questions on the same day, at temperature 0 with thinking off:

| Right answers | Last release (v2.0.0) | This release (v2.0.1) |
|---|---:|---:|
| Two very short questions, and 32 short prompts read eight at a time | 34 of 34 | 34 of 34 |
| Maths and knowledge | 52 of 60 | 53 of 60 |
| Questions about notes in a long text | 17 of 20 | 19 of 20 |
| Two linked facts hidden in about 17,000 tokens | 16 of 24 | 15 of 24 |
| Renaming a word in a small file | 4 of 4 | 3 of 4 |
| Two linked facts hidden in 32K and 110K tokens | 1 of 8 | 1 of 8 |

So we found no clear loss, and no clear gain. The missed rename changed a second, similar name as well. Joining two facts from different places in a long text is
hard for this model on either release, so check what matters against the source. We didn't test whether the programs it writes run.

## Precision

The weights are used as published. The last release's preset used 4-bit activations in the experts while reading prompts, and rounded some exchanges
between the Sparks to 8-bit. Robert's v2.0.1 preset (`golden_w72_flags.json`) turns both off. By his description it uses no 4-bit shortcut anywhere in the model itself.
We didn't check that claim against the reference code.

## Long chats

**We have not tested this release above 128,000 tokens.** The engine accepts up to 270,336 tokens per request. Six prompts of about 115,000 tokens with
one hidden code all came back right, with the engine at least 99% sure of the first word.

v2.0.0 could miss details in long chats, because a later layer could pick up another token's list of places to look at. We fixed that in our last release and
reported it to Robert, and v2.0.1 has his own fix for it. Our longer tests, up to 260,000 tokens, were run with our fix on v2.0.0, so they don't cover this release.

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

It checks the four Sparks and the network between them, adds our fix and builds the engine, downloads the weights and checks them against
their published hashes, copies both to the other three, makes the engine's memory tables, fetches
Robert's draft file, starts the server and runs a
short test. It is safe to run again: finished steps are skipped. While the server runs from that folder, a re-run stops before changing
anything, also with `NO_START=1`; stop the server first. Only one install or start can run at a time for the same `DATA` folder.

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

On 23 December 2026 we tested this release on our four Sparks, using weights that we already had. We put the last release into a folder and updated it, and
made a new install next to it. In both, the engine build, the checks of all 48 weight files and the copies of the draft file worked. The draft file was downloaded once, and
one Spark's memory tables were made new; the rest were reused. Then we started both servers with `./oceans14 start`, in under 50 seconds, and they passed the short test. The way back to the last release, and the repairs of damaged files, were tested only on small stand-in files. **Not yet
tested on real Sparks:** the full download of the weights, copying them to the other Sparks, and the start that the installer does by itself at the end. Please open an issue if that fails.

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
- The model fills almost all of each Spark's memory: about 13 GiB stayed free on ours after the server started and ran some tests, and 9 GiB at the lowest point. Close desktop sessions and other containers.
- Keep the Sparks cool, under about 88 °C.

## Known limits

- Nothing above 128,000 tokens was tested on this release ([Long chats](#long-chats)).
- Turning thinking on or off in a long chat makes the engine read the chat again. To keep the read text, send `"stable_thinking_prefix": true` in every request of
  the chat, from the first one on. We timed that on the last release only: 0.13 and 0.18 seconds instead of 2.6 to 2.7, in a chat of about 48,000 tokens.
- A prompt and its reply together can be up to 270,336 tokens. Longer requests get a clear 400 error and the server stays up.
- The engine has no setting for a default `top_p` or `top_k`, only for temperature (`DSV41_DEFAULT_TEMPERATURE`). We send
  `top_p` 0.95 and `top_k` 20 with each request.
- `/v1/models` lists `deepseek-v4.1-flash-1214`, but the engine answers to any model name.

## Changes

**23 December 2026: Robert's v2.0.1.** The new engine has to be built, so stop the server and run the installer again with the same options
as the first time. We tested this update from our last release (22 December):

```sh
cd ~/oceans14
./oceans14 stop
git pull
NODES="spark-head spark-worker-1 spark-worker-2 spark-worker-3" bash install.sh
```

It keeps your weights and memory tables, builds the engine (about 10 minutes) and downloads the new draft file (7.4 GiB). `start` and `restart` refuse until it is done.
If `git pull` complains about your own changes in `profiles/`, write them down, run `git checkout profiles`, `git pull`, and put them in the new file.

- Engine v2.0.1 and its preset `golden_w72_flags.json`, with Robert's new draft file `fp8_u11_spark_super.safetensors`. Files are edited much faster; see [Speed](#speed).
- Our three earlier fixes are gone from `patches/`, because Robert fixed all three faults in v2.0.1. He also fixed the mix-up between short prompts that are read together, so that is on again.
- [`token-id-space.patch`](patches/token-id-space.patch), new: `/v1/completions` also takes token IDs when there is a space after `"prompt":`. Before, that gave a 400 error.
- The installer always refuses while the server runs, also with `NO_START=1`, and stops if it can't check that.
- Only one install, start or restart can run at a time for a folder. `oceans14 stop` always works.
- A start counts as successful only if the server it launched is running on all four Sparks.
- `DATA` can be a link to a folder on another disk.

**Back to the last release.** It stays available as [`v2.0.0-be`](https://github.com/Blackwellboy/dsv41-1214-oceans14-be/tree/v2.0.0-be). Your weights, tables and its draft file
are still there, so only the engine is built again. If you set your own `DATA`, use that folder:

```sh
cd ~/oceans14
./oceans14 stop
git checkout v2.0.0-be
mv ~/oceans14-data/engine ~/oceans14-data/engine-2.0.1
NODES="spark-head spark-worker-1 spark-worker-2 spark-worker-3" bash install.sh
```

**22 December 2026.** Two updates of the v2.0.0 release: fixes for a crash after a request for `logprobs` and for two mix-ups between users, and `start` and `install.sh` stopped ending
a server that was already running.

## Credits

- **Engine:** [ALDRISE Engine DSV41](https://github.com/Aldrise/aldrise-dsv41-spark) by Robert Aldridge
  ([ALDRISE](https://aldrise.com)), Apache License 2.0. Thank you, Robert: the speed here is your engine.
- **Draft file:** [`fp8_u11_spark_super.safetensors`](https://huggingface.co/ALDRISE/DeepSeek-V4.1-Flash-1214-ALDRISE-SM121), also by
  Robert Aldridge (ALDRISE), Apache License 2.0.
- **Weights:** Eric, as [dealignai](https://huggingface.co/dealignai) on Hugging Face, and
  [Lyber AI](https://huggingface.co/lyber-ai), for the uncensored DeepSeek-V4.1-Flash-1214.
- **Model:** [DeepSeek](https://huggingface.co/deepseek-ai) for DeepSeek-V4.1-Flash-1214 (MIT).
- **Ocean's 14 B.E.:** Blackwellboy.

None of the above endorse this release. Licences and notices: [NOTICE.md](NOTICE.md).
