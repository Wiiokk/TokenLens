[← Token Lens](../README.pt-BR.md) · [简体中文](guide.zh-CN.md) · [English](guide.en.md) · [한국어](guide.ko.md) · [日本語](guide.ja.md) · [Español](guide.es.md) · [Français](guide.fr.md) · [Deutsch](guide.de.md) · **Português (Brasil)**

# Guia do Token Lens

Acompanhe quanto ainda resta da sua cota e descubra quais projetos e solicitações consumiram mais tokens no Mac.

## Instalação e idioma

1. Use um Mac com Apple silicon e macOS 26 ou posterior. Na [página de versões](https://github.com/Wiiokk/TokenLens/releases/latest), baixe o arquivo com a terminação `macOS-arm64.zip`.
2. Confira a origem do arquivo, descompacte-o e mova `Token Lens.app` para Aplicativos. O app é assinado localmente e ainda não passou pela notarização da Apple.
3. A partir da compilação 66, o app oferece oito idiomas. Por padrão, ele segue o idioma do sistema. Para mudar, abra **Ajustes → Geral → Idioma**, escolha **Português (Brasil)** e reinicie o app.

## Conectar as fontes de dados

Ative cada cliente em **Ajustes → Fontes de dados**. Abra **Fontes de dados** na barra lateral e confira as pastas, a quantidade de arquivos e a atividade recente. Para ler sessões compactadas, instale o `zstd`.

| Serviço | Dados disponíveis |
| --- | --- |
| ChatGPT / Codex | Sessões do Codex e arquivos de sessões anteriores em `~/.codex` ou `$CODEX_HOME`. |
| Claude | Registros do Claude Code e tarefas do Cowork. A conexão com claude.ai permite consultar a cota. A sincronização das conversas vem desativada. |
| Antigravity | Registros de uso em `~/.gemini`. Uma CLI compatível conectada à conta do Google permite consultar a cota por modelo. |
| DeepSeek | Registros do Harness. Só é preciso informar uma chave de API para consultar o saldo. A chave fica nas Chaves do macOS. |

## Entender o consumo

Pressione **⌘1** e selecione o serviço e o período no painel. Use **⌘2** para examinar as solicitações e **⌘3** para ver as tendências. Com o app ativo, **⌘⇧M** abre ou fecha o painel da barra de menus e **⌘R** atualiza os dados.

Troque de conta no Codex. Com a verificação automática ativada, ao detectar uma troca o Token Lens oculta a leitura anterior até confirmar a conta. Se a verificação falhar, clique em Atualizar. Clique no nome ao lado da cota para ver a última leitura e o horário da próxima redefinição de cada conta. O lápis permite definir um apelido e uma cor só para este Mac.

Se você confirmou que ChatGPT e Codex compartilham uma cota e o cliente só informa o limite do Codex, marque a opção de cota compartilhada ao editar a conta. Limites informados separadamente continuam independentes. **≈** indica uma estimativa. Quando há uma queda significativa que o uso local não explica, o app exibe a medição e exclui esse intervalo da calibração. O custo equivalente da API pode ser diferente do valor cobrado.

## Privacidade e atualizações

O histórico fica no Mac. As consultas automáticas da cota do Codex e das taxas de câmbio usam a rede e vêm ativadas. Acesse **Ajustes → Geral** para buscar atualizações ou consultar o registro de diagnóstico. Antes de compartilhar uma captura de tela ou um CSV, confira os nomes, horários e valores. Mantenha credenciais e registros completos em sigilo.

[Guia detalhado em inglês](guide.en.md) · [Histórico de alterações](../CHANGELOG.md) · [Apoie o projeto](../SUPPORT.md) · [Licença](../LICENSE)
