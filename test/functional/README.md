# Functional Tests

What the configuration does while it is used: these tests press keys, open files, commit and
type into a shell, then look at the result. Tests of single settings and scripts are in
[`../unit`](../unit/README.md), tests of the setup and of theme switching in
[`../integration`](../integration/README.md).

## Running

```bash
./test/runner.zsh --functional                    # All of them
./test/runner.zsh functional/nvim                 # Those whose name starts with nvim
./test/runner.zsh functional/tmux_test.zsh -v     # One file, with all of its output
```

## Files

The Neovim tests need `nvim` and the plugins that lazy.nvim has installed, and never install or
update any; `nvim_fixy_test.zsh` needs no plugins. A file skips when something it needs is
missing, and says what.

- `git_test.zsh` - Daily work with `src/git/gitconfig`: first push, pull, conflicts, undo
- `lsp_completion_test.zsh` - Diagnostics, hover, completion and other features of the real
  language servers for Python and Lua
- `nvim_ai_requests_test.zsh` - The AI requests that typing sends, and that secret files send none
- `nvim_codecompanion_test.zsh` - CodeCompanion's adapters and prompt, and starting the MLX server
- `nvim_completion_keys_test.zsh` - Tab, Enter and the Ctrl keys in the completion menu and in
  snippets
- `nvim_fixy_test.zsh` - Formatting a buffer loses neither text nor undo history
- `nvim_gitsigns_test.zsh` - The mappings for hunks in a tracked file
- `nvim_lsp_attach_test.zsh` - The servers, project root and mappings that a buffer gets, and how
  diagnostics look
- `nvim_markdown_editing_test.zsh` - The keys for bold, italic and other styles
- `nvim_markdown_render_test.zsh` - How a Markdown file is drawn
- `nvim_minuet_test.zsh` - When typing asks for a completion, with and without the Ollama server
- `nvim_plugins_load_test.zsh` - Every plugin of the configuration loads without an error
- `nvim_scratch_test.zsh` - Which lines Enter runs in a scratch buffer
- `nvim_snacks_test.zsh` - The start screen, and the windows for prompts
- `nvim_snippet_filetypes_test.zsh` - Which snippets a file type offers, and the list of snippets
- `nvim_telescope_test.zsh` - What the pickers list, and what Enter opens
- `nvim_test.zsh` - Neovim starts with the whole configuration and edits a file
- `nvim_vimtex_test.zsh` - The compiler, viewer and settings for TeX files
- `optional_plugin_test.zsh` - The commits in `lazy-lock.json` can be cloned. Uses the network and
  runs only with `NETWORK_TESTS=1`
- `theme_files_test.zsh` - The committed theme files are what the generator writes. Needs jq
- `tmux_test.zsh` - Keys, mouse and clipboard of a client on a private tmux server
- `zsh_test.zsh` - The state of an interactive shell, and typing into one

## Writing One

[`../README.md`](../README.md) describes what a test can rely on, the rules for `HOME` and
tmux, and a template. In this directory:

- `lib/nvim_embed.zsh` starts Neovim with a user interface and the plugins that a test names,
  `lib/tmux_sandbox.zsh` a private tmux server, and `lib/zsh_sandbox.zsh` a private shell.
- Wait for a condition with a limit, never for a fixed time.
- Replace programs that reach the network or the desktop, such as `curl` and `open`, with
  small scripts that record how they were called.
- Break the code on purpose once, to see that the test fails.
- Add the file to the list. `unit/framework/suite_test.zsh` compares it with the directory.

The runner stops a test that takes too long. To end a Neovim that is left over from a test
you started yourself, look up its process ID and stop only that one: `killall nvim` also ends
the editors that you have open.
