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
  <a href="#start">설치</a> &nbsp; · &nbsp; <a href="#flow">사용량과 비용</a> &nbsp; · &nbsp; <a href="#live">실시간 한도</a> &nbsp; · &nbsp; <a href="#turns">세션</a> &nbsp; · &nbsp; <a href="#work">에이전트</a> &nbsp; · &nbsp; <a href="#projects">프로젝트</a> &nbsp; · &nbsp; <a href="#mac">Liquid Glass</a> &nbsp; · &nbsp; <a href="#clients">지원 앱</a> &nbsp; · &nbsp; <a href="#help">자주 묻는 질문</a>
</p>

<p align="center">
  <a href="https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Film.mp4"><picture><source media="(prefers-reduced-motion: reduce) and (prefers-color-scheme: dark)" srcset="./docs/images/0.25/dashboard-ko-dark.png"><source media="(prefers-reduced-motion: reduce)" srcset="./docs/images/0.25/dashboard-ko-light.png"><img src="./docs/images/0.25/dashboard-operating-en.gif" alt="할당량 두 종류, 누적 사용량, 캐시 내역이 표시된 Token Lens 대시보드" width="992"></picture></a>
  <br><sub>macOS 기본 인터페이스 · 화면과 영상에는 모두 예시 데이터를 사용했습니다 · 추가 데모는 영어 화면으로 녹화했습니다</sub>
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

<a id="flow"></a>

## 토큰의 61.3%를 썼는데 비용은 왜 6.4%일까요?

한 달치 예시 기록에서 전체 **5,930만 토큰** 중 **3,640만 토큰**은 캐시에서 읽었습니다. 모델별 API 단가를 적용하면 총 **105.11달러** 가운데 캐시 읽기 비용은 **6.77달러**입니다. 이 모델들은 새 입력보다 캐시 읽기 단가가 낮습니다.

<p align="center">
  <a href="./docs/images/0.25/tour/flow-tokens-en.png"><picture><source media="(prefers-reduced-motion: reduce)" srcset="./docs/images/0.25/tour/flow-tokens-en.png"><img src="./docs/images/0.25/tour/flow-en.gif" alt="프로젝트 8개의 캐시 읽기를 선택하고 같은 기록 560건을 토큰 수와 API 환산 금액으로 비교하는 화면" width="992"></picture></a>
  <br><sub><a href="./docs/images/0.25/tour/flow-tokens-en.png">토큰 비중 · 61.3%</a> &nbsp; · &nbsp; <a href="./docs/images/0.25/tour/flow-cost-en.png">비용 비중 · 6.4%</a></sub>
</p>

**사용량 흐름**(⌘9)에서 프로젝트부터 모델까지 띠를 따라가 보세요. 오른쪽에서 캐시 읽기를 선택한 채 **API 환산 금액**으로 바꿉니다. 맨 아래에는 선택한 항목이 전체에서 차지하는 비율이, 그래프 안에는 선택 범위의 구성이 표시됩니다.

**요청 내역**(⌘2)에서 프로젝트나 모델을 검색하세요. 한 행을 펼치면 새 입력, 캐시 읽기, 출력을 비교할 수 있습니다. 검색 결과만 CSV로 내보낼 수도 있습니다.

<details>
<summary>같은 사용량에 다른 모델의 단가를 적용하면 얼마일까요?</summary>

**세션**에서 행을 선택하고 **모델 변경 시 비용 비교**를 엽니다. 아래 예시에서 같은 요청 160건에 두 모델의 단가를 적용한 결과는 각각 **41.89달러**와 **4.61달러**입니다. 프롬프트를 다시 보내지 않으며 응답 품질은 비교 대상에서 제외됩니다.

<p align="center">
  <a href="./docs/images/0.25/tour/reprice-en.png"><img src="./docs/images/0.25/tour/reprice-en.png" width="600" alt="같은 사용량에 다른 모델의 단가를 적용하면 얼마일까요?"></a>
</p>

</details>

<a id="live"></a>

