[← Token Lens](../README.pt-BR.md) · [English](guide.en.md) · [简体中文](guide.zh-CN.md) · [한국어](guide.ko.md) · [日本語](guide.ja.md) · [Español](guide.es.md) · [Français](guide.fr.md) · [Deutsch](guide.de.md) · **Português (Brasil)**

# Guia do Token Lens

Acompanhe quanto ainda resta da sua cota e descubra quais projetos e solicitações consumiram mais tokens no Mac.

## Instalação e idioma

1. Use um Mac com Apple silicon e macOS 26 ou posterior. Na [página de versões](https://github.com/Wiiokk/TokenLens/releases/latest), baixe o arquivo com a terminação `macOS-arm64.zip`.
2. Confira a origem do arquivo, descompacte-o e mova `Token Lens.app` para Aplicativos. O app é assinado localmente e ainda não passou pela notarização da Apple.
3. O app oferece oito idiomas. Por padrão, ele segue o idioma do sistema. Para mudar, abra **Ajustes → Geral → Idioma**, escolha **Português (Brasil)** e reinicie o app.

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

**⌘4**, **⌘5** e **⌘6** abrem Modelo, Projeto e Sessão. Use **⌘7** para Horas ativas, **⌘8** para Fontes de dados e **⌘9** para Fluxo de uso. **⌘⇧E** abre Execução e **⌘⇧A** abre Agentes.

Troque de conta no Codex. Com a verificação automática ativada, ao detectar uma troca o Token Lens oculta a leitura anterior até confirmar a conta. Se a verificação falhar, clique em Atualizar. Clique no nome ao lado da cota para ver a última leitura e o horário da próxima redefinição de cada conta. O lápis permite definir um apelido e uma cor só para este Mac.

Se você confirmou que ChatGPT e Codex compartilham uma cota e o cliente só informa o limite do Codex, marque a opção de cota compartilhada ao editar a conta. Limites informados separadamente continuam independentes. **≈** indica uma estimativa. Quando há uma queda significativa que o uso local não explica, o app exibe a medição e exclui esse intervalo da calibração. O custo equivalente da API pode ser diferente do valor cobrado.

## Ritmo de consumo e economia de energia

Tanto no modo normal quanto no Boost, o minigráfico do painel atualiza as barras, a direção e o efeito de luz em conjunto a cada 30 segundos. O efeito só se repete quando há uma nova leitura ou uma mudança de período. No Boost, o valor da cota continua em tempo real. Quando há um único limite e as duas tendências estão disponíveis, o gráfico alterna entre curto e longo prazo a cada 60 segundos.

Quando há dados e espaço suficientes, o gráfico mostra a variação relativa do ritmo de consumo. **+25%** indica que o consumo médio por minuto foi 25% maior na segunda metade do período do que na primeira.

Ao alternar rapidamente entre páginas, o Token Lens reutiliza as tabelas e pausa as animações ocultas. Com a janela principal oculta, o app agrupa as verificações mais pesadas. O HUD e seu brilho ficam em pausa quando a tela é bloqueada ou desligada.
<a id="desktop"></a>
## Barra flutuante, sessões e Ling

Escolha a posição da barra flutuante em Ajustes. Passe o cursor sobre o recorte da câmera ou a cápsula e clique no ícone para trocar de provedor. Ajuste a luz para trabalho e repouso, a duração das notificações e a opção de manter perguntas e aprovações na tela.

A curva mostra o último minuto. O Boost conta o uso desde a ativação. Em Sessão → Linha do tempo, clique em uma barra para ver as chamadas daquele turno. As linhas tracejadas marcam as compactações de contexto registradas.

Nos ajustes de aparência, escolha Liquid Glass e ajuste a transparência e a grade de fundo. Abra a Ling pela barra lateral para oferecer um lanche ou iniciar um temporizador de foco. Os ajustes da Ling incluem lembretes e economia de energia.

Arquivar uma sessão muda sua classificação na lista. Para salvar o texto completo com criptografia local, ative essa opção em Geral. As entradas e saídas das ferramentas têm controle separado. Revise as exportações antes de compartilhá-las.

[▶ 06:19 · English](watch.en.md)

## Privacidade e atualizações

O histórico fica no Mac. As consultas automáticas da cota do Codex e das taxas de câmbio usam a rede e vêm ativadas. Acesse **Ajustes → Geral** para buscar atualizações ou consultar o registro de diagnóstico. Antes de compartilhar uma captura de tela ou um CSV, confira os nomes, horários e valores. Mantenha credenciais e registros completos em sigilo.

[Guia detalhado em inglês](guide.en.md) · [Histórico de alterações](../CHANGELOG.md) · [Apoie o projeto](../SUPPORT.md) · [Licença](../LICENSE)
