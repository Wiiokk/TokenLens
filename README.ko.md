<p align="center">
  <img src="docs/images/banner.png" width="1100" alt="Token Lens">
</p>

<p align="center">
  <a href="./README.md">简体中文</a> · <a href="./README.en.md">English</a> · <strong>한국어</strong> · <a href="./README.ja.md">日本語</a> · <a href="./README.es.md">Español</a> · <a href="./README.fr.md">Français</a> · <a href="./README.de.md">Deutsch</a> · <a href="./README.pt-BR.md">Português (Brasil)</a>
</p>

<p align="center">
  <strong>Mac에서 주간 한도부터 개별 요청까지 AI 사용량을 확인하세요.</strong><br>
  Codex · Claude · Antigravity · DeepSeek
</p>

<p align="center">
  <a href="https://github.com/Wiiokk/TokenLens/releases/latest"><strong>↓ Mac용 다운로드</strong></a> · <a href="./docs/guide.ko.md">사용 설명서</a> · <a href="./CHANGELOG.md">변경 내역</a> · <a href="./SUPPORT.md">후원</a><br>
  <sub>macOS 26+ · Apple silicon · SwiftUI · Liquid Glass</sub>
</p>

<p align="center">
  <img src="docs/images/overview-ko.png" width="1120" alt="예시 데이터로 실시간 사용량, 잔여 한도 및 사용 추세를 보여 주는 Token Lens 대시보드">
  <br><sub>대시보드 · 예시 데이터</sub>
</p>

<p align="center">
  <strong>배포판</strong> <a href="https://github.com/Wiiokk/TokenLens/releases/tag/v0.24.0">v0.24.0 (65)</a> 简体中文 · English · 한국어<br>
  <strong>소스 미리보기</strong> <a href="./CHANGELOG.md">main (66)</a> 8개 언어 · 여러 계정 및 공유 한도
</p>

## 메뉴 막대에서 한눈에 보는 사용량

<table>
<tr>
<td width="40%" align="center" valign="middle">
  <a href="./docs/images/menu-ko-light.png"><picture>
    <source media="(prefers-color-scheme: dark)" srcset="./docs/images/menu-ko-dark.png">
    <img src="./docs/images/menu-ko-light.png" width="320" alt="Token Lens · 메뉴 막대 · 예시 데이터">
  </picture></a>
  <br><sub>메뉴 막대 · 예시 데이터</sub>
</td>
<td width="60%" valign="middle">
  <p><strong>초기화 전까지 한도가 충분할까요?</strong><br>메뉴 막대에서 최근 소모 속도를 확인하세요. 기록이 충분히 쌓이면 예상 소진 시간과 서비스에서 제공한 최신 잔여량을 함께 볼 수 있습니다.</p>
  <p><strong>어떤 프로젝트가 가장 많이 썼을까요?</strong><br>대시보드에서 요청 내역을 열어 모델, 캐시 읽기와 쓰기, 출력량을 확인하세요. 같은 요청을 다른 모델로 처리할 때의 비용도 비교할 수 있습니다.</p>
  <p><strong>계정을 바꿔 가며 사용하시나요?</strong><br>빌드 66부터 현재 사용 중인 Codex 계정을 감지합니다. 이 Mac에서만 사용할 별명과 색상을 지정하고, ChatGPT와 한도를 공유하는 계정을 표시할 수 있습니다.</p>
</td>
</tr>
</table>

<details>
<summary>다른 활용 방법</summary>

| 궁금한 점 | 확인 방법 |
| --- | --- |
| 지금 하는 작업에 토큰을 얼마나 썼나요? | **Boost**를 켜고 프로젝트를 선택하세요. 클라이언트가 기록을 저장할 때마다 새 토큰과 요청을 확인할 수 있습니다. |
| 작업이 왜 오래 걸렸을까요? | **실행 분석**에서 모델 응답, 도구 호출 및 승인 대기 시간을 나란히 놓고 동시에 진행된 작업을 확인하세요. |
| 이번 주에는 무엇이 달라졌나요? | 길이가 같은 두 기간을 비교하고 **주간 보고서를 PNG로 저장**하세요. 프로젝트 이름, 세션 제목과 금액은 각각 숨길 수 있습니다. |

</details>

## 처음 사용하기

