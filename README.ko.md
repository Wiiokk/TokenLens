<p align="center">
  <a href="./README.md">English</a> &nbsp;·&nbsp; <a href="./README.zh-CN.md">简体中文</a> &nbsp;·&nbsp; <strong>한국어</strong> &nbsp;·&nbsp; <a href="./README.ja.md">日本語</a> &nbsp;·&nbsp; <a href="./README.es.md">Español</a> &nbsp;·&nbsp; <a href="./README.fr.md">Français</a> &nbsp;·&nbsp; <a href="./README.de.md">Deutsch</a> &nbsp;·&nbsp; <a href="./README.pt-BR.md">Português (Brasil)</a>
</p>

<p align="center">
  <a href="https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Trailer.mp4"><img src="./docs/images/0.25/cover-ko.jpg" width="1080" alt="Token Lens · 이번 달 토큰은 어디에 썼을까요?"></a>
</p>

<p align="center">
  <strong><a href="https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-v0.25.0-macOS-arm64.zip">↓ Mac용 다운로드</a></strong>
  &nbsp; · &nbsp; <a href="https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Trailer.mp4">▶ 예고편 다운로드 · 1:00</a>
  &nbsp; · &nbsp; <a href="./docs/guide.ko.md">사용 설명서</a>
  &nbsp; · &nbsp; <a href="./CHANGELOG.md">업데이트 내역</a>
  <br><sub><a href="https://github.com/Wiiokk/TokenLens/releases/tag/v0.25.0">v0.25.0 (83)</a> &nbsp; / &nbsp; macOS 26+ &nbsp; / &nbsp; Apple silicon &nbsp; / &nbsp; SwiftUI + AppKit</sub>
</p>

# 이번 달 토큰은 어디에 썼을까요?

Token Lens는 Mac에 저장된 AI 도구의 사용 기록을 읽어 **Codex, Claude, Antigravity, DeepSeek**의 사용량을 한곳에서 보여 줍니다. 사용량이 급증한 날을 고른 뒤 프로젝트와 세션을 따라가며 원인이 된 요청까지 확인하세요.

<p align="center">
  <a href="https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Film.mp4"><img src="./docs/images/0.25/dashboard-operating-en.gif" width="992" alt="할당량 두 종류, 누적 사용량, 캐시 내역이 표시된 Token Lens 대시보드"></a>
  <br><sub>macOS 기본 인터페이스 · 화면과 영상에는 모두 예시 데이터를 사용했습니다</sub>
</p>

<details>
<summary>대시보드 원본 보기</summary>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="./docs/images/0.25/dashboard-ko-dark.png">
    <img src="./docs/images/0.25/dashboard-ko-light.png" width="1080" alt="할당량 두 종류, 누적 사용량, 캐시 내역이 표시된 Token Lens 대시보드">
  </picture>
</p>

</details>

### Mac 실사용 영상 · 영어

[**01:00** · 예고편 다운로드](https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Trailer.mp4) &nbsp; / &nbsp; [**03:12** · 기능 소개](https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Film.mp4) &nbsp; / &nbsp; [**06:19** · 전체 사용법](https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Walkthrough.mp4)

[**챕터 목록**](./docs/watch.en.md) &nbsp; · &nbsp; 4K / 60 fps / HEVC &nbsp; · &nbsp; [1080p / H.264 ↗](https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-1080p.mp4)

## 편집기를 떠나지 않고 한눈에

<table>
<tr>
<td width="43%" valign="middle" align="center">
  <a href="https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Walkthrough.mp4"><img src="./docs/images/0.25/hud-en.gif" width="400" alt="상태 막대를 펼쳐 서비스를 바꾸고 새 답변을 확인하는 모습"></a>
</td>
<td width="57%" valign="middle">
  <p><strong>초기화될 때까지 할당량이 충분할까요?</strong><br>노치나 일반 디스플레이 상단의 캡슐에 포인터를 올리세요. 서비스 아이콘을 클릭하면 남은 할당량과 초기화 시각이 표시됩니다. 기록이 충분히 쌓이면 예상 소진 시각도 볼 수 있습니다.</p>
  <p><strong>이번 작업에 얼마나 썼을까요?</strong><br><strong>Boost</strong>를 켜고 프로젝트를 선택하세요. 새 요청만 따로 집계하고 최근 1분 동안 요청이 몰린 시점을 그래프로 보여 줍니다.</p>
  <p><strong>지금 답해야 하는 요청이 있나요?</strong><br>새 답변, 질문, 승인 요청을 구분해 알려 줍니다. 질문과 승인 요청은 기본적으로 화면에 남습니다. 원하면 데스크탑 친구 링과 함께 작업할 수도 있습니다.</p>
</td>
</tr>
</table>

