# Making the wizard

These Unraid container templates were written to stand up a backend for [memsearch](https://github.com/zilliztech/memsearch) — a semantic memory store — but they each work fine on their own too. The bigger project is Wizard: a smart home with a memory, and one you can talk to. The local LLM templates serve Wizard's models.

## Templates

| Template           | What it is                                                              |
|--------------------|-------------------------------------------------------------------------|
| `garage`           | S3-compatible object storage. Wrapper image adds env-var config + first-boot auto-setup. |
| `etcd`             | Distributed key-value store. Used by Milvus; works standalone.          |
| `milvus`           | Vector database (Standalone mode). Needs S3 + etcd.                     |
| `qwen38-flash-next-gufo` | Qwen3.8-Flash-Next on Strix Halo via Gufo (ROCm 10.0 toolbox). MTP-7 speculation, 133K context, OpenAI API on :8080. Holds the 9931 big-model slot with DeepSeek, Inkling and Caveling. |
| `deepseek-v4-flash-vulkan` | DeepSeek V4 Flash (0731) on Strix Halo via llama.cpp Vulkan (RADV). IQ2_XXS + dspark draft model, 131K context. Shares the 9931 big-model slot. |
| `inkling-2-mini-gufo` | Inkling 2 Mini (Thinking Machines 26B MoE, ~3B active) on Strix Halo via Gufo (ROCm 10.0 toolbox). DFlash2 speculation (~94 tok/s), native 1M context, vision. Shares the 9931 big-model slot. |
| `caveling-2-mini-gufo` | Caveling-2-Mini (Caveman's concise-reasoning fine-tune of Inkling-2-Mini, 26.4B MoE / 3.4B active) on Strix Halo via Gufo (ROCm 10.0 toolbox). NVFP4-attnQ8 build + DFlash2 speculation, native 1M context, vision. Shares the 9931 big-model slot. |
| `bonsai-prism-vulkan` | Ternary Bonsai 2.5 27B on Strix Halo via PrismML llama.cpp Vulkan. PTQ1_0-mtp (~6 GB), small footprint, OpenAI `/v1` API for Techo/HA clients. |
| `clef-flash-llama` | Cloudflare clef-flash 9B decision model on Strix Halo via llama.cpp ROCm 10.0. Serves `/v1/systemone` for fast typed routing/classification, plus a static tester UI. |
| `searxng`          | Self-hosted metasearch engine. Aggregates Google/Bing/DDG/Brave results without giving your IP. JSON output pre-enabled for use as an MCP search backend. |
| `plexmediaserver`  | Plex Media Server on the host network. Carries the exact per-folder mount layout the library database has already recorded, so recreating it cannot orphan a library. |

## Install

```
cd /boot/config/plugins/community.applications/private
git clone https://github.com/iknox/unraid-templates.git iknox-templates
```

Refresh the Apps page; templates appear under **Private Apps**.

For the full backend deploy walkthrough see [DEPLOY.md](DEPLOY.md). When reviewing automated dependency PRs, see [UPGRADING.md](UPGRADING.md).
