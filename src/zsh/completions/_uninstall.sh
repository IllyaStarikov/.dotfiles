#compdef uninstall.sh

# Zsh completion for src/setup/uninstall.sh

_arguments \
  '(- *)'{-h,--help}'[Show help message]' \
  '--dry-run[Show what would be done without making changes]' \
  '--restore[Restore the newest backup of each file]' \
  '--purge[Also delete generated theme files, caches and logs]' \
  '--full[Also delete the repository]' \
  '--yes[Do not ask for confirmation]' \
  '--force[Let --full delete work that exists nowhere else]'
