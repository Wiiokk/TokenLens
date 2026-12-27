<p align="center">
  <a href="./README.md">English</a> &nbsp;·&nbsp; <a href="./README.zh-CN.md">简体中文</a> &nbsp;·&nbsp; <a href="./README.ko.md">한국어</a> &nbsp;·&nbsp; <a href="./README.ja.md">日本語</a> &nbsp;·&nbsp; <a href="./README.es.md">Español</a> &nbsp;·&nbsp; <a href="./README.fr.md">Français</a> &nbsp;·&nbsp; <a href="./README.de.md">Deutsch</a> &nbsp;·&nbsp; <strong>Português (Brasil)</strong>
</p>

<p align="center">
  <a href="https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Trailer.mp4"><img src="./docs/images/0.25/cover-pt-BR.jpg" width="1080" alt="Token Lens · Para onde foram os seus tokens este mês?"></a>
</p>

<p align="center">
  <strong><a href="https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-v0.25.0-macOS-arm64.zip">↓ Baixar para Mac</a></strong>
  &nbsp; · &nbsp; <a href="https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Trailer.mp4">▶ Baixar o trailer · 1:00</a>
  &nbsp; · &nbsp; <a href="./docs/guide.pt-BR.md">Guia do usuário</a>
  &nbsp; · &nbsp; <a href="./CHANGELOG.md">Novidades</a>
  <br><sub><a href="https://github.com/Wiiokk/TokenLens/releases/tag/v0.25.0">v0.25.0 (83)</a> &nbsp; / &nbsp; macOS 26+ &nbsp; / &nbsp; Apple silicon &nbsp; / &nbsp; SwiftUI + AppKit</sub>
</p>

# Para onde foram os seus tokens este mês?

O Token Lens lê os registros de uso que as ferramentas de IA salvam no Mac. Compare **Codex, Claude, Antigravity e DeepSeek**. Escolha um dia de consumo alto e siga o caminho pelo projeto e pela sessão até a requisição que gerou o pico.

<p align="center">
  <a href="#start">Instalação</a> &nbsp; · &nbsp; <a href="#flow">Uso e custo</a> &nbsp; · &nbsp; <a href="#live">Cota</a> &nbsp; · &nbsp; <a href="#turns">Sessões</a> &nbsp; · &nbsp; <a href="#work">Agentes</a> &nbsp; · &nbsp; <a href="#projects">Projetos</a> &nbsp; · &nbsp; <a href="#mac">Liquid Glass</a> &nbsp; · &nbsp; <a href="#clients">Compatibilidade</a> &nbsp; · &nbsp; <a href="#help">Dúvidas</a>
</p>

<p align="center">
  <a href="https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Film.mp4"><picture><source media="(prefers-reduced-motion: reduce) and (prefers-color-scheme: dark)" srcset="./docs/images/0.25/dashboard-pt-BR-dark.png"><source media="(prefers-reduced-motion: reduce)" srcset="./docs/images/0.25/dashboard-pt-BR-light.png"><img src="./docs/images/0.25/dashboard-operating-en.gif" alt="Painel do Token Lens com duas janelas de cota, uso acumulado e detalhes do cache" width="992"></picture></a>
  <br><sub>Interface nativa do macOS · As capturas e os vídeos usam dados de exemplo · As demonstrações adicionais usam a interface em inglês</sub>
</p>

<details>
<summary>Ampliar o painel</summary>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="./docs/images/0.25/dashboard-pt-BR-dark.png">
    <img src="./docs/images/0.25/dashboard-pt-BR-light.png" width="1080" alt="Painel do Token Lens com duas janelas de cota, uso acumulado e detalhes do cache">
  </picture>
</p>

</details>

### Em ação no Mac · inglês

[**01:00** · Baixar o trailer](https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Trailer.mp4) &nbsp; / &nbsp; [**03:12** · Conheça os recursos](https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Film.mp4) &nbsp; / &nbsp; [**06:19** · Demonstração completa](https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Walkthrough.mp4)

