# SMALL BUSINESS

작아진 직원들이 거대한 사무실 책상 아래에서 선반 위 비상 정지 버튼까지 올라가는 PC용 1~2인 온라인 협동 퍼즐 프로토타입입니다. 가구를 움직여 길을 열고, 조용한 판자 길과 청소기가 따라오는 금속 받침대 길 중 하나를 고릅니다. 전용 서버에 참가자와 같은 빌드의 클라이언트로 접속합니다.

- **Windows amd64** — `TinyOffice-Windows.zip`을 압축 해제하고 `install-windows.cmd`로 설치하거나 `TinyOffice.exe`를 실행합니다.
- **Debian 12 · Ubuntu 24.04 amd64** — `tiny-office_0.3.7_amd64.deb`를 APT로 설치합니다. `install-linux.sh`를 같은 폴더에 두고 실행해도 됩니다.
- **전용 서버** — Linux amd64의 `TinyOffice-Linux-Server.tar.gz`를 사용합니다. 기본 게임 포트는 UDP 30820입니다.

[설치, 서버 설정 및 플레이 방법](prototype/tiny-office/README.md) · [탐험 규칙 및 플레이테스트 기준](prototype/tiny-office/GAMEPLAY_PLAN.md)

## 개발 및 빌드

Godot 4.7.2 stable에서 `prototype/tiny-office/project.godot`을 엽니다. Windows에서는 `play.bat`로 개발용 클라이언트를 시작할 수 있습니다. 시험용 서버는 `server.bat`로 켭니다. 처음 실행할 때 서버 키를 만들어 `prototype/tiny-office/server.cfg`에 저장하고(git에는 올라가지 않음), 접속 정보를 클립보드에 복사합니다. 게임 접속 화면 아래의 **서버 접속 줄 붙여넣기**로 채운 뒤 **방 만들기**를 누르고, 대기실의 방 코드를 동료에게 알려 줍니다.

Linux에서 Godot 내보내기 템플릿과 Python 3, `dpkg-deb`를 준비하고 아래 명령을 실행하면 서버와 두 클라이언트를 모두 빌드합니다.

```sh
python3 prototype/tiny-office/build.py --godot godot --deb
```

산출물과 SHA-256 목록은 `prototype/tiny-office/dist/`에 생성됩니다. GitHub Actions의 `Test` 워크플로에서도 같은 산출물을 받을 수 있습니다.

## 이전 게임

《김 대리, 나 좀 밀어봐》와 그보다 앞선 버전의 소스는 `main`에 없습니다. 싱글플레이 게임은 [보관 브랜치](https://github.com/nu4ddi4/small-business/tree/archive/office-chair-chaos)에, 그 이전 버전은 [레거시 보관 브랜치](https://github.com/nu4ddi4/small-business/tree/legacy/pre-reboot)에 있으며, 이 저장소의 이력에도 남아 있으므로 `git log --all -- <경로>`로 되짚을 수 있습니다.
