<p align="center">
  <img src="docs/images/banner.png" width="1100" alt="Token Lens">
</p>

<p align="center">
  <a href="./README.md">简体中文</a> · <a href="./README.en.md">English</a> · <a href="./README.ko.md">한국어</a> · <a href="./README.ja.md">日本語</a> · <a href="./README.es.md">Español</a> · <a href="./README.fr.md">Français</a> · <a href="./README.de.md">Deutsch</a> · <strong>Português (Brasil)</strong>
</p>

<p align="center">
  <strong>Acompanhe no Mac o uso de IA, a cota restante e o custo equivalente pelas tarifas da API.</strong><br>
  Codex · Claude · Antigravity · DeepSeek
</p>

<p align="center">
  <a href="https://github.com/Wiiokk/TokenLens/releases/latest"><strong>↓ Baixar para Mac</strong></a> · <a href="./docs/guide.pt-BR.md">Guia de uso</a> · <a href="./CHANGELOG.md">Histórico de alterações</a> · <a href="./SUPPORT.md">Apoiar o projeto</a><br>
  <sub>macOS 26+ · Apple silicon · SwiftUI · Liquid Glass</sub>
</p>

<p align="center">
  <strong>Versão publicada</strong> <a href="https://github.com/Wiiokk/TokenLens/releases/tag/v0.24.0">v0.24.0 (65)</a> 简体中文 · English · 한국어<br>
  <strong>Código em desenvolvimento</strong> <a href="./CHANGELOG.md">main (66)</a> 8 idiomas · Várias contas e cotas compartilhadas
</p>

## Consumo na barra de menus

<table>
<tr>
<td width="40%" align="center" valign="middle">
  <a href="./docs/images/menu-pt-BR-light.png"><picture>
    <source media="(prefers-color-scheme: dark)" srcset="./docs/images/menu-pt-BR-dark.png">
    <img src="./docs/images/menu-pt-BR-light.png" width="320" alt="Token Lens · Barra de menus · Dados de exemplo">
  </picture></a>
  <br><sub>Barra de menus · Dados de exemplo</sub>
</td>
<td width="60%" valign="middle">
  <p><strong>Veja de relance quanto resta da sua cota</strong><br>A barra de menus mostra o uso recente e o ritmo de consumo da cota. Quando há dados suficientes, ela também indica quando a cota deve se esgotar.</p>
  <p><strong>Confira cada solicitação</strong><br>Veja por projeto o modelo usado, as leituras e gravações em cache e os tokens de saída. Simule quanto custaria usar outro modelo.</p>
  <p><strong>Identifique cada conta e sua cota</strong><br>A partir da compilação 66, o Token Lens reconhece as contas do Codex e permite marcar cotas compartilhadas. Os apelidos e as cores ficam salvos apenas no seu Mac.</p>
</td>
</tr>
</table>

[↗ Painel em inglês](./docs/images/overview-en.png)

## Primeiros passos

1. Use um Mac com Apple silicon e macOS 26 ou posterior. Na [página de versões](https://github.com/Wiiokk/TokenLens/releases/latest), baixe o arquivo com a terminação `macOS-arm64.zip`.
2. Confira a origem do arquivo, descompacte-o e mova `Token Lens.app` para Aplicativos. O app é assinado localmente e ainda não passou pela notarização da Apple.

Você pode ler os registros locais sem chave de API. A consulta automática da cota do Codex e a atualização das taxas de câmbio vêm ativadas por padrão. Você pode desativá-las em Ajustes. O símbolo ≈ indica uma estimativa. Consulte a fatura para conferir o valor cobrado.

[**Guia de uso →**](./docs/guide.pt-BR.md)

## Clientes compatíveis

Ative cada cliente em **Ajustes → Fontes de dados**. Abra **Fontes de dados** na barra lateral e confira as pastas, a quantidade de arquivos e a atividade recente. Para ler sessões compactadas, instale o `zstd`.

| Serviço | Dados disponíveis |
| --- | --- |
| <img src="Sources/TokenLens/ProviderMarks/chatgpt.png" width="18" height="18" alt=""> **ChatGPT / Codex** | Sessões do Codex e arquivos de sessões anteriores em `~/.codex` ou `$CODEX_HOME`. |
| <img src="Sources/TokenLens/ProviderMarks/claude.png" width="18" height="18" alt=""> **Claude** | Registros do Claude Code e tarefas do Cowork. A conexão com claude.ai permite consultar a cota. A sincronização das conversas vem desativada. |
| <img src="Sources/TokenLens/ProviderMarks/antigravity.png" width="18" height="18" alt=""> **Antigravity** | Registros de uso em `~/.gemini`. Uma CLI compatível conectada à conta do Google permite consultar a cota por modelo. |
| <img src="Sources/TokenLens/ProviderMarks/deepseek.png" width="18" height="18" alt=""> **DeepSeek** | Registros do Harness. Só é preciso informar uma chave de API para consultar o saldo. A chave fica nas Chaves do macOS. |

---

[Relatar um problema](https://github.com/Wiiokk/TokenLens/issues/new?template=01-bug.yml) · [Sugerir uma funcionalidade](https://github.com/Wiiokk/TokenLens/issues/new?template=02-feature.yml) · [Relatar um problema de segurança em particular](https://github.com/Wiiokk/TokenLens/security/advisories/new) · [Termos de licença](./LICENSE)