1. [GitHub Releases](https://github.com/Wiiokk/TokenLens/releases/latest)에서 이름이 `macOS-arm64.zip`으로 끝나는 파일을 받으세요. 압축을 풀고 `Token Lens.app`을 응용 프로그램 폴더로 옮기세요. 앱은 로컬에서 서명했으며 Apple 공증을 받지 않았습니다.
2. 데이터 소스에서 사용 중인 클라이언트의 기록을 읽을 수 있는지 확인하세요. 로컬 사용량 확인에는 API 키가 필요하지 않습니다.
3. 대시보드에서 서비스와 기간을 선택하세요. Token Lens가 활성화된 상태에서 **⌘⇧M**을 누르면 메뉴 막대 패널이, **⌘2**를 누르면 요청 내역이 열립니다.

기본 언어는 시스템 설정을 따릅니다. 설정 → 일반 → 언어 → 표시 언어에서 한국어, 중국어 간체, 영어, 일본어, 스페인어, 프랑스어, 독일어 또는 포르투갈어(브라질) 중 하나를 선택하고 앱을 다시 여세요. 다운로드와 앱 내 업데이트에는 GitHub 계정이 필요하지 않습니다.

[클라이언트 연결](./docs/guide.ko.md#sources) · [누락된 기록 확인](./docs/guide.ko.md#troubleshooting) · [업데이트 검증](./docs/guide.ko.md#updates)

## 어떤 클라이언트를 지원하나요?

| 서비스 | 로컬 기록 | 계정 정보 |
| --- | --- | --- |
| <img src="Sources/TokenLens/ProviderMarks/chatgpt.png" width="18" height="18" alt=""> **ChatGPT / Codex** | Codex 세션 및 보관 기록 | 계정이 제공하는 기간별 한도, 초기화 기록과 주간 잔여량 추정 |
| <img src="Sources/TokenLens/ProviderMarks/claude.png" width="18" height="18" alt=""> **Claude** | Claude Code, Cowork, claude.ai 대화 동기화(기본 꺼짐) | 클라이언트 또는 계정이 제공하는 한도 및 수동 보정 |
| <img src="Sources/TokenLens/ProviderMarks/antigravity.png" width="18" height="18" alt=""> **Google Antigravity** | 토큰 수가 기록된 데스크톱, IDE, CLI 단계 | Google 계정으로 로그인한 호환 CLI를 통해 모델 한도 조회 |
| <img src="Sources/TokenLens/ProviderMarks/deepseek.png" width="18" height="18" alt=""> **DeepSeek** | DeepSeek Harness 및 다른 클라이언트에서 식별된 DeepSeek 요청 | API 키를 사용한 잔액 조회(선택) |

확인할 수 있는 항목은 클라이언트가 제공하는 데이터에 따라 달라집니다. Codex 기록만으로는 ChatGPT 웹 채팅의 잔여 한도를 알 수 없습니다. **≈** 표시는 추정값입니다. API 환산액은 관측한 사용량에 단가를 적용한 값입니다. 실제 청구액은 제공업체의 청구서에서 확인하세요.

## 데이터와 개인 정보

Token Lens는 Mac에서 로그를 분석하고 사용 기록을 저장합니다. Codex 한도 자동 확인과 환율 자동 업데이트는 기본으로 켜져 있습니다. 설정에 따라 계정 조회, 대화 동기화, 가격 확인 및 소프트웨어 업데이트에 네트워크를 사용합니다. [데이터와 네트워크 사용 안내](./docs/guide.ko.md#privacy)에서 세부 내용을 확인하세요.

문제를 제보할 때는 앱 버전, 재현 단계, 민감한 정보를 가린 스크린샷을 공유해 주세요. CSV는 기본적으로 별칭을 쓰지만 시간, 모델, 비용과 사용량이 남을 수 있습니다. 실제 이름을 허용하면 프로젝트 이름, 세션 제목이나 첫 프롬프트가 포함될 수 있습니다. 원본 로그, 인증 정보와 검토하지 않은 내보내기 파일은 공개 게시판에 올리지 마세요.

## 후원 및 이용 조건

Token Lens 덕분에 사용량이 급증한 이유를 찾았다면 [알리페이 또는 위챗페이로 후원](./SUPPORT.md)하실 수 있습니다. 앱의 도움말 → Token Lens 후원에서도 같은 페이지를 열 수 있습니다.

모든 권리는 저작권자에게 있습니다. 소스 코드는 열람용으로 공개합니다. 수정하지 않은 공식 배포판은 개인의 비상업적 용도로만 사용할 수 있습니다. 개작, 재배포 또는 상업적 이용에는 사전 서면 허가가 필요합니다. 자세한 내용은 [라이선스](./LICENSE)를 확인하세요.

---

[문제 제보](https://github.com/Wiiokk/TokenLens/issues/new?template=01-bug.yml) · [기능 제안](https://github.com/Wiiokk/TokenLens/issues/new?template=02-feature.yml) · [보안 문제 비공개 제보](https://github.com/Wiiokk/TokenLens/security/advisories/new) · [라이선스](./LICENSE)