## 편집기를 떠나지 않고 한눈에

<p align="center">
  <a href="https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Walkthrough.mp4"><picture><source media="(prefers-reduced-motion: reduce)" srcset="./docs/images/0.25/tour/minutes-en.png"><img src="./docs/images/0.25/tour/capsule-en.webp" alt="노치가 없는 화면의 캡슐을 펼쳐 ChatGPT에서 Antigravity로 전환한 후 닫는 모습" width="307"></picture></a> &nbsp; <a href="./docs/images/0.25/tour/history-en.png"><img src="./docs/images/0.25/tour/history-en.png" width="467" alt="한도 실측값과 초기화 시점 아래에 같은 시간대의 로컬 프로젝트 활동이 표시된 화면"></a>
</p>

<p><strong>초기화될 때까지 할당량이 충분할까요?</strong><br>노치나 일반 디스플레이 상단의 캡슐에 포인터를 올리세요. 서비스 아이콘을 클릭하면 남은 할당량과 초기화 시각이 표시됩니다. 기록이 충분히 쌓이면 예상 소진 시각도 볼 수 있습니다.</p>

<p><strong>지금 답해야 하는 요청이 있나요?</strong><br>새 답변, 질문, 승인 요청을 구분해 알려 줍니다. 기본 설정에서는 질문과 승인 요청이 화면에 남습니다.</p>

<p align="center">
  <a href="https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Walkthrough.mp4"><picture><source media="(prefers-reduced-motion: reduce)" srcset="./docs/images/0.25/tour/reply-en.png"><img src="./docs/images/0.25/tour/reply-en.webp" alt="노치 아래에 새 답변이 나타났다가 닫으면 다시 들어가는 모습" width="520"></picture></a><br><sub>× 주위에 남은 시간이 표시됩니다. 알림을 닫아도 승인 요청은 대기 상태로 남습니다.</sub>
</p>

### 이번 작업만 따로 집계하기

리팩터링 전에 **Boost**를 켜고 프로젝트를 고르세요. 다른 세션이 실행 중이어도 선택한 작업의 카운터는 0에서 시작합니다. 지난 1분의 변화는 꺾은선으로, 오늘의 합계는 대시보드에서 확인하세요. Boost를 꺼도 기록은 남습니다.

<p align="center">
  <a href="./docs/images/0.25/tour/live-en.png"><img src="./docs/images/0.25/tour/live-en.png" width="992" alt="5시간 한도와 주간 한도 위에 표시된 Boost의 새 사용량과 최근 요청"></a>
</p>

<details>
<summary>단기 추세와 장기 추세를 한도 초기화 시점과 비교하기</summary>

요청이 한꺼번에 들어오면 단기 그래프가 치솟아도 장기 추세는 안정적일 수 있습니다. 작은 막대그래프를 누르면 두 기간이 함께 열립니다. 최근 사용 패턴에 따라 기간이 달라집니다.

<p align="center">
  <a href="./docs/images/0.25/tour/pace-en.png"><img src="./docs/images/0.25/tour/pace-en.png" width="404" alt="단기 표본을 모으는 동안 장기 그래프에는 이미 추세가 표시된 모습"></a>
</p>

막대는 이 Mac에서 확인한 토큰 수입니다. 한도 예측은 계정의 실측값이 들어올 때마다 보정됩니다. Codex 계정을 바꾸더라도 각 계정의 한도 기록은 따로 유지됩니다. 기록을 열어 초기화 전후에 어떤 프로젝트가 실행됐는지 확인하세요.

</details>

<a id="turns"></a>

## 47번째 턴에서는 얼마나 늘었을까요?

**T47**에서는 **12.7k 토큰**이 새로 발생했고 캐시에서 **7.82k**를 읽었습니다. 위쪽 그래프는 턴별 증가량을, 아래쪽 곡선은 컨텍스트 사용량을 보여 줍니다. 클라이언트가 압축을 기록한 지점에는 점선이 표시됩니다.