[**Capítulos**](./docs/watch.en.md) &nbsp; · &nbsp; 4K / 60 fps / HEVC &nbsp; · &nbsp; [1080p / H.264 ↗](https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-1080p.mp4)

<a id="flow"></a>

## Como 61,3% dos tokens representam só 6,4% do custo?

No mês de exemplo, **36,4 milhões dos 59,3 milhões de tokens** vieram de leituras de cache. Pelas tarifas das APIs, essas leituras custam **US$ 6,77** de um total estimado em **US$ 105,11**. Os modelos deste exemplo cobram menos pela leitura de cache do que por novas entradas.

<p align="center">
  <a href="./docs/images/0.25/tour/flow-tokens-en.png"><picture><source media="(prefers-reduced-motion: reduce)" srcset="./docs/images/0.25/tour/flow-tokens-en.png"><img src="./docs/images/0.25/tour/flow-en.gif" alt="Leituras de cache em oito projetos nos mesmos 560 registros, primeiro em tokens e depois em custo estimado" width="992"></picture></a>
  <br><sub><a href="./docs/images/0.25/tour/flow-tokens-en.png">Em tokens · 61,3%</a> &nbsp; · &nbsp; <a href="./docs/images/0.25/tour/flow-cost-en.png">Em custo · 6,4%</a></sub>
</p>

Abra **Fluxo de uso** (⌘9). Siga uma faixa do projeto até o modelo, selecione **Leitura de cache** à direita e mude para **Equivalente de API**. A linha inferior mostra a participação da seleção no total. As porcentagens dentro do gráfico detalham a própria seleção.

Abra **Fluxo de solicitações** (⌘2), filtre por projeto ou modelo e expanda uma resposta para comparar entrada nova, leitura de cache e saída. Você pode exportar apenas as linhas filtradas em CSV.

<details>
<summary>Quanto custaria o mesmo uso em outro modelo?</summary>

Em **Sessão**, selecione uma linha e escolha **Comparar custos de modelos**. Neste outro exemplo, as mesmas 160 solicitações custariam **US$ 41,89** com uma tarifa e **US$ 4,61** com a outra. Só os preços unitários mudam. A simulação não reenvia os prompts nem prevê a qualidade das respostas.

<p align="center">
  <a href="./docs/images/0.25/tour/reprice-en.png"><img src="./docs/images/0.25/tour/reprice-en.png" width="600" alt="Quanto custaria o mesmo uso em outro modelo?"></a>
</p>

</details>

<a id="live"></a>

## Tudo à vista sem sair do editor

<p align="center">
  <a href="https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Walkthrough.mp4"><picture><source media="(prefers-reduced-motion: reduce)" srcset="./docs/images/0.25/tour/minutes-en.png"><img src="./docs/images/0.25/tour/capsule-en.webp" alt="A cápsula em uma tela sem recorte se abre, muda do ChatGPT para o Antigravity e se fecha" width="307"></picture></a> &nbsp; <a href="./docs/images/0.25/tour/history-en.png"><img src="./docs/images/0.25/tour/history-en.png" width="467" alt="Leituras da cota e horários de renovação acima da atividade local dos projetos"></a>
</p>

<p><strong>Minha cota vai durar até a próxima renovação?</strong><br>Passe o cursor sobre o recorte da câmera ou a cápsula no alto da tela. Clique em um provedor para ver a cota restante, o horário de renovação e, quando houver histórico suficiente, uma previsão.</p>

<p><strong>O agente precisa de uma resposta?</strong><br>O HUD distingue respostas, perguntas e pedidos de aprovação. Por padrão, as perguntas e os pedidos de aprovação ficam visíveis.</p>

<p align="center">
  <a href="https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Walkthrough.mp4"><picture><source media="(prefers-reduced-motion: reduce)" srcset="./docs/images/0.25/tour/reply-en.png"><img src="./docs/images/0.25/tour/reply-en.webp" alt="Uma resposta nova aparece sob o recorte e se recolhe ao ser fechada" width="520"></picture></a><br><sub>O anel ao redor do × indica o tempo restante. Fechar o aviso mantém o pedido de aprovação pendente.</sub>
</p>

