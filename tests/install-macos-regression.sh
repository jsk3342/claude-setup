#!/bin/bash

set -euo pipefail

repo_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
test_home=$(mktemp -d "${TMPDIR:-/tmp}/claude-setup-regression.XXXXXX")
tool_home=$(mktemp -d "${TMPDIR:-/tmp}/claude-setup-tools.XXXXXX")

cleanup() {
  for target in "$test_home" "$tool_home"; do
    case "$target" in
      "${TMPDIR:-/tmp}"/claude-setup-regression.*|"${TMPDIR:-/tmp}"/claude-setup-tools.*)
        rm -rf -- "$target"
        ;;
    esac
  done
}
trap cleanup EXIT

sudo() { return 0; }
xcode-select() { return 0; }
sw_vers() { printf '%s\n' "14.0"; }
uname() { printf '%s\n' "arm64"; }
brew() {
  if [[ "${1:-}" == "--version" ]]; then
    printf '%s\n' "Homebrew 4.6.0"
  fi
  return 0
}
node() { printf '%s\n' "v22.0.0"; }
python3() { printf '%s\n' "Python 3.13.0"; }
git() { printf '%s\n' "git version 2.50.0"; }
claude() { printf '%s\n' "2.1.212 (Claude Code)"; }
curl() { return 22; }
sleep() { return 0; }
kill() { return 1; }
# The failure report copies itself; tests must never touch the real clipboard of this machine.
pbcopy() { cat >/dev/null; }
pbpaste() { return 0; }
export -f sudo xcode-select sw_vers uname brew node python3 git claude curl sleep kill pbcopy pbpaste

set +e
install_output=$(HOME="$test_home" SHELL=/bin/bash /bin/bash "$repo_dir/install.sh" 2>&1)
install_status=$?
set -e

if [[ $install_status -eq 0 ]] || [[ "$install_output" == *"설치가 모두 완료되었습니다"* ]]; then
  printf '%s\n' "$install_output"
  printf '%s\n' "FAIL: a process-only claude command produced a completion banner" >&2
  exit 1
fi
if [[ "$install_output" != *"Claude Code를 설치합니다"* ]]; then
  printf '%s\n' "$install_output"
  printf '%s\n' "FAIL: a process-only claude command did not trigger repair" >&2
  exit 1
fi

if grep -Fq 'xcode-select --install' "$repo_dir/install.sh"; then
  printf '%s\n' "FAIL: the installer still owns the Homebrew CLT installation flow" >&2
  exit 1
fi

# Silent downloads must keep the elapsed-time line so a beginner can tell it is not frozen.
if ! grep -Fq 'run_with_status install_claude_official' "$repo_dir/install.sh"; then
  printf '%s\n' "FAIL: the silent Claude Code download runs without the elapsed-time line" >&2
  exit 1
fi
if grep -E 'download_verified "' "$repo_dir/install.sh" | grep -vq 'run_with_status download_verified'; then
  printf '%s\n' "FAIL: a silent tool download runs without the elapsed-time line" >&2
  exit 1
fi

tool_bin="$tool_home/bin"
mkdir -p "$tool_home/.local/bin" "$tool_bin"

cat > "$tool_home/.local/bin/claude" <<'SCRIPT'
#!/bin/bash
printf '%s\n' "2.1.212 (Claude Code)"
SCRIPT

cat > "$tool_bin/brew" <<'SCRIPT'
#!/bin/bash
fake_bin=$(cd "$(dirname "$0")" && pwd)
case "${1:-}" in
  --version)
    printf '%s\n' "Homebrew 4.6.0"
    ;;
  shellenv)
    printf 'export PATH="%s:$PATH"\n' "$fake_bin"
    ;;
  install)
    if [[ "${2:-}" == "node" ]]; then
      if [[ "${HOMEBREW_NO_ASK:-}" != "1" ]]; then
        echo 'waiting for installation confirmation' >&2
        exit 69
      fi
      if [[ "${FAKE_BREW_FAIL_NODE:-0}" == "1" ]]; then exit 42; fi
      cp "$fake_bin/node-template" "$fake_bin/node"
      chmod +x "$fake_bin/node"
      exit 0
    fi
    exit 64
    ;;
  *)
    exit 64
    ;;
esac
SCRIPT

cat > "$tool_bin/node" <<'SCRIPT'
#!/bin/bash
printf '%s\n' "v22.0.0"
SCRIPT

cat > "$tool_bin/python3" <<'SCRIPT'
#!/bin/bash
printf '%s\n' "Python 3.13.0"
SCRIPT

cat > "$tool_bin/git" <<'SCRIPT'
#!/bin/bash
printf '%s\n' "git version 2.50.0"
SCRIPT

# A clipboard that works, kept in a file inside the test folder.
cat > "$tool_bin/pbcopy" <<'SCRIPT'
#!/bin/bash
cat > "$(dirname "$0")/clipboard.txt"
SCRIPT
cat > "$tool_bin/pbpaste" <<'SCRIPT'
#!/bin/bash
cat "$(dirname "$0")/clipboard.txt"
SCRIPT

# The Node.js fallback downloads from nodejs.org; keep the test offline and deterministic.
cat > "$tool_bin/curl" <<'SCRIPT'
#!/bin/bash
exit 22
SCRIPT
chmod +x "$tool_bin/curl"

chmod +x "$tool_home/.local/bin/claude" "$tool_bin/brew" "$tool_bin/node" "$tool_bin/python3" "$tool_bin/git" "$tool_bin/pbcopy" "$tool_bin/pbpaste"

set +e
tool_output=$(
  unset -f sudo xcode-select brew node python3 git claude curl sleep kill pbcopy pbpaste
  HOME="$tool_home" SHELL=/bin/bash PATH="$tool_bin:/usr/bin:/bin:/usr/sbin:/sbin" /bin/bash "$repo_dir/install.sh" 2>&1
)
tool_status=$?
set -e