<p align="center">
  <a href="./docs/images/0.25/tour/timeline-en.png"><img src="./docs/images/0.25/tour/timeline-en.png" width="760" alt="47번째 턴의 상세 정보와 한도 272k인 컨텍스트 곡선에 표시된 압축 지점"></a>
</p>

**세션 → 타임라인**에서 막대를 클릭하세요. 새 입력, 추론, 출력, 캐시 읽기를 아래쪽 컨텍스트 그래프와 비교할 수 있습니다. 클라이언트가 턴 ID를 기록하지 않으면 요청별로 표시됩니다. **실행 분석**에서 도구 호출과 모델 응답이 겹치는 구간도 확인하세요.

<details>
<summary><strong>예시 요청으로 세션 타임라인 살펴보기</strong></summary>

![예시 요청으로 세션 타임라인 살펴보기](./docs/images/0.25/sessions-en.png)

세션 분류와 대화 전문 저장은 따로 관리합니다. 로컬 암호화 저장은 직접 켜야 하며 도구의 입력과 출력은 별도로 선택할 수 있습니다.

</details>

<a id="work"></a>

## 어떤 에이전트가 답을 기다리고 있을까요?

**에이전트**(⇧⌘A)를 열어 보세요. 여기서는 세 세션 중 두 곳이 입력을 기다립니다. 세션을 선택해 작업 내역을 확인하고 원래 앱으로 돌아가거나, 지원되는 로컬 CLI에 보낼 메시지의 초안을 작성할 수 있습니다.

<p align="center">
  <a href="./docs/images/0.25/tour/task-en.png"><img src="./docs/images/0.25/tour/task-en.png" width="860" alt="Atlas Studio와 Orbit Notes가 입력을 기다리고 Gallery는 작업 중인 모습"></a>
</p>

### 2분 30초는 어디에 쓰였을까요?

**실행 분석**(⇧⌘E)에서 첫 토큰까지 **4.6초**, 전체 **2분 30초** 중 도구가 동작한 시간은 **2분 2초**입니다. 여러 막대가 겹쳐 있어 길이를 그대로 더하면 같은 시간이 두 번 집계됩니다. 남은 **28초**는 이 기록만으로 원인을 알 수 없습니다.

<p align="center">
  <a href="./docs/images/0.25/tour/execution-en.png"><img src="./docs/images/0.25/tour/execution-en.png" width="992" alt="명령, 커넥터, 검색, 하위 에이전트가 동시에 실행된 구간을 보여 주는 타임라인"></a>
</p>

<a id="projects"></a>

## 가장 바빴던 하루에서 한 달치 프로젝트까지

**추세**(⌘3)에서 날짜를 고정하고 두 기간을 비교한 뒤 비용 변화를 프로젝트나 모델별로 나눠 보세요. 폭포형 차트에서 증감이 서로 상쇄된 부분을 찾을 수 있습니다. **모델**(⌘4)에서는 클라이언트가 기록한 속도와 지연 시간, 추론 강도를 비교할 수 있습니다.

이 **월간 프로젝트 지도**에는 프로젝트 8개가 있습니다. 원의 크기는 토큰 수, 색상은 주로 사용한 모델을 뜻합니다. 같은 날 활동한 프로젝트는 선으로 이어집니다. **프로젝트**(⌘5)에서 세션과 주요 작업을 시간순으로 살펴보세요.

<p align="center">
  <a href="./docs/images/0.25/tour/atlas-en.png"><img src="./docs/images/0.25/tour/atlas-en.png" width="444" alt="같은 날 활동한 프로젝트를 선으로 연결한 월간 지도"></a> &nbsp; <a href="./docs/images/0.25/tour/report-en.png"><img src="./docs/images/0.25/tour/report-en.png" width="335" alt="프로젝트 이름과 세션 제목, 금액을 숨긴 요청 204건의 주간 보고서"></a>
</p>

**주간 보고서**를 공유할 때 프로젝트 이름, 세션 제목, 금액을 각각 숨길 수 있습니다. 미리 보기를 확인하고 PNG로 저장하세요. CSV는 별칭을 써도 시각, 모델 이름, 비용이 남을 수 있습니다.

