#compdef install.sh

# Zsh completion for src/setup/install.sh

local -a modes=(
  'full:Install everything (default)'
  'core:Install core packages only'
  'symlinks:Create symlinks only'
)

_arguments \
  '(- *)'{-h,--help}'[Show help message]' \
  '(1 --core --symlinks)--full[Install everything]' \
  '(1 --full --symlinks)--core[Install core packages only]' \
  '(1 --full --core)--symlinks[Create symlinks only]' \
  '(--force-brew)--skip-brew[Skip Homebrew package installation]' \
  '(--skip-brew)--force-brew[Cancel an earlier --skip-brew]' \
  '--dry-run[With symlinks: show the links without creating them]' \
  '--verbose[Show detailed output]' \
  '1:mode:{ _describe -t modes mode modes }'