### Conte só o que esta tarefa consumir

Ative o **Boost** antes de refatorar o código e escolha o projeto. As outras sessões podem continuar em execução. O contador começa do zero, a curva acompanha o último minuto e o painel mantém o total de hoje. Ao parar o Boost, o histórico fica salvo.

<p align="center">
  <a href="./docs/images/0.25/tour/live-en.png"><img src="./docs/images/0.25/tour/live-en.png" width="992" alt="Contador do Boost e solicitação mais recente acima das cotas de cinco horas e da semana"></a>
</p>

<details>
<summary>Compare o ritmo de curto e longo prazo com as renovações da cota</summary>

Uma sequência de solicitações pode elevar as barras de curto prazo enquanto a tendência de longo prazo continua estável. Clique nas barras para ver os dois períodos. A duração de cada um se adapta à atividade recente.

<p align="center">
  <a href="./docs/images/0.25/tour/pace-en.png"><img src="./docs/images/0.25/tour/pace-en.png" width="404" alt="O intervalo curto ainda coleta amostras e o longo já mostra uma tendência"></a>
</p>

As barras contam os tokens locais. A previsão se ajusta a cada nova leitura da conta. Cada conta do Codex mantém seu próprio histórico de cota. Abra o histórico para ver quais projetos estavam ativos perto da renovação.

</details>

<a id="turns"></a>

## O que aconteceu no turno 47?

O turno selecionado acrescentou **12,7 mil tokens** e leu **7,82 mil** do cache. O gráfico de cima mostra os novos tokens de cada turno. A curva de baixo acompanha o uso da janela de contexto. As linhas tracejadas marcam as compactações registradas pelo cliente.

<p align="center">
  <a href="./docs/images/0.25/tour/timeline-en.png"><img src="./docs/images/0.25/tour/timeline-en.png" width="760" alt="Detalhes do turno 47, curva de contexto com limite de 272 mil tokens e marcas de compactação"></a>
</p>

Abra **Sessão → Linha do tempo** e clique em uma barra. Compare entrada nova, raciocínio, saída e leituras de cache com o gráfico de contexto logo abaixo. Se o cliente não registrar os identificadores dos turnos, cada requisição aparece separadamente. Em **Execução**, veja as chamadas de ferramentas e as respostas do modelo na mesma escala de tempo.

<details>
<summary><strong>Ver um exemplo de linha do tempo de uma sessão</strong></summary>

![Ver um exemplo de linha do tempo de uma sessão](./docs/images/0.25/sessions-en.png)

Arquivar uma sessão e guardar a conversa na íntegra são opções independentes. Você pode ativar o armazenamento local criptografado e escolher separadamente se quer guardar as entradas e saídas das ferramentas.

</details>

<a id="work"></a>

## Qual agente espera uma resposta?

Abra **Agentes** (⇧⌘A). Aqui, duas das três sessões precisam de uma resposta. Escolha uma para consultar a tarefa, voltar ao cliente de origem ou escrever um rascunho para uma CLI local compatível.

<p align="center">
  <a href="./docs/images/0.25/tour/task-en.png"><img src="./docs/images/0.25/tour/task-en.png" width="860" alt="Atlas Studio e Orbit Notes esperam uma resposta enquanto Gallery continua trabalhando"></a>
</p>

### Para onde foram esses dois minutos e meio?

Em **Execução** (⇧⌘E), o primeiro token chegou em **4,6 segundos**. As ferramentas ficaram ativas por **2 min e 2 s** dos **2 min e 30 s** da tarefa. Algumas barras se sobrepõem. Somar suas durações contaria os mesmos segundos duas vezes. Restam **28 segundos** sem atribuição.

<p align="center">
  <a href="./docs/images/0.25/tour/execution-en.png"><img src="./docs/images/0.25/tour/execution-en.png" width="992" alt="Comandos, conector, busca e subagente em paralelo na mesma linha do tempo"></a>
</p>

<a id="projects"></a>

## Do dia mais movimentado ao mapa do mês