<details>
<summary>프로젝트별로 하루를 다시 보기</summary>

**활동 시간**(⌘7)에서 히트맵의 기준을 토큰, 요청, 비용으로 전환하세요. 날짜를 골라 재생하면 프로젝트가 한 줄씩 나타나고 활동이 없던 구간은 건너뜁니다.

<p align="center">
  <a href="./docs/images/0.25/tour/heat-en.png"><img src="./docs/images/0.25/tour/heat-en.png" width="928" alt="프로젝트별로 하루를 다시 보기"></a>
</p>

</details>

<a id="mac"></a>

## Liquid Glass와 데스크톱 HUD, 그리고 링

창을 움직일 때 사이드바 너머로 바탕 화면 색이 바뀌는 모습을 보세요. **설정 → 모양**에서 투명도와 배경 격자를 조절할 수 있습니다. HUD의 소재를 고르고 작업 중일 때와 대기할 때의 조명, 알림 유지 시간을 따로 정할 수도 있습니다.

<p align="center">
  <a href="https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Film.mp4"><picture><source media="(prefers-reduced-motion: reduce)" srcset="./docs/images/0.25/tour/glass-en.png"><img src="./docs/images/0.25/tour/glass-en.webp" alt="Mac 바탕 화면 위로 이동하는 기본 Liquid Glass 창" width="351"></picture></a> &nbsp; <a href="https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Trailer.mp4"><picture><source media="(prefers-reduced-motion: reduce)" srcset="./docs/images/0.25/tour/ling-en.png"><img src="./docs/images/0.25/tour/ling-en.webp" alt="예고편 마지막에 링이 신호 막대가 있는 원 안으로 뛰어드는 장면" width="411"></picture></a><br><sub>예고편 00:15에 Mac에서 녹화한 Liquid Glass가, 00:55에 링의 마지막 장면이 나옵니다</sub>
</p>

사이드바에 있는 **링**을 데스크톱으로 불러 보세요. 집중 타이머를 시작하거나 오늘의 사용량을 확인하고 간식을 건넬 수도 있습니다. 좋아하는 간식에는 하트가 붙습니다.

<details>
<summary>링의 25분 집중 타이머와 오늘의 모델별 사용량 보기</summary>

<p align="center">
  <a href="./docs/images/0.25/tour/companion-en.png"><img src="./docs/images/0.25/tour/companion-en.png" width="800" alt="링의 25분 집중 타이머와 오늘의 모델별 사용량 보기"></a>
</p>

</details>

<a id="start"></a>

## 세 단계로 시작하기

1. 위 ZIP 파일을 받아 압축을 풀고 **Token Lens.app**을 응용 프로그램 폴더로 옮기세요. 앱에는 로컬 서명이 적용되어 있으며 Apple 공증은 받지 않았습니다. 기존 사용자는 앱에서 **업데이트 확인**을 선택하세요.
2. **데이터 소스**에서 클라이언트 폴더에 읽을 수 있는 기록이 있는지 확인하세요. 로컬 집계에는 API 키가 필요 없습니다.
3. 서비스와 기간을 선택하고 **⌘2**로 요청을 확인하세요. 시스템 언어를 따르거나 **설정 → 일반**에서 여덟 가지 언어 중 하나를 선택할 수 있습니다.

[SHA-256](https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-v0.25.0-macOS-arm64.zip.sha256) · [Ed25519](https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-v0.25.0-macOS-arm64.zip.sig) · [사용 설명서](./docs/guide.ko.md)

<a id="clients"></a>

## 지원 클라이언트

