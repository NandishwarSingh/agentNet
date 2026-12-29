#!/bin/sh
# Sets agentNet up from a clone of this repository: checks that this Mac has
# what agentNet needs, builds the pinned Simple compiler and agentNet, and
# installs agentNet as $PREFIX/bin/agentNet. PREFIX defaults to ~/.local.
# Running it again is fine: anything already built is skipped and the
# installed binary is replaced.
#
#   ./install.sh
#   PREFIX=/usr/local ./install.sh
set -eu

say() { printf '%s\n' "$*"; }
warn() { printf 'warning: %s\n' "$*" >&2; }
die() { printf 'install.sh: %s\n' "$*" >&2; exit 1; }

caller_dir=$(pwd)
cd "$(dirname "$0")"

if [ -z "${PREFIX:-}" ]; then
    [ -n "${HOME:-}" ] || die "HOME isn't set; run it as PREFIX=<folder> ./install.sh"
    PREFIX="$HOME/.local"
fi
case "$PREFIX" in
    /*) ;;
    *) PREFIX="$caller_dir/$PREFIX" ;;
esac
PREFIX="${PREFIX%/}"
bin_dir="$PREFIX/bin"

# macOS first: without sandbox-exec there are no worker sandboxes, so
# nothing else is worth checking.
[ "$(uname -s)" = Darwin ] || die "agentNet needs macOS: its workers run in sandbox-exec sandboxes, and this is $(uname -s)"
[ -x /usr/bin/sandbox-exec ] || die "/usr/bin/sandbox-exec isn't there, and agentNet's worker sandboxes need it"
say "Checking what agentNet needs on macOS $(sw_vers -productVersion 2>/dev/null) ($(uname -m))"

problems=""
missing() {
    problems="$problems
  - $1"
}

# A tool has to be on PATH and actually run: on a Mac without the command
# line tools, git, make and c++ are stubs that only offer to install them.
check_tool() {
    if ! command -v "$1" > /dev/null 2>&1; then
        missing "$1 ($2)"
    elif ! out=$("$1" --version 2>&1); then
        missing "$1 is there but doesn't run: $(printf '%s\n' "$out" | head -n 1)"
    fi
}

if ! xcode-select -p > /dev/null 2>&1; then
    missing "the Xcode command line tools (git, make and the C and C++ compilers): run xcode-select --install"
else
    check_tool git "git, from the Xcode command line tools or Homebrew"
    check_tool make "make, from the Xcode command line tools"
    check_tool c++ "a C++17 compiler, from the Xcode command line tools"
    check_tool cc "a C compiler, from the Xcode command line tools"
fi
check_tool sqlite3 "sqlite3, which macOS ships in /usr/bin"

if [ -n "$problems" ]; then
    say "agentNet can't be built until these are fixed:$problems" >&2
    exit 1
fi
say "  git, make, c++, cc and sqlite3: ok"

# Command Code and Claude Code aren't needed to build agentNet, only to use
# it, so these are warnings. A worker's sandbox has its own PATH (its home's
# .local/bin, then /opt/homebrew/bin, /usr/local/bin and the system's), and
# can't read anything under your home folder, so a command-code or a node
# installed there (nvm puts both in ~/.nvm) is invisible to workers.
seen_by_workers() {
    for d in /opt/homebrew/bin /opt/homebrew/sbin /usr/local/bin /usr/bin /bin /usr/sbin /sbin; do
        [ -x "$d/$1" ] && return 0
    done
    return 1
}
cc_path=$(command -v command-code 2> /dev/null || true)
if [ -z "$cc_path" ] && ! seen_by_workers command-code; then
    warn "command-code isn't on PATH. Command Code is what a Command Code worker runs; install it (the command-code npm package, Node 22 or newer) before adding one."
elif ! seen_by_workers command-code; then
    warn "command-code is at $cc_path, which a worker's sandbox can't see. Install it with a Node in /opt/homebrew or /usr/local, for example /opt/homebrew/bin/npm install -g command-code."
elif ! seen_by_workers node; then
    warn "Command Code runs on Node, and there's no node in /opt/homebrew/bin or /usr/local/bin, where a worker's sandbox looks for it (brew install node)."
else
    say "  command-code: ok"
fi
if command -v claude > /dev/null 2>&1; then
    say "  claude: ok"
else
    warn "claude isn't on PATH. Claude Code is the boss that agentNet up starts in your terminal, and what a Claude Code worker runs; without it, agentNet up --no-boss runs the service alone and you queue tasks by hand."
fi

ref=$(tr -d ' \n' < toolchain/simple.ref)
say "Building the Simple compiler at simple-lang ${ref%"${ref#???????}"} (skipped if it's already built)"
sh tools/toolchain.sh || die "couldn't build the Simple compiler. The first build fetches simple-lang from GitHub, so it needs the network; the error is above."

say "Building agentNet"
make -s build/agentNet || die "building agentNet failed; the error is above"

say "Installing $bin_dir/agentNet"
make -s install PREFIX="$PREFIX" || die "couldn't install into $bin_dir"
version=$("$bin_dir/agentNet" version) || die "$bin_dir/agentNet was installed but doesn't run"
say "$version is installed at $bin_dir/agentNet"

on_path=$(command -v agentNet 2> /dev/null || true)
case ":$PATH:" in
    *":$bin_dir:"* | *":$bin_dir/:"*)
        if [ -n "$on_path" ] && [ "$on_path" != "$bin_dir/agentNet" ]; then
            warn "another agentNet comes first on PATH: $on_path"
        fi
        ;;
    *)
        warn "$bin_dir isn't on PATH. For zsh, add it with
  echo 'export PATH=\"$bin_dir:\$PATH\"' >> ~/.zprofile
and open a new terminal. Until then, run it as \"$bin_dir/agentNet\"."
        if [ -n "$on_path" ]; then
            warn "the agentNet on PATH now is a different one: $on_path"
        fi
        ;;
esac

cat << 'EOF'

Next steps (the README walks through each one):

  1. Add a worker. Adopt a sandbox folder that's already logged in to
     Command Code:
       agentNet add w1 --adopt <folder>
     or make a new one and log it in once (the README has the extra
     step a new worker needs for now):
       agentNet add w1
     For a Claude Code worker instead:
       agentNet add w1 --kind claude

  2. Give your Claude Code sessions agentNet's tools:
       agentNet connect
     Then ask for the team in any new session. To keep the tools out of
     your other sessions, start one that has them instead:
       agentNet up

  3. agentNet help lists every command.
EOF