Fixe um dia em **Tendências** (⌘3), compare dois períodos e agrupe a diferença de custo por projeto ou modelo. O gráfico de cascata mostra quais variações se compensam. Em **Modelo** (⌘4), compare velocidade, latência e esforço de raciocínio quando o cliente registra esses dados.

O **mapa mensal** mostra oito projetos. O tamanho dos círculos representa os tokens, a cor identifica o modelo principal e as linhas ligam projetos ativos no mesmo dia. Em **Projeto** (⌘5), percorra as sessões e os marcos de cada projeto.

<p align="center">
  <a href="./docs/images/0.25/tour/atlas-en.png"><img src="./docs/images/0.25/tour/atlas-en.png" width="444" alt="Mapa mensal de oito projetos ligados pelos dias em que estiveram ativos juntos"></a> &nbsp; <a href="./docs/images/0.25/tour/report-en.png"><img src="./docs/images/0.25/tour/report-en.png" width="335" alt="Relatório semanal de 204 solicitações com nomes de projetos, títulos de sessões e valores ocultos"></a>
</p>

Antes de compartilhar o **relatório semanal**, escolha se quer incluir os nomes dos projetos, os títulos das sessões e os valores. Confira a prévia antes de salvar o PNG. No CSV, revise horários, modelos e custos mesmo que use apelidos.

<details>
<summary>Reveja um dia de trabalho por projeto</summary>

Em **Horas ativas** (⌘7), alterne o mapa de calor entre tokens, solicitações e custo. Escolha um dia para reproduzir a atividade de cada projeto em sua própria faixa. A reprodução pula os períodos ociosos.

<p align="center">
  <a href="./docs/images/0.25/tour/heat-en.png"><img src="./docs/images/0.25/tour/heat-en.png" width="928" alt="Reveja um dia de trabalho por projeto"></a>
</p>

</details>

<a id="mac"></a>

## Liquid Glass, HUD e Ling na mesa do Mac

Observe as cores do papel de parede através da barra lateral ao mover a janela. Em **Ajustes → Aparência**, regule a transparência e a grade de fundo. No HUD, escolha o material, a iluminação em atividade e em repouso e o tempo de exibição dos avisos.

<p align="center">
  <a href="https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Film.mp4"><picture><source media="(prefers-reduced-motion: reduce)" srcset="./docs/images/0.25/tour/glass-en.png"><img src="./docs/images/0.25/tour/glass-en.webp" alt="Uma janela nativa com Liquid Glass se move pela mesa do Mac" width="351"></picture></a> &nbsp; <a href="https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-Trailer.mp4"><picture><source media="(prefers-reduced-motion: reduce)" srcset="./docs/images/0.25/tour/ling-en.png"><img src="./docs/images/0.25/tour/ling-en.webp" alt="Ling pula no anel de sinal no fim do trailer" width="411"></picture></a><br><sub>No trailer, veja o Liquid Glass gravado no Mac em 00:15 e o salto da Ling em 00:55</sub>
</p>

Chame a **Ling** da barra lateral para a mesa. Inicie um temporizador de foco, consulte o uso do dia ou ofereça um lanche. Um coração marca os favoritos dela.

<details>
<summary>Veja o temporizador de 25 minutos da Ling e o uso do dia por modelo</summary>

<p align="center">
  <a href="./docs/images/0.25/tour/companion-en.png"><img src="./docs/images/0.25/tour/companion-en.png" width="800" alt="Veja o temporizador de 25 minutos da Ling e o uso do dia por modelo"></a>
</p>

</details>

<a id="start"></a>

## Comece em três passos

1. Baixe e descompacte o ZIP e mova **Token Lens.app** para Aplicativos. O app tem assinatura local e ainda não passou pela notarização da Apple. Se já usa o app, selecione **Buscar atualizações**.
2. Em **Fontes de dados**, confira se há registros de uso legíveis na pasta do cliente. A contagem local dispensa chave de API.
3. Escolha um provedor e um período. Pressione **⌘2** para examinar uma requisição. Siga o idioma do sistema ou escolha um dos oito idiomas em **Ajustes → Geral**.

