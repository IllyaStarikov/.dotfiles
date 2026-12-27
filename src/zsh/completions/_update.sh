#compdef update.sh

# Zsh completion for src/setup/update.sh, also through the `update` alias

_arguments \
  '(- *)'{-h,--help}'[Show help message]' \
  '(-n --dry-run)'{-n,--dry-run}'[Show what would be updated]' \
  '(-v --verbose)'{-v,--verbose}'[Verbose output]' \
  '--skip-system[Skip system package updates]' \
  '--skip-packages[Skip Homebrew updates]' \
  '--skip-languages[Skip language package managers]' \
  '--skip-tools[Skip development tools]' \
  '--docker-prune[Also delete unused Docker data]'
