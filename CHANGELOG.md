# Token Lens · 0.24.0

[日本語](docs/guide.ja.md) · [Español](docs/guide.es.md) · [Français](docs/guide.fr.md) · [Deutsch](docs/guide.de.md) · [Português (Brasil)](docs/guide.pt-BR.md)

[简体中文](#zh)　·　[English](#en)　·　[한국어](#ko)　·　[GitHub Releases](https://github.com/Wiiokk/TokenLens/releases/latest)

<a id="zh"></a>
## 更新日志

### 构建 66 · 尚未发布

- **多账号**　切换 Codex 登录后自动核对当前账号。点击额度旁的账号名即可查看各账号最近的实测值、重置时间，并设置本机昵称和颜色。
- **共享额度**　若已确认 ChatGPT 与 Codex 共用额度，而客户端只返回 Codex，可在账号编辑页标记共享。无法用本机请求解释的大幅消耗会暂停预估，单独上报的额度仍分开显示。
- **八种界面语言**　新增日语、西班牙语、法语、德语和巴西葡萄牙语。菜单栏和表格为较长的标签留出空间。更改语言后请重新启动。

### 构建 65 · 2026-12-14

- **三语界面与指南**　默认跟随系统语言。可在「设置 → 通用 → 语言 → 界面语言」选择简体中文、英语或韩语，重启后生效。
- **公开下载与应用内更新**　无需登录 GitHub 或安装命令行工具。应用在安装更新前校验 SHA-256 摘要、Ed25519 发行签名和应用代码签名。
- **Claude 对话同步**　默认关闭。登录后可单独查询额度。只有在「设置 → 数据源」开启对话统计才会同步网页和 App 对话。
- **帮助菜单**　可直接查看项目主页、支持方式与使用条款。

[使用指南](docs/guide.zh-CN.md) · [历史标签](https://github.com/Wiiokk/TokenLens/tags)收录 v0.1 至 v0.23.1 共 49 个旧版本，仅提供源码快照。

<a id="en"></a>
## Changelog

### Build 66 · Unreleased

- **Multiple accounts**　Token Lens checks the current account after a Codex sign-in change. Click the account name beside the quota to see each account’s last reading and reset time or to choose a local nickname and color.
- **Shared usage**　If ChatGPT and Codex share a limit but the client reports only Codex, mark the account as shared. A large drop that local requests cannot explain pauses estimates. Separate limits stay separate.
- **Eight languages**　Added Japanese, Spanish, French, German and Brazilian Portuguese. Menu bar and table layouts adapt to longer labels. Relaunch after changing languages.

### Build 65 · 2026-12-14

- **Three interface and guide languages**　Token Lens follows the system language by default. Choose English, Simplified Chinese or Korean under Language in Settings → General, then relaunch.
- **Public downloads and in-app updates**　No GitHub sign-in or command-line tools are required. Before installing an update, Token Lens verifies the SHA-256 digest, Ed25519 release signature and app code signature.
- **Claude chat sync**　Sync is off by default. You can sign in to check quota separately. Web and app chats sync only when you enable chat tracking in Settings → Data Sources.
- **Help menu**　Open the project page, support options and terms of use directly from the app.

[User guide](docs/guide.en.md) · [Tags](https://github.com/Wiiokk/TokenLens/tags) preserve the 49 earlier versions from v0.1 through v0.23.1 as source snapshots only.

<a id="ko"></a>
## 변경 내역

### 빌드 66 · 미출시

- **여러 계정**　Codex에서 계정을 전환하면 현재 계정을 다시 확인합니다. 한도 옆의 계정 이름을 클릭하면 계정별 최근 측정값과 초기화 시각을 보고 이 Mac에서 쓸 별명과 색상을 지정할 수 있습니다.
- **공유 한도**　ChatGPT와 Codex의 한도가 통합되었는데 클라이언트가 Codex 한도만 표시한다면 계정 편집 화면에서 공유로 설정하세요. 로컬 요청으로 설명하기 어려운 큰 감소가 감지되면 추정을 일시 중지합니다. 별도로 보고된 한도는 각각 표시합니다.
- **8개 언어**　일본어, 스페인어, 프랑스어, 독일어, 포르투갈어(브라질)를 추가했습니다. 메뉴 막대와 표에서 긴 문구가 잘리지 않도록 조정했습니다. 언어를 변경한 뒤 앱을 다시 여세요.

### 빌드 65 · 2026-12-14

- **세 가지 언어로 제공되는 인터페이스와 설명서**　기본 언어는 시스템 설정을 따릅니다. 설정 → 일반 → 언어 → 표시 언어에서 한국어, 중국어 간체 또는 영어를 선택한 뒤 앱을 다시 여세요.
- **공개 다운로드 및 앱 내 업데이트**　GitHub 로그인이나 명령줄 도구 설치가 필요 없습니다. 업데이트를 설치하기 전에 SHA-256 해시, Ed25519 배포 서명 및 앱 코드 서명을 확인합니다.
- **Claude 대화 동기화**　기본값은 꺼짐입니다. 로그인한 뒤 한도만 따로 확인할 수 있습니다. 설정 → 데이터 소스에서 채팅 포함 옵션을 켜야 웹 및 앱 대화가 동기화됩니다.
- **도움말 메뉴**　앱에서 프로젝트 홈페이지, 후원 방법 및 이용 약관을 바로 확인할 수 있습니다.

[사용 설명서](docs/guide.ko.md) · [태그](https://github.com/Wiiokk/TokenLens/tags)에는 v0.1부터 v0.23.1까지 이전 49개 버전의 소스 스냅샷만 보관합니다.