| 지원 클라이언트 | 확인할 수 있는 정보 |
| --- | --- |
| <img src="./Sources/TokenLens/ProviderMarks/chatgpt.png" width="19" height="19" alt=""> **ChatGPT / Codex** | 진행 중이거나 보관된 Codex 세션, 계정별 할당량 기록, 서비스가 제공하는 공유 한도입니다. Codex 로컬 기록만으로 웹 채팅 사용량을 알 수는 없습니다. |
| <img src="./Sources/TokenLens/ProviderMarks/claude.png" width="19" height="19" alt=""> **Claude** | Claude Code와 Cowork 사용량, 제공되는 한도, 선택 사항인 claude.ai 대화 동기화입니다. |
| <img src="./Sources/TokenLens/ProviderMarks/antigravity.png" width="19" height="19" alt=""> **Antigravity** | 데스크탑, IDE, CLI의 사용량 기록이 있는 단계입니다. 로그인된 호환 CLI를 통해 모델별 한도를 확인할 수 있습니다. |
| <img src="./Sources/TokenLens/ProviderMarks/deepseek.png" width="19" height="19" alt=""> **DeepSeek** | Harness 세션과 식별 가능한 DeepSeek 요청입니다. 계정 잔액을 확인하려면 API 키가 필요합니다. |

<strong>≈</strong>는 추정치입니다. API 기준 비용은 알려진 단가로 계산합니다. 단가가 없는 모델의 토큰도 집계되며 실제 요금은 서비스 제공업체의 청구서를 확인하세요.

Antigravity는 클라이언트 단위로 집계하므로 여러 제공업체의 모델이 섞일 수 있습니다. 다른 화면과 겹치는 요청이 있어 네 수치를 단순히 더하면 중복 집계될 수 있습니다.

<a id="help"></a>

## 자주 묻는 질문

<details>
<summary>파일을 찾았는데 대시보드가 비어 있어요.</summary>

선택한 서비스와 날짜를 확인한 다음 **데이터 소스**(⌘8)에서 사용량이 포함된 최근 기록을 찾아보세요. 압축된 Codex 로그에는 **zstd**가 필요합니다. 클라이언트가 기록을 마치면 **⌘R**로 새로 고칩니다.

</details>

<details>
<summary>토큰 수는 보이는데 한도에 왜 줄표가 나오나요?</summary>

로컬 로그에 사용량이 있어도 서비스에서 아직 한도를 보내지 않았을 수 있습니다. 로그인한 계정과 마지막 확인 시각을 살펴보세요. 줄표는 값을 가져오지 못했다는 뜻이며 한도가 남아 있을 수도 있습니다.

</details>

<details>
<summary>새 모델의 단가는 어디서 확인하나요?</summary>

**설정 → 요금**에서 정확한 모델 ID를 검색해 단가와 로컬 규칙을 확인하세요. 가격이 없는 사용량도 토큰 수에 포함됩니다. 비용은 단가를 확인한 항목만 합산합니다.

</details>

## Mac에 남는 데이터

사용량 색인은 로컬에 저장됩니다. Codex 할당량 자동 확인과 환율 갱신은 기본으로 켜져 있습니다. 계정과 단가 조회, 선택한 동기화 및 앱 업데이트에는 네트워크를 사용합니다. 내보낸 파일은 공유 전에 내용을 확인하고 프로젝트 이름을 숨기세요. 공개 이슈에는 인증 정보, 원본 로그, 대화를 올리지 마세요.

[Liquid Glass · HUD · 링](./docs/guide.ko.md#desktop)

---

**[Token Lens 후원](./SUPPORT.md)** &nbsp; · &nbsp; [오류 제보 및 기능 제안](https://github.com/Wiiokk/TokenLens/issues/new/choose) &nbsp; · &nbsp; [보안 문제 비공개 신고](./SECURITY.md) &nbsp; · &nbsp; [이용 조건](./LICENSE)

공식 배포본은 개인이 비상업적 목적으로 무료로 사용할 수 있습니다. 소스는 열람용입니다. 수정, 재배포 및 상업적 이용에는 사전 서면 허가가 필요합니다. 서드 파티 코드는 해당 라이선스를 따릅니다. [Agent HUD](./Vendor/SessionCore/ORIGIN.md) · [Apache-2.0](./Vendor/SessionCore/LICENSE)