[SHA-256](https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-v0.25.0-macOS-arm64.zip.sha256) · [Ed25519](https://github.com/Wiiokk/TokenLens/releases/download/v0.25.0/Token-Lens-v0.25.0-macOS-arm64.zip.sig) · [Guia do usuário](./docs/guide.pt-BR.md)

<a id="clients"></a>

## Clientes compatíveis

| Clientes compatíveis | Dados disponíveis |
| --- | --- |
| <img src="./Sources/TokenLens/ProviderMarks/chatgpt.png" width="19" height="19" alt=""> **ChatGPT / Codex** | Sessões ativas e arquivadas do Codex, histórico de cotas por conta e limites compartilhados quando informados. Somente os registros locais do Codex não permitem medir o uso do chat na web. |
| <img src="./Sources/TokenLens/ProviderMarks/claude.png" width="19" height="19" alt=""> **Claude** | Uso do Claude Code e do Cowork, limites informados e sincronização opcional de conversas do claude.ai. |
| <img src="./Sources/TokenLens/ProviderMarks/antigravity.png" width="19" height="19" alt=""> **Antigravity** | Etapas com dados de uso no app para desktop, na IDE e na CLI. Uma CLI compatível com sessão iniciada pode fornecer cotas por modelo. |
| <img src="./Sources/TokenLens/ProviderMarks/deepseek.png" width="19" height="19" alt=""> **DeepSeek** | Sessões do Harness e requisições identificáveis do DeepSeek. Para consultar o saldo da conta é necessária uma chave de API. |

**≈** indica uma estimativa. O custo equivalente da API usa preços conhecidos. Os tokens entram na contagem mesmo quando falta o preço. Consulte a fatura do provedor para conferir o valor cobrado.

O Antigravity agrupa a atividade por cliente e pode incluir modelos de vários provedores. Algumas solicitações também aparecem nas outras visualizações. Somar os quatro totais pode contar a mesma solicitação duas vezes.

<a id="help"></a>

## Dúvidas frequentes

<details>
<summary>O app encontrou arquivos. Por que o painel está vazio?</summary>

Confira o serviço e as datas. Em **Fontes de dados** (⌘8), procure registros recentes com dados de uso. Os logs compactados do Codex exigem **zstd**. Quando o cliente terminar de gravar, pressione **⌘R** para atualizar.

</details>

<details>
<summary>Vejo os tokens. Por que a cota tem um traço?</summary>

O log local pode incluir o uso antes que o serviço informe o limite. Confira a conta conectada e a hora da última leitura. Um traço indica que a leitura está indisponível. Ainda pode haver cota na conta.

</details>

<details>
<summary>Onde encontro o preço de um modelo novo?</summary>

Pesquise o ID exato do modelo em **Ajustes → Preços** e confira as regras locais. Os tokens sem preço continuam nos gráficos. O subtotal dos custos inclui apenas os valores que o app conseguiu calcular.

</details>

## O que fica no Mac

O índice de uso fica no Mac. A consulta automática da cota do Codex e a atualização do câmbio vêm ativadas. Consultas de conta e preços, sincronização opcional e atualizações do app usam a rede. Revise os arquivos exportados e oculte nomes de projetos antes de compartilhá-los. Nunca publique credenciais, registros brutos ou conversas nas issues.

[Liquid Glass · HUD · Ling](./docs/guide.pt-BR.md#desktop)

---

**[Apoiar o Token Lens](./SUPPORT.md)** &nbsp; · &nbsp; [Relatar um problema ou sugerir um recurso](https://github.com/Wiiokk/TokenLens/issues/new/choose) &nbsp; · &nbsp; [Comunicar um problema de segurança em particular](./SECURITY.md) &nbsp; · &nbsp; [Licença](./LICENSE)

As versões oficiais são gratuitas para uso pessoal e não comercial. O código está disponível para consulta. Modificação, redistribuição e uso comercial exigem autorização prévia por escrito. O código de terceiros mantém suas próprias licenças. [Agent HUD](./Vendor/SessionCore/ORIGIN.md) · [Apache-2.0](./Vendor/SessionCore/LICENSE)
