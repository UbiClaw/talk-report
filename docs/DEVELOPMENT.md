# 개발·배포 안내

## 로컬 설치와 테스트

macOS 14 이상과 Swift 6이 필요합니다.

```sh
./scripts/test.sh
./scripts/install-local.sh --open
```

설치 스크립트는 서명을 검증한 앱을 응용 프로그램 폴더에 설치합니다. 기존 설치본을 교체할 때는 Talk Report를 먼저 종료하세요.

## 배포

DMG 생성, 고정 서명, Sparkle 피드 검증은 [배포 안내](RELEASING.md)를 참고하세요. DMG 패키징에는 uv와 Python 3.12가 필요합니다.
