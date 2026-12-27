# Cortex

> **One command to pick, download, serve and chat with local AI models**

Cortex runs MLX and Ollama models. It also lists and selects Claude, OpenAI and Gemini models, but
`cortex chat` and `cortex start` work with local models only. The
[package README](../../../src/cortex/README.md) has the details of the configuration.

## Installation

```bash
pip install -e ~/.dotfiles/src/cortex
pip install -e "$HOME/.dotfiles/src/cortex[mlx]"   # Instead, for MLX models on Apple Silicon

# Verify the installation
cortex --version
```

Cortex needs Python 3.9 or later. It always runs on pyenv's global Python, also in a directory that
asks for another version, so install the packages there. `CORTEX_PYTHON` selects another
interpreter by its path.

## Quick Start

```bash
cortex model --recommend   # What suits this machine
cortex model mlx-community/Qwen2.5-Coder-7B-Instruct-4bit
cortex download
cortex chat "What does zsh -f do?"
```

## Commands

| Command               | What it does                                                        |
| --------------------- | ------------------------------------------------------------------- |
| `cortex list`         | List the available models, with their size and the memory they need |
| `cortex model <name>` | Select a model. Without a name, show the selected one               |
| `cortex download`     | Download the selected model, or another one with `--model <name>`   |
| `cortex chat`         | Chat with the selected model, or answer one question                |
| `cortex start`        | Start the server for the selected model                             |
| `cortex stop`         | Stop the servers that Cortex started in the background              |
| `cortex status`       | Show the selected model, the servers that run and the machine       |
| `cortex logs`         | Show the end of the newest server log                               |
| `cortex health`       | Check the servers, API keys, network and disk space                 |

Each command lists its options with `--help`.

## Choosing a Model

```bash
cortex list --category offline            # Local models only
cortex list --capability code
cortex list --recommended                 # The best fits for this machine
cortex list --provider ollama

cortex model llama3.1:8b                  # Ollama
cortex model mlx-community/Meta-Llama-3.1-8B-Instruct-4bit
cortex model claude-opus-5-6              # Claude
cortex model gemini-3.8-flash             # Gemini
cortex model llama3.2 --provider ollama   # For a name that does not tell the provider
```

## Chat

```bash
cortex chat                               # Interactive
cortex chat --model llama3.1:8b "What is a monad?"
cortex chat --system "You are a coding assistant"
cortex chat -e llama3.1:8b -e mistral:7b "What is a monad?"
```

- MLX models need no server for a chat, which loads the model itself. Ollama models need the Ollama
  server.
- `--system` works with MLX models only.
- `-e` asks several models at once and prints the first 500 characters of each answer.
- A single answer of an MLX model ends after 256 tokens unless you raise `--max-tokens`.

## Servers

Other programs, such as Neovim, talk to a server:

```bash
cortex start -b         # In the background; without -b, MLX stays in the terminal
cortex status           # "Running" once the model has loaded
cortex logs --follow
cortex stop
```

MLX listens on port 8080 unless you pass `--port`, and Ollama on 11434. `cortex stop` leaves other
servers alone, for example the one of the Ollama app. An MLX model that brings Python code of its
own needs `--trust-remote-code`, which lets that code run.

To use the model that `cortex start` loaded, a request to the MLX server must name no model, or
`default_model`. For any other name, even the id of that same model, mlx_lm loads the model again,
from the Hugging Face cache or the network.

## Files

```
~/.dotfiles/config/cortex/
└── config.yaml            # Settings, which Cortex only reads

${XDG_STATE_HOME:-~/.local/state}/cortex/
├── state.yaml             # Selected model, background servers and downloads; wins over config.yaml
├── cortex.env             # Environment variables for the selected model
├── logs/                  # Server logs
└── *_server.pid           # Servers that run in the background

~/.dotfiles/.dotfiles.private/config/
└── api_keys.local.yaml    # API keys, not tracked by git
```

MLX models go to `providers.mlx.models_dir`, which is `~/.cache/mlx_models` by default. Models in
`~/.cache/mlx` and in the Hugging Face cache are found as well. Give `--config` before the command
to use another file, or a directory with a `config.yaml`.

API keys serve only to list what the cloud providers offer. `ANTHROPIC_API_KEY`, `OPENAI_API_KEY`
and `GEMINI_API_KEY` from the shell win over the key file.

## Neovim

[CodeCompanion](codecompanion.md) talks to the same servers but has a model setting of its own.
Neovim does not read the model that you select with `cortex model`.

For other programs, `cortex model --env` prints the selected model as environment variables, such as
`CORTEX_MODEL` and `CORTEX_ENDPOINT`:

```bash
eval "$(cortex model --env)"
```

## Troubleshooting

- `cortex health -v` shows every check, and `cortex -v status` logs what Cortex does.
- **"Starting or not responding":** The model is still loading or downloading. Watch it with
  `cortex logs --follow`.
- **"port 8080 is already in use":** Another server runs there. Stop it, or use `--port`;
  CodeCompanion looks for MLX on 8080 only.
- **"Could not infer provider":** Add `--provider`, as above.
- **"cortex needs its Python packages":** The message ends with the command that installs them.

---

<p align="center">
  <a href="../README.md">← Back to Guides</a>
</p>
