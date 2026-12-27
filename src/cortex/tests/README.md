# Cortex Test Suite

Unit tests for the Cortex AI assistant.

## Test Files

- `cli_test.py` - CLI command tests
- `cli_runtime_test.py` - Commands that run child processes or write state
- `config_test.py` - Configuration tests
- `health_test.py` - Health check tests
- `servers_test.py` - Local server process tests
- `suite_test.py` - Every test file is collected, stand-in programs do not lead to the checkout,
  the documents name real commands and all of them, nothing in the package is unused, `setup.py`
  installs only the package
- `system_utils_test.py` - System utility tests
- `wrapper_test.py` - The `src/scripts/cortex` command: which interpreter runs, missing packages
- `providers/` - Provider-specific tests

## Running Tests

```bash
cd src/cortex
python -m pytest tests/
```
