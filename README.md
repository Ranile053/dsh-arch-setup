# dsh-arch-setup

Arch Linux / EndeavourOS용 DeepSeek Harness(`dsh`) 설치 스크립트

> **비공식 스크립트입니다.** DeepSeek과는 관련이 없으며, 공식 배포처(npm, download.deepseek.com)에서 받아 설치하는 과정만 자동화합니다.

## Overview

[DeepSeek Harness](https://github.com/deepseek-ai/deepseek-harness)를 Arch 계열에서 바로 쓸 수 있도록 설치 과정을 묶은 스크립트 두 개입니다.

| 스크립트 | 설치 대상 | 설치 방식 |
|----------|-----------|-----------|
| `setup-dsh.sh` | `dsh` CLI와 웹 UI (`dsh web`) | npm 패키지 `@deepseek-ai/dsh` |
| `setup-dsh-desktop.sh` | DSH Desktop (GUI 데스크톱 앱) | 공식 AppImage |

- 일반 사용자로 실행합니다. root가 필요한 단계에서만 스크립트가 `sudo pacman`을 호출합니다.
- 셸 시작 파일, sysctl, 앱 설정 파일은 건드리지 않습니다. 손봐야 할 것이 있으면 실행할 명령을 안내만 합니다.
- 다시 실행하면 최신 버전으로 갱신됩니다.

## Quick Start

```bash
git clone https://github.com/Ranile053/dsh-arch-setup.git
cd dsh-arch-setup

# CLI + 웹 UI
bash setup-dsh.sh

# 데스크톱 앱 (GUI)
bash setup-dsh-desktop.sh
```

스크립트 하나만 받아도 됩니다.

```bash
curl -fLO https://raw.githubusercontent.com/Ranile053/dsh-arch-setup/HEAD/setup-dsh-desktop.sh
bash setup-dsh-desktop.sh
```

## Requirements

- Arch Linux 또는 EndeavourOS (`pacman`, `sudo`)
- 인터넷 연결
- 데스크톱 앱은 x86-64 전용

## setup-dsh.sh

1. 빠진 패키지(`nodejs`, `npm`, `bubblewrap`)를 `sudo pacman -Syu --needed`로 설치합니다. Node.js가 dsh 요구 버전에 못 미치면 pacman으로 올립니다 (nvm 등으로 설치한 Node.js는 안내만 합니다).
2. `npm install -g`에 root가 필요한 환경이면 npm prefix를 `~/.local`로 바꿉니다 (`~/.npmrc`에 저장).
3. npm에서 `@deepseek-ai/dsh`를 설치하고 `dsh --version`으로 확인합니다.
4. bubblewrap 샌드박스와 Landlock을 쓸 수 있는지 점검합니다.

| 환경 변수 | 설명 | 기본값 |
|-----------|------|--------|
| `DSH_VERSION` | 설치할 버전 또는 dist-tag | `latest` |

설치가 끝나면 `dsh web`으로 웹 UI(`http://127.0.0.1:3080`)를 띄우고 Settings → Models에서 API 키를 넣습니다.

## setup-dsh-desktop.sh

1. 빠진 패키지(`fuse3`, `desktop-file-utils`, `bubblewrap`, `curl`)를 `sudo pacman -Syu --needed`로 설치합니다.
2. DeepSeek의 업데이트 피드에서 현재 버전, 다운로드 주소, SHA-512 체크섬을 읽습니다.
3. AppImage(약 400MB)를 내려받아 체크섬이 일치할 때만 `~/Applications/dsh-desktop.AppImage`로 옮깁니다.
4. bubblewrap 샌드박스를 쓸 수 있는지 점검합니다.

| 환경 변수 | 설명 | 기본값 |
|-----------|------|--------|
| `DSH_CHANNEL` | 릴리스 채널: `stable` 또는 `develop`(알파 빌드) | `stable` |
| `DSH_APPIMAGE` | AppImage를 둘 경로 | `~/Applications/dsh-desktop.AppImage` |

```bash
# 알파 채널을 다른 위치에 설치
DSH_CHANNEL=develop DSH_APPIMAGE=~/apps/dsh.AppImage bash setup-dsh-desktop.sh
```

- 앱을 자동으로 실행하지는 않습니다. 설치된 AppImage를 직접 실행하면 첫 실행 때 애플리케이션 메뉴에 등록됩니다.
- 같은 AppImage로 앱이 실행 중이면 교체하지 않고 멈춥니다. 앱을 완전히 종료(Ctrl+Q)한 뒤 다시 실행하세요.
- 앱 창의 X 버튼은 창만 숨깁니다. 완전히 끝내려면 Ctrl+Q를 누릅니다.

## Notes

- `pacman -Syu`는 대기 중인 시스템 업데이트도 함께 적용합니다. pacman이 직접 확인을 묻고, 빠진 패키지가 없으면 실행되지 않습니다.
- AppImage의 체크섬은 파일과 같은 서버의 피드에서 가져옵니다. 손상되거나 중간에 끊긴 다운로드는 걸러내지만, 독립적인 진위 검증은 아닙니다.
- 데스크톱 앱의 Manage dsh Command… → Install은 `~/.local/bin/dsh`를 만듭니다. `setup-dsh.sh`로 설치한 `dsh`가 같은 경로에 있을 수 있으니 둘 중 하나만 쓰세요.
- CLI와 데스크톱 앱은 `~/.dsh` 아래의 세션, 설정, API 키를 함께 씁니다.
- DeepSeek Harness는 개발자 프리뷰이며, 모델이 작성한 명령을 이 컴퓨터에서 실행합니다. 실제 작업에 쓰기 전에 원 프로젝트의 [SAFETY.md](https://github.com/deepseek-ai/deepseek-harness/blob/HEAD/SAFETY.md)를 읽어 보세요.

## Testing

pacman, sudo, curl 등을 대역으로 바꾼 환경(bash 5.2)에서 시나리오 테스트를 통과했습니다. 실제 Arch Linux / EndeavourOS에서의 전체 실행(실제 패키지 설치와 다운로드)은 아직 확인하지 않았습니다.
