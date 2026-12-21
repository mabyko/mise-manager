# Changelog

이 프로젝트의 주요 변경 사항을 기록합니다.

## [Unreleased]

### Added
- 설치·업데이트·전역 전환이 멈췄을 때 메뉴바 창과 도구 화면에서 **취소**. mise 프로세스를 멈추고 그때까지 반영된 상태를 다시 읽는다
- 설치된 버전을 major 계열로 묶고, 같은 계열에 더 새 버전이 설치된 버전을 **구버전**으로 표시. 메뉴바 창과 앱 창이 같은 구조를 쓴다
- `mise ls --prunable`로 버전마다 **미사용**/**사용 중**을 표시하고 삭제 확인 문구에 반영. mise가 답하지 못하면 표시하지 않는다
- 버전별 디스크 용량 표시(백그라운드 측정)와, 구버전을 한 번에 지우는 **구버전 N개 정리**. 전역 버전은 제외하고 mise가 미사용으로 보고한 버전만 대상으로 한다(mise가 답하지 못하면 정리를 제안하지 않는다). 삭제 직전에 mise를 다시 읽어 그 사이 사용 중이 된 버전은 지우지 않는다
- 메뉴바 창 **내 도구** 목록 위에서 모든 도구의 구버전을 한 번에 지우는 **구버전 N개 정리**. 삭제할 도구·버전과 확보 용량을 확인한 뒤 진행 상황을 보여 주고, 지우지 못한 버전은 이유와 함께 남긴다

### Changed
- 서로 다른 도구를 동시에 설치하거나 업데이트할 때 두 개까지만 허용하던 제한을 없앴다. 같은 도구는 한 번에 한 작업만 실행한다
- 자동 확인 주기 기본값을 "수동으로만"에서 24시간으로 바꿨다. 이미 고른 값은 유지한다
- 업데이트 확인이 버전 문자열로 안정 버전을 추측하지 않고 `mise latest <tool>@<계열>`의 답을 쓴다. 계열은 버전에서 첫 숫자까지(`24`, `temurin-21`)이며, Java처럼 배포판 접두어가 붙은 도구도 계열별 업데이트를 받는다. python·ruby 전용 프리릴리스 예외를 제거했고, mise가 알려 준 버전이 설치본보다 새로울 때만 업데이트로 표시한다. 배포판 계열에는 새 major를 제안하지 않는다(도구 전체의 최신은 다른 배포판일 수 있다). `pypy3.10-…`, `semeru-openj9-…`, `graalvm-22.3.0+java11`처럼 이름 속 숫자가 런타임을 가리키는 버전은 계열로 묶지 않는다

### Fixed
- 다른 도구를 설치하는 중에 전역 버전을 바꿔 설치가 실패하던 문제. 실행 중인 설치를 모두 마친 뒤 전역 버전을 하나씩 바꾼다. 대기 중인 작업도 취소할 수 있다
- 설치·전역 전환·삭제 실패가 모두 ‘확인 실패’로 보이던 문제. 메뉴바와 앱 창에 실패한 작업을 표시한다
- mise가 도구 하나(예: 백엔드를 해석하지 못한 flutter)만 해석하지 못해도 모든 도구의 구버전 정리가 막히던 문제. 경고가 mise 목록에 있는 도구를 지목하면 그 도구만 막고 이유를 도구 화면과 메뉴바 정리 안내에 표시한다. 도구를 특정할 수 없거나 목록에 없는 도구를 지목한 경고(디버그 로그 형식 포함), mise 실패, 해석할 수 없는 출력에서는 이전처럼 모두 막는다
- 메뉴바 창에서 버전 행을 한 번 누르면 확인 없이 전역 버전이 바뀌던 문제. 행을 누르면 현재 → 새 전역 버전을 보여 주는 확인이 먼저 나오고, 전역 행에는 VoiceOver 선택 상태를 붙인다
- **플러그인 제거**가 확인 없이 실행되던 문제. 제거 전에 확인하고, 그 플러그인으로 설치한 도구가 있으면 업데이트·재설치가 막힌다고 알린다
- 플러그인 URL 창에서 입력이 잘못되면 창이 반응하지 않는 것처럼 보이던 문제. 이유를 창 안에 표시한다
- 원격 버전 목록(`ls-remote`) 조회 하나가 실패하면 mise가 이미 알려 준 계열별 최신 버전까지 버리고 도구 확인 전체를 실패로 표시하던 문제. 원격 목록은 프리릴리스 후보를 표시할 때만 받고, 실패하면 프리릴리스 후보만 비운다
- 플러그인과 무관한 mise 경고 한 줄에 플러그인 업데이트 확인이 실패해 메뉴바 제목이 `!`로 남던 문제. `WARN <플러그인>: …` 줄과 오류만 실패로 본다
- 메뉴바 제목이 `!`일 때 이유를 패널을 열어야만 알 수 있던 문제. 툴팁에 첫 실패를 표시한다. 앱 창 상태 줄은 실패가 있으면 빨간 점과 **오류 N건** 링크를 보여 준다
- 원격 목록 같은 긴 출력 한 줄이 상태 줄과 툴팁에 통째로 들어가던 문제. 앞 200자만 표시한다
- 테스트가 `~/Library/Preferences`에 설정 파일을 남기던 문제. 임시 폴더에 만든다
- `Local.xcconfig` 없이 빌드하면 Debug와 Release의 번들 ID가 같아 설정·로그인 항목을 공유하던 문제. Debug 기본값은 `forked.misemanager.local.dev`
- 예약 확인 시각에 다른 작업이 돌고 있으면 그 확인을 건너뛰고 다음 주기까지 기다리던 문제. 작업이 끝나면 1분 간격으로 다시 시도한다
- 단일 삭제가 mise가 사용 중이라고 보고한 버전도 지우던 문제. 삭제는 하나든 정리든 `mise ls --prunable`이 미사용으로 보고한 버전만 하고, 지우기 직전에 다시 확인한다. 사용 중이거나 사용 여부를 모르는 버전은 삭제 버튼을 막고 이유를 표시한다
- `mise ls --prunable`이 설정 해석 실패 경고(`WARN`)와 함께 사용 중인 버전을 미사용으로 내던 결과를 믿던 문제. 경고가 있으면 사용 여부를 모름으로 둔다
- Python과 Ruby의 minor 버전(3.11과 3.12)을 같은 계열로 묶어, 다른 minor가 구버전 정리 대상이 되고 3.12→3.15가 검토 없이 일반 업데이트로 제안되던 문제. 두 도구는 `major.minor`를 계열로 쓰고 `mise latest python@3.12`처럼 묻는다
- 계열로 묶을 수 없는 런타임을 채널로 표시하던 문제. 설치된 모든 해당 버전에 업데이트 확인 불가를 표시하고 업데이트 탭에 이름을 안내한다
- 원격 버전 목록이 없는 도구(`http:` 백엔드 등)가 있으면 업데이트 확인을 다시 눌러도 "미확인 항목"이 사라지지 않던 문제. 확인은 끝났지만 비교할 버전이 없는 계열은 미확인으로 세지 않고 업데이트 탭에 이름을 표시한다
- flutter의 `3.50.0-stable` 같은 안정 버전을 프리릴리스로 판단해 비교 후보에서 빼던 문제

### Changed
- 메뉴바 창의 버전 목록을 라디오 선택으로 바꾸고(누르면 확인 후 전역 전환) 삭제는 휴지통 아이콘으로 축소. 펼친 목록은 별도 배경으로 구분
- 메뉴바 창의 상태 표시는 업데이트·실패만 배지로 강조하고 나머지는 일반 텍스트로 표시. 전역 버전이 없는 도구는 **전역 미선택**을 강조
- 도구 아이콘에 도구별 색을 쓰고, `http:tla2tools` 같은 이름은 백엔드 접두어를 태그로 분리
- 메뉴바 창의 **종료**를 하단에서 톱니바퀴 메뉴로 옮기고, 확인 시각을 상대 시간으로 표시(정확한 시각은 툴팁)
- 앱 창의 "버전 계열"과 "설치된 버전" 목록을 계열 카드 하나로 통합

## [0.2.1] - 2026-10-01

### Added
- mise 자체 업데이트에서 최신 릴리스와 정책을 만족하는 업데이트 후보를 구분하고, 대기 중인 릴리스의 공개 시각과 적용 정책을 별도로 표시
- 메뉴바에서 mise 자체 업데이트와 비활성 도구 버전 삭제를 확인 후 실행
- 서로 다른 도구의 설치·업데이트를 최대 2개까지 동시에 실행하며, 전역 버전 설정 변경은 순서대로 처리

### Changed
- 메뉴바 앱으로 전환(`LSUIElement`). Dock 아이콘은 메인 창이 열려 있는 동안에만 보이고, 창을 닫으면 메뉴바에서만 실행된다. 메뉴바 아이콘을 끈 경우에는 접근 경로를 위해 Dock 아이콘을 유지한다
- 설정에 **로그인 시 시작** 추가(`SMAppService.mainApp`). 로그인 항목으로 실행되면 창 없이 메뉴바에만 올라온다

### Fixed
- 공개 후 기본 24시간 대기 정책으로 아직 설치할 수 없는 mise 릴리스가 업데이트 개수와 버튼에 반영되던 문제. mise의 실제 설정과 환경 변수 값을 사용하고 실행 직전 정책을 다시 확인
- mise 자체 업데이트 후 설치 버전을 즉시 반영하고, 버전이 그대로인 결과를 업데이트 완료로 표시하지 않음
- 로그인 항목으로 시작한 뒤 메뉴바에서 메인 창을 열 수 없던 문제
- 삭제 확인창에서 선택한 버전과 실제 삭제 대상이 달라질 수 있던 문제
- CLI의 stdout·stderr 파이프 교착을 해결하고 읽기 전용 조회에 120초 제한 적용
- 메뉴바 창의 상단 톱니바퀴(설정 열기)가 눌리지 않던 문제. 숨긴 타이틀바 영역의 mouse-down이 패널을 닫아 버튼이 실행되지 않았다(`isMovable = false`)

## [0.2.0] - 2026-09-11 - SwiftUI 네이티브 전환

### Changed
- 앱 전체를 **SwiftUI + AppKit(Swift 6, macOS 14+)** 으로 다시 작성. Tauri 2 + Svelte 5 소스는 `v0.1.2-tauri` 태그에 남김
  - `Packages/MiseCore`(UI 없는 Swift 패키지): mise 실행(`actor MiseCLI`, 줄 단위 출력 스트리밍), PATH 보강·`MISE_BIN`, 파서, 버전·업데이트 규칙, `[tool_alias]` 줄 단위 편집기, 릴리스 확인(`URLSession`), `@Observable AppState`와 기능 흐름. Rust 25개 + vitest 39개 테스트를 Swift Testing으로 이식
  - 메인 창은 `NavigationSplitView` 사이드바 + 탭 6개 + 하단 상태바 + 다이얼로그 4개, 메뉴바는 `NSStatusItem` + 비활성화 `NSPanel`. 창과 메뉴바가 같은 상태 객체를 관찰하므로 main↔tray 메시지 브리지 제거
  - 진행 라벨을 한국어로 통일, 설정은 `UserDefaults`(`mise-manager.*`)로 이동(기존 설정은 이전하지 않음)
  - 번들 ID는 추적 파일에 희생용 `forked.misemanager.local`만 두고 개인 ID·팀은 `Config/Local.xcconfig`(무시)로 분리. Debug는 `Mise Manager Dev`로 나란히 설치
- 빌드 체인을 bun/vite/cargo에서 Xcode(`xcodegen` 스펙 `project.yml`)로 교체. `scripts/test.sh`, `scripts/release.sh`(유니버설 DMG)
- mise 설치 스크립트(sh/brew)도 앱의 보강된 PATH로 실행해 GUI 환경에서 `brew`를 찾는다
- 메뉴바 창 "내 도구"는 mise 카드를 맨 위에 두고 도구당 한 줄로 접는다. 업데이트가 있는 계열만 설치 버튼과 함께 바로 보이고, 펼치면 설치된 버전을 전환할 수 있다
- 앱 아이콘은 0.1.2의 Lift·Graphite를 그대로 쓴다(`assets/icon.iconset` 마스터 교체). Debug 빌드는 DEV 배지가 붙은 변형
- Debug 빌드에만 검증용 훅(`DebugHooks.swift`: 분산 알림으로 탭 전환·렌더링·접근성 덤프)이 들어 있다

### Removed
- Windows 알파 지원, 브라우저 미리보기(mock RPC), 디자인 프로토타입, 메뉴바 아이콘 우클릭 메뉴(종료는 메뉴바 창 안에 있음)

### Known
- Developer ID 서명·공증과 앱 자동 업데이트는 미구현. 릴리스 빌드는 로컬 서명(Apple Development 또는 ad-hoc)
- 설치 스크린샷은 0.1.x 웹 UI 기준

## [0.1.2] - Tauri 2 + Svelte 5 포팅 (2026-08-16)

### Changed
- 데스크톱 셸을 Electrobun에서 **Tauri 2**로 전면 포팅:
  - `src/bun/**`(Bun 프로세스)을 Rust `#[tauri::command]` 20개로 재작성 (`src-tauri/src/`)
  - mise 실행 PATH 보강/`MISE_BIN` 오버라이드 로직 유지, 실행 파일 절대경로는 startup에 1회 해석해 캐시
  - `~/.config/mise/config.toml`의 `[tool_alias]` 편집을 `toml_edit` 기반으로 전환 (주석/포맷 보존, 잘못된 TOML이면 덮어쓰기 대신 중단)
  - GitHub latest release 조회는 `reqwest`로 수행
- 프런트엔드를 바닐라 TS 수동 렌더링에서 **Svelte 5(runes)** 컴포넌트로 재작성:
  - `render/`·`events.ts`·`inputState.ts`의 수동 innerHTML 재렌더/이벤트 위임/입력값 복원 체계 제거 (`$state` 반응성과 `bind:value`가 대체)
  - 검색 입력 포커스 복원 해크 불필요해짐
- 테스트 러너를 `bun:test`에서 **vitest**(+happy-dom)로 전환, Rust 백엔드는 `cargo test`
- Vite 6 → 8 업그레이드
- 버전 비교 로직(`shared/version.ts`)은 프런트/백엔드 양쪽에서 사용되어 Rust(`version.rs`)와 TS에 중복 유지 — 동일한 미러 테스트로 드리프트 방지

### UI Redesign (시안 A — Sidebar Native)
- 탭 스트립을 **좌측 사이드바 내비게이션**으로 전환 (macOS 설정 스타일). 좁은 창(≤1020px)에서는 64px 아이콘 레일로 접히고, 사이드바 하단에 mise 버전·업데이트 배지 상주
- **Overview 화면 신설** (기본 화면): Mise Runtime/Plugins/Updates Available 스탯 카드 + Available Updates 리스트 + Recent Activity
- **Available Updates 규칙**: same-major 후보가 `Update to X` 주 버튼(설치 + Use Global 전환, 이전 버전 유지), major 후보는 `Update to Y (major)…` 보조 버튼으로 확인 모달 경유. pre-release는 Overview에서 제외 (Updater 탭 전용)
- 상단 헤더/진행률 바를 **하단 상태바**로 대체 — busy 스피너 + 라이브 mise 출력 + 실제 % 표시
- 팔레트를 시안 A 기준으로 교체 (라이트/다크 토큰 모두), 860px 이하에서 카드 스택 + 버튼 라벨 압축

### UI
- **진짜 진행률**: mise 서브프로세스 출력을 라인 단위로 스트리밍(`mise-output` 이벤트)해 진행 라벨 아래에 실시간 표시. 실제 계산 가능한 %(플러그인 체크 N/M)만 숫자로 표시하고, 그 외 busy 상태는 indeterminate 애니메이션 바로 전환 — 조작된 퍼센트 제거
- **다크 모드**: `prefers-color-scheme` 기반 다크 팔레트 추가 (구조 색상 토큰화)
- 고정 헤더를 `position: sticky`로 전환 — 하드코딩된 본문 여백(250px/300px) 제거, 헤더 높이 변화에 따른 겹침/공백 해소
- 모달 키보드 UX: Esc 닫기(전체), Enter 제출(URL 입력 모달), 열릴 때 입력 필드 autofocus. 파괴적 확인 모달(Delete/Update)은 의도적으로 Enter 미적용
- Installs 목록 200개 초과 시 "+N개 더 있음 — 검색으로 좁혀보세요" 안내 표시
- busy 중에도 무해한 컨트롤(플러그인 검색, Clear Logs)은 활성 유지
- 외부 링크를 `tauri-plugin-opener` 기반 버튼으로 교체 (기본 브라우저로 열림)
- 창 최소 크기 720x560 설정, 폰트 스택에 `system-ui` 폴백 추가, `:focus-visible` 포커스 링 추가

### Fixed
- mise 미설치 안내의 공식 사이트 링크 오타 수정 (`getting-starting.html` → `getting-started.html`)

### Known
- 앱 자동 업데이트(구 Electrobun Updater 채널)는 이번 포팅 범위에서 제외 (`tauri-plugin-updater` 도입 시 별도 작업)

## [0.1.0] - 2026-03-06

### Added
- `Mise Version` 탭:
  - Current(local) / Latest(GitHub latest release) / Status 요약 카드
  - `Status Guide` 설명 영역
  - `Reload Current`, `Check Latest`, `Update Mise` 액션
  - `Update Mise` 확인 모달 및 실행 결과(stdout/stderr) 표시
  - Latest 확인 시각 표시
- `Plugins Updater` 탭:
  - Installed Versions / Active(Global) / Same Major Latest / Release Latest / Pre-release Latest / Status 컬럼
  - `Install`, `Use Global`, `Delete` 액션
  - Delete 확인 모달
  - Check Updates 진행률 및 행 상태 표시
- `Plugin Installs` 탭:
  - plugin 검색
  - Installed / Not Installed 분리 표
  - 상태 배지(`Plugin (User)`, `Plugin (Core)`, `Tool Installed`) 및 툴팁
  - User plugin URL 표시
  - `Install Plugin` 시 Custom URL 입력 모달
  - `Edit Plugin` 버튼으로 URL 수정(`--force`)
- `Logs` 탭:
  - 작업 로그 조회 및 `Clear Logs`
- 문서:
  - 프로젝트 문서와 사용 가이드를 당시 최신 구조에 맞춰 정리

### Changed
- 아키텍처 리팩토링:
  - `mainview/main.ts`, `bun/index.ts` 단일 파일 구조를 기능 모듈 구조로 분리
  - `mainview`: `features/*`, `core/*`, `render/*`, `events.ts`
  - `bun`: `services/*`, `rpc/handlers.ts`, `app/mainViewUrl.ts`
- 이벤트 처리 구조 개선:
  - if-chain에서 액션 디스패처 맵 기반으로 전환
- 탭/네이밍 정리:
  - `extensions` -> `installs`
  - `Mise Version` 탭 추가
- Updater UX 조정:
  - Same Major / Release / Pre-release 컬럼의 `Use Global` 제거
  - 대상 컬럼은 `Install` 중심 동작
- Mise UX 개선:
  - 상태 기반 `Update Mise` 버튼 활성/비활성 제어
  - 상태 라벨 + 설명 텍스트 + 버튼 비활성 사유(툴팁) 제공
  - 앱 시작 기본 탭을 `Mise Version`으로 전환
- Updater 진입 UX 개선:
  - `Plugins Updater` 탭 최초 진입 시 `reload + Check Updates` 1회 자동 실행

### Fixed
- `bun dev` 실행 시 RPC transport 관련 오류 수정
- 설치 후 Installed Versions 즉시 미갱신 문제 수정
- 검색 입력 시 포커스 이탈 문제 수정
- Delete 취소/모달 동작 회귀 수정
- Active/global과 target 동일 시 Install 버튼 비활성화 로직 보완

### Security / Safety
- Active(Global) 버전 삭제 방지
- Core plugin Remove 비활성화
- 위험 액션(Delete, Mise Update)에 확인 단계 적용
- 상태 미충족 시 Mise Update 실행 차단