## 비용이 많이 든 세션 살펴보기

**세션 → 타임라인**에서 막대를 클릭하세요. 새 입력, 추론, 출력, 캐시 읽기를 아래쪽 컨텍스트 그래프와 비교할 수 있습니다. 클라이언트가 턴 ID를 기록하지 않으면 요청별로 표시됩니다. **실행 분석**에서 도구 호출과 모델 응답이 겹치는 구간도 확인하세요.

<details>
<summary><strong>예시 요청으로 세션 타임라인 살펴보기</strong></summary>

![예시 요청으로 세션 타임라인 살펴보기](./docs/images/0.25/sessions-en.png)

세션 분류와 대화 전문 저장은 따로 관리합니다. 로컬 암호화 저장은 직접 켜야 하며 도구의 입력과 출력은 별도로 선택할 수 있습니다.

</details>

## 세 단계로 시작하기

1. 위 ZIP 파일을 받아 압축을 풀고 **Token Lens.app**을 응용 프로그램 폴더로 옮기세요. 앱에는 로컬 서명이 적용되어 있으며 Apple 공증은 받지 않았습니다. 기존 사용자는 앱에서 **업데이트 확인**을 선택하세요.
2. **데이터 소스**에서 클라이언트 폴더에 읽을 수 있는 기록이 있는지 확인하세요. 로컬 집계에는 API 키가 필요 없습니다.
3. 서비스와 기간을 선택하고 **⌘2**로 요청을 확인하세요. 시스템 언어를 따르거나 **설정 → 일반**에서 여덟 가지 언어 중 하나를 선택할 수 있습니다.

[SHA-256](https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-v0.25.0-macOS-arm64.zip.sha256) · [Ed25519](https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-v0.25.0-macOS-arm64.zip.sig) · [사용 설명서](./docs/guide.ko.md)

## 지원 클라이언트

| 지원 클라이언트 | 확인할 수 있는 정보 |
| --- | --- |
| <img src="./Sources/TokenLens/ProviderMarks/chatgpt.png" width="19" height="19" alt=""> **ChatGPT / Codex** | 진행 중이거나 보관된 Codex 세션, 계정별 할당량 기록, 서비스가 제공하는 공유 한도입니다. Codex 로컬 기록만으로 웹 채팅 사용량을 알 수는 없습니다. |
| <img src="./Sources/TokenLens/ProviderMarks/claude.png" width="19" height="19" alt=""> **Claude** | Claude Code와 Cowork 사용량, 제공되는 한도, 선택 사항인 claude.ai 대화 동기화입니다. |
| <img src="./Sources/TokenLens/ProviderMarks/antigravity.png" width="19" height="19" alt=""> **Antigravity** | 데스크탑, IDE, CLI의 사용량 기록이 있는 단계입니다. 로그인된 호환 CLI를 통해 모델별 한도를 확인할 수 있습니다. |
| <img src="./Sources/TokenLens/ProviderMarks/deepseek.png" width="19" height="19" alt=""> **DeepSeek** | Harness 세션과 식별 가능한 DeepSeek 요청입니다. 계정 잔액을 확인하려면 API 키가 필요합니다. |

**≈**는 추정치입니다. API 기준 비용은 알려진 단가로 계산합니다. 단가가 없는 모델의 토큰도 집계되며 실제 요금은 서비스 제공업체의 청구서를 확인하세요.

## Mac에 남는 데이터

사용량 색인은 로컬에 저장됩니다. Codex 할당량 자동 확인과 환율 갱신은 기본으로 켜져 있습니다. 계정과 단가 조회, 선택한 동기화 및 앱 업데이트에는 네트워크를 사용합니다. 내보낸 파일은 공유 전에 내용을 확인하고 프로젝트 이름을 숨기세요. 공개 이슈에는 인증 정보, 원본 로그, 대화를 올리지 마세요.

[Liquid Glass · HUD · 링](./docs/guide.ko.md#desktop)

---

**[Token Lens 후원](./SUPPORT.md)** &nbsp; · &nbsp; [오류 제보 및 기능 제안](https://github.com/Wiiokk/TokenLens/issues/new/choose) &nbsp; · &nbsp; [보안 문제 비공개 신고](./SECURITY.md) &nbsp; · &nbsp; [이용 조건](./LICENSE)

공식 배포본은 개인이 비상업적 목적으로 무료로 사용할 수 있습니다. 소스는 열람용입니다. 수정, 재배포 및 상업적 이용에는 사전 서면 허가가 필요합니다. 서드 파티 코드는 해당 라이선스를 따릅니다. [Agent HUD](./Vendor/SessionCore/ORIGIN.md) · [Apache-2.0](./Vendor/SessionCore/LICENSE)
