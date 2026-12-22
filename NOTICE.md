# Notices

DSV4.1-1214 Ocean's 14 B.E. (Blackwellboy Edition). Copyright 2026 Blackwellboy.

**Engine.** Not included. The installer downloads ALDRISE Engine DSV41 v2.0.0 (commit
`b8a84a277d4493f29ec34c7960e5256bf1a00f31`) from https://github.com/Aldrise/aldrise-dsv41-spark and builds it on your Spark
with three changes by Blackwellboy (Apache License 2.0, 22 December 2026): `patches/long-chat-fix.patch` edits
`src/kernels_nsa_mhc.cu`, `src/v2_prefill.inl` and `include/dsv41_aldrise.cuh`, `patches/server-stops.patch` edits
`src/batch_engine.inl`, and `patches/long-chat-beside-others.patch` edits `src/engram_tp3.cu`. Each file says so at the top. It also builds a
changed copy of the engine's `tools/pack_engram.cpp` as `bin/pack_engram_checked`, which stops when the disk fails to store a table. Copyright 2026 Aldridge Research in Intelligent Systems Engineering (ALDRISE), Apache License 2.0. The licence
text is in `licenses/Apache-2.0.txt`, and the engine's own LICENSE and NOTICE files come with the download. It uses NVIDIA CUDA
libraries installed on your Spark, which are under NVIDIA's own terms.

**Draft file.** Not included. The installer downloads `fp8_u9_spark_think.safetensors` from
https://huggingface.co/ALDRISE/DeepSeek-V4.1-Flash-1214-ALDRISE-SM121 (commit `5e48eb38`) and uses it unmodified. By ALDRISE, Apache
License 2.0, based on DeepSeek-V4.1-Flash-1214 by DeepSeek (MIT License).

**Weights.** Not included. The installer downloads `dealignai/DeepSeek-V4.1-Flash-1214-UNCENSORED` from Hugging Face, licence
`dealignai-community-v0.3`, derived from DeepSeek-V4.1-Flash-1214 by DeepSeek (MIT License). Those terms apply to your copy.
They allow personal use and use inside your own business, and don't allow giving other people access to the running
model, paid or free.

The scripts and settings in this repository are Copyright 2026 Blackwellboy. You may use and change them to install and run
this release. Everything is provided as is, without warranty.
