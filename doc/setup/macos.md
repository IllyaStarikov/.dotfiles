# macOS Setup Guide

What is different on a Mac. The [Setup Guide](README.md) covers the rest.

## Installation

Cloning the repository needs `git`. On a new Mac, `xcode-select --install` installs it with Apple's
Command Line Tools. Then follow the [Quick Install](README.md#quick-install).

`install.sh` installs [Homebrew](https://brew.sh) in `/opt/homebrew` on Apple Silicon and in
`/usr/local` on an Intel Mac. The shell looks for commands in both, so you do not have to add
anything to `~/.zprofile`.

A full install includes the terminal [WezTerm](../usage/tools/wezterm.md). The config for
[kitty](../usage/tools/kitty.md) is linked as well. Homebrew no longer installs
[Alacritty](../usage/tools/alacritty.md) on a Mac, because Gatekeeper rejects the application.

## Fonts

The terminal configs use JetBrainsMono Nerd Font, which a full install includes. After
`install.sh --core`, install it yourself:

```bash
brew install --cask font-jetbrains-mono-nerd-font
```

kitty takes only the icons from it. For the text it needs
[JetBrains Mono](https://www.jetbrains.com/lp/mono/), which `install.sh` does not install.

In a terminal without a config here, choose the font in its settings.

## System Settings

A full install applies the settings in
[`config/macos-defaults.json`](../../config/macos-defaults.json): the Finder shows hidden files, and
a key that you hold down repeats soon and fast instead of offering accents. To keep your own, delete
a setting there before you install. If the keyboard is the same afterwards, log out and in again.

It leaves smart quotes and dashes on. To turn them off, also restart the applications that are open:

```bash
defaults write -g NSAutomaticQuoteSubstitutionEnabled -bool false
defaults write -g NSAutomaticDashSubstitutionEnabled -bool false
```

## Troubleshooting

**"invalid active developer path"**: The Command Line Tools are missing. Run
`xcode-select --install`.

**macOS refuses to open an application**: If you trust it, go to System Settings → Privacy &
Security and click Open Anyway. That is for this application only, so
[Gatekeeper](https://support.apple.com/102445) still checks the others.

**"Operation not permitted"**: macOS protects some directories, such as `~/Documents`, from
applications. Allow your terminal in System Settings → Privacy & Security → Full Disk Access, then
quit it and open it again.

**"Too many open files"**: macOS lets a program open 256 files, unless something raises the limit.

```bash
ulimit -n          # The limit in this shell
ulimit -n 10240    # Only if that is lower. It lasts until the shell ends
```

See [Troubleshooting](troubleshooting.md) for problems that are not specific to macOS.