if [[ $tool_status -ne 0 ]] || [[ "$tool_output" != *"설치가 모두 완료되었습니다"* ]]; then
  printf '%s\n' "$tool_output"
  printf '%s\n' "FAIL: a verified base toolchain did not complete successfully" >&2
  exit 1
fi

cp "$tool_bin/node" "$tool_bin/node-template"
rm -f "$tool_bin/node"
set +e
partial_output=$(
  unset -f sudo xcode-select brew node python3 git claude curl sleep kill pbcopy pbpaste
  HOME="$tool_home" SHELL=/bin/bash PATH="$tool_bin:/usr/bin:/bin:/usr/sbin:/sbin" FAKE_BREW_FAIL_NODE=1 /bin/bash "$repo_dir/install.sh" 2>&1
)
partial_status=$?
set -e

if [[ $partial_status -eq 0 ]] || [[ "$partial_output" == *"설치가 모두 완료되었습니다"* ]]; then
  printf '%s\n' "$partial_output"
  printf '%s\n' "FAIL: a missing Node.js install was reported as full success" >&2
  exit 1
fi
if [[ "$partial_output" != *"공식 설치 파일로 다시 시도합니다"* ]]; then
  printf '%s\n' "$partial_output"
  printf '%s\n' "FAIL: a failed Homebrew Node.js install did not fall back to the official installer" >&2
  exit 1
fi

# A partial install must end with one block a beginner can paste into the helper:
# each unfinished item says what went wrong (문제) and what to do now (해결).
partial_report=$(printf '%s\n' "$partial_output" | sed -n '/=== 설치 실패 보고 ===/,/=== 보고 끝 ===/p')
for expected in "결과: 2곳이 끝나지 않았어요 (Claude Code는 설치됨)" \
  "[1] Node.js" "문제: nodejs.org에서 설치 파일 목록을 받지 못했어요" "해결: https://nodejs.org 에서 LTS 설치 파일(.pkg)을 받아" \
  "[2] 사용량 모드" "문제: Node.js가 없어서 연결하지 못했어요." "해결: Node.js 문제를 먼저 해결한 뒤 같은 설치 명령을 다시 실행하세요." \
  "환경: macOS " " · bash " "(claude-setup 맥)"; do
  if [[ "$partial_report" != *"$expected"* ]]; then
    printf '%s\n' "$partial_output"
    printf '%s\n' "FAIL: the failure report is missing: $expected" >&2
    exit 1
  fi
done
if [[ "$partial_report" == *"$tool_home"* ]]; then
  printf '%s\n' "$partial_report"
  printf '%s\n' "FAIL: the failure report exposes the home folder" >&2
  exit 1
fi
if [[ "$tool_output" == *"설치 실패 보고"* ]]; then
  printf '%s\n' "$tool_output"
  printf '%s\n' "FAIL: a successful install printed a failure report" >&2
  exit 1
fi
if [[ "$(cat "$tool_bin/clipboard.txt")" != "$partial_report" ]] || [[ "$partial_output" != *"복사해 두었습니다"* ]]; then
  printf '%s\n' "$partial_output"
  printf '%s\n' "FAIL: the report was not copied, or the screen did not say so" >&2
  exit 1
fi
# With no working clipboard the screen must not claim it copied anything.
if [[ "$install_output" == *"복사해 두었습니다"* ]] || [[ "$install_output" != *"줄부터 '보고 끝' 줄까지 복사해"* ]]; then
  printf '%s\n' "$install_output"
  printf '%s\n' "FAIL: the screen claimed a copy that did not happen" >&2
  exit 1
fi
# An unexpected stop (not a warning) must report too, with the step it stopped on.
if [[ "$install_output" != *"=== 설치 실패 보고 ==="* ]] || [[ "$install_output" != *"결과: 1/7 Claude Code 단계에서 멈췄어요"* ]] \
  || [[ "$install_output" != *"[1] Claude Code"*"문제: "*"해결: "* ]]; then
  printf '%s\n' "$install_output"
  printf '%s\n' "FAIL: a stopped install did not print a failure report with its step" >&2
  exit 1
fi

path_line=$(sed -n "s/^  local path_line='\(.*\)'$/\1/p" "$repo_dir/install.sh")
if [[ -z "$path_line" ]]; then
  printf '%s\n' "FAIL: could not find the persistent PATH line" >&2
  exit 1
fi

(
  HOME="$test_home"
  PATH="$HOME/conflict:$HOME/.local/bin:/usr/bin:/bin"
  eval "$path_line"
  case "$PATH" in
    "$HOME/.local/bin"|"$HOME/.local/bin":*) ;;
    *)
      printf '%s\n' "FAIL: ~/.local/bin was not moved to the front of PATH" >&2
      exit 1
      ;;
  esac
)

# Missing Node must install without waiting for an unannounced y/n prompt.
set +e
confirmed_output=$(
  unset -f sudo xcode-select brew node python3 git claude curl sleep kill pbcopy pbpaste
  HOME="$tool_home" SHELL=/bin/bash PATH="$tool_bin:/usr/bin:/bin:/usr/sbin:/sbin" /bin/bash "$repo_dir/install.sh" 2>&1
)
confirmed_status=$?
set -e
if [[ $confirmed_status -ne 0 ]] || [[ "$confirmed_output" != *"설치가 모두 완료되었습니다"* ]]; then
  printf '%s\n' "$confirmed_output"
  printf '%s\n' 'FAIL: missing Node was not installed without confirmation' >&2
  exit 1
fi
printf '%s\n' "macOS installer regressions: OK"
