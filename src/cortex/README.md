# Cortex - Unified AI Model Management System

A production-grade AI model management system that provides unified access to multiple AI providers (MLX, Ollama, Anthropic, OpenAI, Google) with seamless integration for terminal usage and Neovim.

## Features

- **Dynamic Model Discovery**: Automatically fetches and lists available models from all major providers
- **Smart Recommendations**: Analyzes system specifications to recommend optimal models
- **Unified Interface**: Single command interface for all AI providers
- **Neovim Integration**: Serves the local models that CodeCompanion talks to
- **MLX Optimization**: Native Apple Silicon support with MLX for maximum performance
- **Ensemble Mode**: Run multiple local models in parallel for comparison

## Installation

```bash
pip install -e ~/.dotfiles/src/cortex
```

Install it into the global Python of pyenv. The `cortex` command always runs that one, also in a
directory whose `.python-version` asks for another. Set `CORTEX_PYTHON` to the path of an
interpreter to use a different one.

On Apple Silicon, `pip install -e "$HOME/.dotfiles/src/cortex[mlx]"` installs mlx-lm as well, which
runs the MLX models. Cortex needs version 0.26.2 of it or a newer one.

## Quick Start

```bash
# List all available models
cortex list

# Set a model
cortex model mlx-community/Meta-Llama-3.1-8B-Instruct-4bit

# Start the model server
cortex start

# Chat with the model
cortex chat

# Check status
cortex status
```

## Commands

- `list` - List all available models organized by provider and capability
- `model` - Set the active model and configure environment variables
- `download` - Download models with progress tracking
- `start/stop` - Manage model servers (MLX, Ollama). With `-b` a server runs in the background, one
  for each provider, and Ctrl-C ends only the wait for it. `stop` ends all of these, or that of one
  provider with `-p`, and leaves a server alone that cortex did not start, such as that of the
  Ollama app. An MLX model whose tokenizer needs its own Python code has to be started with
  `--trust-remote-code`, which lets the repository run it
- `chat` - Interactive chat with the current model, or one answer: `chat "question"`. Local models
  only
- `logs` - View the most recent server log, or that of one provider with `-p`
- `status` - Show the current model and every local server that answers, whoever started it. An MLX
  server is looked for on the port that `start -b` gave it, else on the configured one. Another
  program on that port, such as a development web server, is not shown
- `health` - Check the system, the servers, the API keys, the network and disk space
- `chat -e MODEL -e MODEL "question"` - Ask several local models in parallel

## Configuration

Settings are in `~/.dotfiles/config/cortex/config.yaml`, which Cortex only reads. Pass
`cortex --config PATH` to use another file, or a directory that holds a `config.yaml`.

What Cortex writes goes to `${XDG_STATE_HOME:-~/.local/state}/cortex/`, or beside the file given
with `--config`:

- `state.yaml` - Selected model, server status and download history; wins over `config.yaml`
- `cortex.env` - Environment variables for the selected model
- `logs/` - Server logs
- `*_server.pid` - PIDs of servers started in the background

MLX models are downloaded to `providers.mlx.models_dir` (default `~/.cache/mlx_models`), and
`start` and `chat` use a model from there before asking HuggingFace. Models that an older version
put in `~/.cache/mlx`, and MLX models in the HuggingFace cache, are found as well.

`providers.ollama.port` reaches the `ollama` command as `OLLAMA_HOST`, unless your shell already
exports that variable. A mistake in `config.yaml` stops Cortex with the line it is on.

### API keys

A key exported in the shell always wins. Otherwise keys come from the first of these files in
`~/.dotfiles/.dotfiles.private/`, all of which git ignores there:

- `config/api_keys.local.yaml` (or `api-keys.local.yaml`), a copy of the template
  `config/api-keys.yaml` with keys filled in under `api_keys:`
- `api_keys.yaml`, with lines such as `anthropic: KEY`
- `.env`, with lines such as `ANTHROPIC_API_KEY=KEY`

That directory is optional; `cortex -v` says when no key came from it.

The providers are `anthropic`, `openai` and `gemini`. With a key, `cortex list` shows the models
that the Claude or Gemini API offers; without one, a short built-in list. OpenAI models are listed
only with a key. The OpenAI API does not say how large a context window is, so it shows as `?`.

## Neovim Integration

CodeCompanion in this repo uses the MLX server on its default port 8080 (macOS) and the Ollama
server. It has a model setting of its own and reads none of the variables below.

Cortex exports the selected model for editors and other tools. Apply it to the current shell with
`eval "$(cortex model --env)"`, or source `cortex.env` from the state directory:

- `CORTEX_PROVIDER` - Current provider (mlx, ollama, etc.)
- `CORTEX_MODEL` - Current model name
- `CORTEX_ENDPOINT` - API endpoint URL. With `eval`, it has the port of the MLX server that
  `cortex start -b` started; `cortex.env` always has the configured one
- `AVANTE_PROVIDER`, `AVANTE_OPENAI_MODEL`, `AVANTE_OPENAI_ENDPOINT` - For Avante.nvim, which
  this repo's Neovim configuration does not install

To use the model that `cortex start` has loaded, a request to the MLX server must name no model, or
`default_model`. For any other name, also that of the same model, mlx_lm loads the model again, from
the HuggingFace cache or the network. `AVANTE_OPENAI_MODEL` is therefore `default_model` while a
server that `cortex start -b` started serves the selected model.

## System Requirements

- macOS (Apple Silicon recommended) or Linux
- Python 3.9+
- 8GB+ RAM (16GB+ recommended for larger models)
- MLX support on macOS for optimal performance
