# CodeCompanion

> **AI chat and inline edits in Neovim, with models that run on this machine**

The configuration is in [`src/neovim/plugins/ai.lua`](../../../src/neovim/plugins/ai.lua). The
[CodeCompanion documentation](https://codecompanion.olimorris.dev/) describes the plugin. It does
not load on a work machine, so its commands and keys do not exist there.

## Setup

| System | Adapter  | Model at start                                  | Server                   |
| ------ | -------- | ----------------------------------------------- | ------------------------ |
| macOS  | `mlx`    | `mlx-community/Meta-Llama-3.1-8B-Instruct-4bit` | `http://localhost:8080`  |
| Linux  | `ollama` | `llama3.2:latest`                               | `http://localhost:11434` |

Chats, inline edits, `:CodeCompanionCmd` and background requests all use this adapter. None of them
goes to a hosted service unless you choose one for a chat with `ga`.

Neovim does not start a server by itself:

- **MLX:** `:AIMLXStart` or `<leader>aX` starts `mlx_lm.server` (macOS). Install it with
  `pip install mlx-lm`. The first start with a model downloads it, and a message says when the
  server answers. It keeps running after you quit Neovim.
- **Ollama:** Run `ollama serve`, and `ollama pull <model>` once for each model.

`cortex start` serves MLX models on the same port. CodeCompanion does not follow `cortex model`: it
names its own model in every request, and the server loads that one. See [Cortex](cortex.md).

## Models

| Command     | macOS                                            | Linux             |
| ----------- | ------------------------------------------------ | ----------------- |
| `:AISmall`  | `mlx-community/Phi-3.5-mini-instruct-4bit`       | `llama3.2:latest` |
| `:AIMedium` | `mlx-community/Meta-Llama-3.1-8B-Instruct-4bit`  | `llama3.1:8b`     |
| `:AILarge`  | `mlx-community/Meta-Llama-3.1-70B-Instruct-4bit` | `llama3.1:70b`    |

- `<leader>a1`, `<leader>a2` and `<leader>a3` do the same as these three commands.
- `:AIModel <name>` selects any other model and completes the names it knows. On macOS, names that
  start with `mlx-community/` go to MLX and all others to Ollama.
- `:AIModels` lists models by size, `:AIInfo` shows the adapter and the model in use.
- `:AIOllama` and `:AIMLX` switch between the two servers (macOS).

A choice lasts until you quit Neovim. To change the model at start, edit `default_model` in
`ai.lua`.

## Keys

[KEYMAPS.md](../../../src/neovim/keymaps/KEYMAPS.md#ai-leadera) lists all keys. To begin with:

- `<leader>ac` opens a chat. With a selection, the chat starts with that code.
- `<leader>ai` asks for a prompt and edits the buffer, or the selection.
- `<leader>aa` opens the action palette with the prompts that ship with the plugin.

In a chat, `<CR>` in Normal mode or `<C-s>` in Insert mode sends the message, `q` stops the answer
and `?` lists the other keys.

`<leader>ar`, `<leader>ao`, `<leader>at` and `<leader>am` send the selection to a chat with a prompt
from [`src/neovim/keymaps/plugins.lua`](../../../src/neovim/keymaps/plugins.lua), where you can
change it.

## When It Does Not Answer

- `:AIInfo` shows which adapter is in use, and `cortex health -v` whether its server runs.
- `:checkhealth codecompanion` lists missing tools and the path of the log file. The log holds
  errors only; set `log_level` in `ai.lua` to `"DEBUG"` for more.
- If Ollama does not have the model that `:AIInfo` shows, get it with `ollama pull`.

---

<p align="center">
  <a href="../README.md">← Back to Guides</a>
</p>
