# Cortex Core Package

Python package for the Cortex local AI assistant.

## Modules

- `cli.py` - Command-line interface
- `config.py` - Configuration management
- `health.py` - Health check utilities
- `servers.py` - Probing, finding and stopping local model servers
- `system_utils.py` - System utility functions
- `providers/` - AI provider implementations (MLX, Ollama, etc.)

## Usage

```bash
cortex chat         # Start interactive session
cortex status       # Check AI server status
cortex model <name> # Switch AI model
```

See parent `README.md` for full documentation.
